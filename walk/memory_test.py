#!/usr/bin/env python3
"""Tries memory.py with programs of a known size, in a container and a cgroup like those of the walk. Runs before every walk."""
import json, subprocess, sys
from pathlib import Path

# holds MB of its own and shares SHARED MB with a child; nobody may read its /proc files, as with the helpers of the app
HOLD = """
import ctypes, mmap, os, sys, time
own = bytearray(os.urandom(1) * (int(sys.argv[1]) << 20))
shared = mmap.mmap(-1, max(1, int(sys.argv[2])) << 20); shared.write(b"x" * len(shared))
ctypes.CDLL(None).prctl(4, 0, 0, 0, 0)
os.fork(); print("ready", flush=True); time.sleep(60)
"""


def measure(own, shared):
    app = subprocess.Popen(["bash", "-c", 'echo 0 > /app-cgroup/cgroup.procs && exec python3 -c "$0" "$@"', HOLD, str(own), str(shared)], stdout=subprocess.PIPE, text=True, start_new_session=True)
    assert app.stdout.readline() == "ready\n" and app.stdout.readline() == "ready\n"
    said = json.loads(subprocess.run([sys.executable, Path(__file__).with_name("memory.py"), "2"], check=True, capture_output=True, text=True).stdout)
    Path("/app-cgroup/cgroup.kill").write_text("1")
    app.wait()
    while "populated 1" in Path("/app-cgroup/cgroup.events").read_text():
        pass
    return said


small, large = measure(0, 0), measure(200, 100)
grown = large["median"] - small["median"]
wrong = [f"300 MB more were measured as {grown:.1f} MB"] if not 290 < grown < 310 else []
wrong += [reason for one in (small, large) for reason in one["unread"]]
none = json.loads(subprocess.run([sys.executable, Path(__file__).with_name("memory.py"), "1"], check=True, capture_output=True, text=True).stdout)
wrong += [] if none["unread"] else [f"without an app it says {none}"]
print("memory.py:", "; ".join(wrong) or f"ok, 300 MB more are {grown:.1f} MB, one look takes {large['look_ms']} ms")
sys.exit(bool(wrong))
