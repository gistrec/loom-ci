#!/usr/bin/env python3
"""Release numbers for the GIF tab of the emoji panel: build the real page on one side, then run both programs in turns on one machine."""
import hashlib
import json
import os
import pathlib
import platform
import re
import shutil
import statistics
import subprocess
import sys
import time

import check
import check_package as cp
import check_suites

OUT = pathlib.Path("out").resolve()
ROUNDS = 8
REPOSITORY, BRANCH, WAIT_SECONDS = "gistrec/loom-ci", "measure-gif-tab", 5400
FIELDS = ("call", "main", "process")


def runners(folder):
    """The test program: one file that runs by itself, or a runner beside a library."""
    return [path for path in [*folder.glob("*test-runner"), *folder.glob("*.xctest")] if path.is_file() and os.access(path, os.X_OK)]


def build(label):
    """Everything that does not depend on the driver, then a first try with it."""
    values = {**check_suites.read_values(os.environ), "breakage": ""}
    tree = check_suites.Tree(values, OUT)
    tree.clone()
    folder = cp.unpack_engine()
    tree.checkout(label)
    absent = tree.submodules(without=("submodules/tgcalls",))
    if absent:
        raise SystemExit(f"check: submodules can't be fetched: {', '.join(absent)}")
    known = {"commit": values[label], "telegram_ios": tree.ios(), "stand_in": check_suites.stand_in_for_calls(tree), "native": str(cp.native_engine(folder)), "engine": str(folder)}
    pathlib.Path("known.json").write_text(json.dumps(known))
    attempt(label, 1)


def repair(label, number):
    """Wait for a commit on the branch with another driver. The built app stays, so only the driver is compiled again."""
    driver = pathlib.Path("drivers/GifTabMeasureTests.swift")
    tried, limit = driver.read_bytes(), time.time() + WAIT_SECONDS
    while time.time() < limit:
        found = check.run(["git", "ls-remote", f"https://github.com/{REPOSITORY}.git", f"refs/heads/{BRANCH}"], check=False).stdout.split()
        if found:
            fetched = subprocess.run(["curl", "-fsSL", f"https://raw.githubusercontent.com/{REPOSITORY}/{found[0]}/{driver}"], stdout=subprocess.PIPE)
            if not fetched.returncode and fetched.stdout != tried:
                driver.write_bytes(fetched.stdout)
                print(f"check: the driver of {found[0]}", flush=True)
                return attempt(label, number)
        time.sleep(60)
    raise SystemExit("check: no repaired driver came")


def attempt(label, number):
    known = json.loads(pathlib.Path("known.json").read_text())
    package, native = pathlib.Path(f"source/packages/{os.environ['PACKAGE']}").resolve(), pathlib.Path(known["native"])
    tests = package / "Tests/AppWiringTests"
    for path in tests.iterdir():
        if path.name not in ("WiringHosts.swift", "GifTabMeasureTests.swift"):
            shutil.rmtree(path) if path.is_dir() else path.unlink()
    driver = pathlib.Path("drivers/GifTabMeasureTests.swift")
    shutil.copy(driver, tests)
    environment = {**os.environ, "TELEGRAM_ENGINE": known["engine"], "LD_LIBRARY_PATH": ":".join(filter(None, [str(native), os.environ.get("LD_LIBRARY_PATH")]))}
    place = ["--package-path", str(package), "--scratch-path", str(pathlib.Path("build").resolve()), "-c", "release", "-Xswiftc", "-enable-testing"]
    log = OUT / f"{label}-build-{number}.log"
    began = time.time()
    code = cp.timed(["swift", "build", "--build-tests", *place], log, 19000, cwd=package.parents[1], env=environment)
    print(f"check: build {number} of the {label} exited {code} after {time.time() - began:.0f} s", flush=True)
    text = log.read_text(errors="replace")
    if code:
        raise SystemExit(f"check: the {label} does not build ({code}):\n" + "\n".join(cp.build_errors(text)) + "\n" + text[-3000:])
    binaries = pathlib.Path(check.run(["swift", "build", *place, "--show-bin-path"], env=environment).stdout.strip())
    products = sorted(path.name for path in binaries.iterdir())
    (OUT / f"{label}-products.log").write_text("\n".join([str(binaries), *products]) + "\n")
    program = pathlib.Path(f"programs/program-{label}").resolve()
    shutil.rmtree(program, ignore_errors=True)
    program.mkdir(parents=True)
    for path in [*runners(binaries), *binaries.glob("*.xctest"), *binaries.glob("*.resources"), *binaries.glob("*.bundle"), *binaries.glob("*.so"), *native.glob("libclient_native.so")]:
        check.run(["cp", "-RL", str(path), str(program)])
    multiarch = check.run(["gcc", "-print-multiarch"]).stdout.strip()
    shutil.copy(f"/usr/lib/{multiarch}/libcall_engine.so", program)
    about = {**known, "driver": hashlib.sha256(driver.read_bytes()).hexdigest(), "swift": check.run(["swift", "--version"]).stdout.splitlines()[0]}
    (program / "about.json").write_text(json.dumps(about, indent=1))
    print("\n".join(play(label, f"try-{number}")["seen"]), flush=True)
    check.run(["tar", "-czf", str(OUT / f"program-{label}.tar.gz"), "-C", str(program.parent), program.name])


def play(label, number):
    folder = pathlib.Path(f"programs/program-{label}").resolve()
    found = runners(folder)
    if not found:
        raise SystemExit(f"check: no test program in {sorted(path.name for path in folder.iterdir())}")
    done = subprocess.run([str(found[0]), "AppWiringTests.GifTabMeasureTests"], cwd=folder, env={**os.environ, "LD_LIBRARY_PATH": str(folder)}, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=900)
    (OUT / f"{label}-{number}.log").write_text(done.stdout)
    if done.returncode or "\nDONE" not in done.stdout:
        raise SystemExit(f"check: the {label} exited {done.returncode}\n{done.stdout[-5000:]}")
    samples = {}
    # Looking at the layers makes layers for plain views, so the driver first measures and then repeats the same steps to see what each one makes.
    made, steps = {}, {}
    for match in re.finditer(r"MADE (\w+) step=(\d+) gifs=(\d+)", done.stdout):
        made[match[1], match[2]] = match[3]
        found = steps.setdefault(match[1], {})
        found[match[3]] = found.get(match[3], 0) + 1
    for match in re.finditer(r"SAMPLE (\w+) step=(\d+) call=(\S+) main=(\S+) process=(\S+)", done.stdout):
        if match[1] == "warm" or match[1] in ("scroll", "fling") and made.get((match[1], match[2])) != "3":
            continue  # near the ends of the list a step makes no row
        for field, value in zip(FIELDS, match.groups()[2:]):
            samples.setdefault(match[1], {}).setdefault(field, []).append(float(value))
    if any(name not in samples for name in ("scroll", "fling", "pause", "resume", "leave", "return")):
        raise SystemExit(f"check: the {label} has no samples of some steps, GIFs made per step: {steps}")
    return {"median": {name: {field: statistics.median(values) for field, values in found.items()} for name, found in samples.items()},
            "count": {name: len(found["call"]) for name, found in samples.items()}, "made": steps, "seen": re.findall(r"^(?:SEEN|SHOWN) .*$", done.stdout, re.M)}


def measure():
    for path in pathlib.Path("programs").glob("*.tar.gz"):
        check.run(["tar", "-xzf", str(path), "-C", "programs"])
    about = {label: json.loads(pathlib.Path(f"programs/program-{label}/about.json").read_text()) for label in ("base", "head")}
    if about["base"]["driver"] != about["head"]["driver"]:
        raise SystemExit("check: the two sides were built with different drivers")
    if [about[label]["commit"] for label in about] != [os.environ["BASE_SHA"], os.environ["HEAD_SHA"]]:
        raise SystemExit("check: a program is not from its commit")
    runs = {"base": [], "head": []}
    for number in range(ROUNDS):
        for label in ("base", "head") if number % 2 == 0 else ("head", "base"):
            runs[label].append(play(label, number))
    (OUT / "result.json").write_text(json.dumps({"about": about, "machine": platform.platform(), "cpu": re.search(r"model name\s*: (.*)", pathlib.Path("/proc/cpuinfo").read_text())[1], "runs": runs}, indent=1))
    maps = [run["made"] for label in runs for run in runs[label]]
    if any(found != maps[0] for found in maps):
        raise SystemExit(f"check: the steps do not make the same GIFs on both sides: {maps}")
    cpu = re.search(r"model name\s*: (.*)", pathlib.Path("/proc/cpuinfo").read_text())[1]
    rows = [f"Base: {os.environ['BASE_SHA']}", f"Head: {os.environ['HEAD_SHA']}", f"Run: https://github.com/{REPOSITORY}/actions/runs/{os.environ['GITHUB_RUN_ID']}", f"Machine: {cpu}, {os.cpu_count()} processors, {platform.platform()}, Release build", ""]
    rows += [f"{ROUNDS} runs of each side in turns. Microseconds of CPU time for one step: median of the runs' medians (lowest to highest run). A step of scroll or fling moves the list by one row and makes three GIFs.", "", "| Step | Time | Before | After | Change |", "|---|---|---|---|---|"]
    for name in runs["base"][0]["median"]:
        for field in FIELDS:
            before, after = ([run["median"][name][field] for run in runs[label]] for label in ("base", "head"))
            middle = [statistics.median(values) for values in (before, after)]
            rows.append(f"| {name} | {field} | " + " | ".join(f"{m:.1f} ({min(v):.1f} to {max(v):.1f})" for m, v in zip(middle, (before, after))) + f" | {(middle[1] / middle[0] - 1) * 100:+.1f} % |")
    for label in runs:
        rows += ["", f"{label}: samples {runs[label][0]['count']}, steps by the GIFs they made {runs[label][0]['made']}", *dict.fromkeys(line for run in runs[label] for line in run["seen"])]
    text = "\n".join(rows) + "\n"
    (OUT / "report.md").write_text(text)
    print(text)
    with open(os.environ.get("GITHUB_STEP_SUMMARY", os.devnull), "a") as stream:
        stream.write(text)


OUT.mkdir(exist_ok=True)
if sys.argv[1] == "build":
    build(sys.argv[2])
elif sys.argv[1] == "repair":
    repair(sys.argv[2], int(sys.argv[3]))
else:
    measure()
