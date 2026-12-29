#!/usr/bin/env python3
"""usage: memory.py SECONDS   memory of the app and its helpers over this time, looked at every two seconds

PSS: pages that several processes share are counted once. In MB of 2^20 bytes."""
import json, statistics, sys, time

GROUP = "/app-cgroup/cgroup.procs"


def look():
    parts = {}
    for pid in open(GROUP).read().split():
        try:
            name = open(f"/proc/{pid}/comm").read().strip()
            size = next(int(line.split()[1]) for line in open(f"/proc/{pid}/smaps_rollup") if line.startswith("Pss:")) / 1024
        except (FileNotFoundError, ProcessLookupError, StopIteration):
            continue  # it has ended
        parts[name] = parts.get(name, 0) + size
    return parts


end, looks = time.monotonic() + float(sys.argv[1]), []
while time.monotonic() < end or not looks:
    looks.append(look())
    time.sleep(2)
totals = [sum(one.values()) for one in looks]
if not min(totals):
    sys.exit("no process of the app was there")
print(json.dumps({"median": round(statistics.median(totals), 1), "highest": round(max(totals), 1), "looks": len(looks), "parts": {name: round(value, 1) for name, value in looks[-1].items()}}))
