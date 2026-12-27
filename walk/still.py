#!/usr/bin/env python3
"""usage: still.py SIDE ROUND STATE SECONDS FILE   raw numbers of the app and its helpers while nobody touches them: processor time, wake-ups, processes"""
import json, os, subprocess, sys, time


def look():
    threads, names = {}, {}
    for pid in filter(str.isdigit, os.listdir("/proc")):
        try:
            if not open(f"/proc/{pid}/cmdline").read().startswith("/app/Telegram/"):
                continue
            names[pid] = open(f"/proc/{pid}/comm").read().strip()
            for tid in os.listdir(f"/proc/{pid}/task"):
                folder = f"/proc/{pid}/task/{tid}"
                born = open(f"{folder}/stat").read().rsplit(")", 1)[1].split()[19]
                used = int(open(f"{folder}/schedstat").read().split()[0]) / 1e9
                wakes = next(int(line.split()[1]) for line in open(f"{folder}/status") if line.startswith("voluntary_ctxt_switches"))
                threads[pid, tid, born] = used, wakes
        except OSError:
            continue
    return threads, names


side, number, state, seconds, file = sys.argv[1], int(sys.argv[2]), sys.argv[3], float(sys.argv[4]), sys.argv[5]
start, (first, names) = time.monotonic(), look()
last, counts = dict(first), [len(names)]
while (left := start + seconds - time.monotonic()) > 0:
    time.sleep(min(left, 1))
    now, names = look()
    last.update(now)
    counts.append(len(names))
took = time.monotonic() - start
states = subprocess.run(["xprop", "-id", os.environ["WINDOW"], "_NET_WM_STATE"], capture_output=True, text=True).stdout
used, wakes = {"app": 0.0, "helpers": 0.0}, {"app": 0, "helpers": 0}
app = {pid for pid, name in names.items() if name == "Telegram.bin"}
for key, (cpu, woken) in last.items():
    cpu0, woken0 = first.get(key, (0.0, 0))
    owner = "app" if key[0] in app else "helpers"
    used[owner] += cpu - cpu0
    wakes[owner] += woken - woken0
row = {"side": side, "round": number, "state": state, "seconds": round(took, 2), "cpu_seconds": {k: round(v, 4) for k, v in used.items()}, "wakes": wakes,
       "processes": {"least": min(counts), "most": max(counts)}, "app_runs": len(app) == 1, "minimised": "_NET_WM_STATE_HIDDEN" in states}
open(file, "a").write(json.dumps(row) + "\n")
print(f"{side} {number} {state}: app {used['app'] / took * 100:.2f} % of a core, {wakes['app'] / took:.1f} wakes/s; helpers {used['helpers']:.3f} s, {wakes['helpers'] / took:.1f} wakes/s; {min(counts)} to {max(counts)} processes, minimised: {row['minimised']}")
