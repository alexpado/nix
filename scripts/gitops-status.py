"""Publish an observation of GitOps state without taking the deployment lock."""

import fcntl
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time


STATE = Path("/var/lib/gitops")
RUNTIME = Path("/run/gitops-status")
CURRENT = Path("/run/current-system")
PROFILE = Path("/nix/var/nix/profiles/system")
BOOT_ID = Path("/proc/sys/kernel/random/boot_id")
REF = "refs/heads/main"
FRESH_SECONDS = 30 * 60
FAILURE_SECONDS = 24 * 60 * 60


def read(path):
    try:
        value = json.loads(path.read_text())
    except (OSError, ValueError):
        return {}
    return value if isinstance(value, dict) else {}


def write(path, value, mode=0o600):
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as file:
        temp = Path(file.name)
        try:
            json.dump(value, file)
            file.write("\n")
            file.close()
            temp.chmod(mode)
            temp.replace(path)
        finally:
            temp.unlink(missing_ok=True)


def revision(value):
    return value if isinstance(value, str) and re.fullmatch("[0-9a-f]{40}", value) else None


def timestamp(value, now):
    return value if type(value) is int and 0 < value <= now else None


def current_path(path):
    try:
        return str(path.resolve(strict=True))
    except (OSError, RuntimeError):
        return None


def modified_at(path):
    try:
        return int(path.lstat().st_mtime)
    except OSError:
        return 0


def poll(repository, cached):
    if repository is None:
        return {}
    observed = None
    try:
        output = subprocess.run(
            ["git", "-c", "http.followRedirects=false", "ls-remote", "--exit-code",
             "--refs", repository, REF],
            check=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, timeout=15,
        ).stdout
        match = re.fullmatch(r"([0-9a-f]{40})\trefs/heads/main\n?", output)
        if match:
            observed = match[1]
    except (OSError, ValueError, subprocess.SubprocessError):
        pass
    now = int(time.time())
    if observed:
        return dict(repository=repository, revision=observed, checkedAt=now, seenAt=now, reachable=True)
    print("Could not read the configured main ref", file=sys.stderr)
    if cached.get("repository") != repository:
        cached = {}
    return dict(repository=repository, revision=revision(cached.get("revision")), checkedAt=now,
                seenAt=timestamp(cached.get("seenAt"), now), reachable=False)


def deployment_running():
    try:
        result = subprocess.run(
            ["systemctl", "list-units", "--no-legend", "--plain", "--no-pager",
             "--state=activating,running", "gitops@*.service", "gitops-testing@*.service",
             "gitops-rollback.service", "gitops-verify.service", "gitops-expire-*.service"],
            check=True, stdout=subprocess.PIPE, text=True, timeout=5,
        )
        return bool(result.stdout.strip())
    except (OSError, ValueError, subprocess.SubprocessError):
        return None


def status(repository, remote, deployment, result, attempt, current, profile, boot_id,
           running, changed_at, now):
    if repository is None or remote.get("repository") != repository:
        remote = {}
    checked_at = timestamp(remote.get("checkedAt"), now)
    seen_at = timestamp(remote.get("seenAt"), now)
    remote_revision = revision(remote.get("revision"))
    if checked_at is None:
        remote_state = "unavailable"
    elif now - checked_at > FRESH_SECONDS:
        remote_state = "stale"
    elif not remote.get("reachable") or not remote_revision:
        remote_state = "offline"
    else:
        remote_state = "fresh"

    phase = deployment.get("status")
    candidate = deployment.get("candidate")
    previous = deployment.get("previous")
    managed = revision(deployment.get("revision"))
    same_boot = boot_id == deployment.get("bootId")
    selected = profile is not None and profile == candidate
    active = current is not None and current == candidate
    still_previous = current is not None and current == previous
    pending = managed if phase == "boot" and selected and same_boot and still_previous else None
    verifying = phase == "boot" and selected and not same_boot and active and bool(managed)
    confirming = (phase == "confirming" and same_boot and active and bool(managed)
                  and profile is not None and profile == previous)
    deployed = managed if phase == "switch" and selected and active else None
    comparison = pending or (managed if verifying else deployed)
    available = None
    if comparison and remote_state == "fresh":
        available = comparison != remote_revision

    last_result_revision = revision(result.get("revision"))
    result_at = timestamp(result.get("time"), now)
    failed = phase == "activating" and running is False and (selected or still_previous)
    if (result.get("status") == "boot-unhealthy" and phase == "boot" and not same_boot
            and selected and managed and managed == last_result_revision):
        failed = True
        verifying = False
    unmanaged_switch = phase == "switch" and managed and not deployed
    if (running is False and not unmanaged_switch and result.get("status") == "failed" and result_at is not None
            and now - result_at <= FAILURE_SECONDS and result_at >= changed_at
            and result.get("branch") == attempt.get("branch")
            and result.get("revision") == attempt.get("revision")):
        # A failed attempt at an older main tip is history, not the current update.
        if (result.get("branch") != "main" or remote_state != "fresh"
                or not last_result_revision or last_result_revision == remote_revision):
            failed = True

    return dict(
        version=1, observedAt=now, remoteState=remote_state, checkedAt=checked_at,
        lastSeenAt=seen_at, remoteRevision=remote_revision, deployedRevision=deployed,
        pendingRevision=managed if pending or verifying or confirming else None,
        updateAvailable=available, running=running, rebootRequired=bool(pending),
        verifying=verifying, confirming=confirming, failed=failed,
        resultAt=result_at, resultRevision=last_result_revision,
    )


def main(mode, repository):
    cache = RUNTIME / "remote.json"
    if mode == "poll":
        write(cache, poll(repository, read(cache)))
    with (RUNTIME / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        current = current_path(CURRENT)
        profile = current_path(PROFILE)
        observed = status(
            repository, read(cache), read(STATE / "deployment.json"), read(STATE / "result.json"),
            read(STATE / "attempt.json"), current, profile, BOOT_ID.read_text().strip(),
            deployment_running(), max(modified_at(CURRENT), modified_at(PROFILE)), int(time.time()),
        )
        write(RUNTIME / "status.json", observed, mode=0o644)


if __name__ == "__main__":
    main(sys.argv[1], json.loads(sys.argv[2]))
