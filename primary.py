"""4K to planes on one model of processor: the base, the old head and the new head, taking turns.

`model` writes the processor and says whether it is the wanted one. `keep NAME...` moves the programs that rust_switch.py built aside, so that it can build another head. `measure` runs them. It judges nothing.
"""
import json
import os
import re
import shutil
import sys

import rust_module as common
from rust_module import OUT, WORK, run, save

PROGRAMS = WORK / "programs"


def model():
    with open("/proc/cpuinfo") as file:
        name = re.search(r"model name\s*:\s*(.*)", file.read()).group(1)
    wanted = os.environ["MODEL"]
    save("model", {"runner": os.environ["RUNNER_NUMBER"], "model": name, "wanted": wanted, "right": wanted in name})
    print(name)
    with open(os.environ["GITHUB_OUTPUT"], "a") as file:
        file.write(f"right={str(wanted in name).lower()}\n")


def keep(name, side):
    PROGRAMS.mkdir(exist_ok=True)
    shutil.copy2(WORK / side / ".build" / "release" / "Measure", PROGRAMS / name)


def clear():
    for name in ("base", "crate", "old", "new"):
        shutil.rmtree(WORK / name)


def measure():
    pairs, names = int(os.environ["PAIRS"]), ["base", "old_head", "new_head"]
    folder = WORK / "large"
    folder.mkdir()
    run([PROGRAMS / "base", "large", folder])
    rows = []
    for path in sorted(folder.iterdir()):
        title = common.names_of(path)[0].split("/", 1)[1]
        if "init(pixels:): 4K" not in title:
            continue
        row = {"name": title, "answers": {}, "samples": {name: {"cpu": [], "wall": []} for name in names}}
        for turn in range(pairs):
            order = names[turn % 3:] + names[:turn % 3]
            for name in order if turn % 2 else reversed(order):
                answer, cpu, wall = common.timed(PROGRAMS / name, path, None)
                if row["answers"].setdefault(name, answer) != answer or answer[1] != "+" or answer != row["answers"].setdefault("base", answer):
                    raise SystemExit(f"primary: another answer of {name} for {title}")
                row["samples"][name]["cpu"].append(cpu)
                row["samples"][name]["wall"].append(wall)
        rows.append(row)
    if len(rows) != 2:
        raise SystemExit("primary: not both orders")
    save("primary", {"machine": common.machine(), "pairs": pairs, "commits": {"base": os.environ["BASE_SHA"], "old_head": os.environ["OLD_HEAD"], "new_head": os.environ["NEW_HEAD"]}, "rows": rows})


if __name__ == "__main__":
    command, *names = sys.argv[1:]
    {"model": model, "keep": keep, "clear": clear, "measure": measure}[command](*names)
