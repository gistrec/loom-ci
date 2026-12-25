#!/usr/bin/env python3
"""Run the whole test suite of one telegram-macos package on chosen commits, with the engine and the native libraries that it needs.

One command per job: `engine`, `native`, `linux`, `mac`. `libraries` unpacks the native libraries for `mac`.
Reads BASE_SHA, HEAD_SHA, RED_SHA, MUTANT_SHA, PACKAGE and MAC from the environment.

With RED_SHA or MUTANT_SHA the tests run on the head and on those commits, which must lie on top of it. Without them they run on the base and the head.
This script judges nothing: a failed test or a file that does not compile is a result, and the job is green. It is red when it does not know what happened.
"""
import hashlib
import os
import pathlib
import platform
import re
import shutil
import sys

import check
import check_package as cp
import native


def read_values(environment):
    values = {key: environment.get(name, "") for key, name in (("base", "BASE_SHA"), ("head", "HEAD_SHA"), ("red", "RED_SHA"), ("mutant", "MUTANT_SHA"), ("package", "PACKAGE"), ("mac", "MAC"))}
    commits = [values[key] for key in ("base", "head", "red", "mutant") if values[key] or key in ("base", "head")]
    if not all(check.SHA.fullmatch(commit) for commit in commits) or len(set(commits)) != len(commits):
        raise SystemExit("check: base, head, red and mutant must be different full commit hashes")
    if not re.fullmatch(r"\w+", values["package"]) or values["mac"] not in ("true", "false"):
        raise SystemExit("check: bad package or mac")
    if values["mac"] == "true" and (values["red"] or values["mutant"]):
        raise SystemExit("check: the Mac runs only the base and the head")
    return values


def sides(values):
    return ["head", *(key for key in ("red", "mutant") if values[key])] if values["red"] or values["mutant"] else ["base", "head"]


class Tree(cp.Tree):
    def clone(self):
        """All commits of the run. The red commit and the mutant have the head as their only parent."""
        found = super().clone()
        for key in ("red", "mutant"):
            commit = self.values[key]
            if commit:
                self.git("fetch", "--quiet", "--filter=blob:none", f"https://github.com/{cp.FORK}.git", commit)
                if self.git("rev-list", "--parents", "-n", "1", commit).split() != [commit, self.values["head"]]:
                    raise SystemExit(f"check: the only parent of {key} must be the head")
        return found


def known_failure(suite, log):
    """Refuse a build that failed for a reason that may not lie in the code: then nobody knows what the tests say."""
    if not suite["build_exit"]:
        return
    faults = cp.machine_faults(log)
    if suite["build_exit"] == cp.TIMED_OUT or faults or not any(cp.PLACED.search(line) for line in suite["build_errors"]):
        raise SystemExit(f"check: the build failed and no line of the code is to blame: {'; '.join([*faults, *suite['build_errors']][:5]) or 'no error in the log'}")


def failed_twice(result, first, again):
    """The XCTest tests that both runs report as failed. In `failed` there are also tests that took the process down, or that the second run did not reach."""
    if "exits" not in result:
        return []
    said = [{f"{match[1] or match[3]}.{match[2] or match[4]}" for match in re.finditer(r"Test Case '(?:-\[(?:\w+\.)?(\w+) (\w+)\]|(?:\w+\.)?(\w+)\.(\w+))' failed ", log.read_text(errors="replace"))} for log in (first, again)]
    return sorted(set(result["failed"]) & said[0] & said[1])


def run_sides(part, tree, prepare):
    """Every side in turn. A test target that goes wrong runs twice, and only what goes wrong twice counts."""
    part.data["sides"] = {}
    for label in sides(tree.values):
        flags, environment = prepare(label)
        suite = cp.run_suite(tree, label, flags, environment, repeat=True)
        known_failure(suite, (tree.out / f"{label}-build.log").read_text(errors="replace"))
        for name, result in suite["targets"].items():
            result["failed_twice"] = failed_twice(result, tree.out / f"{label}-{name}.log", tree.out / f"{label}-{name}-again.log")
        part.data["sides"][label] = suite
        part.write()
        # Two builds with SharedCore do not fit on the disk of a runner.
        shutil.rmtree(f"build-{label}", ignore_errors=True)
    part.data["swift"] = check.run(["swift", "--version"]).stdout.strip().splitlines()[0]


CALLS = "TelegramCallsCore"
CALL_HEADER = f"packages/{CALLS}/Sources/CCallEngine/include/call_engine.h"


def stand_in_for_calls(tree):
    """An empty libcall_engine.so, so that the tests of packages that only link the calls can run. Every function returns zero, so no call works.

    One library for all sides, made from the header of the base."""
    if tree.git("rev-parse", f"{tree.values['base']}:{CALL_HEADER}") != tree.git("rev-parse", f"{tree.values['head']}:{CALL_HEADER}"):
        raise SystemExit("check: the commit changes the header of the call engine, and one empty library can't stand in for both")
    names = sorted(set(re.findall(r"^CALL_ENGINE_API .*?\b(call_engine_\w+)\(", tree.git("show", f"{tree.values['base']}:{CALL_HEADER}"), re.M)))
    if not names:
        raise SystemExit("check: the header of the call engine names no function")
    text = "".join(f"long {name}(void) {{ return 0; }}\n" for name in names)
    source = pathlib.Path("call_engine_stand_in.c")
    source.write_text(text)
    folder = check.run(["gcc", "-print-multiarch"]).stdout.strip()
    check.run(["gcc", "-shared", "-fPIC", "-Wl,-soname,libcall_engine.so", "-o", f"/usr/lib/{folder}/libcall_engine.so", str(source)])
    return {"functions": len(names), "sha256": hashlib.sha256(text.encode()).hexdigest()}


def linux(part, tree):
    if sys.platform != "linux":
        raise SystemExit("check: this job needs Linux")
    if tree.values["package"] == CALLS:
        raise SystemExit("check: the tests of the calls need the real call engine, which nothing builds here")
    part.data.update(tree.clone(), absent={}, uses_engine={}, links_calls={}, call_engine_stand_in=None)
    folder = cp.unpack_engine()
    environment = {**os.environ, "TELEGRAM_ENGINE": str(folder)}

    def prepare(label):
        tree.checkout(label)
        # As in check_package.py: nothing builds tgcalls for Linux.
        absent = part.data["absent"][label] = tree.submodules(without=("submodules/tgcalls",))
        if absent:
            raise SystemExit(f"check: submodules can't be fetched, so an error in the build says nothing: {', '.join(absent)}")
        if label == sides(tree.values)[0] or tree.git("rev-parse", f"{tree.values['base']}:{native.IOS}") != tree.git("rev-parse", f"HEAD:{native.IOS}"):
            part.data["telegram_ios"] = tree.ios()
        found = check.run(["swift", "package", "--package-path", str(tree.package), "--scratch-path", str(pathlib.Path(f"build-{label}").resolve()), "show-dependencies", "--format", "json"], env=environment).stdout
        part.data["uses_engine"][label] = str(folder) in found
        part.data["links_calls"][label] = f"/packages/{CALLS}\"" in found
        if part.data["links_calls"][label] and not part.data["call_engine_stand_in"]:
            part.data["call_engine_stand_in"] = stand_in_for_calls(tree)
        if not part.data["uses_engine"][label]:
            return (), environment
        return (), {**environment, "LD_LIBRARY_PATH": ":".join(filter(None, [str(cp.native_engine(folder)), environment.get("LD_LIBRARY_PATH")]))}

    run_sides(part, tree, prepare)


def mac(part, tree):
    if sys.platform != "darwin":
        raise SystemExit("check: this job needs a Mac")
    part.data.update(tree.clone())

    def prepare(label):
        cp.prepare_mac(tree, label)
        return native.build_flags(tree.root), None

    run_sides(part, tree, prepare)


def main(command):
    # check_package.py also knows a patch that breaks the head. There is none here.
    values = {**read_values(os.environ), "breakage": ""}
    out = pathlib.Path("out").resolve()
    out.mkdir(exist_ok=True)
    tree = Tree(values, out)
    if command == "libraries":
        return cp.libraries(tree)
    part = cp.Part(command, {**values, "id": os.environ["ID"], "run": os.environ["GITHUB_RUN_ID"], "ci_sha": os.environ["GITHUB_SHA"]}, out)
    part.data["machine"] = platform.platform()
    with part.running():
        {"engine": cp.engine, "native": cp.native_libraries, "linux": linux, "mac": mac}[command](part, tree)
    part.exit()


if __name__ == "__main__":
    main(sys.argv[1])
