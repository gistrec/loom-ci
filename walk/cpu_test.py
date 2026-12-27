#!/usr/bin/env python3
"""Tries cpu.py, and stop and start of lib.sh, with made-up programs, in a container and a cgroup like those of the walk. Runs before every walk."""
import json, os, subprocess, sys, time
from pathlib import Path

FOLDER = Path("/app/Telegram")
BURN = "import time\nend = time.process_time() + {}\nwhile time.process_time() < end: pass\n"
faults = []


def program(name, text):
    path = FOLDER / name
    path.write_text(f"#!/usr/bin/python3\n{text}")
    path.chmod(0o755)
    return str(path)


def launch(path, group=True):
    return subprocess.Popen(["bash", "-c", f"{'echo 0 > /app-cgroup/cgroup.procs && ' if group else ''}exec {path}"])


def measure(title, check, *apps, during=None):
    running = [launch(*app) for app in apps]
    time.sleep(1.5)
    cpu = subprocess.Popen([sys.executable, Path(__file__).with_name("cpu.py"), "4"], stdout=subprocess.PIPE, text=True)
    time.sleep(1)
    if during:
        running += during(running)
    said = json.loads(cpu.communicate()[0])
    for one in running:
        one.kill()
        one.wait()
    time.sleep(0.5)
    good = check(said)
    print("ok    " if good else "WRONG ", title, json.dumps(said), flush=True)
    if not good:
        faults.append(title)


FOLDER.mkdir(parents=True)
idle = program("Telegram.bin", "import time\ntime.sleep(30)\n")
short = program("short", BURN.format(0.05))
steady = program("steady", "import time\nfor _ in range(300):\n    end = time.process_time() + 0.01\n    while time.process_time() < end: pass\n    time.sleep(0.09)\n")


def restart(running):
    running[0].kill()
    running[0].wait()
    return [launch(idle)]


def bursts(_):
    ended = []
    for _ in range(10):
        ended.append(launch(short))
        ended[-1].wait()
        time.sleep(0.1)
    return ended


def says(said, words):
    return any(words in one for one in said["unread"])


# A program that burns 0.05 s also needs some time to start, so there is only a lower bound that is sharp.
measure("no app", lambda said: says(said, "0 times"))
measure("the app rests", lambda said: said["unread"] == [] and said["cpu"] < 0.05 and said["counted"] == {"Telegram.bin": 1}, (idle,))
measure("a helper that works all the time", lambda said: said["unread"] == [] and said["counted"] == {"Telegram.bin": 1, "steady": 1} and 0.25 < said["cpu"] < 0.7 and abs(said["cpu"] - said["parts"]["steady"]) < 0.06, (idle,), (steady,))
measure("ten helpers that end after 0.05 s", lambda said: said["unread"] == [] and 0.5 <= said["cpu"] < 2 and sum(said["parts"].values()) < said["cpu"], (idle,), during=bursts)
measure("the app is started again", lambda said: says(said, "started again") or says(said, "0 times"), (idle,), during=restart)
measure("the app ends", lambda said: says(said, "0 times"), (idle,), during=lambda running: running[0].kill() or [])
def shell(title, commands, check, *apps):
    """Runs commands of lib.sh while these programs run, and gives the check what they left in files."""
    out = Path("/tmp/out") / title.replace(" ", "-")
    out.mkdir(parents=True)
    running = [launch(*app) for app in apps]
    time.sleep(1)
    code = subprocess.run(["bash", "-c", f". /walk-lib/lib.sh; {commands}"], env={**os.environ, "OUT": str(out)}, stdout=subprocess.DEVNULL).returncode
    left = Path("/app-cgroup/cgroup.procs").read_text().split()
    for one in running:
        one.kill()
        one.wait()
    said = {file.name: file.read_text().splitlines() for file in out.iterdir()}
    good = check(code, left, said)
    print("ok    " if good else "WRONG ", title, code, left, json.dumps(said), flush=True)
    if not good:
        faults.append(title)


measure("the app is not in its cgroup", lambda said: says(said, "0 times"), (idle, False))
shell("stop with nothing left", "stop", lambda code, left, said: (code, left, said) == (0, [], {}), (idle,))
shell("a helper outlives the stop", "stop", lambda code, left, said: (code, left) == (0, []) and len(said["outlived.txt"]) == 1 and said["outlived.txt"][0].startswith("steady, "), (idle,), (steady,))
measure("the app after that", lambda said: said["unread"] == [] and said["cpu"] < 0.05 and said["counted"] == {"Telegram.bin": 1}, (idle,))
shell("no start while something is left", "vacant() { return 1; }; start x", lambda code, left, said: code == 1 and left == [] and len(said["refused.txt"]) == 1, (idle,), (steady,))
sys.exit(bool(faults))
