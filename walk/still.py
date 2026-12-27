#!/usr/bin/env python3
"""usage: still.py SIDE ROUND STATE SECONDS FILE   raw numbers of the app and its helpers while nobody touches them: processor time, wake-ups, processes
          still.py count                         the processes of the app that run now, and what could not be read"""
import collections, json, os, subprocess, sys, time

APP = "Telegram.bin"
ENDED = (FileNotFoundError, ProcessLookupError)


def look(unread):
    """Every thread of the app and its helpers. A helper that starts and ends between two looks, one second apart, is not seen."""
    threads, names = {}, {}
    for pid in filter(str.isdigit, os.listdir("/proc")):
        path = f"/proc/{pid}/cmdline"
        try:
            program = open(path, errors="replace").read().split("\0")[0]
            if not program:
                path = f"/proc/{pid}/stat"
                if open(path).read().rsplit(")", 1)[1].split()[0] not in "ZX":
                    unread.add(f"{pid}: no command")
                continue
            if not program.startswith("/app/"):
                continue
            path = f"/proc/{pid}/task"
            tasks = os.listdir(path)
        except ENDED:
            continue
        except OSError as error:
            unread.add(f"{path}: {error.strerror}")
            continue
        names[pid] = program.rsplit("/", 1)[1]
        for tid in tasks:
            try:
                path = f"/proc/{pid}/task/{tid}/stat"
                born = open(path).read().rsplit(")", 1)[1].split()[19]
                path = f"/proc/{pid}/task/{tid}/schedstat"
                used = int(open(path).read().split()[0]) / 1e9
                path = f"/proc/{pid}/task/{tid}/status"
                wakes = next(int(line.split()[1]) for line in open(path) if line.startswith("voluntary_ctxt_switches"))
                threads[pid, tid, born] = used, wakes
            except ENDED:
                continue
            except (OSError, StopIteration) as error:
                unread.add(f"{path}: {error}")
    return threads, names


unread = set()
if sys.argv[1:] == ["count"]:
    _, names = look(unread)
    print(json.dumps({"counted": collections.Counter(names.values()), "unread": sorted(unread)}))
    sys.exit()
side, number, state, seconds, file = sys.argv[1], int(sys.argv[2]), sys.argv[3], float(sys.argv[4]), sys.argv[5]
start, (first, names) = time.monotonic(), look(unread)
last, counts, owners = dict(first), [len(names)], dict(names)
while (left := start + seconds - time.monotonic()) > 0:
    time.sleep(min(left, 1))
    now, names = look(unread)
    last.update(now)
    owners.update(names)
    counts.append(len(names))
took = time.monotonic() - start
states = subprocess.run(["xprop", "-id", os.environ["WINDOW"], "_NET_WM_STATE"], capture_output=True, text=True).stdout
used, wakes = {"app": 0.0, "helpers": 0.0}, {"app": 0, "helpers": 0}
for key, (cpu, woken) in last.items():
    cpu0, woken0 = first.get(key, (0.0, 0))
    owner = "app" if owners[key[0]] == APP else "helpers"
    used[owner] += cpu - cpu0
    wakes[owner] += woken - woken0
counted = collections.Counter(names.values())
row = {"side": side, "round": number, "state": state, "seconds": round(took, 2), "cpu_seconds": {k: round(v, 4) for k, v in used.items()}, "wakes": wakes,
       "processes": {"least": min(counts), "most": max(counts)}, "counted": counted, "unread": sorted(unread), "app_runs": counted[APP] == 1, "minimised": "_NET_WM_STATE_HIDDEN" in states}
open(file, "a").write(json.dumps(row) + "\n")
print(f"{side} {number} {state}: app {used['app'] / took * 100:.2f} % of a core, {wakes['app'] / took:.1f} wakes/s; helpers {used['helpers']:.3f} s, {wakes['helpers'] / took:.1f} wakes/s; {min(counts)} to {max(counts)} processes, {len(unread)} unread, minimised: {row['minimised']}")
