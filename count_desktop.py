import concurrent.futures
import gzip
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import time

import count

ROOT = count.WORK / "loom"
DESKTOP = ROOT / "Devkit/desktop"
REPEATS = 2
TOP = 25
LIMIT = 1.0
MAIN = 1
RUN_LIMIT = 50 * 60


def inputs():
    values = {name: os.environ.get(name, "") for name in ("BASE_SHA", "HEAD_SHA", "SCENES", "FRAMES")}
    scenes = [scene for scene in re.split(r"[\s,]+", values["SCENES"]) if scene]
    if not count.SHA.fullmatch(values["BASE_SHA"]) or not count.SHA.fullmatch(values["HEAD_SHA"]):
        raise SystemExit("count: base and head must be full commit hashes")
    if not scenes or not all(re.fullmatch(r"[a-z0-9-]+", scene) for scene in scenes) or len(set(scenes)) != len(scenes):
        raise SystemExit("count: bad list of scenes")
    if not re.fullmatch(r"[1-9]\d{0,3}", values["FRAMES"]):
        raise SystemExit("count: bad number of frames")
    return {"base": values["BASE_SHA"], "head": values["HEAD_SHA"]}, scenes, int(values["FRAMES"])


def package(sha):
    return count.WORK / "packages" / sha


def fetch():
    shas, _, _ = inputs()
    ROOT.mkdir(parents=True)
    count.run(["git", "init", "--quiet"], cwd=ROOT)
    for sha in sorted(set(shas.values())):
        for repo in count.SOURCES:
            if subprocess.run(["git", "fetch", "--quiet", "--depth", "1", f"https://github.com/{repo}.git", sha], cwd=ROOT).returncode == 0:
                break
        else:
            raise SystemExit(f"count: {sha} is in neither repository")
    count.run(["git", "checkout", "--quiet", "--detach", shas["base"]], cwd=ROOT)


def build():
    """Both commits are built in one folder, so that paths inside the programs are equal and the second build only repeats what changed."""
    shas, _, _ = inputs()
    count.OUT.mkdir(exist_ok=True)
    for sha in dict.fromkeys(shas.values()):
        if (package(sha) / "LoomDesktop").exists():
            print(f"{sha}: cached")
            continue
        count.run(["git", "checkout", "--quiet", "--force", "--detach", sha], cwd=ROOT)
        began = time.monotonic()
        path = count.OUT / f"build-{sha[:8]}.log"
        with open(path, "w") as log:
            code = subprocess.run(["./package.sh"], cwd=DESKTOP, stdout=log, stderr=subprocess.STDOUT).returncode
        print(f"{sha}: exit {code} after {time.monotonic() - began:.0f} s\n{path.read_text(errors='replace')[-8000 if code else -1500:]}", flush=True)
        if code:
            raise SystemExit("count: the build failed")
        bench = (DESKTOP / "Sources/LoomDesktop/Bench.swift").read_text()
        warm_up = re.search(r"static let warmUp = (\d+)", bench)
        if not warm_up or "Double(index + Self.warmUp) / 120" not in bench:
            raise SystemExit("count: Bench.swift keeps its time in another way, desktop_frames.c needs an update")
        shutil.copytree(DESKTOP / "dist/LoomDesktop", package(sha))
        (package(sha) / "warm-up").write_text(warm_up[1])


def play(task):
    """Play one scene and return the profile of the main thread and the instructions of the whole process."""
    number, sha, scene, frames, name = task
    folder = count.WORK / "runs" / name
    for part in ("tmp", "home", "run"):
        (folder / part).mkdir(parents=True)
    (folder / "run").chmod(0o700)
    environment = {"PATH": os.environ["PATH"], "HOME": str(folder / "home"), "TMPDIR": str(folder / "tmp"), "XDG_RUNTIME_DIR": str(folder / "run"), "LC_ALL": "C.UTF-8",
                   "SWIFT_DETERMINISTIC_HASHING": "1", "MESA_SHADER_CACHE_DISABLE": "true"}
    command = ["xvfb-run", "-n", str(100 + number), "-e", str(folder / "xvfb.log"), "-s", "-screen 0 1920x1440x24",
               "env", f"LD_PRELOAD={count.WORK / 'desktop_frames.so'}", f"LOOM_COUNT_FILE={folder / 'frames'}", f"LOOM_COUNT_FRAMES={frames}", f"LOOM_COUNT_WARM_UP={(package(sha) / 'warm-up').read_text()}",
               "valgrind", "--tool=callgrind", "--separate-threads=yes", "--dump-line=no", "--demangle=no", f"--aspace-minaddr={count.HEAP_START:#x}", f"--callgrind-out-file={folder / 'callgrind'}",
               "./LoomDesktop", "--bench", scene, "--frames", str(frames), "--json", str(folder / "report.json")]
    began = time.monotonic()
    log = count.OUT / f"{name}.log"
    with open(log, "w") as output:
        try:
            code = subprocess.run(command, cwd=package(sha), env=environment, stdout=output, stderr=subprocess.STDOUT, timeout=RUN_LIMIT).returncode
        except subprocess.TimeoutExpired:
            code = "none, it ran out of time"
    print(f"{name}: exit {code} after {time.monotonic() - began:.0f} s", flush=True)
    dumps = {int(path.name.rsplit("-", 1)[1]): path for path in folder.glob("callgrind.1-*")}
    if code or not (folder / "frames").exists() or MAIN not in dumps:
        found = ", ".join(sorted(path.name for path in folder.iterdir()))
        raise SystemExit(f"count: {name} gave no profile, files: {found}\n{log.read_text(errors='replace')[-5000:]}")
    first, last = map(int, (folder / "frames").read_text().split())
    if (first, last) != (0, frames - 1):
        raise SystemExit(f"count: {name} counted the frames {first} to {last}")
    whole = 0
    for thread, path in dumps.items():
        with open(path, errors="replace") as lines:
            profile = count.parse_callgrind(lines)
        whole += profile[0]
        if thread == MAIN:
            main = profile
            if name.endswith("-1"):
                (count.OUT / f"{name}.callgrind.gz").write_bytes(gzip.compress(path.read_bytes()))
    return main, whole


def plain_names(names):
    names = list(names)
    text = "\n".join(re.sub(r"\.llvm\.\d+$", "", name) for name in names) + "\n"
    for command in (["swift", "demangle", "--simplified"], ["c++filt"]):
        text = count.run(command, stdin=text)
    return dict(zip(names, (re.sub(r"::h[0-9a-f]{16}$|\[[0-9a-f]{12,16}\]", "", name) for name in text.splitlines()), strict=True))


def renamed(profile, names):
    """The hashes in the names of Rust functions change with the version of a crate. Functions with one plain name are added up."""
    _, alone, calls = profile
    merged, between = {}, {}
    for name, cost in alone.items():
        merged[names[name]] = merged.get(names[name], 0) + cost
    for (caller, callee), cost in calls.items():
        pair = names[caller], names[callee]
        between[pair] = between.get(pair, 0) + cost
    return merged, between


def mean(values):
    return sum(values) / len(values)


def spread(values):
    return (max(values) - min(values)) / mean(values) * 100


def compare(runs, frames):
    """Compare the runs of one scene: {side: [(main, whole)]}."""
    entry, costs = {}, {}
    for side, played in runs.items():
        main, whole = [run[0][0] / frames for run in played], [run[1] / frames for run in played]
        entry[side] = {"main": round(mean(main)), "main_runs": [round(value) for value in main], "main_spread": round(spread(main), 3),
                       "process": round(mean(whole)), "process_runs": [round(value) for value in whole], "process_spread": round(spread(whole), 3)}
        profile = played[0][0]
        alone, calls = renamed(profile, plain_names(profile[1].keys() | {name for pair in profile[2] for name in pair}))
        costs[side] = {"self": alone, "inclusive": count.inclusive(alone, calls), "calls": calls}
    entry["main_percent"] = round(count.percent(entry["base"]["main"], entry["head"]["main"]), 2)
    entry["process_percent"] = round(count.percent(entry["base"]["process"], entry["head"]["process"]), 2)
    entry["noise"] = max(entry[side]["main_spread"] for side in runs)
    entry["repeatable"] = entry["noise"] <= LIMIT
    for kind in ("self", "inclusive"):
        base, head = costs["base"][kind], costs["head"][kind]
        callers = {name for side in runs for name, cost in costs[side][kind].items() if kind == "inclusive" and cost > 0.98 * runs[side][0][0][0]}
        top = {name for side in (base, head) for name in sorted(side.keys() - callers, key=side.get, reverse=True)[:TOP]}
        entry[kind] = [{"function": name, "base": round(base.get(name, 0) / frames), "head": round(head.get(name, 0) / frames),
                        "recursive": kind == "inclusive" and any(count.recursive(name, costs[side]["calls"]) for side in costs)}
                       for name in sorted(top, key=lambda name: max(base.get(name, 0), head.get(name, 0)), reverse=True)]
    return entry


def processor():
    found = re.search(r"^model name\s*:\s*(.+)$", pathlib.Path("/proc/cpuinfo").read_text(), re.M)
    return found[1] if found else "unknown"


def measure():
    shas, scenes, frames = inputs()
    count.OUT.mkdir(exist_ok=True)
    count.run(["clang", "-O2", "-Wall", "-Werror", "-shared", "-fPIC", "-o", str(count.WORK / "desktop_frames.so"), str(count.HERE / "desktop_frames.c")])
    tasks = [(scene, side, repeat) for scene in scenes for repeat in range(REPEATS) for side in shas]
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        played = dict(zip(tasks, pool.map(play, [(number, shas[side], scene, frames, f"{scene}-{side}-{repeat + 1}") for number, (scene, side, repeat) in enumerate(tasks)])))
    result = {**shas, "frames": frames, "processor": processor(), "swift": count.run(["swift", "--version"]).splitlines()[0], "valgrind": count.run(["valgrind", "--version"]).strip(),
              "scenes": {scene: compare({side: [played[scene, side, repeat] for repeat in range(REPEATS)] for side in shas}, frames) for scene in scenes}}
    (count.OUT / "result.json").write_text(json.dumps(result, indent=1) + "\n")
    text = report(result)
    (count.OUT / "report.md").write_text(text)
    print(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
            summary.write(text)
    noisy = [scene for scene, entry in result["scenes"].items() if not entry["repeatable"]]
    if noisy:
        raise SystemExit(f"count: the main thread differs by more than {LIMIT} % between runs of one build: {', '.join(noisy)}")


def report(result):
    def millions(value):
        return f"{value / 1e6:.3f}"

    lines = [f"LoomDesktop, base {result['base'][:8]}, head {result['head'][:8]}, {result['frames']} frames, {result['swift']}, {result['valgrind']}, {result['processor']}", "",
             f"Million instructions for one frame, mean of {REPEATS} runs. Noise is the largest difference between runs of one build. A smaller change says nothing.", "",
             "| Scene | Main thread, base | Head | | Noise | Whole process, base | Head | | Noise |", "|---|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for scene, entry in result["scenes"].items():
        base, head = entry["base"], entry["head"]
        lines.append(f"| {scene} | {millions(base['main'])} | {millions(head['main'])} | {entry['main_percent']:+.2f} % | {entry['noise']:.2f} %{'' if entry['repeatable'] else ' TOO HIGH'} "
                     f"| {millions(base['process'])} | {millions(head['process'])} | {entry['process_percent']:+.2f} % | {max(base['process_spread'], head['process_spread']):.2f} % |")
    for scene, entry in result["scenes"].items():
        for kind, title in (("self", "own instructions"), ("inclusive", "with the functions they call, without those above 98 %")):
            lines += ["", f"### {scene}: top functions of the main thread, {title}", "", "| Base | Share | Head | Function |", "|---:|---:|---:|---|"]
            for row in entry[kind]:
                name = row["function"].replace("|", "\\|")
                lines.append(f"| {'≤ ' if row['recursive'] else ''}{row['base']:,} | {row['base'] / entry['base']['main'] * 100:.1f} % | {row['head']:,} | `{name[:220]}` |")
    lines += ["", "≤ marks a function that calls itself through others: its cost with the functions it calls is an upper bound."]
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    {"fetch": fetch, "build": build, "measure": measure}[sys.argv[1]]()
