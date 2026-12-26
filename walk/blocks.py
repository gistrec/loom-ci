#!/usr/bin/env python3
"""usage: blocks.py PID SECONDS   which blocks libdispatch runs in this time, and which code re-arms run loop timers"""
import bisect, collections, os, re, subprocess, sys

pid, seconds = sys.argv[1].split(",")[0], sys.argv[2]
maps, tables, heads = [], {}, {}
for line in open(f"/proc/{pid}/maps"):
    parts = line.split()
    if len(parts) > 5 and "x" in parts[1] and parts[5].startswith("/"):
        low, high = (int(part, 16) for part in parts[0].split("-"))
        maps.append((low, high, int(parts[2], 16), parts[5]))


def run(*command):
    return subprocess.run(command, capture_output=True, text=True).stdout


def place(path):
    if path.endswith("/Telegram.bin") and os.environ.get("SYMBOLS"):
        return os.environ["SYMBOLS"]
    inside = f"/proc/{pid}/root{path}"
    return inside if os.path.exists(inside) else path


def table(path):
    if path not in tables:
        names = []
        for options in (["-n", "--defined-only"], ["-nD", "--defined-only"]):
            for line in run("nm", *options, place(path)).splitlines():
                parts = line.split()
                if len(parts) >= 3 and parts[1] in "tTwWiVv":
                    names.append((int(parts[0], 16), parts[2]))
            if names:
                break
        names.sort()
        tables[path] = ([name[0] for name in names], [name[1] for name in names])
        heads[path] = [(int(m[1], 16), int(m[2], 16), int(m[3], 16)) for m in re.finditer(r"LOAD\s+0x(\w+)\s+0x(\w+)\s+0x\w+\s+0x(\w+)", run("readelf", "-lW", place(path)))]
    return tables[path]


def name(address):
    for low, high, offset, path in maps:
        if low <= address < high:
            starts, names = table(path)
            at = address - low + offset
            for begin, virtual, size in heads[path]:
                if begin <= at < begin + size:
                    at = at - begin + virtual
                    break
            index = bisect.bisect_right(starts, at) - 1
            return (names[index] if index >= 0 else "?") + " in " + os.path.basename(path)
    return hex(address)


library = next(path for _, _, _, path in maps if "libdispatch.so" in path)
probe = place(library)
print(run("perf", "probe", "-x", probe, "--add", "loomrest=_dispatch_client_callout fn=%si:x64 invoke=+16(%di):x64 swift=+32(%di):x64"))
listed = run("perf", "probe", "-l")
print(listed)
event = re.search(r"(probe_\S+:loomrest\S*)", listed)
if not event:
    done = subprocess.run(["perf", "probe", "-x", probe, "--add", "loomrest=_dispatch_client_callout"], capture_output=True, text=True)
    sys.exit("no probe: " + done.stderr)
event = event[1].rstrip(")")
subprocess.run(["perf", "record", "-q", "-e", event, "-p", pid, "-o", "/tmp/blocks.data", "--", "sleep", seconds], capture_output=True)
seen = collections.Counter()
for line in run("perf", "script", "-i", "/tmp/blocks.data", "-F", "comm,tid,trace").splitlines():
    values = {key: int(value, 16) for key, value in re.findall(r"(\w+)=0x(\w+)", line)}
    if values:
        seen[(line.split()[0], values.get("fn", 0), values.get("invoke", 0), values.get("swift", 0))] += 1
subprocess.run(["perf", "probe", "-d", "loomrest*"], capture_output=True)
print("blocks in", seconds, "s:", sum(seen.values()))
for (thread, function, invoke, swift), count in seen.most_common(40):
    print(f"{count / float(seconds):8.1f}/s {thread}  {name(function)} | {name(invoke)} | {name(swift)}")
