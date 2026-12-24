"""Use ephemeral signing keys and a local Git remote; never activate the builder."""

import fcntl
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
from types import SimpleNamespace
from unittest.mock import patch


main = runpy.run_path(sys.argv[1])["main"]
ops = main.__globals__
run = ops["run"]
root = Path.cwd()
source = root / "source"
state = root / "state"
inputs = root / "inputs"
home = root / "home"
for folder in [source, state, inputs / "hardware", home / ".gnupg"]:
    folder.mkdir(mode=0o700, parents=True)
os.environ.update(HOME=str(home), GNUPGHOME=str(home / ".gnupg"))
ops.update(STATE=state, ENROLLMENT=inputs, CURRENT=root / "current", PROFILE=root / "profile")
old = root / "old"
old.mkdir()
for link in ("current", "profile"):
    (root / link).symlink_to(old)


def reject(function, *args):
    try:
        function(*args)
    except (RuntimeError, OSError, subprocess.CalledProcessError):
        return
    raise AssertionError(f"Unexpected success: {function.__name__}")


def key(name):
    run("gpg", "--batch", "--passphrase", "", "--quick-gen-key", name, "ed25519", "sign", "0")
    listing = run("gpg", "--with-colons", "--list-keys", name)
    return next(row.split(":")[9] for row in listing.splitlines() if row.startswith("fpr:"))


def git(*args):
    return run("git", *args, cwd=source)


developer = key("Fixture Developer <dev@example.invalid>")
approver = key("Fixture Approver <review@example.invalid>")
url = "https://github.com/fixture/fixture.git"
git("init", "-q", "-b", "main")
git("config", "--global", f"url.{source.as_uri()}.insteadOf", url)
git("config", "user.name", "Fixture")
git("config", "user.email", "dev@example.invalid")
(source / "flake.nix").write_text("{}")
(source / "flake.lock").write_text("{}")
git("add", "flake.nix", "flake.lock")
revision = git("commit-tree", "-S" + developer, "-m", "fixture", git("write-tree"))
git("update-ref", "refs/heads/main", revision)
git("update-ref", "refs/heads/stable", revision)
cfg = dict(channel="main", repository=url, target="fixture", trustedSigners=[developer],
           approvers=[approver], hardwareFiles=["fixture.nix"], activation="switch",
           requireConfirmation=False, autoReboot=False, enable=True)


def checkout(policy=cfg, requested=revision):
    with tempfile.TemporaryDirectory() as folder:
        return ops["checkout"](Path(folder), policy, requested)


reject(checkout, dict(cfg, repository=source.as_uri()))
reject(checkout, cfg, "0" * 40)
reject(checkout)  # missing public keys
ring = inputs / "trusted.asc"
ring.write_text("invalid\n")
reject(checkout)
ring.write_text(run("gpg", "--armor", "--export", developer, approver) + "\n")
reject(checkout)  # missing local hardware
hardware = inputs / "hardware/fixture.nix"
hardware.write_text("{}")
identity = checkout()
assert identity["revision"] == revision
reject(checkout, dict(cfg, trustedSigners=[approver]))
stable = dict(cfg, channel="stable")
reject(checkout, stable)
tag = "promote-" + revision
git("tag", "-u", developer, "-m", "not approved", tag, revision)
reject(checkout, stable)
git("tag", "-f", "-u", approver, "-m", "approved", tag, revision)
assert checkout(stable) == identity
other = git("commit-tree", "-S" + developer, "-m", "different candidate", git("write-tree"))
git("tag", "-f", "-u", approver, "-m", "different object", tag, other)
reject(checkout, stable)
hardware.write_text("{ changed = true; }")
assert checkout()["hardware"] != identity["hardware"]

# Exercise the full service dispatch, including locking, with fake Nix and systemd.
policy = root / "policy"
policy.write_text(json.dumps(cfg))
calls = []


def external(*args, **kwargs):
    if args[0] in ("git", "gpg"):
        return run(*args, **kwargs)
    calls.append(args)
    if args[:2] == ("nix", "eval"):
        assert "--no-update-lock-file" in args
        if failure == "eval":
            raise RuntimeError("evaluation failed")
        return "fixture"
    if args[:2] == ("nix", "build"):
        assert "--no-update-lock-file" in args
        if failure == "build":
            raise RuntimeError("build failed")
        (state / "candidate").mkdir(exist_ok=True)
    if args[0] == "nix-env":
        profile = Path(args[2])
        profile.unlink(missing_ok=True)
        profile.symlink_to(args[-1])


with patch.object(os, "geteuid", return_value=0), patch.dict(ops, run=external):
    args = (policy, "gitops", "apply", revision)
    with (state / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        reject(main, *args)
        assert not calls
    for failure in ("eval", "build"):
        reject(main, *args)
        assert calls[-1][:2] == ("nix", failure)
        assert not (state / "deployment.json").exists()
        assert all(call[0] == "nix" for call in calls)
    failure = None
    policy.write_text(json.dumps(dict(cfg, activation="boot", healthUnits=["test.service"])))
    main(*args)
    assert calls[-1][-1] == "boot"
    calls.clear()
    main(*args)
    assert not calls
    (root / "current").unlink()
    (root / "current").symlink_to(state / "candidate")
    with patch.dict(ops, boot_id=lambda: "next-boot"):
        main(policy, "gitops", "verify-boot")
    assert calls[-1][-1] == "test.service"
    calls.clear()
    main(*args)
    assert not calls and ops["read"]("result.json")["status"] == "unchanged"
    main(policy, "gitops", "restore")
    assert calls[-1] == (old / "bin/switch-to-configuration", "switch")

    calls.clear()
    reboot = dict(cfg, autoReboot=True, rebootWindow=dict(start=23, end=2))
    pending = dict(bootId=ops["boot_id"](), candidate="planned")
    for hour in (2, 22, 23, 0):
        with patch("time.localtime", return_value=SimpleNamespace(tm_hour=hour)):
            ops["reboot_if_due"](reboot, pending)
            assert bool(calls) == (hour in (23, 0))
            calls.clear()
    with patch("time.localtime", return_value=SimpleNamespace(tm_hour=0)):
        ops["reboot_if_due"](reboot, dict(pending, bootId="before-reboot"))
        assert not calls
