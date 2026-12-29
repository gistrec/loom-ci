#!/usr/bin/env python3
"""Measure how often tests that fail only now and then do so on the base and on the head of one telegram-macos package.

One command per job: `engine`, `native`, `linux`, `mac`. The last two are split into SHARDS jobs, and every job has both sides.
Reads BASE_SHA, HEAD_SHA, PACKAGE, CLASSES (Target.Class, separated by spaces), SYSTEM and SHARD from the environment. The same commit on both sides is a control: it has to show no difference.

Both sides are built before the first pass, and both are built and run at the same path: the library in Rust of one commit was another file in another folder. A pass is one process that runs one class alone. The sides take turns, and so does the one that starts, so neither the order nor the warmth of the machine speaks for a side.
The number of passes stands here and is no input: nobody can look first and add some afterwards.
This script judges nothing. It writes the outcome and the time of every test in every pass, and is red when it did not get to its end.
"""
import contextlib
import os
import pathlib
import platform
import re
import sys
import time
import types

import check
import check_package as cp
import check_suites as cs
import native

SHARDS = 5
# Pairs of passes for every class in one job, an even number, so that each side starts as often as the other. In all 800 passes of each side:
# with a test that fails half the time on both sides, which is the hardest case, an upper bound below 10 points then comes out in about 99 of 100 measurements.
PAIRS = 160
PASS_SECONDS = 600
SETTLE_SECONDS = 60
SIDES = ("base", "head")
PLACE = "side"
TIME = re.compile(r"' (?:passed|failed|skipped) \((\d+\.\d+) seconds\)")


def read_values(environment):
    values = {key: environment.get(name, "") for key, name in (("base", "BASE_SHA"), ("head", "HEAD_SHA"), ("package", "PACKAGE"), ("classes", "CLASSES"), ("system", "SYSTEM"))}
    if not all(check.SHA.fullmatch(values[side]) for side in SIDES):
        raise SystemExit("check: base and head must be full commit hashes")
    if not re.fullmatch(r"\w+", values["package"]) or values["system"] not in ("linux", "mac"):
        raise SystemExit("check: bad package or system")
    classes = values["classes"].split(" ")
    if not all(re.fullmatch(r"\w+\.\w+", name) for name in classes) or classes != sorted(set(classes)):
        raise SystemExit("check: classes must be a sorted list of Target.Class")
    return values


def read_shard(environment):
    shard = environment.get("SHARD", "")
    if shard not in map(str, range(1, SHARDS + 1)):
        raise SystemExit("check: bad shard")
    return int(shard)


def schedule(classes, shard):
    """Every pass of one job in its order: (round, class, side, position in the pair)."""
    return [(turn, name, side, place) for turn in range(PAIRS) for name in classes for place, side in enumerate(SIDES if (turn + shard) % 2 else SIDES[::-1], 1)]


def read_pass(names, text, code, seconds):
    """The outcome and the time of every test in one pass, and what did not end."""
    found, times = cp.target_result({"xctest": names, "swift_testing": 0}, text, code), {}
    for line in cp.plain_log(text).splitlines():
        ended, spent = check.XCTEST.search(line), TIME.search(line)
        if ended and spent:
            times[f"{ended[1] or ended[3]}.{ended[2] or ended[4]}"] = float(spent[1])
    tests = {name: [outcome, times.get(name)] for outcome in ("passed", "failed", "skipped") for name in found[outcome]}
    row = {"exit": code, "seconds": round(seconds, 3), "tests": tests, "not_run": found["not_run"]}
    if code:
        row["said"] = [line.strip()[-400:] for line in cp.plain_log(text).splitlines() if re.search(r"\berror: ", line)][:10]
    return row


def xctest_on_linux(place, environment, selection):
    """The bundle of a package on Linux is a program that takes the class."""
    folder = pathlib.Path(check.run(["swift", "build", "--show-bin-path", *place], env=environment).stdout.strip())
    bundles = sorted(folder.glob("*.xctest"))
    if len(bundles) != 1:
        raise SystemExit(f"check: {len(bundles)} test bundles in {folder}")
    return [str(bundles[0]), selection], environment


@contextlib.contextmanager
def inside(folder):
    before = os.getcwd()
    folder.mkdir(exist_ok=True)
    os.chdir(folder)
    try:
        yield
    finally:
        os.chdir(before)


@contextlib.contextmanager
def in_place(label):
    """Move the folder of one side to the path that both use, and back again."""
    kept = pathlib.Path(f"kept-{label}")
    kept.mkdir(exist_ok=True)
    kept.rename(PLACE)
    try:
        yield
    finally:
        pathlib.Path(PLACE).rename(kept)


def built_side(part, values, label, out):
    """Check out and build one side in a folder of its own, because tests read files of their checkout. Gives the calls: {class: (command, environment, folder, its tests)}."""
    with in_place(label), inside(pathlib.Path(PLACE)):
        tree, said = cp.Tree(values, out), types.SimpleNamespace(data={})
        if not pathlib.Path("artifact").is_symlink():
            pathlib.Path("artifact").symlink_to(out.parent / "artifact")
        if values["system"] == "mac":
            tree.clone()
            if cs.xcode_scheme(types.SimpleNamespace(values={**values, "red": "", "mutant": ""}, git=tree.git)):
                raise SystemExit("check: Xcode tests this package, and this measurement knows only packages that SwiftPM tests")
            tree.checkout("base")
            native.sources(tree.root, cp.LEVEL)
            native.run(["tar", "-xf", str(pathlib.Path("artifact/libraries/native.tar").resolve())], tree.root)
        flags, environment = (cs.mac_prepare if values["system"] == "mac" else cs.linux_prepare)(said, tree)(label)
        environment = {**os.environ, **(environment or {})}
        suite, place, targets = cp.build_suite(tree, label, flags, environment, "build")
        cs.known_failure(suite, (out / f"{label}-build.log").read_text(errors="replace"), label)
        if suite["build_exit"]:
            raise SystemExit(f"check: the {label} does not build: {'; '.join(suite['build_errors'][:3])}")
        calls = {}
        for name in values["classes"].split(" "):
            target, _, group = name.partition(".")
            listed = targets.get(target, {"xctest": ()})
            names = {test for test in listed["xctest"] if test.startswith(f"{group}.")}
            if not names:
                raise SystemExit(f"check: the {label} has no tests of XCTest in {name}")
            command, variables = (cp.xctest_command if values["system"] == "mac" else xctest_on_linux)(place, environment, group if listed.get("objective_c") else name)
            calls[name] = command, variables, tree.root, names
    part.data["built"][label] = {**said.data, "tests": {name: sorted(call[3]) for name, call in calls.items()}}
    return calls


def measure(part, values, shard, out):
    part.data.update(built={}, passes=[], pairs=PAIRS, shards=SHARDS)
    calls = {label: built_side(part, values, label, out) for label in SIDES}
    part.data["swift"] = check.run(["swift", "--version"]).stdout.strip().splitlines()[0]
    part.write()
    time.sleep(SETTLE_SECONDS)
    log = out / "pass.log"
    for turn, name, side, place in schedule(values["classes"].split(" "), shard):
        command, environment, folder, names = calls[side][name]
        with in_place(side):
            began = time.monotonic()
            code = cp.timed(command, log, PASS_SECONDS, cwd=folder, env=environment)
            spent = time.monotonic() - began
        row = read_pass(names, log.read_text(errors="replace"), code, spent)
        part.data["passes"].append({"round": turn, "class": name, "side": side, "position": place, **row})
        if side == SIDES[0] and turn % 20 == 0:
            part.write()
            print(f"check: round {turn} of {PAIRS}, {name}", flush=True)
    log.unlink()


def main(command):
    values = read_values(os.environ)
    out = pathlib.Path("out").resolve()
    out.mkdir(exist_ok=True)
    if command == "values":
        return
    shard = {} if command in ("engine", "native") else {"shard": read_shard(os.environ)}
    # check_package.py reads a patch that breaks the head. There is none here.
    part = cp.Part(command, {**values, **shard, "id": os.environ["ID"], "run": os.environ["GITHUB_RUN_ID"], "ci_sha": os.environ["GITHUB_SHA"], "ios": native.named_ios()}, out)
    part.data["machine"] = platform.platform()
    values = {**values, "breakage": ""}
    with part.running():
        if command in ("engine", "native"):
            {"engine": cp.engine, "native": cp.native_libraries}[command](part, cp.Tree(values, out))
        elif command == values["system"]:
            measure(part, values, shard["shard"], out)
        else:
            raise SystemExit("check: this job is for the other system")
    part.exit()


if __name__ == "__main__":
    main(sys.argv[1])
