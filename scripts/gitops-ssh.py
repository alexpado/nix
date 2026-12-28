"""Linux boot clock and privileged SSH process inspection for GitOps."""

import os
from pathlib import Path
import sys
import time


def fresh_ssh(since):
    pid = os.getppid()
    while pid > 1:
        proc = Path("/proc") / str(pid)
        stat = (proc / "stat").read_text().rsplit(")", 1)[1].split()
        if (proc / "exe").resolve().name in ("sshd", "sshd-session") and proc.stat().st_uid == 0:
            return int(stat[19]) / os.sysconf("SC_CLK_TCK") > since
        pid = int(stat[1])
    return False


if sys.argv[1] == "boottime":
    print(time.clock_gettime(time.CLOCK_BOOTTIME))
elif sys.argv[1] == "fresh":
    deadline, ready = map(float, sys.argv[2:])
    sys.exit(not (time.clock_gettime(time.CLOCK_BOOTTIME) < deadline and fresh_ssh(ready)))
else:
    sys.exit(1)
