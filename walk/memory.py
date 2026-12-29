#!/usr/bin/env python3
"""usage: memory.py SECONDS   memory of the app and its helpers over this time, looked at five times a second

It comes from the cgroup in which lib.sh starts the app: anon + shmem, what the processes hold for themselves and what they share with each other.
Every page is counted once, also those of the helpers, which let nobody read their /proc files. Programs and other files that are only mapped don't count.
In MB of 2^20 bytes."""
import json, statistics, sys, time

STAT, EVERY = "/app-cgroup/memory.stat", 0.2


def look():
    size = dict(line.split() for line in open(STAT))
    return (int(size["anon"]) + int(size["shmem"])) / 2**20


start, looks, spent, unread = time.monotonic(), [], 0, []
try:
    while time.monotonic() < start + float(sys.argv[1]) or not looks:
        before = time.monotonic()
        looks.append(look())
        spent += time.monotonic() - before
        time.sleep(max(0, EVERY - (time.monotonic() - before)))
except (OSError, KeyError) as reason:
    unread.append(f"memory of the app's cgroup: {reason!r}")
if not looks or min(looks) < 1:
    unread.append("memory: at one look the app held none")
print(json.dumps({"median": round(statistics.median(looks), 1) if looks else None, "highest": round(max(looks), 1) if looks else None, "looks": len(looks),
                  "look_ms": round(1000 * spent / max(len(looks), 1), 2), "unread": unread}))
