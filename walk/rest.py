#!/usr/bin/env python3
"""usage: rest.py NAME SECONDS OUT   what the app and its helpers use while nobody touches them, by thread, and the wake-ups"""
import os, sys, time

TICK = os.sysconf("SC_CLK_TCK")


def look():
    threads, memory = {}, 0
    for pid in filter(str.isdigit, os.listdir("/proc")):
        try:
            if not os.readlink(f"/proc/{pid}/exe").startswith("/app/"):
                continue
            memory += int(open(f"/proc/{pid}/statm").read().split()[1]) * 4096
            for tid in os.listdir(f"/proc/{pid}/task"):
                name, rest = open(f"/proc/{pid}/task/{tid}/stat").read().split("(", 1)[1].rsplit(")", 1)
                run = int(open(f"/proc/{pid}/task/{tid}/schedstat").read().split()[0]) / 1e9
                turns = [int(line.split()[1]) for line in open(f"/proc/{pid}/task/{tid}/status") if "ctxt_switches" in line]
                threads[(pid, tid)] = (name, run, sum(turns))
        except OSError:
            continue
    return threads, memory


name, seconds, out = sys.argv[1], float(sys.argv[2]), sys.argv[3]
start, (first, m0) = time.monotonic(), look()
time.sleep(seconds)
last, m1 = look()
took = time.monotonic() - start
rows = []
for key, (title, run, turns) in last.items():
    _, run0, turns0 = first.get(key, (title, 0.0, 0))
    if turns > turns0 or run - run0 > 0.001:
        rows.append((run - run0, turns - turns0, title, key))
rows.sort(reverse=True)
total = sum(row[0] for row in rows)
print(f"REST {name}: {total / took * 100:.2f} % of a core, {sum(r[1] for r in rows) / took:.1f} turns/s, {took:.0f} s, memory {m1 / 1e6:.0f} MB")
for run, turns, title, (pid, tid) in rows[:14]:
    print(f"   {run / took * 100:7.3f} %  {turns / took:7.1f}/s  {title} {pid}/{tid}")
