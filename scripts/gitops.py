"""Root-owned pull, verification and NixOS generation management."""

import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time
import uuid


STATE = Path("/var/lib/gitops")
ENROLLMENT = Path("/etc/gitops")
CURRENT = Path("/run/current-system")
PROFILE = Path("/nix/var/nix/profiles/system")
REVISION = re.compile("[0-9a-f]{40}")


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def run(*args, **kwargs):
    return subprocess.run(args, check=True, text=True, stdout=subprocess.PIPE, **kwargs).stdout.strip()


def write(name, data):
    temp = STATE / (name + ".tmp")
    temp.write_text(json.dumps(data) + "\n")
    temp.replace(STATE / name)


def read(name):
    path = STATE / name
    return json.loads(path.read_text()) if path.exists() else {}


def record(status, **details):
    event = dict(status=status, time=int(time.time()), **details)
    print(json.dumps(event))
    write("result.json", event)


def verify(repo, kind, ref, trusted, home):
    result = subprocess.run(
        ["git", f"verify-{kind}", "--raw", ref], cwd=repo,
        env=dict(os.environ, GNUPGHOME=str(home)), capture_output=True, text=True, check=True,
    )
    # VALIDSIG ends in the primary fingerprint even when a signing subkey was used.
    signatures = [line.split()[-1] for line in result.stderr.splitlines()
                  if line.startswith("[GNUPG:] VALIDSIG ")]
    require(len(signatures) == 1 and signatures[0] in trusted, f"Untrusted {kind} signer")
    require(not re.search(r"^\[GNUPG:\] (EXPKEYSIG|EXPSIG|REVKEYSIG|BADSIG|ERRSIG) ",
                          result.stderr, re.MULTILINE), "Invalid or expired signature")
    return signatures[0]


def authorize(repo, cfg, revision):
    with tempfile.TemporaryDirectory() as home:
        run("gpg", "--homedir", home, "--batch", "--no-autostart", "--import", ENROLLMENT / "trusted.asc")
        author = verify(repo, "commit", revision, cfg["trustedSigners"], home)
        if cfg["channel"] == "stable":
            tag = f"promote-{revision}"
            ref = f"refs/tags/{tag}"
            approver = verify(repo, "tag", ref, cfg["approvers"], home)
            headers = run("git", "cat-file", "tag", ref, cwd=repo).splitlines()[:3]
            require(author != approver and headers == [f"object {revision}", "type commit", f"tag {tag}"],
                    "Promotion does not approve this exact revision")


def checkout(repo, cfg, requested):
    source = cfg["repository"]
    require(re.fullmatch(r"https://github\.com/[\w-]+/[\w.-]+\.git", source)
            and cfg["channel"] in ("main", "stable"), "Invalid deployment source")
    run("git", "init", "-q", repo)
    fetch = ["git", "-c", "http.followRedirects=false", "fetch", "-q", "--no-tags", "--depth=1", source]
    run(*fetch, "refs/heads/" + cfg["channel"], cwd=repo)
    revision = run("git", "rev-parse", "--verify", "FETCH_HEAD^{commit}", cwd=repo)
    write("attempt.json", {"revision": revision})
    print(f"Fetched {cfg['channel']} at {revision}")
    require(requested in ("latest", revision), "Requested revision is not the channel tip")
    if cfg["channel"] == "stable":
        tag = f"refs/tags/promote-{revision}"
        run(*fetch, f"{tag}:{tag}", cwd=repo)
    authorize(repo, cfg, revision)
    run("git", "checkout", "--detach", "-q", revision, cwd=repo)
    for name in ("flake.nix", "flake.lock"):
        require((repo / name).is_file() and not (repo / name).is_symlink(), f"Missing committed {name}")
    hardware = repo / "hardware"
    require(not hardware.is_symlink(), "Invalid hardware directory")
    hardware.mkdir(exist_ok=True)
    digest = hashlib.sha256()
    for name in cfg["hardwareFiles"]:
        local = ENROLLMENT / "hardware" / name
        dest = hardware / name
        require(not dest.is_symlink() and not local.is_symlink(), "Invalid hardware path")
        if local.exists():
            require(not dest.exists() and local.is_file(), f"Ambiguous hardware file {name}")
            shutil.copyfile(local, dest)
            run("git", "add", "--", dest, cwd=repo)
        require(dest.is_file() and dest.stat().st_size, f"Missing hardware file {name}")
        digest.update(name.encode() + b"\0" + hashlib.sha256(dest.read_bytes()).digest())
    return dict(revision=revision, hardware=digest.hexdigest())


def build(repo, target):
    flags = ["--no-update-lock-file", "--no-write-lock-file"]
    config = f".#nixosConfigurations.{target}.config"
    require(run("nix", "eval", *flags, "--raw", config + ".networking.hostName", cwd=repo) == target,
            "Wrong host configuration")
    link = STATE / "candidate"
    run("nix", "build", *flags, "--out-link", link, config + ".system.build.toplevel", cwd=repo)
    return str(link.resolve(strict=True))


def activate(system, action):
    if action != "test":
        run("nix-env", "--profile", PROFILE, "--set", system)
    run(Path(system) / "bin/switch-to-configuration", action, timeout=600)


def health(cfg, candidate):
    require(str(CURRENT.resolve(strict=True)) == candidate, "Unexpected running generation")
    for unit in cfg["healthUnits"]:
        run("systemctl", "is-active", "--quiet", unit)


def restore():
    state = read("deployment.json")
    require(state.get("previous"), "No managed generation to restore")
    # Undo a test without depending on the bootloader (the default never changed).
    temporary = state["status"] == "confirming" and str(PROFILE.resolve()) == state["previous"]
    activate(state["previous"], "test" if temporary else "switch")
    write("deployment.json", {})
    record("rolled-back", revision=state["revision"], restored=state["previous"])


def boot_id():
    return Path("/proc/sys/kernel/random/boot_id").read_text().strip()


def reboot_if_due(cfg, state):
    if cfg["autoReboot"] and state["bootId"] == boot_id() and str(CURRENT.resolve()) != state["candidate"]:
        window = cfg["rebootWindow"]
        start, end = window["start"], window["end"]
        if (time.localtime().tm_hour - start) % 24 < (end - start) % 24:
            run("systemctl", "--no-block", "reboot")


def apply(cfg, launcher, requested):
    write("attempt.json", {"revision": requested})
    old = read("deployment.json")
    require(old.get("status") != "confirming", "A test is awaiting confirmation")
    with tempfile.TemporaryDirectory(dir=STATE) as folder:
        repo = Path(folder)
        identity = checkout(repo, cfg, requested)
        if old.get("status") == "boot":
            require(str(PROFILE.resolve()) == old["candidate"], "Boot selection changed")
            require(all(old[k] == v for k, v in identity.items()), "Verify the pending boot first")
            reboot_if_due(cfg, old)
            return
        previous = str(CURRENT.resolve(strict=True))
        require(str(PROFILE.resolve(strict=True)) == previous, "Running and boot profiles differ")
        if old.get("candidate") == previous and all(old[k] == v for k, v in identity.items()):
            record("unchanged", **identity)
            return
        candidate = build(repo, cfg["target"])

    state = dict(**identity, previous=previous, candidate=candidate, bootId=boot_id())
    run("nix-env", "--profile", PROFILE.with_name("gitops-previous"), "--set", previous)
    if cfg["requireConfirmation"]:
        # A transient timer keeps the OLD deployment code even if the candidate removes SSH.
        token = uuid.uuid4().hex
        state.update(token=token, status="confirming",
                     deadline=time.clock_gettime(time.CLOCK_BOOTTIME) + cfg["confirmSeconds"])
        run("systemd-run", "--unit=gitops-expire-" + token, "--timer-property=AccuracySec=1s",
            f"--on-active={cfg['confirmSeconds']}s", launcher, "expire", token)
    else:
        state["status"] = cfg["activation"]
    write("deployment.json", state)
    try:
        activate(candidate, "test" if cfg["requireConfirmation"] else cfg["activation"])
        if cfg["activation"] == "switch":
            health(cfg, candidate)
        if cfg["requireConfirmation"]:
            state["ready"] = time.clock_gettime(time.CLOCK_BOOTTIME)
            write("deployment.json", state)
        record(**state)
    except Exception:
        restore()
        raise
    if state["status"] == "boot":
        reboot_if_due(cfg, state)


def fresh_ssh(since):
    # Check the server process, not SSH_CONNECTION or other caller-controlled variables.
    pid = os.getppid()
    while pid > 1:
        proc = Path("/proc") / str(pid)
        stat = (proc / "stat").read_text().rsplit(")", 1)[1].split()
        if (proc / "exe").resolve().name in ("sshd", "sshd-session") and proc.stat().st_uid == 0:
            return int(stat[19]) / os.sysconf("SC_CLK_TCK") > since
        pid = int(stat[1])
    return False


def confirm(cfg, state, revision):
    require(state.get("status") == "confirming" and state["revision"] == revision
            and state["bootId"] == boot_id() and time.clock_gettime(time.CLOCK_BOOTTIME) < state["deadline"]
            and fresh_ssh(state["ready"]), "Reconnect over SSH to confirm the pending revision")
    try:
        health(cfg, state["candidate"])
        activate(state["candidate"], "boot")
    except Exception:
        restore()
        raise
    state.update(status="switch", token=None)
    write("deployment.json", state)
    record(**state)


def main(policy, launcher, action, *args):
    cfg = json.loads(Path(policy).read_text())
    require(os.geteuid() == 0 and cfg["enable"], "Deployment disabled")
    if action in ("request", "confirm"):
        revision = input()
        require(REVISION.fullmatch(revision), "Expected a full Git commit ID")
        if action == "request":
            run("systemctl", "start", "--no-block", f"gitops@{revision}.service")
            return
    if action == "rollback":
        run("systemctl", "start", "--no-block", "gitops-rollback.service")
        return
    with (STATE / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | (0 if action == "expire" else fcntl.LOCK_NB))
        state = read("deployment.json")
        if action == "apply":
            try:
                apply(cfg, launcher, *args)
            except Exception:
                record("failed", **read("attempt.json"))
                raise
        elif action == "confirm":
            confirm(cfg, state, revision)
        elif action == "restore" or (action == "expire" and state.get("token") == args[0]):
            restore()
        elif action == "verify-boot" and state.get("status") == "confirming" and state["bootId"] != boot_id():
            restore()
        elif action == "verify-boot" and state.get("status") == "boot" and state["bootId"] != boot_id():
            try:
                health(cfg, state["candidate"])
            except Exception:
                record("boot-unhealthy", revision=state["revision"])
                raise
            state["status"] = "switch"
            write("deployment.json", state)
            record("boot-verified", revision=state["revision"])


if __name__ == "__main__":
    main(*sys.argv[1:])
