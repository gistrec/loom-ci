#!/usr/bin/env python3
"""usage: cpu.py SECONDS   processor time of the app and its helpers over this time, without touching the app"""
import json, os, sys, time

TICKS = os.sysconf("SC_CLK_TCK")


def used():
    names = {}
    for pid in filter(str.isdigit, os.listdir("/proc")):
        try:
            if not os.readlink(f"/proc/{pid}/exe").startswith("/app/"):
                continue
            name, fields = open(f"/proc/{pid}/stat").read().split("(", 1)[1].rsplit(")", 1)
        except OSError:
            continue
        time_used, count = names.get(name, (0, 0))
        names[name] = time_used + sum(map(int, fields.split()[11:15])), count + 1  # utime stime, and the same of ended children
    return names


planned = float(sys.argv[1])
start, before = time.monotonic(), used()
time.sleep(planned)
after, wall = used(), time.monotonic() - start
total = lambda names: sum(value for value, _ in names.values())
print(json.dumps({"wall": round(wall, 1), "cpu": round((total(after) - total(before)) / TICKS, 2), "processes": sum(count for _, count in after.values()),
                  "parts": {name: round((value - before.get(name, (0, 0))[0]) / TICKS, 2) for name, (value, _) in sorted(after.items())}}))
