"""Folds `perf script` into stacks with their share, the most frequent first."""
import collections, sys

stacks, now, head, total = collections.Counter(), [], "", 0
for line in sys.stdin:
    line = line.rstrip("\n")
    if not line:
        if head:
            stacks[(head, tuple(now))] += 1
            total += 1
        now, head = [], ""
    elif not line[0].isspace():
        head = line.split()[0]
    else:
        part = line.split(None, 1)
        now.append(part[1][:170] if len(part) > 1 else "?")
if head:
    stacks[(head, tuple(now))] += 1
    total += 1
print("samples", total)
seen = collections.Counter()
for (thread, stack), count in stacks.items():
    for name in set(stack):
        seen[(thread, name)] += count
print("== inclusive")
for (thread, name), count in seen.most_common(150):
    print(f"{count:6d} {thread}  {name}")
print("== stacks")
for (thread, stack), count in stacks.most_common(12):
    print(count, thread)
    for name in stack[:70]:
        print("      ", name)
