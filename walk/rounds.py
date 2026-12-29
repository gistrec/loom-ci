#!/usr/bin/env python3
"""The rounds of a measurement: how many a step file asks for, and whether they were all measured.

rounds.py STEPS   prints the number of rounds and the seconds one side has for one round, or says what is wrong and ends with 1

A step file has the line "# rounds: N". With more than one round it also has "# minutes: M", the time that one side may take for one round."""
import re, sys
from pathlib import Path

LIMIT, SPARE = 120, 10 # minutes of the job, and those of them for the downloads, the tests of the tools and the result


def number(text, name, usual=None):
    lines = [line for line in text.splitlines() if re.match(rf"\s*#\s*{name}\b\s*[:=]?\s*\d", line, re.I) or line.startswith(f"# {name}:")]
    if not lines and usual: return usual
    if len(lines) != 1: raise ValueError(f'the step file has {len(lines)} lines "# {name}: N", it has to be one')
    found = re.fullmatch(rf"# {name}: ([1-9][0-9]*)", lines[0])
    if not found: raise ValueError(f'"{lines[0]}" is not "# {name}: N" with a whole number above 0')
    return int(found[1])


def read(text):
    rounds = number(text, "rounds")
    minutes = number(text, "minutes", 25 if rounds == 1 else None)
    need = 2 * rounds * minutes + SPARE
    if need > LIMIT: raise ValueError(f"{rounds} rounds of {minutes} minutes on two sides need up to {need} minutes, the job has {LIMIT}")
    return rounds, minutes * 60


def wrong(sides, rounds):
    """What is missing. `sides` has for base and head the lines of rest.jsonl. Every state has rounds 1 to N once, in order, and the sides took turns: base head, head base, base head."""
    said, names = [], sorted({one["name"] for lines in sides.values() for one in lines})
    if rounds > 1 and not names: said.append(f"{rounds} rounds were asked for and nothing was measured")
    for side, lines in sides.items():
        for name in names:
            got = [one["round"] for one in lines if one["name"] == name]
            if got != list(range(1, rounds + 1)): said.append(f"the {side} has the rounds {got} of {name}, it has to be 1 to {rounds}, each once and in order")
    if said: return said
    last, before = None, "the start"
    for turn in range(1, rounds + 1):
        for side in ("base", "head") if turn % 2 else ("head", "base"):
            times = [one["at"] for one in sides[side] if one["round"] == turn]
            if not times: continue
            if times != sorted(times): said.append(f"round {turn} of the {side} is not in order of time")
            if last is not None and min(times) <= last: said.append(f"the sides did not take turns: round {turn} of the {side} was not after {before}")
            last, before = max(times), f"round {turn} of the {side}"
    return said


if __name__ == "__main__":
    try: print(*read(Path(sys.argv[1]).read_text()))
    except ValueError as error: sys.exit(str(error))
