#!/usr/bin/env python3
"""usage: memory.py SECONDS   memory of the app and its helpers over this time, looked at twice a second

PSS: pages that several processes share are counted once. In MB of 2^20 bytes.
A process whose memory can't be read goes into "unread", and then the measurement does not count. One that has ended is no such process."""
import json, statistics, sys, time

GROUP, EVERY = "/app-cgroup/cgroup.procs", 0.5
unread = set()


def look():
    parts = {}
    for pid in open(GROUP).read().split():
        try:
            name, state = open(f"/proc/{pid}/stat").read().split("(", 1)[1].rsplit(")", 1)
            if state.split()[0] in "ZX":
                continue  # it has ended, and its parent has not asked for it yet
            found = [line for line in open(f"/proc/{pid}/smaps_rollup") if line.startswith("Pss:")]
        except (FileNotFoundError, ProcessLookupError):
            continue  # it has ended
        except OSError as reason:
            unread.add(f"memory of process {pid} ({name}): {reason.strerror}")
            continue
        if len(found) != 1:
            unread.add(f"memory of process {pid} ({name}): {len(found)} lines with its size")
            continue
        parts[name] = parts.get(name, 0) + int(found[0].split()[1]) / 1024
    return parts


start, looks, spent = time.monotonic(), [], 0
while time.monotonic() < start + float(sys.argv[1]) or not looks:
    before = time.monotonic()
    looks.append(look())
    spent += time.monotonic() - before
    time.sleep(max(0, EVERY - (time.monotonic() - before)))
totals = [sum(one.values()) for one in looks]
if not min(totals):
    unread.add("memory: at one look no process of the app was there")
print(json.dumps({"median": round(statistics.median(totals), 1), "highest": round(max(totals), 1), "looks": len(looks), "look_ms": round(1000 * spent / len(looks), 1),
                  "parts": {name: round(value, 1) for name, value in looks[-1].items()}, "unread": sorted(unread)}))
