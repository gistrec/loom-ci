#!/usr/bin/env python3
"""usage: cpu.py SECONDS   processor time of the app and its helpers over this time, without touching the app"""
import json, os, sys, time

TICKS = os.sysconf("SC_CLK_TCK")


def processes():
    """What each running process of the app has used itself. A helper that ended counts with the last value seen, whoever waited for it."""
    found = {}
    for pid in filter(str.isdigit, os.listdir("/proc")):
        try:
            if not os.readlink(f"/proc/{pid}/exe").startswith("/app/"):
                continue
            name, fields = open(f"/proc/{pid}/stat").read().split("(", 1)[1].rsplit(")", 1)
        except OSError:
            continue
        fields = fields.split()
        found[pid, fields[19]] = name, int(fields[11]) + int(fields[12])  # the start time tells a pid that is used again
    return found


planned = float(sys.argv[1])
start, before = time.monotonic(), processes()
seen, last = dict(before), before
while (left := start + planned - time.monotonic()) > 0:
    time.sleep(min(left, 0.25))
    last = processes()
    seen.update(last)
wall, parts = time.monotonic() - start, {}
for key, (name, used) in seen.items():
    parts[name] = parts.get(name, 0) + used - before.get(key, (name, 0))[1]
print(json.dumps({"wall": round(wall, 1), "cpu": round(sum(parts.values()) / TICKS, 2), "processes": len(last),
                  "parts": {name: round(used / TICKS, 2) for name, used in sorted(parts.items())}}))
