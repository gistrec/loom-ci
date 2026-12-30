"""The old side, version 14 and the repair in turns on one machine. A look at one slow call, no proof."""
import hashlib
import json
import os
import pathlib
import resource
import shutil
import statistics
import subprocess
import urllib.request

import rust_module as common
import rust_switch as switch
from rust_module import LINUX, OUT, WORK, run, save

BEFORE = "76c24da2fe87c9a26a771ef5e3e54b3d590264a2"
SLOW = ("PDFDocument.text: scanned page", "PDFDocument.text: one page of text", "PDFDocument.pixels: scanned page, 1190 x 1684")
ROUNDS = 7


def before(tree):
    """The files of the crates as version 14 had them, in the tree of the repair."""
    for path in os.environ["CHANGED"].split():
        with urllib.request.urlopen(f"https://raw.githubusercontent.com/gistrec/telegram-macos/{BEFORE}/{path}", timeout=60) as answer:
            data = answer.read()
        if data == (tree / path).read_bytes():
            raise SystemExit(f"diagnose: {path} is the same in both versions")
        (tree / path).write_bytes(data)


def programs():
    folder, made = WORK / "programs", {}
    folder.mkdir()
    keep = lambda name, side: made.update({name: pathlib.Path(shutil.copy2(switch.program_of(side), folder / name))})
    keep("old", "old")
    keep("repair", "new")
    before(switch.SIDES["new"])
    run(["bash", "build.sh"], cwd=switch.SIDES["new"] / "rust" / "app", shown=True)
    switch.program_of("new").unlink()
    run(["swift", "build", "-c", "release", "--product", "Measure"], cwd=WORK / "new")
    keep("version 14", "new")
    if len({hashlib.sha256(path.read_bytes()).hexdigest() for path in made.values()}) != 3:
        raise SystemExit("diagnose: two of the three programs are the same")
    return made


def counted(program, path, cores):
    """One process: microseconds of processor time and by the clock for one call, and per call how often a thread waited, was moved aside, and touched a new page. The start of the process is in it."""
    start = resource.getrusage(resource.RUSAGE_CHILDREN)
    pin = (lambda: os.sched_setaffinity(0, cores)) if cores else None
    done = subprocess.run([program, "time", path, str(common.SAMPLES), str(common.LEAST_NANOSECONDS)], text=True, stdout=subprocess.PIPE, check=True, preexec_fn=pin)
    end = resource.getrusage(resource.RUSAGE_CHILDREN)
    lines = [line.split() for line in done.stdout.splitlines()]
    samples = [[int(value) for value in line[1:]] for line in lines if line[0] == "sample"]
    calls = samples[0][0]
    whole = 2 * calls + calls * len(samples)
    each = lambda name: (getattr(end, name) - getattr(start, name)) / whole
    return {"cpu": statistics.median(cpu / count / 1e3 for count, _, cpu in samples), "wall": statistics.median(wall / count / 1e3 for count, wall, _ in samples),
            "waits": each("ru_nvcsw"), "moved": each("ru_nivcsw"), "pages": each("ru_minflt")}


def main():
    assert LINUX
    made, folder = programs(), WORK / "large"
    folder.mkdir()
    run([made["old"], "large", folder])
    machine = common.machine(switch.SIDES["new"] / "rust")
    lines, rows, places = [f"{machine}", "", "| Call | Old | Version 14 | Repair | Old / 14 | Old / repair | 14 / repair |", "|---|---|---|---|---|---|---|"], [], []
    names = list(made)
    for path in sorted(folder.iterdir()):
        title, samples, answers = switch.common.names_of(path)[0].split("/", 1)[1], {name: {"cpu": [], "wall": []} for name in names}, set()
        for turn in range(ROUNDS):
            for name in names[turn % 3:] + names[:turn % 3]:
                answer, cpu, wall = common.timed(made[name], path, None)
                answers.add(tuple(answer))
                samples[name]["cpu"].append(cpu)
                samples[name]["wall"].append(wall)
        if len(answers) != 1:
            raise SystemExit(f"diagnose: {title} has several answers")
        for clock in ("cpu", "wall"):
            middle = {name: common.spread(sum(samples[name][clock], [])) for name in names}
            faster = [common.times_faster(samples[one][clock], samples[other][clock]) for one, other in (("old", "version 14"), ("old", "repair"), ("version 14", "repair"))]
            lines.append(f"| {title}, {clock} | " + " | ".join("{median:.3f} ({least:.3f} to {worst:.3f}) ms".format(**middle[name]) for name in ("old", "version 14", "repair")) + " | " + " | ".join("{median:.2f} ({least:.2f} to {worst:.2f})".format(**row) for row in faster) + " |")
        rows.append({"name": title, "samples": samples})
        if title in SLOW:
            for cores in ({0}, {0, 1}, None):
                for turn in range(ROUNDS):
                    for name in names[turn % 3:] + names[:turn % 3]:
                        places.append({"call": title, "program": name, "processors": len(cores) if cores else os.cpu_count(), **counted(made[name], path, cores)})
        save("diagnose", {"machine": machine, "rows": rows, "places": places})
    lines += ["", "| Call | Processors | Program | Processor time, us | By the clock, us | Waits | Moved aside | New pages |", "|---|---|---|---|---|---|---|---|"]
    for call, processors, name in dict.fromkeys((row["call"], row["processors"], row["program"]) for row in places):
        found = [row for row in places if (row["call"], row["processors"], row["program"]) == (call, processors, name)]
        cell = lambda key: f"{statistics.median(row[key] for row in found):.1f} ({min(row[key] for row in found):.1f} to {max(row[key] for row in found):.1f})"
        lines.append(f"| {call} | {processors} | {name} | " + " | ".join(cell(key) for key in ("cpu", "wall", "waits", "moved", "pages")) + " |")
    text = "\n".join(lines) + "\n"
    (OUT / "diagnose.md").write_text(text)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
        summary.write(text)
    print(text)


main()
