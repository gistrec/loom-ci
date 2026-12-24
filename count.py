import concurrent.futures
import hashlib
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys

SHA = re.compile(r"[0-9a-f]{40}")
SOURCES = ("TelegramMessenger/Loom", "gistrec/Loom")
DATA = re.compile(r"((?:TelegramMessenger|gistrec)/[\w.-]+)/([0-9a-f]{40})/([\w./+-]+)")
TARGET = "CountDriver"
HERE = pathlib.Path(__file__).resolve().parent
WORK = HERE / "work"
OUT = HERE / "out"
OLD = 1_600_000_000
TOP = 15
HEAP_START = 0x200000000  # Swift 6.4 takes a heap address up to Int32.max for the UTF-16 length of a string. This is the most Valgrind allows.
WRAPPERS = re.compile(r"\$s11CountDriver|main$|_start$|\(below main\)|__libc_start|0x")


def run(command, cwd=None, env=None, stdin=None):
    done = subprocess.run(command, cwd=cwd, env=env, input=stdin, text=True, errors="replace", stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if done.returncode:
        raise SystemExit(f"count: {' '.join(map(str, command))} exited {done.returncode}\n{done.stdout[-3000:]}{done.stderr[:1500]}\n…\n{done.stderr[-1500:]}")
    return done.stdout


def driver_source(name):
    if not re.fullmatch(r"[\w-]+", name):
        raise SystemExit("count: bad driver name")
    folder = HERE / "drivers" / name
    sources = sorted(folder.glob("*.swift"))
    if len(sources) != 1:
        raise SystemExit(f"count: drivers/{name} needs exactly one Swift file, found {len(sources)}")
    return folder, sources[0]


def imported_targets(source):
    return sorted(set(re.findall(r"^\s*(?:@testable\s+)?import\s+(Loom\w*)", source, re.M)))


def manifest_with_driver(manifest, targets):
    names = ", ".join(f'"{name}"' for name in targets)
    return f'{manifest}\npackage.targets.append(.executableTarget(name: "{TARGET}", dependencies: [{names}]))\n'


def cache_key(sha, targets, testable, image):
    text = json.dumps([targets, testable, image])
    return f"count-1-{sha}-{hashlib.sha256(text.encode()).hexdigest()[:12]}"


def parse_callgrind(lines):
    """Read one callgrind file. Returns the total, the cost of each function alone, and the cost of the calls between functions."""
    names, alone, calls = {}, {}, {}
    total = current = callee = None
    in_call = False

    def name(text):
        number, _, rest = text.partition(")")
        if rest:
            names[number] = re.sub(r"'\d+$", "", rest.strip())
        return names[number]

    for line in lines:
        if line.startswith("fn="):
            current = name(line[3:].rstrip("\n"))
        elif line.startswith("cfn="):
            callee = name(line[4:].rstrip("\n"))
        elif line.startswith("calls="):
            in_call = True
        elif line.startswith(("totals:", "summary:")):
            total = int(line.split()[1])
        elif line[:1] in "0123456789+-*" and line.strip():
            fields = line.split()
            cost = int(fields[1]) if len(fields) > 1 else 0
            if in_call:
                calls[current, callee] = calls.get((current, callee), 0) + cost
                in_call = False
            else:
                alone[current] = alone.get(current, 0) + cost
    if total is None:
        raise SystemExit("count: callgrind wrote no total")
    return total, alone, calls


def subtract(more, less):
    return {key: more.get(key, 0) - less.get(key, 0) for key in more.keys() | less.keys()}


def inclusive(alone, calls):
    result = dict(alone)
    for (caller, callee), cost in calls.items():
        if caller != callee:
            result[caller] = result.get(caller, 0) + cost
    return result


def recursive(function, calls):
    """Whether the function reaches itself through another function, which counts its cost more than once."""
    followers = {}
    for caller, callee in calls:
        if caller != callee:
            followers.setdefault(caller, []).append(callee)
    seen, queue = set(), list(followers.get(function, []))
    while queue:
        item = queue.pop()
        if item == function:
            return True
        if item not in seen:
            seen.add(item)
            queue += followers.get(item, [])
    return False


def entered(members, calls):
    """The cost of a group of functions: every call into the group from outside it."""
    return sum(cost for (caller, callee), cost in calls.items() if callee in members and caller not in members)


def percent(before, after):
    return (after - before) / before * 100 if before else 0.0


def inputs():
    values = {name: os.environ.get(name, "") for name in ("REPO", "HEAD_SHA", "UPSTREAM", "BASE_SHA", "FILTER", "DRIVER", "IMAGE")}
    if (values["UPSTREAM"], values["REPO"]) != SOURCES or not SHA.fullmatch(values["HEAD_SHA"]) or not SHA.fullmatch(values["BASE_SHA"]) or not values["FILTER"]:
        raise SystemExit("count: bad repo, upstream, sha or filter")
    return values


def fetch(sha):
    root = WORK / sha
    root.mkdir(parents=True, exist_ok=True)
    run(["git", "init", "--quiet"], cwd=root)
    for repo in SOURCES:
        done = subprocess.run(["git", "fetch", "--quiet", "--depth", "1", f"https://github.com/{repo}.git", sha], cwd=root)
        if done.returncode == 0:
            break
    else:
        raise SystemExit(f"count: {sha} is in neither repository")
    run(["git", "checkout", "--quiet", "--force", "--detach", sha], cwd=root)
    if run(["git", "rev-parse", "HEAD"], cwd=root).strip() != sha:
        raise SystemExit(f"count: {sha} did not resolve to itself")
    return root


def fetch_data(line, data):
    """Copy one file or folder of a public repository to its last name in the working folder of the driver."""
    match = DATA.fullmatch(line)
    if not match or ".." in line:
        raise SystemExit(f"count: bad line in files.txt: {line}")
    repo, sha, path = match[1], match[2], match[3].rstrip("/")
    root = WORK / "files" / repo / sha
    if not root.exists():
        root.mkdir(parents=True)
        run(["git", "init", "--quiet"], cwd=root)
        run(["git", "remote", "add", "origin", f"https://github.com/{repo}.git"], cwd=root)
        run(["git", "fetch", "--quiet", "--depth", "1", "--filter=blob:none", "origin", sha], cwd=root)
    run(["git", "checkout", "--quiet", sha, "--", path], cwd=root)
    target = data / path.rsplit("/", 1)[-1]
    if target.exists():
        raise SystemExit(f"count: two lines in files.txt give {target.name}")
    (root / path).rename(target)


def prepare():
    values = inputs()
    folder, source = driver_source(values["DRIVER"])
    text = source.read_text()
    targets, testable = imported_targets(text), "@testable" in text
    if not targets:
        raise SystemExit("count: the driver imports no Loom module")
    for sha in {values["BASE_SHA"], values["HEAD_SHA"]}:
        root = fetch(sha)
        manifest = root / "Package.swift"
        manifest.write_text(manifest_with_driver(manifest.read_text(), targets))
        for path in run(["git", "ls-files", "-z"], cwd=root).split("\0"):
            if path and not (root / path).is_symlink():
                os.utime(root / path, (OLD, OLD))
        target = root / "Sources" / TARGET
        target.mkdir()
        shutil.copyfile(source, target / "main.swift")
        shutil.copyfile(HERE / "drivers/Harness.swift", target / "Harness.swift")
    data = WORK / "data"
    data.mkdir()
    for path in folder.iterdir():
        if path.name == "files.txt":
            for line in path.read_text().split():
                fetch_data(line, data)
        elif path.is_file() and path.name != "watch.txt" and path != source:
            shutil.copyfile(path, data / path.name)
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        for side in ("base", "head"):
            print(f"{side}={cache_key(values[side.upper() + '_SHA'], targets, testable, values['IMAGE'])}", file=output)


def build():
    values = inputs()
    _, source = driver_source(values["DRIVER"])
    flags = ["-Xswiftc", "-enable-testing"] if "@testable" in source.read_text() else []
    OUT.mkdir(exist_ok=True)

    def one(sha):
        root = WORK / sha
        (root / ".build/release" / TARGET).unlink(missing_ok=True)
        with open(OUT / f"build-{sha[:8]}.log", "w") as log:
            code = subprocess.run(["swift", "build", "-c", "release", "--product", TARGET, *flags], cwd=root, stdout=log, stderr=subprocess.STDOUT).returncode
        return sha, code

    with concurrent.futures.ThreadPoolExecutor() as pool:
        for sha, code in list(pool.map(one, {values["BASE_SHA"], values["HEAD_SHA"]})):
            log = (OUT / f"build-{sha[:8]}.log").read_text(errors="replace")
            print(f"{sha}: exit {code}\n{log[-1500:] if not code else log[-8000:]}")
            if code:
                raise SystemExit("count: the build failed")


def measure():
    values = inputs()
    folder, _ = driver_source(values["DRIVER"])
    watched = (folder / "watch.txt").read_text().splitlines() if (folder / "watch.txt").exists() else []
    shas = {"base": values["BASE_SHA"], "head": values["HEAD_SHA"]}
    binaries = {side: WORK / sha / ".build/release" / TARGET for side, sha in shas.items()}
    environment = {"PATH": os.environ["PATH"], "SWIFT_DETERMINISTIC_HASHING": "1", "LC_ALL": "C.UTF-8"}

    def start(side, *arguments, tool=()):
        return run([*tool, str(binaries[side]), *map(str, arguments)], cwd=WORK / "data", env=environment)

    listed = start("base", "list")
    if listed != start("head", "list"):
        raise SystemExit("count: base and head list different workloads")
    workloads = {name: int(times) for name, times in (line.split("\t") for line in listed.splitlines()) if re.search(values["FILTER"], name)}
    if not workloads or min(workloads.values()) < 1:
        raise SystemExit("count: no workload matches, or one has no iterations")

    def callgrind(task):
        side, name, times = task
        file = WORK / f"callgrind.{side}.{list(workloads).index(name)}.{times}"
        start(side, "run", name, times, tool=["valgrind", "--quiet", "--tool=callgrind", "--dump-line=no", "--demangle=no", f"--aspace-minaddr={HEAP_START:#x}", f"--callgrind-out-file={file}"])
        with open(file, errors="replace") as lines:
            return parse_callgrind(lines)

    failed = {}

    def kept(work):
        def one(task):
            try:
                return work(task)
            except SystemExit as error:
                failed.setdefault(task[1], str(error))
        return one

    sides = list(shas) if shas["base"] != shas["head"] else ["base"]
    tasks = [(side, name, times) for name, iterations in workloads.items() for side in sides for times in (0, 1, iterations + 1)]
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        counted = dict(zip(tasks, pool.map(kept(callgrind), tasks)))
        hashes = dict(zip(tasks, pool.map(kept(lambda task: start(task[0], "hash", task[1], workloads[task[1]] + 1).strip() if task[2] == 1 else None), tasks)))
    if len(sides) == 1:
        for found in counted, hashes:
            found.update({("head", *task[1:]): value for task, value in list(found.items())})
    for name, message in failed.items():
        print(f"FAILED {name}\n{message}\n")
        del workloads[name]

    result = {"base": shas["base"], "head": shas["head"], "driver": values["DRIVER"], "swift": run(["swift", "--version"]).splitlines()[0], "valgrind": run(["valgrind", "--version"]).strip(), "workloads": {}}
    graph = {}
    for name, iterations in workloads.items():
        entry = {"iterations": iterations}
        costs = {}
        for side in shas:
            zero, one, many = (counted[side, name, times] for times in (0, 1, iterations + 1))
            entry[side] = {"instructions": round((many[0] - one[0]) / iterations), "first": one[0] - zero[0], "hash": hashes[side, name, 1]}
            alone, calls = subtract(many[1], one[1]), subtract(many[2], one[2])
            costs[side] = (alone, inclusive(alone, calls), calls)
        entry["same_output"] = entry["base"]["hash"] == entry["head"]["hash"]
        entry["percent"] = round(percent(entry["base"]["instructions"], entry["head"]["instructions"]), 2)
        entry["first_percent"] = round(percent(entry["base"]["first"], entry["head"]["first"]), 2)
        alone, whole, calls = costs["base"]
        order = [function for function in sorted(whole, key=whole.get, reverse=True) if not WRAPPERS.match(function)][:TOP]
        floor = entry["base"]["instructions"] * iterations / 5000
        graph[name] = {"instructions": entry["base"]["instructions"], "alone": {function: round(cost / iterations) for function, cost in alone.items() if cost > floor},
                       "calls": [[caller, callee, round(cost / iterations)] for (caller, callee), cost in calls.items() if cost > floor]}
        entry["top"] = [{"function": function, "inclusive": round(whole[function] / iterations), "self": round(alone.get(function, 0) / iterations),
                         "head_inclusive": round(costs["head"][1][function] / iterations) if function in costs["head"][1] else None, "recursive": recursive(function, calls)} for function in order]
        entry["watched"] = []
        plain = {side: dict(zip(costs[side][1], demangled(costs[side][1]))) for side in shas} if watched else {}
        for pattern in watched:
            groups = {side: {function for function, text in plain[side].items() if re.search(pattern, text)} for side in shas}
            entry["watched"].append({"pattern": pattern, "functions": sorted({plain["base"][function] for function in groups["base"]}),
                                     **{side: round(entered(groups[side], costs[side][2]) / iterations) for side in shas}})
        result["workloads"][name] = entry
    symbols = sorted({function for one in graph.values() for function in one["alone"]} | {function for one in graph.values() for call in one["calls"] for function in call[:2]})
    (OUT / "graph.json").write_text(json.dumps({"names": dict(zip(symbols, demangled(symbols))), "workloads": graph}))
    demangle(result)
    (OUT / "result.json").write_text(json.dumps(result, indent=1) + "\n")
    text = report(result)
    (OUT / "report.md").write_text(text)
    print(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
            summary.write(text)
    different = [name for name, entry in result["workloads"].items() if not entry["same_output"]]
    if failed:
        raise SystemExit(f"count: {len(failed)} workloads failed: {', '.join(failed)}")
    if different:
        raise SystemExit(f"count: the output differs: {', '.join(different)}")


def demangled(names):
    return run(["swift", "demangle", "--simplified"], stdin="\n".join(names) + "\n").splitlines()


def demangle(result):
    rows = [row for entry in result["workloads"].values() for row in entry["top"]]
    for row, name in zip(rows, demangled([row["function"] for row in rows])):
        row["function"] = name


def report(result):
    lines = [f"Driver `{result['driver']}`, base {result['base'][:8]}, head {result['head'][:8]}, {result['swift']}, {result['valgrind']}", "",
             "Instructions for one operation. The first operation is counted apart from the rest.", "",
             "| Workload | Base | Head | | First, base | First, head | | Output | Hash |", "|---|---:|---:|---:|---:|---:|---:|---|---|"]
    for name, entry in result["workloads"].items():
        base, head = entry["base"], entry["head"]
        lines.append(f"| {name} | {base['instructions']:,} | {head['instructions']:,} | {entry['percent']:+.2f} % | {base['first']:,} | {head['first']:,} | {entry['first_percent']:+.2f} % "
                     f"| {'same' if entry['same_output'] else 'DIFFERENT'} | {base['hash']} |")
    for name, entry in result["workloads"].items():
        total = entry["base"]["instructions"] or 1
        lines += ["", f"### {name}: top functions of the base", "", "| Inclusive | Self | Inclusive on head | Function |", "|---:|---:|---:|---|"]
        for row in entry["top"]:
            mark = "≤ " if row["recursive"] else ""
            share = min(row["inclusive"] / total * 100, 100) if row["recursive"] else row["inclusive"] / total * 100
            function = row["function"].replace("|", "\\|")
            lines.append(f"| {mark}{share:.1f} % | {row['self'] / total * 100:.1f} % | {'gone' if row['head_inclusive'] is None else format(row['head_inclusive'], ',')} | `{function[:220]}` |")
        if entry["watched"]:
            lines += ["", "| Watched | Share of base | Base | Head | Functions found |", "|---|---:|---:|---:|---:|"]
        for row in entry["watched"]:
            pattern = row["pattern"].replace("|", "\\|")
            lines.append(f"| `{pattern}` | {row['base'] / total * 100:.2f} % | {row['base']:,} | {row['head']:,} | {len(row['functions'])} |")
    lines += ["", "≤ marks a function that calls itself through others: its inclusive cost is an upper bound."]
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    {"prepare": prepare, "build": build, "measure": measure}[sys.argv[1]]()
