#!/usr/bin/env python3
"""Profile LoomLayoutBench scenes of one commit, or compare two commits.

  scenes.py build                build PROFILE_SHA (and AGAINST_SHA), write bench.tar and the matrix of scene groups
  scenes.py measure              run the scenes of GROUP from bench.tar, write out/
  scenes.py report FOLDER [N]    frame times and the N hottest functions per scene of downloaded results
  scenes.py under FOLDER SCENE NAME [N]    what runs below the function

The numbers only choose ideas. A hosted runner is a virtual machine: it reports 0 instructions and draws at scale 1,
so two commits are compared by time, in pairs of processes that follow each other.
"""
import collections
import hashlib
import json
import os
import pathlib
import re
import resource
import shutil
import statistics
import subprocess
import sys
import tarfile
import time

SHA = re.compile(r"[0-9a-f]{40}")
NAME = re.compile(r"[a-z0-9-]+")
REMOTES = ["https://github.com/TelegramMessenger/Loom.git", "https://github.com/gistrec/Loom.git"]
GROUPS = 5
IDLE = {"mach_msg2_trap", "mach_msg_trap", "__workq_kernreturn", "__psynch_cvwait", "__psynch_mutexwait", "semaphore_wait_trap", "semaphore_timedwait_trap", "__ulock_wait", "__ulock_wait2",
        "kevent_id", "kevent64", "kevent", "__select", "start_wqthread", "thread_start", "_pthread_wqthread", "swtch_pri", "__semwait_signal", "poll", "__sigsuspend"}
LINE = re.compile(r"^    ([ +!:|]*)(\d+) (.*)$")


def run(command, **named):
    return subprocess.run(command, check=True, text=True, **named)


def commits():
    result = {"head": os.environ["PROFILE_SHA"]}
    if os.environ.get("AGAINST_SHA"):
        result["base"] = os.environ["AGAINST_SHA"]
    for sha in result.values():
        if not SHA.fullmatch(sha):
            raise SystemExit(f"scenes: {sha!r} is not a full commit hash")
    return result


def fetch(root, sha):
    for remote in REMOTES:
        if subprocess.run(["git", "fetch", "--quiet", "--depth", "1", remote, sha], cwd=root).returncode == 0:
            run(["git", "checkout", "--quiet", "--force", "--detach", sha], cwd=root)
            return
    raise SystemExit(f"scenes: no fork has {sha}")


def build():
    root = pathlib.Path("source").resolve()
    run(["git", "init", "--quiet", str(root)])
    out = pathlib.Path("bench").resolve()
    command = ["swift", "build", "-c", "release", "--scratch-path", ".build/bench", "--product", "LoomLayoutBench"]
    environment = {**os.environ, "LOOM_BENCH": "1"}
    for label, sha in commits().items():
        fetch(root, sha)
        start = time.time()
        run(command, cwd=root, env=environment)
        print(f"{label} {sha} built in {time.time() - start:.0f} s", flush=True)
        products = pathlib.Path(run([*command, "--show-bin-path"], cwd=root, env=environment, stdout=subprocess.PIPE).stdout.strip().splitlines()[-1])
        folder = out / label
        folder.mkdir(parents=True)
        shutil.copy2(products / "LoomLayoutBench", folder)
        for path in products.iterdir():
            if path.suffix in (".bundle", ".framework"):
                shutil.copytree(path, folder / path.name, symlinks=True)
            elif path.suffix == ".dylib":
                shutil.copy2(path, folder)
    with tarfile.open("bench.tar", "w") as archive:
        archive.add(out, "bench")
    known = sorted(json.loads((root / "tools/arena/benches.json").read_text())["benches"])
    chosen = known if os.environ["SCENES"] == "all" else os.environ["SCENES"].split(",")
    if unknown := set(chosen) - set(known):
        raise SystemExit(f"scenes: no scene {', '.join(sorted(unknown))}")
    groups = [",".join(chosen[i::GROUPS]) for i in range(GROUPS) if chosen[i::GROUPS]]
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        output.write(f"groups={json.dumps(groups)}\n")


def machine(out):
    commands = [["sw_vers"], ["sysctl", "machdep.cpu.brand_string", "hw.ncpu", "hw.memsize", "kern.hv_vmm_present"], ["launchctl", "managername"],
                ["pgrep", "-lx", "WindowServer"], ["system_profiler", "SPDisplaysDataType"], ["uptime"]]
    with open(out / "machine.txt", "w") as log:
        for command in commands:
            log.write("$ " + " ".join(command) + "\n")
            log.flush()
            subprocess.run(command, stdout=log, stderr=subprocess.STDOUT)
    print((out / "machine.txt").read_text(), flush=True)


def settle():
    """A fresh runner is busy with its own start for a few minutes."""
    limit = time.time() + 300
    while os.getloadavg()[0] > 4 and time.time() < limit:
        time.sleep(10)
    print(f"load {os.getloadavg()[0]:.1f}", flush=True)


def children():
    usage = resource.getrusage(resource.RUSAGE_CHILDREN)
    return usage.ru_utime + usage.ru_stime


def count(binary, scene, runs, path, log, extra=()):
    before = children()
    done = subprocess.run([str(binary), "--backend", "ca", "--scenario", scene, "--unpaced", "--runs", str(runs), "--json", str(path), *extra], stdout=log, stderr=subprocess.STDOUT, timeout=600)
    if done.returncode or not path.exists():
        print(f"{scene}: the bench exited {done.returncode}", flush=True)
        return False
    path.with_suffix(".cpu").write_text(f"{children() - before:.3f}\n")
    return True


def sample(binary, scene, path, log):
    process = subprocess.Popen([str(binary), "--child", "--backend", "ca", "--scenario", scene, "--loop", "24", "--unpaced"], stdout=log, stderr=subprocess.STDOUT, env={**os.environ, "LOOM_BACKEND": "ca"})
    time.sleep(8)
    subprocess.run(["/usr/bin/sample", str(process.pid), "10", "-file", str(path)], stdout=log, stderr=subprocess.STDOUT)
    if process.wait(timeout=120):
        print(f"{scene}: the loop exited {process.returncode}", flush=True)


def measure():
    out = pathlib.Path("out").resolve()
    out.mkdir(exist_ok=True)
    machine(out)
    with tarfile.open("bench.tar") as archive:
        archive.extractall(".", filter="tar")
    settle()
    sides = commits()
    (out / "commits.json").write_text(json.dumps(sides) + "\n")
    binaries = {label: pathlib.Path("bench", label, "LoomLayoutBench").resolve() for label in sides}
    rounds = int(os.environ.get("ROUNDS") or 5)
    failed = []
    for scene in os.environ["GROUP"].split(","):
        if not NAME.fullmatch(scene):
            raise SystemExit("scenes: bad scene name")
        start = time.time()
        folder = out / scene
        folder.mkdir()
        good = True
        with open(folder / "bench.log", "w") as log:
            for number in range(rounds):
                order = list(sides) if number % 2 == 0 else list(sides)[::-1]
                for label in order:
                    good &= count(binaries[label], scene, 5 if len(sides) == 2 else 1, folder / f"{label}-{number}.json", log)
            for label in sides:
                if len(sides) == 2:
                    good &= count(binaries[label], scene, 1, folder / f"{label}-pictures.json", log, ["--snapshots", str(folder / f"{label}-pictures")])
                for number in range(1 if len(sides) == 2 else 2):
                    sample(binaries[label], scene, folder / f"{label}-{number}.sample", log)
        if not good:
            failed.append(scene)
        print(f"{scene}: {time.time() - start:.0f} s", flush=True)
    show(out, 0)
    if failed:
        raise SystemExit("scenes: failed " + ", ".join(failed))


def clean(name):
    name = re.sub(r"  \(in ([^)]*)\).*", r" «\1»", name)
    return name.replace(" «LoomLayoutBench»", "").strip()


def stacks(path):
    """Busy stacks with their own sample counts: the main thread inside a measured frame, and the other threads."""
    nodes, inside = [], False
    for line in open(path, errors="replace"):
        if line.startswith("Call graph:"):
            inside = True
        elif line.startswith("Total number in stack"):
            break
        elif inside and (match := LINE.match(line.rstrip("\n"))):
            nodes.append((len(match[1]), int(match[2]), clean(match[3])))
    parents, own, open_nodes = [], [node[1] for node in nodes], []
    for index, (depth, samples, _) in enumerate(nodes):
        while open_nodes and nodes[open_nodes[-1]][0] >= depth:
            open_nodes.pop()
        parents.append(open_nodes[-1] if open_nodes else -1)
        if open_nodes:
            own[open_nodes[-1]] -= samples
        open_nodes.append(index)
    result = []
    for index, samples in enumerate(own):
        if samples <= 0 or nodes[index][2].split(" «")[0] in IDLE:
            continue
        stack = []
        while index >= 0:
            stack.append(nodes[index][2])
            index = parents[index]
        stack.reverse()
        if ("main-thread" in stack[0] or "Main Thread" in stack[0]) and not any("measureFrame" in name for name in stack):
            continue
        result.append((samples, stack))
    return result


def measured(folder, label):
    """Per process: mean main-thread frame time and the instructions of a frame, medians over its runs, and its whole CPU time."""
    result = []
    for path in sorted(folder.glob(f"{label}-[0-9]*.json")):
        scenario = json.loads(path.read_text())["scenarios"].get(folder.name)
        if scenario:
            runs = scenario["perRun"]
            result.append({"frame ms": statistics.median(r["frameMs"] for r in runs), "M instructions": statistics.median(r["megaInstructions"] for r in runs),
                           "process CPU s": float(path.with_suffix(".cpu").read_text())})
    return result


def pictures(folder):
    sides = [{p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in (folder / f"{label}-pictures").glob("*.png")} for label in ("base", "head")]
    names = set(sides[0]) | set(sides[1])
    return f"{sum(sides[0].get(n) == sides[1].get(n) for n in names)} of {len(names)} pictures equal"


def show(root, top):
    for folder in sorted({p.parent for p in pathlib.Path(root).rglob("bench.log")}, key=lambda p: p.name):
        print(f"\n{folder.name}")
        sides = {label: values for label in ("base", "head") if (values := measured(folder, label))}
        for metric in ("frame ms", "M instructions", "process CPU s"):
            for label, values in sides.items():
                numbers = [v[metric] for v in values]
                middle = statistics.median(numbers)
                spread = (max(numbers) - min(numbers)) / middle * 100 if middle else 0
                print(f"  {metric}, {label}: {middle:.3f}, spread {spread:.0f}%: " + " ".join(f"{n:.3f}" for n in numbers))
            if len(sides) == 2 and all(v[metric] for v in sides["base"]):
                pairs = sorted((head[metric] / base[metric] - 1) * 100 for base, head in zip(sides["base"], sides["head"]))
                wins = sum(p < 0 for p in pairs)
                print(f"  {metric}, change: median {statistics.median(pairs):+.1f}%, head lower in {wins} of {len(pairs)} pairs: " + " ".join(f"{p:+.1f}" for p in pairs))
        if len(sides) == 2:
            print(f"  {pictures(folder)}")
        for path in sorted(folder.glob("*.sample")) if top else []:
            busy = stacks(path)
            total = sum(samples for samples, _ in busy)
            inclusive = collections.Counter()
            for samples, stack in busy:
                for name in set(stack):
                    inclusive[name] += samples
            print(f"  {path.name}: {total} busy samples")
            for name, samples in inclusive.most_common(top):
                print(f"    {100 * samples / total:5.1f} {name[:170]}")


def under(root, scene, name, top):
    for path in sorted(pathlib.Path(root).rglob(f"{scene}/*.sample")):
        busy = stacks(path)
        total, inside, below = sum(samples for samples, _ in busy), 0, collections.Counter()
        for samples, stack in busy:
            index = next((i for i, frame in enumerate(stack) if name in frame), None)
            if index is not None:
                inside += samples
                for frame in set(stack[index + 1:]):
                    below[frame] += samples
        print(f"{path.name}: {name} {100 * inside / total:.1f}% of {total}")
        for frame, samples in below.most_common(top):
            print(f"  {100 * samples / total:5.1f} {frame[:170]}")


if __name__ == "__main__":
    action, *rest = sys.argv[1:] or [""]
    if action == "build":
        build()
    elif action == "measure":
        measure()
    elif action == "report" and rest:
        show(rest[0], int(rest[1]) if len(rest) > 1 else 40)
    elif action == "under" and len(rest) >= 3:
        under(rest[0], rest[1], rest[2], int(rest[3]) if len(rest) > 3 else 25)
    else:
        raise SystemExit(__doc__)
