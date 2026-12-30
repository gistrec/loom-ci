#!/usr/bin/env python3
"""Measure the whole test suites of Loom on its branch `rust`: how long they take, and whether two runs say the same.

`swift` and `rust` are the jobs, for one side each. `table` puts the parts of all jobs together.
Reads BASE_SHA, HEAD_SHA and SIDE from the environment. Both commits have to be on the branch already, so no code of a request runs here.
This script judges nothing. A job is red when it does not know what the tests say.
"""
import json
import os
import pathlib
import platform
import re
import shutil
import sys
import time

import check
import check_package as cp

UPSTREAM, BRANCH = "TelegramMessenger/Loom", "rust"
SIDES = ("base", "head")
TEST_SECONDS = 5400
# Linux takes at most 128 KiB in one argument, and SwiftPM passes the names of all chosen tests as one.
NAMES = 100_000
OUTCOMES = {"ok": "passed", "FAILED": "failed", "ignored": "skipped"}
SECTION = re.compile(r"^\s*(?:Running (?:unittests )?(\S+) \((\S+)\)|Doc-tests (\S+))$")
RUST_END = re.compile(r"^test result: (?:ok|FAILED)\. (\d+) passed; (\d+) failed; (\d+) ignored; ")
RUST_TEST = re.compile(r"^test (.+?)(?: - should panic)? \.\.\. (ok|FAILED|ignored)(?:, .*)?$")


def read_values(environment, side=True):
    values = {"base": environment.get("BASE_SHA", ""), "head": environment.get("HEAD_SHA", ""), "side": environment.get("SIDE", "")}
    if not check.SHA.fullmatch(values["base"]) or not check.SHA.fullmatch(values["head"]) or values["base"] == values["head"]:
        raise SystemExit("check: base and head must be two full commit hashes")
    if side and values["side"] not in SIDES:
        raise SystemExit("check: SIDE is base or head")
    return values


class Tree:
    def __init__(self, values, out):
        self.values, self.out = values, out
        self.root = self.package = pathlib.Path("source").resolve()

    def git(self, *arguments):
        return check.run(["git", *arguments], cwd=self.root).stdout

    def checkout(self):
        check.run(["git", "clone", "--quiet", "--filter=blob:none", "--no-checkout", "--single-branch", "--branch", BRANCH, f"https://github.com/{UPSTREAM}.git", str(self.root)])
        base, head = self.values["base"], self.values["head"]
        for older, newer in ((base, head), (head, f"origin/{BRANCH}")):
            if check.run(["git", "merge-base", "--is-ancestor", older, newer], cwd=self.root, check=False).returncode:
                raise SystemExit(f"check: {older} is not part of {newer}")
        self.git("checkout", "--quiet", "--force", "--detach", self.values[self.values["side"]])


def step(part, name, command, log, seconds, **options):
    """Run a command, and keep its exit code and how long it took."""
    began = time.time()
    code = cp.timed(command, log, seconds, **options)
    part.data["steps"][name] = {"exit": code, "seconds": round(time.time() - began)}
    print(f"check: {name} exited {code} after {time.time() - began:.0f} s", flush=True)
    part.data["free_gb"] = round(shutil.disk_usage(".").free / 1e9, 1)
    part.write()
    return code


def chunks(target, names, limit=NAMES):
    """The test classes of a target in groups whose names fit into one argument."""
    groups, size = [], 0
    for group in sorted({name.split(".")[0] for name in names}):
        more = sum(len(f"{target}.{name}".encode()) + 1 for name in names if name.split(".")[0] == group)
        if more > limit:
            raise SystemExit(f"check: the tests of {target}.{group} do not fit into one argument")
        if not groups or size + more > limit:
            groups.append([])
            size = 0
        groups[-1].append(group)
        size += more
    return groups


def compared(first, second):
    """What two runs said, and the tests on which they do not agree."""
    said = [{name: outcome for outcome in ("passed", "failed", "skipped", "not_run") for name in run[outcome]} for run in (first, second)]
    differ = sorted(name for name in said[0].keys() | said[1].keys() if said[0].get(name) != said[1].get(name))
    return {"runs": [first, second], "differ": differ + ([f"exit codes {first['exit']} and {second['exit']}"] if first["exit"] != second["exit"] else [])}


def swift(part, tree):
    environment = {**os.environ, "SWIFT_BACKTRACE": "enable=no"}
    if step(part, "library", ["bash", "Scripts/build-rust.sh"], tree.out / "library.log", cp.BUILD_SECONDS, cwd=tree.root, env=environment):
        raise SystemExit("check: the library in Rust was not built")
    began = time.time()
    suite, place, targets = cp.build_suite(tree, "swift", environment=environment)
    part.data["steps"]["build"] = {"exit": suite["build_exit"], "seconds": round(time.time() - began)}
    part.data["swift"] = check.run(["swift", "--version"]).stdout.strip().splitlines()[0]
    if suite["build_exit"]:
        raise SystemExit(f"check: the tests do not build: {'; '.join(suite['build_errors'][:5]) or 'no error in the log'}")
    part.data["without_tests"] = sorted(set(suite["declared"]) - targets.keys())
    if not targets:
        raise SystemExit("check: no test was found")
    for target, listed in sorted(targets.items()):
        if listed["swift_testing"] or listed.get("objective_c"):
            raise SystemExit(f"check: {target} has tests that are not XCTest in Swift, and this script does not run them")
        for number, group in enumerate(chunks(target, listed["xctest"]), 1):
            mine = {"xctest": {name for name in listed["xctest"] if name.split(".")[0] in group}, "swift_testing": 0}
            runs = []
            for turn in (1, 2):
                name = f"{target}-{number}-{turn}"
                log = tree.out / f"{name}.log"
                code = step(part, name, ["swift", "test", "--skip-build", *place, "--filter", f"^{target}\\.(?:{'|'.join(group)})/"], log, TEST_SECONDS, cwd=tree.root, env=environment)
                runs.append(cp.target_result(mine, log.read_text(errors="replace"), code))
                if code not in (0, 1):
                    part.error("unknown", f"{name}: swift test exited {code}")
            part.data["results"][f"{target}-{number}"] = compared(*runs)
            part.write()


def executables(text):
    """The package and target of every test program, by the name of its file."""
    found = {}
    for line in text.splitlines():
        row = json.loads(line) if line.startswith("{") else {}
        if row.get("reason") == "compiler-artifact" and row.get("executable") and row["profile"]["test"]:
            package = pathlib.PurePosixPath(re.sub(r"^path\+file://|#.*$", "", row["package_id"])).name
            found[pathlib.PurePosixPath(row["executable"]).name] = f"{package}/{row['target']['kind'][0]}/{row['target']['name']}"
    return found


def rust_result(text, programs, code):
    """The outcomes of `cargo test`. What a program announced, what was read and its last line have to agree, otherwise nobody knows what it says."""
    result, odd, counts = {"exit": code, "passed": [], "failed": [], "skipped": [], "not_run": []}, [], {}
    place = None
    for line in check.ANSI.sub("", text).splitlines():
        section = SECTION.match(line)
        if section:
            name = pathlib.PurePosixPath(section[2]).name if section[2] else None
            place = programs.get(name) if name else f"{section[3]}/doc"
            if not place or place in counts:
                raise SystemExit(f"check: an unknown test program, or one that ran twice: {line.strip()}")
            counts[place] = {"announced": [], "read": [], "ends": []}
            continue
        match = RUST_TEST.match(line)
        if place and match:
            result[OUTCOMES[match[2]]].append(f"{place} {match[1]}")
            counts[place]["read"].append(match[2])
        said, end = re.fullmatch(r"running (\d+) tests?", line), RUST_END.match(line)
        # Doc tests may come in two blocks, each with its own first and last line.
        if place and said:
            counts[place]["announced"].append(int(said[1]))
        if place and end:
            counts[place]["ends"].append([int(number) for number in end.groups()])
    for place, row in counts.items():
        ended = [sum(numbers) for numbers in zip(*row["ends"])]
        if not row["announced"] or len(row["announced"]) != len(row["ends"]) or sum(row["announced"]) != len(row["read"]) or ended != [row["read"].count(outcome) for outcome in OUTCOMES]:
            odd.append(f"{place}: {sum(row['announced'])} announced, {len(row['read'])} read, {len(row['announced'])} blocks begun and {len(row['ends'])} ended, with {ended}")
    # cargo gives 101 for failed tests. Anything else is a signal, a timeout or a fault of its own.
    if code != (101 if result["failed"] else 0):
        odd.append(f"cargo exited {code} and {len(result['failed'])} tests failed")
    missing = sorted(set(programs.values()) - counts.keys())
    result["not_run"] = [f"{place} did not start" for place in missing]
    return {**{key: sorted(value) if isinstance(value, list) else value for key, value in result.items()}, "does_not_add_up": odd}


def rust(part, tree):
    environment = {**os.environ, "CARGO_TERM_COLOR": "never", "CARGO_INCREMENTAL": "0", "CARGO_PROFILE_DEV_DEBUG": "0", "CARGO_TARGET_DIR": str(pathlib.Path("rust-target").resolve())}
    part.data["rust"] = check.run(["rustc", "--version"], env=environment).stdout.strip()
    command, folder = ["cargo", "test", "--workspace", "--locked", "--no-fail-fast"], tree.root / "rust"
    log = tree.out / "programs.log"
    if step(part, "build", [*command, "--no-run", "--message-format=json-render-diagnostics"], log, cp.BUILD_SECONDS, cwd=folder, env=environment):
        errors = [line for line in log.read_text(errors="replace").splitlines() if line.startswith("error")]
        raise SystemExit(f"check: the tests do not build: {'; '.join(errors[:5]) or 'no error in the log'}")
    programs, runs = executables(log.read_text(errors="replace")), []
    if not programs or len(set(programs.values())) != len(programs):
        raise SystemExit("check: no test programs, or two with the same name")
    for turn in (1, 2):
        log = tree.out / f"rust-{turn}.log"
        code = step(part, f"rust-{turn}", command, log, TEST_SECONDS, cwd=folder, env=environment)
        runs.append(rust_result(log.read_text(errors="replace"), programs, code))
        for row in [*runs[-1]["does_not_add_up"], *runs[-1]["not_run"]]:
            part.error("unknown", f"run {turn}: {row}")
    part.data["results"]["rust"] = compared(*runs)


def named(part, turn):
    """The outcome of every test of one part in one of its runs. Swift tests have their target without the number of the group."""
    return {f"{re.sub(r'-[0-9]+$', '', place)} {name}": outcome for place, result in part["results"].items() for outcome in ("passed", "failed", "skipped", "not_run") for name in result["runs"][turn][outcome]}


def whole(part):
    return part["finished"] and not part["errors"]


def table(folder, wanted):
    """The times and the tests of all jobs as Markdown."""
    parts = {}
    for path in sorted(folder.glob("part-*/*.json")):
        part = json.loads(path.read_text())
        parts[path.parent.name.removeprefix("part-")] = part
    lines = ["| Job | Finished | Minutes to build | Minutes of tests, twice | Passed | Failed | Skipped | Not run | Runs differ in | Disk left, GB |", "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for name in wanted:
        part = parts.get(name)
        if not part:
            lines.append(f"| {name} | no result | | | | | | | | |")
            continue
        minutes = lambda built: round(sum(row["seconds"] for key, row in part["steps"].items() if (key in ("library", "build")) == built) / 60, 1)
        count = lambda outcome: sum(len(result["runs"][0][outcome]) for result in part["results"].values()) if whole(part) else "?"
        differ = sum(len(result["differ"]) for result in part["results"].values()) if whole(part) else "?"
        lines.append(f"| {name} | {'no' if not part['finished'] else 'with errors' if part['errors'] else 'yes'} | {minutes(True)} | {minutes(False)} | {count('passed')} | {count('failed')} | {count('skipped')} | {count('not_run')} | {differ} | {part.get('free_gb', '')} |")
    for name in wanted:
        part = parts.get(name)
        if part:
            lines += [f"- {name}: {error['text'][:600]}" for error in part["errors"]]
            lines += [f"- {name}, runs differ: {test}" for result in part["results"].values() for test in result["differ"] if whole(part)][:20]
            lines += [f"- {name}, in the manifest and without any test: {target}" for target in part.get("without_tests", ())]
    for kind in sorted({name.rpartition("-")[0] for name in wanted}):
        old, new = (parts.get(f"{kind}-{side}") for side in SIDES)
        if not (old and new and whole(old) and whole(new)):
            lines.append(f"- {kind}: the sides are not compared, because one of them has no whole result")
        else:
            before, after = named(old, 0), named(new, 0)
            changed = [name for name in before.keys() & after.keys() if before[name] != after[name]]
            for word, names in (("only on the base", before.keys() - after.keys()), ("only on the head", after.keys() - before.keys()), ("another outcome", changed)):
                lines.append(f"- {kind}, {word}: {len(names)}" + (f", {', '.join(sorted(names)[:8])}" if names else ""))
    return "\n".join(lines) + "\n"


JOBS = [f"{language}-{system}-{side}" for language in ("swift", "rust") for system in ("linux", "mac") for side in SIDES]


def main(command):
    out = pathlib.Path("out").resolve()
    out.mkdir(exist_ok=True)
    if command == "table":
        text = table(pathlib.Path("parts"), JOBS)
        (out / "table.md").write_text(text)
        print(text)
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as stream:
            stream.write(text)
        return
    values = read_values(os.environ, side=command != "inputs")
    if command == "inputs":
        return
    tree = Tree(values, out)
    part = cp.Part(command, {**values, "id": os.environ["ID"], "run": os.environ["GITHUB_RUN_ID"], "ci_sha": os.environ["GITHUB_SHA"], "machine": platform.platform(), "steps": {}, "results": {}}, out)
    with part.running():
        tree.checkout()
        {"swift": swift, "rust": rust}[command](part, tree)
    part.exit()


if __name__ == "__main__":
    main(sys.argv[1])
