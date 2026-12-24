#!/usr/bin/env python3
"""Run one test class many times on the head and the base in one job.

Both commits are cloned and built first. Every run is a new `swift test` with the full filter, stopped after the
class has ended, so the tests before it are the same as in a full run. The order is AB BA AB BA, LEAD goes first.
With PAIRS=0 the job is cold: it builds only LEAD on a fresh runner and runs it once, right after the build.
Writes out/runs.json and one log per run.
"""
import json
import os
import pathlib
import re
import signal
import subprocess
import sys
import time

CLASS = "DrawableRelayTests"
TARGET = "testTheNextDrawableIsFetchedOffTheMainThreadWhileEveryDrawableIsInUse"
ENDED = re.compile(rf"Test Suite '{CLASS}' (passed|failed) at")
CASE = re.compile(rf"Test Case '-\[\w+\.{CLASS} (\w+)\]' (passed|failed|skipped) \(([\d.]+) seconds")
ERROR = re.compile(rf"({CLASS}\.swift:\d+): error: -\[\w+\.{CLASS} (\w+)\] : (.*)")


def parse(text):
    return {"tests": {m[1]: [m[2], float(m[3])] for m in CASE.finditer(text)},
            "errors": [[m[1], m[2], m[3]] for m in ERROR.finditer(text)], "ended": bool(ENDED.search(text))}


def counted(run):
    states = [state for state, _ in run["tests"].values()]
    return run["ended"] and TARGET in run["tests"] and len(states) == 3 and all(state in ("passed", "failed") for state in states)


def order(pairs, lead):
    other = "base" if lead == "head" else "head"
    return [name for i in range(pairs) for name in ((lead, other) if i % 2 == 0 else (other, lead))]


def clone(name, url, sha):
    root = pathlib.Path(f"source-{name}").resolve()
    subprocess.run(["git", "clone", "--quiet", "--filter=blob:none", "--no-checkout", url, str(root)], check=True)
    subprocess.run(["git", "fetch", "--quiet", "origin", sha], cwd=root, check=True)
    subprocess.run(["git", "checkout", "--quiet", "--detach", sha], cwd=root, check=True)
    return root


def stop(process):
    if process.poll() is None:
        process.send_signal(signal.SIGINT)
        try:
            process.wait(20)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
    subprocess.run(["pkill", "-KILL", "-x", "xctest"])


def run(root, log, pattern):
    with open(log, "w") as stream:
        process = subprocess.Popen(["swift", "test", "--skip-build", "--filter", pattern], cwd=root, stdout=stream, stderr=subprocess.STDOUT)
        began = time.time()
        while process.poll() is None and time.time() - began < 900:
            if ENDED.search(log.read_text(errors="replace")):
                break
            time.sleep(1)
        stop(process)
    return parse(log.read_text(errors="replace"))


def main():
    out = pathlib.Path("out").resolve()
    out.mkdir(exist_ok=True)
    lead, pairs = os.environ["LEAD"], int(os.environ["PAIRS"])
    shas = {"head": os.environ["HEAD_SHA"], "base": os.environ["BASE_SHA"]}
    urls = {"head": f"https://github.com/{os.environ['REPO']}.git", "base": f"https://github.com/{os.environ['UPSTREAM']}.git"}
    roots = {}
    for name in order(1, lead) if pairs else [lead]:
        roots[name] = clone(name, urls[name], shas[name])
        with open(out / f"build-{name}.log", "w") as stream:
            subprocess.run(["swift", "build", "--build-tests"], cwd=roots[name], stdout=stream, stderr=subprocess.STDOUT, check=True)
    runs = []
    for i, name in enumerate(order(pairs, lead) if pairs else [lead]):
        began = time.time()
        found = run(roots[name], out / f"run-{i:02}-{name}.log", os.environ["FILTER"])
        runs.append({"index": i, "commit": name, "sha": shas[name], "cold": pairs == 0, "seconds": round(time.time() - began), "load": os.getloadavg()[0], **found})
        print(json.dumps(runs[-1]), flush=True)
        (out / "runs.json").write_text(json.dumps(runs, indent=1) + "\n")
    if not all(counted(run) for run in runs):
        raise SystemExit("repeat: a run skipped or did not finish a test of the class, the counts are not equal")


if __name__ == "__main__":
    main()
