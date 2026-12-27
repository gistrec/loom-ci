#!/usr/bin/env python3
"""usage: cpu.py SECONDS   processor time of the app and its helpers over this time, without touching the app"""
import json, os, sys, time

TICKS = os.sysconf("SC_CLK_TCK")
unread = set()


def processes():
    """What each running process of the app has used itself. A helper that ended counts with the last value seen, whoever waited for it.

    A process belongs to the app if its command lies in /app or if one that does has started it. The link /proc/<pid>/exe is of no use: nobody may read it for a locked-down helper."""
    every, ours = {}, set()
    for pid in filter(str.isdigit, os.listdir("/proc")):
        try:
            command = open(f"/proc/{pid}/cmdline", "rb").read()
            name, fields = open(f"/proc/{pid}/stat").read().split("(", 1)[1].rsplit(")", 1)
        except (FileNotFoundError, ProcessLookupError):
            continue  # it has ended
        except OSError as reason:
            unread.add(f"process {pid}: {reason.strerror}")  # nobody knows whether it is one of ours, so the measurement does not count
            continue
        every[pid] = name, fields.split()
        if command.startswith(b"/app/"):
            ours.add(pid)
    while more := {pid for pid, (_, fields) in every.items() if fields[1] in ours} - ours:
        ours |= more
    # The start time tells a pid that is used again.
    return {(pid, every[pid][1][19]): (every[pid][0], int(every[pid][1][11]) + int(every[pid][1][12])) for pid in ours}


planned = float(sys.argv[1])
start, before = time.monotonic(), processes()
seen, last = dict(before), before
while (left := start + planned - time.monotonic()) > 0:
    time.sleep(min(left, 0.25))
    last = processes()
    seen.update(last)
wall, counted, parts = time.monotonic() - start, {}, {}
for key, (name, used) in sorted(seen.items()):
    counted[name] = counted.get(name, 0) + 1
    parts[name] = parts.get(name, 0) + (used - before.get(key, (name, 0))[1]) / TICKS
print(json.dumps({"wall": round(wall, 1), "cpu": round(sum(parts.values()), 2), "processes": len(last), "counted": counted,
                  "parts": {name: round(used, 2) for name, used in parts.items()}, "unread": sorted(unread)}))
