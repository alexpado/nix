"""Use ephemeral signing keys and a local Git remote; never activate the builder."""

import fcntl
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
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
alex = key("Fixture Direct Approver <direct@example.invalid>")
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
other = git("commit-tree", "-S" + developer, "-m", "different candidate", git("write-tree"))
git("update-ref", "refs/heads/testing", other)
cfg = dict(repository=url, testingRepository=url, target="fixture", trustedSigners=[developer],
           approvers=[approver, alex], directApprovers=[alex], hardwareFiles=["fixture.nix"],
           activation="switch", requireConfirmation=False, enable=True)


def checkout(policy=cfg, requested=revision, branch="main"):
    with tempfile.TemporaryDirectory() as folder:
        return ops["checkout"](Path(folder), policy, branch, requested)


reject(checkout, dict(cfg, repository=source.as_uri()))
reject(checkout, cfg, "0" * 40)
reject(checkout)  # missing public keys
ring = inputs / "trusted.asc"
ring.write_text("invalid\n")
reject(checkout)
ring.write_text(run("gpg", "--armor", "--export", developer, approver, alex) + "\n")
reject(checkout)  # contribution signature alone
reject(checkout, cfg, other, "testing")  # missing local hardware
hardware = inputs / "hardware/fixture.nix"
hardware.write_text("{}")
assert checkout(cfg, other, "testing")["revision"] == other
reject(checkout, cfg, "latest", "testing")
reject(checkout, cfg, other)
reject(checkout, dict(cfg, testingRepository=None), other, "testing")
tag = "promote-" + revision
git("tag", "-u", developer, "-m", "not approved", tag, revision)
reject(checkout)
reject(checkout, dict(cfg, approvers=[developer]))  # no self-approval even if misconfigured
git("tag", "-f", "-u", approver, "-m", "approved", tag, revision)
identity = checkout()
assert identity["revision"] == revision
assert checkout(cfg, "latest") == identity  # scheduled main ignores the newer testing tip
reject(checkout, dict(cfg, trustedSigners=[]))
git("tag", "-f", "-u", approver, "-m", "different object", tag, other)
reject(checkout)
git("tag", "-f", "-u", approver, "-m", "approved", tag, revision)
for signer in (approver, alex):
    tip = git("commit-tree", "-S" + signer, "-m", "direct update", git("write-tree"))
    git("update-ref", "refs/heads/main", tip)
    if signer == alex:
        assert checkout(cfg, "latest")["revision"] == tip
    else:
        reject(checkout, cfg, "latest")
git("update-ref", "refs/heads/main", revision)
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
        assert "--no-update-lock-file" in args and "--no-write-lock-file" in args
        if failure == "eval":
            raise RuntimeError("evaluation failed")
        return "fixture"
    if args[:2] == ("nix", "build"):
        assert "--no-update-lock-file" in args and "--no-write-lock-file" in args
        if failure == "build":
            raise RuntimeError("build failed")
        (state / "candidate").mkdir(exist_ok=True)
    if args[0] == "nix-env":
        profile = Path(args[2])
        profile.unlink(missing_ok=True)
        profile.symlink_to(args[-1])
    if isinstance(args[0], Path) and args[0].name == "switch-to-configuration":
        if args[-1] == "boot" and failure == "activate" and args[0] != old / "bin/switch-to-configuration":
            raise RuntimeError("boot activation failed")
        if args[-1] in ("test", "switch"):
            (root / "current").unlink()
            (root / "current").symlink_to(args[0].parent.parent)


with patch.object(os, "geteuid", return_value=0), patch.dict(ops, run=external):
    args = (policy, "gitops", "apply", "main", "latest")
    with patch("builtins.input", return_value=other):
        main(policy, "gitops", "request")
    assert calls.pop() == ("systemctl", "start", "--no-block", f"gitops-testing@{other}.service")
    with (state / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        reject(main, *args)
        assert not calls
    git("update-ref", "-d", "refs/heads/main")
    reject(main, *args)
    git("update-ref", "refs/heads/main", revision)
    git("tag", "-d", tag)
    reject(main, *args)
    assert not calls and ops["read"]("result.json")["revision"] == revision
    assert (root / "current").resolve() == (root / "profile").resolve() == old
    git("tag", "-u", approver, "-m", "approved", tag, revision)
    for failure in ("eval", "build"):
        reject(main, *args)
        assert calls[-1][:2] == ("nix", failure)
        assert not (state / "deployment.json").exists()
        assert all(call[0] == "nix" for call in calls)
    policy.write_text(json.dumps(dict(cfg, activation="boot", healthUnits=["test.service"])))
    failure = "activate"
    reject(main, *args)
    assert (root / "current").resolve() == (root / "profile").resolve() == old
    failure = None
    main(*args)
    assert calls[-1][-1] == "boot"
    assert (root / "gitops-previous").resolve() == old
    assert (root / "current").resolve() == old
    main(policy, "gitops", "restore")
    assert calls[-1] == (old / "bin/switch-to-configuration", "boot")
    main(*args)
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
    policy.write_text(json.dumps(dict(cfg, requireConfirmation=True, confirmSeconds=30, healthUnits=[])))
    main(policy, "gitops", "apply", "testing", other)
    pending = ops["read"]("deployment.json")
    assert pending["branch"] == "testing" and pending["status"] == "confirming"
    assert (root / "current").resolve() == state / "candidate"
    assert (root / "profile").resolve() == old
    main(policy, "gitops", "expire", pending["token"])
    assert calls[-1] == (old / "bin/switch-to-configuration", "test")
    assert (root / "current").resolve() == old
