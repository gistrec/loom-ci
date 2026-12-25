"""Prove the speed-up of one function on two commits of Loom or telegram-macos.

`prepare`, `build` and `measure` run one driver against the base and the head: instructions by count.py, then random inputs, also on the mutant.
`tests` runs the test suite of the package on the base and on the head.
"""
import concurrent.futures
import json
import os
import pathlib
import platform
import re
import shutil
import signal
import subprocess
import sys

import check
import count

HTTPS = ["-c", "url.https://github.com/.insteadOf=git@github.com:"]
TELEGRAM = "gistrec/telegram-macos"
CHUNK = 60_000
REPEATS = 3
# Seconds for a part of a test target, for the rest of one class after a crash, and for one test alone.
LIMITS = (2400, 900, 600)
TIMED_OUT = 124
CRASH = re.compile(r"^.*\bFatal error\b.*|unexpected signal code \d+", re.M)
LINE = re.compile(r"([0-9a-f]{1,16}) (ok|error) ([0-9a-f]{1,16}) ([01])")


def inputs():
    values = {name: os.environ.get(name, "") for name in ("REPO", "UPSTREAM", "BASE_SHA", "HEAD_SHA", "MUTANT_SHA", "PACKAGE", "TESTS", "DRIVER", "SEEDS", "INPUTS")}
    if check.REPOS.get(values["REPO"]) != values["UPSTREAM"] or not all(count.SHA.fullmatch(values[key]) for key in ("BASE_SHA", "HEAD_SHA", "MUTANT_SHA")):
        raise SystemExit("compare: bad repo, upstream or sha")
    if not re.fullmatch(r"\w+" if values["REPO"] == TELEGRAM else "", values["PACKAGE"]):
        raise SystemExit("compare: telegram-macos needs a package, Loom has none")
    if not values["TESTS"] or not re.fullmatch(r"\d+ \d+", values["SEEDS"]) or not re.fullmatch(r"\d+", values["INPUTS"]):
        raise SystemExit("compare: bad tests, seeds or inputs")
    return values


def sides(values):
    return {side: values[f"{side.upper()}_SHA"] for side in ("base", "head", "mutant")}


def package_folder(values, sha):
    root = count.WORK / sha
    return root / "packages" / values["PACKAGE"] if values["PACKAGE"] else root


def fetch(values, sha):
    root = count.WORK / sha
    root.mkdir(parents=True)
    git = lambda *arguments: count.run(["git", *arguments], cwd=root)
    git("init", "--quiet")
    if values["PACKAGE"]:
        git("sparse-checkout", "set", "packages")
    for name, repo in (("upstream", values["UPSTREAM"]), ("fork", values["REPO"])):
        git("remote", "add", name, f"https://github.com/{repo}.git")
        if subprocess.run(["git", "fetch", "--quiet", "--depth", "1", "--filter=blob:none", name, sha], cwd=root).returncode == 0:
            break
    else:
        raise SystemExit(f"compare: {sha} is in neither repository")
    git("checkout", "--quiet", "--force", "--detach", sha)
    if git("rev-parse", "HEAD").strip() != sha:
        raise SystemExit(f"compare: {sha} did not resolve to itself")
    if values["PACKAGE"]:
        git(*HTTPS, "submodule", "update", "--init", "--depth", "1", "--", "packages/Loom")


def dependencies(manifest, source):
    """What the driver target depends on: targets of this package, and products of others that a target of it already uses."""
    products = {}
    for target in manifest["targets"]:
        for dependency in target["dependencies"]:
            if "product" in dependency:
                name, package = dependency["product"][:2]
                products[name] = f'.product(name: "{name}", package: "{package}")'
    names = {target["name"]: f'"{target["name"]}"' for target in manifest["targets"] if target["type"] == "regular"}
    imported = sorted(set(re.findall(r"^\s*(?:@testable\s+)?import\s+(\w+)", source, re.M)))
    return [{**products, **names}[name] for name in imported if name in products or name in names]


def prepare():
    values = inputs()
    folder, source = count.driver_source(values["DRIVER"])
    for sha in set(sides(values).values()):
        fetch(values, sha)
        place = package_folder(values, sha)
        needed = dependencies(json.loads(count.run(["swift", "package", "dump-package"], cwd=place)), source.read_text())
        if not needed:
            raise SystemExit("compare: the driver imports no module of the package")
        manifest = place / "Package.swift"
        manifest.write_text(f'{manifest.read_text()}\npackage.targets.append(.executableTarget(name: "{count.TARGET}", dependencies: [{", ".join(needed)}], path: "Sources/{count.TARGET}"))\n')
        target = place / "Sources" / count.TARGET
        target.mkdir()
        shutil.copyfile(source, target / "main.swift")
        for name in ("Harness.swift", "Compare.swift"):
            shutil.copyfile(count.HERE / "drivers" / name, target / name)
    data = count.WORK / "data"
    data.mkdir()
    for path in folder.iterdir():
        if path.name == "files.txt":
            for line in path.read_text().split():
                count.fetch_data(line, data)
        elif path.is_file() and path.name != "watch.txt" and path != source:
            shutil.copyfile(path, data / path.name)


def build():
    values = inputs()
    _, source = count.driver_source(values["DRIVER"])
    flags = ["-Xswiftc", "-enable-testing"] if "@testable" in source.read_text() else []
    count.OUT.mkdir(exist_ok=True)
    # The same commit on two sides is built once.
    for sha, side in {sha: side for side, sha in sides(values).items()}.items():
        with open(count.OUT / f"build-{side}.log", "w") as log:
            code = subprocess.run(["swift", "build", "-c", "release", "--product", count.TARGET, "--scratch-path", str(count.WORK / sha / ".build"), *flags],
                                  cwd=package_folder(values, sha), stdout=log, stderr=subprocess.STDOUT).returncode
        print(f"{side}: exit {code}\n{(count.OUT / f'build-{side}.log').read_text(errors='replace')[-8000 if code else -800:]}", flush=True)
        if code:
            raise SystemExit(f"compare: the build of the {side} failed")


def rows_of(text, wanted):
    """One row for each random input: its digest, whether the function threw, the digest of the result or the error, and whether the input is damaged."""
    rows = [LINE.fullmatch(line) for line in text.splitlines()]
    if len(rows) != wanted or None in rows:
        raise SystemExit(f"compare: the driver gave {len(rows)} lines for {wanted} random inputs, or a line that cannot be read")
    return [row.groups() for row in rows]


def compared(outputs):
    """The numbers of every seed. `outputs` has the rows of base, head and mutant by seed."""
    seen, result = set(), {}
    for seed, rows in outputs.items():
        base = rows["base"]
        for side in ("head", "mutant"):
            if [(row[0], row[3]) for row in rows[side]] != [(row[0], row[3]) for row in base]:
                raise SystemExit(f"compare: with seed {seed} the {side} got other inputs than the base")
        digests = {row[0] for row in base}
        result[seed] = {"inputs": len(base), "new_inputs": len(digests - seen), "damaged": sum(row[3] == "1" for row in base), "errors": sum(row[1] == "error" for row in base),
                        "differences": {side: sum(old != new for old, new in zip(base, rows[side])) for side in ("head", "mutant")}}
        seen |= digests
    return result


def measure():
    values = inputs()
    count.SOURCES = (values["UPSTREAM"], values["REPO"])
    count.measure()
    environment = {"PATH": os.environ["PATH"], "SWIFT_DETERMINISTIC_HASHING": "1", "LC_ALL": "C.UTF-8"}
    seeds, wanted = values["SEEDS"].split(), int(values["INPUTS"])

    def play(task):
        seed, side = task
        binary = count.WORK / sides(values)[side] / ".build/release" / count.TARGET
        return rows_of(count.run([str(binary), "random", seed, str(wanted)], cwd=count.WORK / "data", env=environment), wanted)

    tasks = [(seed, side) for seed in seeds for side in ("base", "head", "mutant")]
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        played = dict(zip(tasks, pool.map(play, tasks)))
    path = count.OUT / "result.json"
    result = {**json.loads(path.read_text()), "mutant": values["MUTANT_SHA"], "package": values["PACKAGE"],
              "random": compared({seed: {side: played[seed, side] for side in ("base", "head", "mutant")} for seed in seeds})}
    path.write_text(json.dumps(result, indent=1) + "\n")
    lines = ["", "| Seed | Random inputs | New | Damaged | Errors on the base | Differences on the head | Differences on the mutant |", "|---:|---:|---:|---:|---:|---:|---:|"]
    lines += [f"| {seed} | {row['inputs']} | {row['new_inputs']} | {row['damaged']} | {row['errors']} | {row['differences']['head']} | {row['differences']['mutant']} |" for seed, row in result["random"].items()]
    text = "\n".join(lines) + "\n"
    with open(count.OUT / "report.md", "a") as report:
        report.write(text)
    print(text)


def picked(listing, pattern):
    """The tests of `swift test list` that the pattern picks."""
    return [line for line in listing.splitlines() if re.match(r"\w+\.", line) and re.search(pattern, line)]


def reported(line):
    """The name that the log of a run gives to a listed test."""
    path = line.split(".", 1)[1]
    return path.rsplit("/", 1)[-1] if path.endswith(")") else path.replace("/", ".")


def chunks(lines):
    """The tests in parts of one test target each, with whole classes. SwiftPM hands the names of all picked tests to one command, and Linux refuses an argument over 128 KB."""
    targets, parts = {}, []
    for line in lines:
        targets.setdefault(line.split(".")[0], {}).setdefault(line.split("/")[0], []).append(line)
    for classes in targets.values():
        size = CHUNK
        for tests in classes.values():
            length = sum(len(line) + 1 for line in tests)
            if size + length > CHUNK:
                parts.append([])
                size = 0
            parts[-1] += tests
            size += length
    return parts


def picking(names):
    return f"^({'|'.join(map(re.escape, names))})(/|$)"


def limited(command, seconds, **options):
    """The exit code of a command, TIMED_OUT when it took too long."""
    process = subprocess.Popen(command, start_new_session=True, **options)
    try:
        return process.wait(seconds)
    except subprocess.TimeoutExpired:
        # SwiftPM stops the test program when it is interrupted. The test program has a process group of its own.
        process.send_signal(signal.SIGINT)
        try:
            process.wait(30)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            process.wait()
        return TIMED_OUT


def outcomes(text):
    """The outcome of every test in a log, and the test that started last. One that never ended has the outcome started."""
    last, running = {}, None
    for line in check.ANSI.sub("", text).splitlines():
        match = check.XCTEST.search(line)
        if match:
            name, outcome = f"{match[1] or match[3]}.{match[2] or match[4]}", match[5]
        else:
            match = check.SWIFT_TESTING.search(line)
            # Swift Testing also says "Test run started."
            if not match or match[1] == "run":
                continue
            name, outcome = match[1], match[2]
        if outcome == "started":
            running = name
        if last.get(name) != "failed":
            last[name] = outcome
    return last, running


def last_words(text, code, seconds):
    if code == TIMED_OUT:
        return f"ran longer than {seconds} s"
    found = CRASH.findall(text)
    return found[-1].strip()[:200] if found else f"the process exited with {code}"


def settle(lines, play, whole_classes=False):
    """The outcome of every listed test that ran, why tests took their process down, and whether a process died for no known reason.

    What a crash or a time limit kept from running runs again without the rest: class by class, then test by test. A test that takes down its own process has failed."""
    found, crashed, died = {}, {}, False
    queue = [(part, 0) for part in chunks(lines)]
    while queue:
        part, level = queue.pop(0)
        code, text = play(picking(dict.fromkeys(line.split("/")[0] for line in part) if whole_classes and not level else part), LIMITS[level])
        seen, running = outcomes(text)
        ended = {line: seen[reported(line)] for line in part if seen.get(reported(line), "started") != "started"}
        found.update(ended)
        rest = [line for line in part if line not in ended]
        if not rest:
            died |= code != 0 and "failed" not in ended.values()
            continue
        if code and len(part) == 1:
            running, found[part[0]] = reported(part[0]), "failed"
        # An ordinary failure also ends with a code. Only a test that never ended, or a process that says it crashed, has a test to blame.
        if code and running and (len(part) == 1 or code == TIMED_OUT or seen.get(running) == "started" or CRASH.search(text)):
            crashed.setdefault(running, last_words(text, code, LIMITS[level]))
            if seen.get(running) == "started":
                found.update((line, "failed") for line in rest if reported(line) == running)
                rest = [line for line in rest if reported(line) != running]
        died |= code != 0 and not running
        if len(part) > 1:
            classes = {}
            for line in rest:
                classes.setdefault(line.split("/")[0], []).append(line)
            queue[:0] = [(tests, 1) for tests in classes.values()] if len(classes) > 1 else [([line], 2) for line in rest]
    return found, crashed, died


def local_dependencies(manifest):
    """The folders of the packages that a dumped manifest names by path."""
    return [pathlib.Path(place["path"]) for dependency in manifest["dependencies"] for place in dependency.get("fileSystem", [])]


class Tree(check.Checkout):
    def checkout(self, sha):
        self.git("checkout", "--quiet", "--force", "--detach", sha)
        if self.telegram:
            self.git(*HTTPS, "submodule", "update", "--init", "--depth", "1", "--", "packages/Loom")

    def package_command(self, folder, *arguments, portable=False):
        environment = {key: value for key, value in os.environ.items() if key not in ("LOOM_PORTABLE", "TELEGRAM_ENGINE")}
        return json.loads(check.run(["swift", "package", "--package-path", str(folder), *arguments], cwd=self.root, env={**environment, **({"LOOM_PORTABLE": "1"} if portable else {})}).stdout)

    def unreachable(self):
        """Packages that the normal manifest needs, directly or through others, and that lie in a submodule that is not here.

        Empty as well when any other package is missing: then the normal build has to fail."""
        links = [line.split("\t", 1)[1] for line in self.git("ls-tree", "-r", "HEAD").splitlines() if line.startswith("160000 ")]
        absent = [self.root / link for link in links if not any((self.root / link).glob("*"))]
        seen, missing, level = set(), set(), [(self.root / "packages" / self.package).resolve()]
        with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
            while level:
                seen.update(level)
                missing.update(folder for folder in level if not (folder / "Package.swift").is_file())
                found = pool.map(lambda folder: local_dependencies(self.package_command(folder, "dump-package")), [folder for folder in level if folder not in missing])
                level = sorted({folder.resolve() for folders in found for folder in folders} - seen)
        if not all(any(folder.is_relative_to(link) for link in absent) for folder in missing):
            return []
        return sorted(str(folder.relative_to(self.root)) for folder in missing)

    def portable_sources(self):
        """The files of the package that its portable build compiles."""
        place = pathlib.PurePosixPath("packages", self.package)
        described = self.package_command(self.root / place, "describe", "--type", "json", portable=True)
        return sorted(str(place / target["path"] / source) for target in described["targets"] for source in target["sources"])

    def choose_portable(self, commits):
        """What the normal manifest cannot reach, when every commit agrees on it. Then the Mac tests run on the portable build."""
        found = {}
        for sha in commits:
            self.checkout(sha)
            found[sha] = self.unreachable()
        if len({tuple(paths) for paths in found.values()}) != 1:
            raise SystemExit(f"compare: the commits need different packages outside the checkout: {found}")
        missing = found[commits[0]]
        self.portable = bool(missing)
        return {"missing": missing, "sources": {}} if missing else None

    def test(self, label):
        """Build the tests once and run them part by part. A name that has two outcomes keeps the worst.

        Some tests measure time and fail on a busy machine. One that fails or takes its process down runs three times more, and counts as passed and unsteady when it passes every time."""
        environment = {**{key: value for key, value in os.environ.items() if key != "TELEGRAM_ENGINE"}, **({"LOOM_PORTABLE": "1"} if self.portable else {})}
        place = ["--package-path", str(self.root / "packages" / self.package)] if self.telegram else []
        nothing = {"compiled": False, "passed": [], "failed": [], "skipped": [], "not_run": [], "unsteady": [], "crashed": {}}
        with open(self.out / f"{label}.log", "w+", errors="replace") as log:
            built = subprocess.run(["swift", "build", "--build-tests", *place], cwd=self.root, env=environment, stdout=log, stderr=subprocess.STDOUT).returncode
            if built:
                return {**nothing, "exit": built}
            listing = check.run(["swift", "test", "list", "--skip-build", *place], cwd=self.root, env=environment).stdout
            (self.out / f"{label}-list.log").write_text(listing)
            wanted = picked(listing, self.pattern)

            def play(pattern, seconds):
                start = log.seek(0, os.SEEK_END)
                code = limited(["swift", "test", "--skip-build", *place, "--filter", pattern], seconds, cwd=self.root, env=environment, stdout=log, stderr=subprocess.STDOUT)
                log.seek(start)
                return code, log.read()

            found, crashed, died = settle(wanted, play, whole_classes=True)
            again = [line for line in wanted if found.get(line) == "failed" or reported(line) in crashed]
            for _ in range(REPEATS):
                if again:
                    repeated, down, _ = settle(again, play)
                    crashed = {**down, **crashed}
                    again = [line for line in again if repeated.get(line) == "passed" and reported(line) not in down]
        found.update(dict.fromkeys(again, "passed"))
        names = {key: {reported(line) for line, outcome in found.items() if outcome == key} for key in ("passed", "failed", "skipped")}
        # One that crashed and did not pass every repeat has failed, also when it passed alone.
        names["failed"] |= crashed.keys() - {reported(line) for line in again} | ({check.PROCESS} if died else set())
        names["skipped"] -= names["failed"]
        names["passed"] -= names["failed"] | names["skipped"]
        missing = {reported(line) for line in wanted if line not in found}
        return {**nothing, "exit": int(bool(names["failed"])), "compiled": True, **{key: sorted(value) for key, value in names.items()}, "not_run": sorted(missing), "unsteady": sorted({reported(line) for line in again} - names["failed"]), "crashed": crashed}


def tests():
    """The outcomes of the chosen tests on both commits. Failed tests are a result here: loom-hunt compares the two sides."""
    values = inputs()
    out, root = pathlib.Path("out").resolve(), pathlib.Path("source").resolve()
    out.mkdir(exist_ok=True)
    check.run(["git", "clone", "--quiet", "--filter=blob:none", "--no-checkout", f"https://github.com/{values['REPO']}.git", str(root)])
    tree = Tree(root, out, values["REPO"], values["TESTS"], values["PACKAGE"])
    # LoomUI and its tests exist only on a Mac.
    tree.portable = not tree.telegram and sys.platform != "darwin"
    tree.git("remote", "add", "upstream", f"https://github.com/{values['UPSTREAM']}.git")
    tree.git("fetch", "--quiet", "--filter=blob:none", "upstream", values["BASE_SHA"])
    tree.git("fetch", "--quiet", "--filter=blob:none", "origin", values["HEAD_SHA"])
    result = {"base": values["BASE_SHA"], "head": values["HEAD_SHA"], "tests": values["TESTS"], "package": values["PACKAGE"], "os": "mac" if sys.platform == "darwin" else "linux",
              "system": platform.platform(), "swift": check.run(["swift", "--version"]).stdout.strip().splitlines()[0], "portable": None, "sides": {}}
    if tree.telegram and sys.platform == "darwin":
        tree.git("fetch", "--quiet", "--filter=blob:none", "origin", values["MUTANT_SHA"])
        result["portable"] = tree.choose_portable([values[key] for key in ("BASE_SHA", "HEAD_SHA", "MUTANT_SHA")])
        print(f"portable build: {result['portable']}", flush=True)
    for side in ("base", "head"):
        tree.checkout(result[side])
        if tree.git("rev-parse", "HEAD").strip() != result[side]:
            raise SystemExit(f"compare: the {side} did not resolve to itself")
        if result["portable"]:
            result["portable"]["sources"][side] = tree.portable_sources()
        found = result["sides"][side] = tree.test(side)
        print(f"{side}: compiled {found['compiled']}, passed {len(found['passed'])}, failed {found['failed']}, skipped {len(found['skipped'])}, not run {found['not_run']}, unsteady {found['unsteady']}, crashed {found['crashed']}", flush=True)
        (out / "result.json").write_text(json.dumps(result, indent=1) + "\n")
        if not found["compiled"] or not found["passed"]:
            print((out / f"{side}.log").read_text(errors="replace")[-8000:])
            raise SystemExit(f"compare: no test passed on the {side}")


if __name__ == "__main__":
    {"prepare": prepare, "build": build, "measure": measure, "tests": tests}[sys.argv[1]]()
