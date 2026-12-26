#!/usr/bin/env python3
"""Release numbers for the GIF tab of the emoji panel: build the real page on one side, then run both programs in turns on one machine."""
import json
import os
import pathlib
import platform
import re
import shutil
import statistics
import subprocess
import sys

import check
import check_package as cp
import check_suites

OUT = pathlib.Path("out").resolve()
ROUNDS = 8
FIELDS = ("call", "main", "process")


def runners(folder):
    """The test program: one file that runs by itself, or a runner beside a library."""
    return [path for path in [*folder.glob("*test-runner"), *folder.glob("*.xctest")] if path.is_file() and os.access(path, os.X_OK)]


def build(label):
    values = {**check_suites.read_values(os.environ), "breakage": ""}
    tree = check_suites.Tree(values, OUT)
    tree.clone()
    folder = cp.unpack_engine()
    tree.checkout(label)
    absent = tree.submodules(without=("submodules/tgcalls",))
    if absent:
        raise SystemExit(f"check: submodules can't be fetched: {', '.join(absent)}")
    ios = tree.ios()
    stand_in = check_suites.stand_in_for_calls(tree)
    native = cp.native_engine(folder)
    tests = tree.package / "Tests/AppWiringTests"
    for path in tests.iterdir():
        if path.name != "WiringHosts.swift":
            shutil.rmtree(path) if path.is_dir() else path.unlink()
    shutil.copy("drivers/GifTabMeasureTests.swift", tests)
    environment = {**os.environ, "TELEGRAM_ENGINE": str(folder), "LD_LIBRARY_PATH": ":".join(filter(None, [str(native), os.environ.get("LD_LIBRARY_PATH")]))}
    place = ["--package-path", str(tree.package), "--scratch-path", str(pathlib.Path("build").resolve()), "-c", "release", "-Xswiftc", "-enable-testing"]
    log = OUT / f"{label}-build.log"
    code = cp.timed(["swift", "build", "--build-tests", *place], log, 19000, cwd=tree.root, env=environment)
    text = log.read_text(errors="replace")
    if code:
        raise SystemExit(f"check: the {label} does not build ({code}):\n" + "\n".join(cp.build_errors(text)) + "\n" + text[-3000:])
    binaries = pathlib.Path(check.run(["swift", "build", *place, "--show-bin-path"], env=environment).stdout.strip())
    program = pathlib.Path(f"program-{label}").resolve()
    program.mkdir()
    products = sorted(path.name for path in binaries.iterdir())
    for path in [*runners(binaries), *binaries.glob("*.xctest"), *binaries.glob("*.resources"), *binaries.glob("*.bundle"), *binaries.glob("*.so"), *native.glob("libclient_native.so")]:
        check.run(["cp", "-RL", str(path), str(program)])
    multiarch = check.run(["gcc", "-print-multiarch"]).stdout.strip()
    shutil.copy(f"/usr/lib/{multiarch}/libcall_engine.so", program)
    (OUT / f"{label}.json").write_text(json.dumps({"commit": values[label], "telegram_ios": ios, "stand_in": stand_in, "swift": check.run(["swift", "--version"]).stdout.splitlines()[0],
                                                   "files": sorted(path.name for path in program.iterdir()), "products": products}, indent=1))
    check.run(["tar", "-czf", str(OUT / f"program-{label}.tar.gz"), "-C", str(program.parent), program.name])


def play(label, number):
    folder = pathlib.Path(f"programs/program-{label}").resolve()
    found = runners(folder)
    if not found:
        raise SystemExit(f"check: no test program in {sorted(path.name for path in folder.iterdir())}")
    done = subprocess.run([str(found[0]), "AppWiringTests.GifTabMeasureTests"], cwd=folder, env={**os.environ, "LD_LIBRARY_PATH": str(folder)}, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=900)
    (OUT / f"{number:02}-{label}.log").write_text(done.stdout)
    if done.returncode or "\nDONE" not in done.stdout:
        raise SystemExit(f"check: the {label} exited {done.returncode}\n{done.stdout[-5000:]}")
    samples = {}
    for match in re.finditer(r"SAMPLE (\w+) cells=(\d+) call=(\S+) main=(\S+) process=(\S+)", done.stdout):
        for field, value in zip(FIELDS, match.groups()[2:]):
            samples.setdefault(match[1], {}).setdefault(field, []).append(float(value) / int(match[2]))
    return {"median": {name: {field: statistics.median(values) for field, values in found.items()} for name, found in samples.items()},
            "count": {name: len(found["call"]) for name, found in samples.items()}, "seen": re.findall(r"^(?:SEEN|SHOWN) .*$", done.stdout, re.M)}


def measure():
    for path in pathlib.Path("programs").glob("*.tar.gz"):
        check.run(["tar", "-xzf", str(path), "-C", "programs"])
    runs = {"base": [], "head": []}
    for number in range(ROUNDS):
        for label in ("base", "head") if number % 2 == 0 else ("head", "base"):
            runs[label].append(play(label, number))
    (OUT / "result.json").write_text(json.dumps({"machine": platform.platform(), "cpu": re.search(r"model name\s*: (.*)", pathlib.Path("/proc/cpuinfo").read_text())[1], "runs": runs}, indent=1))
    rows = [f"{ROUNDS} runs of each side in turns. Microseconds of CPU time for one GIF: median of the runs' medians (lowest to highest run).", "", "| Step | Time | Before | After | Change |", "|---|---|---|---|---|"]
    for name in runs["base"][0]["median"]:
        for field in FIELDS:
            before, after = ([run["median"][name][field] for run in runs[label]] for label in ("base", "head"))
            middle = [statistics.median(values) for values in (before, after)]
            rows.append(f"| {name} | {field} | " + " | ".join(f"{m:.1f} ({min(v):.1f} to {max(v):.1f})" for m, v in zip(middle, (before, after))) + f" | {(middle[1] / middle[0] - 1) * 100:+.1f} % |")
    for label in runs:
        rows += ["", f"{label}: samples {runs[label][0]['count']}", *dict.fromkeys(line for run in runs[label] for line in run["seen"])]
    text = "\n".join(rows) + "\n"
    (OUT / "report.md").write_text(text)
    print(text)
    with open(os.environ.get("GITHUB_STEP_SUMMARY", os.devnull), "a") as stream:
        stream.write(text)


OUT.mkdir(exist_ok=True)
build(sys.argv[2]) if sys.argv[1] == "build" else measure()
