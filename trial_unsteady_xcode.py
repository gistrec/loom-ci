#!/usr/bin/env python3
"""A trial on one commit: does a test that fails now and then in the whole suite also fail in fewer tests under Xcode, what does a pass cost, and how large is a build?

It compares nothing and judges nothing. The numbers of passes stand here, so nobody can look first and add some afterwards."""
import os
import pathlib
import platform
import re
import shutil
import sys
import time

import check
import check_package as cp
import check_suites as cs
import native

COMMIT, PACKAGE = "96dbf8065fe8cdef15a84b1a11aa935fa17d3248", "ChatUI"
TARGET, GROUP, TEST = "ChatUITests", "ChatHistoryMediaModeTests", "testABoxStillSendsToItsChatAfterTheChatWasLeft"
# Passes of each form: the test alone, after the tests of its class that come before it, after every test that comes before it.
PASSES = {"alone": 30, "class": 20, "target": 15}
PASS_SECONDS = 600
STARTED = re.compile(r"Test Case '-\[\w+\.(\w+) (\w+)\]' started")
# What xcodebuild gives when a test failed.
FAILED = 65
# The app writes into the same log, so such a line may begin in the middle of another one.
ENDED = re.compile(r"Test Case '-\[\w+\.(\w+) (\w+)\]' (passed|failed|skipped) \((\d+\.\d+) seconds\)")


def schedule():
    """Every pass in its order: the forms take turns until each has its number."""
    return [(turn, form) for turn in range(max(PASSES.values())) for form, count in PASSES.items() if turn < count]


def complete(text, code):
    """Whether the process came to its end: every test that started also ended, once, and the exit code says no more than the outcomes do. After a crash Xcode starts the process again and goes on."""
    ended = ENDED.findall(text)
    started, names = sorted(STARTED.findall(text)), sorted((group, name) for group, name, _, _ in ended)
    failed = any(outcome == "failed" for _, _, outcome, _ in ended)
    return bool(names) and started == names and len(set(names)) == len(names) and cs.RESTART not in text and code == (FAILED if failed else 0)


def before(text, code):
    """The tests that ran before ours, by the log of the whole target, and those of its own class."""
    if not complete(text, code):
        raise SystemExit(f"check: the whole target did not come to its end, exit {code}, so nobody knows what ran before {TEST}")
    ran = [(group, name) for group, name, _, _ in ENDED.findall(text)]
    if ran.count((GROUP, TEST)) != 1:
        raise SystemExit(f"check: {TEST} ended {ran.count((GROUP, TEST))} times in the whole target")
    earlier = ran[:ran.index((GROUP, TEST))]
    return {"alone": [], "class": [row for row in earlier if row[0] == GROUP], "target": earlier}


def read_pass(text, code, wanted):
    """What a pass says about our test. Every test that was asked for has to end exactly once, and nothing else may run."""
    text = cp.plain_log(text)
    ended = ENDED.findall(text)
    ran = sorted((group, name) for group, name, _, _ in ended)
    whole = complete(text, code) and ran == sorted([*wanted, (GROUP, TEST)])
    mine = [(outcome, float(spent)) for group, name, outcome, spent in ended if (group, name) == (GROUP, TEST)]
    return {"whole": whole, "outcome": mine[0][0] if len(mine) == 1 else None, "test_seconds": mine[0][1] if len(mine) == 1 else None,
            "last": bool(ended) and ended[-1][:2] == (GROUP, TEST), "others_failed": [f"{group}.{name}" for group, name, outcome, _ in ended if outcome == "failed" and (group, name) != (GROUP, TEST)]}


def size(folder):
    return int(check.run(["du", "-sk", str(folder)]).stdout.split()[0]) // 1024


def free():
    return shutil.disk_usage(".").free // 2 ** 20


def trial(part, tree, prepare, scheme):
    part.data.update(free_mb={"start": free()}, passes=[])
    prepare("base")
    place = pathlib.Path("build-base").resolve()
    declared = [target["name"] for target in cp.dumped(tree.package, dict(os.environ))["targets"] if target["type"] == "test"]
    schemes = cs.by_scheme(tree.root, PACKAGE, scheme, declared)
    own = next(name for name, targets in schemes.items() if TARGET in targets)
    path = tree.root / cs.SCHEMES / f"{own}.xcscheme"
    path.write_text(cs.every_target(path.read_text(), PACKAGE, schemes[own]))
    flags = ["-derivedDataPath", str(place), "MACOSX_DEPLOYMENT_TARGET=12.0", "CODE_SIGNING_ALLOWED=NO", "COMPILER_INDEX_STORE_ENABLE=NO", "-skipMacroValidation"]
    whole = tree.out / "whole.log"
    for left in reversed(range(cs.TRIES)):
        call = ["bash", "scripts/xcodebuild-package-tests.sh", own, *flags, f"-only-testing:{TARGET}"]
        code = cp.timed(call, whole, cp.BUILD_SECONDS + cp.TEST_SECONDS, cwd=tree.root)
        build, built, text = whole.read_text(errors="replace").partition(cs.BUILT)
        if built:
            break
        missing = [] if code == cp.TIMED_OUT else cs.undeclared(tree, build)
        if not missing or not left:
            raise SystemExit(f"check: the base does not build: {'; '.join(cp.build_errors(build)[:3])}")
        print(f"check: the build goes on after {'; '.join(missing)}", flush=True)
        cp.timed([*call, "-IDEBuildingContinueBuildingAfterErrors=YES"], tree.out / "rest.log", cp.BUILD_SECONDS + cp.TEST_SECONDS, cwd=tree.root)
    earlier = before(cp.plain_log(text), code)
    now = read_pass(text, code, [])
    part.data["whole"] = {"exit": code, "outcome": now["outcome"], "test_seconds": now["test_seconds"], "earlier": {form: [f"{group}.{name}" for group, name in rows] for form, rows in earlier.items()}}
    part.data["build_mb"] = {"all": size(place), "intermediates": size(place / "Build/Intermediates.noindex"), "products": size(place / "Build/Products"), "tree": size(tree.root)}
    part.data["free_mb"]["built"] = free()
    # A measurement would have to do without them, because the disk has no room for two whole builds.
    shutil.rmtree(place / "Build/Intermediates.noindex")
    part.data["free_mb"]["without_intermediates"] = free()
    part.write()
    environment = {**os.environ, "TEST_RUNNER_PACKAGE_RESOURCE_BUNDLE_PATH": str(place / "Build/Products/Debug")}
    for turn, form in schedule():
        log = tree.out / f"{form}-{turn}.log"
        command = ["xcodebuild", "test-without-building", "-skipPackagePluginValidation", "-disableAutomaticPackageResolution", "-workspace", "Telegram-Mac.xcworkspace", "-scheme", own, "-destination", "platform=macOS,arch=arm64", *flags,
                   *(f"-only-testing:{TARGET}/{group}/{name}" for group, name in [*earlier[form], (GROUP, TEST)])]
        began = time.monotonic()
        code = cp.timed(command, log, PASS_SECONDS, cwd=tree.root, env=environment)
        row = {"form": form, "round": turn, "exit": code, "seconds": round(time.monotonic() - began, 1), **read_pass(log.read_text(errors="replace"), code, earlier[form])}
        part.data["passes"].append(row)
        part.write()
        print(f"check: {form} {turn}: exit {code}, {row['outcome']}, {row['seconds']} s", flush=True)
    for form in PASSES:
        rows = [row for row in part.data["passes"] if row["form"] == form]
        print(f"check: {form}: {sum(row['outcome'] == 'failed' for row in rows)} of {len(rows)} failed, {sum(not row['whole'] for row in rows)} were not whole", flush=True)
    torn = [f"{row['form']} {row['round']}" for row in part.data["passes"] if not row["whole"] or not row["last"] or row["outcome"] not in ("passed", "failed")]
    if torn:
        part.error("torn", f"passes that say nothing for certain: {', '.join(torn)}")


def main(command):
    values = {"base": COMMIT, "head": COMMIT, "package": PACKAGE, "red": "", "mutant": "", "breakage": ""}
    out = pathlib.Path("out").resolve()
    out.mkdir(exist_ok=True)
    tree = cs.Tree(values, out)
    if command == "libraries":
        return cp.libraries(tree)
    part = cp.Part(command, {**values, "id": "trial of an unsteady test under Xcode", "run": os.environ["GITHUB_RUN_ID"], "ci_sha": os.environ["GITHUB_SHA"], "ios": native.named_ios()}, out)
    part.data["machine"] = platform.platform()
    with part.running():
        if command == "native":
            cp.native_libraries(part, tree)
        else:
            cs.mac_prepare(part, tree)
            scheme = cs.xcode_scheme(tree)
            if not scheme:
                raise SystemExit("check: Xcode does not test this package")
            trial(part, tree, cs.xcode_prepare(part, tree), scheme)
    part.exit()


if __name__ == "__main__":
    main(sys.argv[1])
