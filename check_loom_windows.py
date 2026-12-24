#!/usr/bin/env python3
"""Run every test of the Loom package on Windows for two commits and compare the outcomes by test name.

run       checks out COMMIT, builds the tests as upstream's xplat.yml does, runs them and writes out/<SIDE>.json
compare   reads results/base.json and results/head.json; exits 1 when a test fails only on the head or is gone

The tests run in groups, PRIORITY first: a list of names longer than a Windows command line can't be passed at once.
A crash ends its process, so the tests it kept from running are started again without the one that crashed.
"""
import json
import os
import pathlib
import re
import subprocess
import sys

ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")
OUTCOME = re.compile(r"Test Case '(\w+\.\w+)' (started|passed|failed|skipped)")
LISTED = re.compile(r"^(\w+)\.(\w+)/(\w+)$", re.M)
PRIORITY = re.compile(r"^LoomUIPortableTests\.|\.\w*(Compil|Codegen|Kernel|VM|Bytecode|FastTree|Cache|Component|Argument|Emission|Inlin|Runtime|StandardLibrary|Host|Expr)")
NAMES_LIMIT = 16000
STACK = ["-Xlinker", "/STACK:8388608"]  # xplat.yml: the stack of LoomDesktop, for recursive VM tests
W = pathlib.Path(os.environ.get("W", "work"))
ROOT = W / "loom"
OUT = pathlib.Path("out")


def fetch(commit):
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise SystemExit("check_loom_windows: give the full hash of the commit")
    ROOT.mkdir(parents=True)
    for command in (["init", "--quiet"], ["config", "core.longpaths", "true"], ["remote", "add", "origin", "https://github.com/gistrec/Loom.git"],
                    ["fetch", "--quiet", "--depth", "1", "origin", commit], ["checkout", "--quiet", "--detach", commit]):
        subprocess.run(["git", *command], cwd=ROOT, check=True)


def swift(log, *arguments, limit=3600):
    command = ["swift", *arguments]
    with open(log, "a", encoding="utf-8", errors="replace") as file:
        file.write(f"\n+ {' '.join(command)[:2000]}\n")
        file.flush()
        start = file.tell()
        try:
            code = subprocess.run(command, cwd=ROOT, stdout=file, stderr=subprocess.STDOUT, timeout=limit).returncode
        except subprocess.TimeoutExpired:
            code = 124
            for name in ("swift-test.exe", "swiftpm-xctest-helper.exe", "xctest.exe"):
                subprocess.run(["taskkill", "/F", "/T", "/IM", name], capture_output=True)
    with open(log, encoding="utf-8", errors="replace") as file:
        file.seek(start)
        return code, ANSI.sub("", file.read())


def groups(names):
    """Names in groups short enough for one command line, whole classes together."""
    found, size = [], NAMES_LIMIT
    for name in names:
        if size + len(name) > NAMES_LIMIT:
            found.append([])
            size = 0
        found[-1].append(name)
        size += len(name) + 1
    return found


def start(log, names):
    """Outcomes of the tests that ran; the one that started and never ended has "started"."""
    by_class = {}
    for name in names:
        owner, test = name.split("/")
        by_class.setdefault(owner, []).append(test)
    flags = [part for owner, tests in by_class.items() for part in ("--filter", f"^{re.escape(owner)}/({'|'.join(tests)})$")]
    code, text = swift(log, "test", "--skip-build", *STACK, *flags)
    seen = {}
    for name, outcome in OUTCOME.findall(text):
        if seen.get(name) != "failed":
            seen[name] = outcome
    return code, {name: seen[short(name)] for name in names if short(name) in seen}


def short(name):
    return name.split(".", 1)[1].replace("/", ".")


def run_group(log, names):
    done, left = {}, names
    while left:
        code, seen = start(log, left)
        crashed = [name for name, outcome in seen.items() if outcome == "started"]
        done.update({name: "crashed" if outcome == "started" else outcome for name, outcome in seen.items()})
        rest = [name for name in left if name not in seen]
        if rest and not seen:
            done.update(dict.fromkeys(rest, "not run"))
            break
        if crashed:
            print(f"    crashed ({code}): {', '.join(crashed)}", flush=True)
        left = rest
    return done


def run():
    OUT.mkdir(exist_ok=True)
    side, commit = os.environ["SIDE"], os.environ["COMMIT"]
    log = (OUT / f"{side}.log").resolve()
    fetch(commit)
    result = {"commit": commit, "tests": {}, "again": {}}
    code, text = swift(log, "build", "--build-tests", *STACK, limit=7200)
    if code:
        result["build"] = [line for line in text.splitlines() if "error:" in line][:20] or text.splitlines()[-20:]
    else:
        code, text = swift(log, "test", "list", "--skip-build", *STACK)
        names = sorted({f"{target}.{owner}/{test}" for target, owner, test in LISTED.findall(text)}, key=lambda name: (not PRIORITY.search(name), name))
        shorts = {}
        for name in names:
            shorts.setdefault(short(name), []).append(name)
        result["same_name"] = [same for same in shorts.values() if len(same) > 1]
        print(f"{len(names)} tests, {sum(bool(PRIORITY.search(name)) for name in names)} of them first", flush=True)
        for number, group in enumerate(groups(names)):
            result["tests"].update(run_group(log, group))
            print(f"group {number}: {len(result['tests'])} tests done", flush=True)
            (OUT / f"{side}.json").write_text(json.dumps(result, indent=1), encoding="utf-8")
        for name in [name for name, outcome in result["tests"].items() if outcome in ("failed", "crashed", "not run")][:40]:
            result["again"][name] = [start(log, [name])[1].get(name, "not run") for _ in range(2)]
    (OUT / f"{side}.json").write_text(json.dumps(result, indent=1), encoding="utf-8")
    for line in result.get("build", []):
        print(line)
    if not result["tests"]:
        raise SystemExit("check_loom_windows: no test ran")


def compare():
    base, head = (json.loads(pathlib.Path("results", f"{side}.json").read_text(encoding="utf-8")) for side in ("base", "head"))
    good, bad = ("passed", "skipped"), ("failed", "crashed", "not run")
    old, new = base["tests"], head["tests"]
    lists = {
        "Newly failing": [f"{name}: {old[name]} -> {new[name]}, alone: {head['again'].get(name)}" for name in new if new[name] in bad and old.get(name) in good],
        "New tests that fail": [f"{name}: {new[name]}, alone: {head['again'].get(name)}" for name in new if new[name] in bad and name not in old],
        "Disappeared": [name for name in old if name not in new],
        "Newly skipped": [name for name in new if new[name] == "skipped" and old.get(name) == "passed"],
        "Fail on both": [f"{name}: {old[name]} / {new[name]}, alone: {base['again'].get(name)} / {head['again'].get(name)}" for name in new if new[name] in bad and old.get(name) in bad],
        "Fixed on the head": [name for name in new if new[name] in good and old.get(name) in bad],
        "New tests that pass": [name for name in new if name not in old and new[name] in good],
    }
    lines = ["| Side | Commit | Tests | Passed | Failed | Crashed | Not run | Skipped |", "|" + " --- |" * 8]
    for side, result in (("base", base), ("head", head)):
        values = list(result["tests"].values())
        lines.append(f"| {side} | {result['commit'][:12]} | {len(values)} | " + " | ".join(str(values.count(state)) for state in ("passed", "failed", "crashed", "not run", "skipped")) + " |")
    for title, items in lists.items():
        lines += ["", f"**{title}: {len(items)}**", *(f"- {item}" for item in items)]
    print("\n".join(lines))
    if path := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(path, "a", encoding="utf-8") as file:
            file.write("\n".join(lines) + "\n")
    if not old or not new or any(lists[title] for title in ("Newly failing", "New tests that fail", "Disappeared")):
        raise SystemExit(1)


if __name__ == "__main__":
    {"run": run, "compare": compare}[sys.argv[1]]()
