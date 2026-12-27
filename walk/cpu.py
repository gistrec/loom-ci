#!/usr/bin/env python3
"""usage: cpu.py SECONDS   processor time of the app and its helpers over this time, without touching the app

The time is that of the cgroup in which lib.sh starts the app. It has the time of every process, also of one that ended.
Looking at the processes four times a second only says which ones they were. What lived between two looks has no name in "parts".
Whatever makes the number doubtful goes into "unread", and then the measurement does not count."""
import json, os, sys, time

GROUP, MAIN = "/app-cgroup", "Telegram.bin"
TICK = 1 / os.sysconf("SC_CLK_TCK")
unread = set()


def used():
    """Seconds that the group has used so far."""
    try:
        return next(int(line.split()[1]) for line in open(f"{GROUP}/cpu.stat") if line.startswith("usage_usec")) / 1e6
    except (OSError, StopIteration) as reason:
        unread.add(f"the cgroup of the app: {reason or 'no usage_usec'}")
        return 0


def members():
    try:
        return set(open(f"{GROUP}/cgroup.procs").read().split())
    except OSError as reason:
        unread.add(f"the cgroup of the app: {reason}")
        return set()


def look():
    """The processes of the app with what each has used itself, and the main program among them."""
    ours, found, parents = members(), {}, {}
    for pid in ours | set(filter(str.isdigit, os.listdir("/proc"))):
        try:
            if pid not in ours:
                if open(f"/proc/{pid}/cmdline", "rb").read().startswith(b"/app/") and pid not in members():
                    unread.add(f"process {pid}: it belongs to the app and is not in its cgroup")
                continue
            name, fields = open(f"/proc/{pid}/stat").read().split("(", 1)[1].rsplit(")", 1)
        except (FileNotFoundError, ProcessLookupError):
            continue  # it has ended
        except OSError as reason:
            unread.add(f"process {pid}: {reason.strerror}")
            continue
        fields = fields.split()
        found[pid, fields[19]], parents[pid] = (name, (int(fields[11]) + int(fields[12])) * TICK), fields[1]  # the start time tells a pid that is used again
    named = {key for key, (name, _) in found.items() if name == MAIN}
    # A helper has the name of the main program for a moment, until it runs its own.
    helpers = {key for key in named if parents[key[0]] in {pid for pid, _ in named}}
    for key in helpers:
        found[key] = f"{MAIN} (child)", found[key][1]
    main = named - helpers
    if len(main) != 1:
        unread.add(f"{MAIN} was there {len(main)} times instead of once")
    return found, main


planned = float(sys.argv[1])
start, at_first = time.monotonic(), used()
before, first = look()
seen, last = dict(before), before
while (left := start + planned - time.monotonic()) > 0:
    time.sleep(min(left, 0.25))
    last, main = look()
    seen.update(last)
    if len(main) == len(first) == 1 and main != first:
        unread.add(f"{MAIN} was started again")
cpu, wall, counted, parts = used() - at_first, time.monotonic() - start, {}, {}
for key, (name, time_used) in sorted(seen.items()):
    counted[name] = counted.get(name, 0) + 1
    parts[name] = parts.get(name, 0) + time_used - before.get(key, (name, 0))[1]
if sum(parts.values()) > cpu + 2 * TICK * len(seen):
    unread.add(f"the processes used {sum(parts.values()):.2f} s and their cgroup only {cpu:.2f} s")
print(json.dumps({"wall": round(wall, 1), "cpu": round(cpu, 2), "processes": len(last), "counted": counted,
                  "parts": {name: round(value, 2) for name, value in parts.items()}, "unread": sorted(unread)}))
