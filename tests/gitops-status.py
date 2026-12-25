import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
from unittest.mock import patch


collector = runpy.run_path(sys.argv[1])
status = collector["status"]
poll = collector["poll"]
main = collector["main"]
repository = "https://github.com/fixture/nix.git"
deployed = "a" * 40
candidate = "b" * 40
tip = "c" * 40
now = 200_000
cached = dict(repository=repository, revision=tip, checkedAt=now, seenAt=now, reachable=True)


def observe(**changes):
    settings = dict(
        repository=repository, remote=cached,
        deployment=dict(status="switch", revision=deployed, candidate="current", bootId="before"),
        result={}, attempt={}, current="current", profile="current",
        boot_id="initial", running=False, changed_at=now - 100, now=now,
    )
    return status(**(settings | changes))


assert observe()["updateAvailable"] is True
assert observe(remote=cached | {"revision": deployed})["updateAvailable"] is False
assert observe(running=True)["running"]
for actual in (observe(deployment={}), observe(current="manual", profile="manual"),
               observe(profile="manual-boot")):
    assert actual["deployedRevision"] is None and actual["updateAvailable"] is None

pending = dict(status="boot", revision=candidate, candidate="new", previous="current", bootId="initial")
actual = observe(deployment=pending, profile="new")
assert actual["rebootRequired"] and actual["pendingRevision"] == candidate and actual["updateAvailable"]
assert not actual["verifying"]
actual = observe(deployment=pending, profile="new", remote=cached | {"revision": candidate})
assert actual["rebootRequired"] and actual["updateAvailable"] is False
actual = observe(deployment=pending, current="new", profile="new", boot_id="rebooted")
assert actual["verifying"] and not actual["rebootRequired"] and actual["updateAvailable"]
assert not observe(deployment=pending, current="new", profile="manual", boot_id="rebooted")["verifying"]
unhealthy = dict(status="boot-unhealthy", revision=candidate, time=now)
actual = observe(deployment=pending, current="new", profile="new", boot_id="rebooted", result=unhealthy)
assert actual["failed"] and not actual["verifying"]
assert not observe(deployment=pending, boot_id="rebooted", result=unhealthy)["failed"]
actual = observe(deployment=pending | {"status": "confirming"}, current="new")
assert actual["confirming"] and actual["pendingRevision"] == candidate
assert not observe(deployment=pending | {"status": "confirming"})["confirming"]
assert observe(deployment=pending | {"status": "activating"})["failed"]

failed = dict(status="failed", branch="main", revision=tip, time=now - 50, token="never publish")
attempt = dict(branch="main", revision=tip)
assert observe(result=failed, attempt=attempt)["failed"]
assert not observe(result=failed, attempt=attempt, running=True)["failed"]
assert not observe(result=failed, attempt=attempt, remote=cached | {"revision": candidate})["failed"]
assert not observe(result=failed, attempt=attempt, changed_at=now)["failed"]
assert not observe(result=failed, attempt=attempt, current="manual", profile="manual")["failed"]
assert not observe(result=failed, attempt=attempt | {"revision": deployed})["failed"]
assert not observe(result=failed | {"time": now - 86_401}, attempt=attempt, changed_at=0)["failed"]

actual = observe(deployment=pending, profile="new", remote=cached | {"reachable": False})
assert actual["remoteState"] == "offline" and actual["remoteRevision"] == tip
assert actual["rebootRequired"] and actual["updateAvailable"] is None
actual = observe(remote=cached | {"checkedAt": now - 1801})
assert actual["remoteState"] == "stale" and actual["updateAvailable"] is None
assert observe(repository=None)["remoteState"] == "unavailable"
assert observe(remote=cached | {"repository": "https://github.com/fixture/other.git"})["remoteRevision"] is None
assert observe(result=failed | {"revision": "not a revision"})["resultRevision"] is None

with patch.object(subprocess, "run") as git, patch.object(collector["time"], "time", return_value=now):
    git.return_value.stdout = tip + "\trefs/heads/main\n"
    assert poll(repository, {}) == cached
    assert git.call_args.args[0] == [
        "git", "-c", "http.followRedirects=false", "ls-remote", "--exit-code", "--refs",
        repository, "refs/heads/main",
    ]
    assert git.call_args.kwargs["timeout"] == 15
    git.return_value.stdout += candidate + "\trefs/heads/testing\n"
    assert not poll(repository, {})["reachable"]
    git.side_effect = subprocess.TimeoutExpired("git", 15)
    assert poll(repository, cached) == cached | {"reachable": False}
    git.reset_mock()
    assert poll(None, cached) == {} and not git.called

with tempfile.TemporaryDirectory() as folder:
    fixture = Path(folder)
    state = fixture / "state"
    runtime = fixture / "runtime"
    state.mkdir()
    runtime.mkdir()
    boot = fixture / "boot-id"
    boot.write_text("fixture\n")
    (state / "result.json").write_text("malformed")
    with patch.dict(main.__globals__, STATE=state, RUNTIME=runtime, BOOT_ID=boot,
                    CURRENT=fixture / "current", PROFILE=fixture / "profile",
                    deployment_running=lambda: False):
        with patch.object(subprocess, "run") as external:
            main("local", repository)
            assert not external.called
    public = runtime / "status.json"
    data = collector["read"](public)
    assert data["remoteState"] == "unavailable" and not data["failed"]
    assert not {"token", "candidate", "previous", "repository", "hardware"} & data.keys()
    assert os.stat(public).st_mode & 0o777 == 0o644
    assert sorted(path.name for path in runtime.iterdir()) == ["lock", "status.json"]
