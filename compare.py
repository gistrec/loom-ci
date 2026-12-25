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
import subprocess
import sys

import check
import count

HTTPS = ["-c", "url.https://github.com/.insteadOf=git@github.com:"]
TELEGRAM = "gistrec/telegram-macos"
CHUNK = 60_000
REPEATS = 3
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
    """Filters that together pick these tests. SwiftPM hands the names of all picked tests to one command, and Linux refuses an argument over 128 KB."""
    groups, size = [], CHUNK
    for line in lines:
        name = line.split("/")[0]
        if size + len(line) > CHUNK and (not groups or name not in groups[-1]):
            groups.append({})
            size = 0
        groups[-1][name] = None
        size += len(line) + 1
    return [f"^({'|'.join(map(re.escape, names))})(/|$)" for names in groups]


class Tree(check.Checkout):
    def checkout(self, sha):
        self.git("checkout", "--quiet", "--force", "--detach", sha)
        if self.telegram:
            self.git(*HTTPS, "submodule", "update", "--init", "--depth", "1", "--", "packages/Loom")

    def test(self, label):
        """Build the tests once and run them part by part. A name that has two outcomes keeps the worst.

        Some tests measure time and fail on a busy machine. One that fails runs three times more, and counts as passed and unsteady when it passes every time."""
        environment = {**os.environ, **({"LOOM_PORTABLE": "1"} if self.portable else {})}
        place = ["--package-path", str(self.root / "packages" / self.package)] if self.telegram else []
        names, code = {"passed": set(), "failed": set(), "skipped": set()}, 0
        with open(self.out / f"{label}.log", "w+", errors="replace") as log:
            built = subprocess.run(["swift", "build", "--build-tests", *place], cwd=self.root, env=environment, stdout=log, stderr=subprocess.STDOUT).returncode
            if built:
                return {"exit": built, "compiled": False, "passed": [], "failed": [], "skipped": [], "not_run": [], "unsteady": []}
            listing = check.run(["swift", "test", "list", "--skip-build", *place], cwd=self.root, env=environment).stdout
            (self.out / f"{label}-list.log").write_text(listing)
            wanted = picked(listing, self.pattern)

            def play(pattern):
                start = log.seek(0, os.SEEK_END)
                done = subprocess.run(["swift", "test", "--skip-build", *place, "--filter", pattern], cwd=self.root, env=environment, stdout=log, stderr=subprocess.STDOUT).returncode
                log.seek(start)
                # check.py takes this line of Swift Testing for a test with the name run that never ends.
                return done, check.parse_tests(re.sub(r"(?m)^.*\bTest run started\.?.*$", "", log.read()), done)

            for pattern in chunks(wanted):
                done, part = play(pattern)
                for key, found in names.items():
                    found.update(part[key])
                code = code or done
            again = [line for line in wanted if reported(line) in names["failed"]]
            unsteady = {reported(line) for line in again}
            for _ in range(REPEATS if again else 0):
                part = play(f"^({'|'.join(map(re.escape, again))})$")[1]
                unsteady &= set(part["passed"]) - set(part["failed"]) - set(part["skipped"])
        names["failed"] -= unsteady
        names["passed"] |= unsteady
        names["skipped"] -= names["failed"]
        names["passed"] -= names["failed"] | names["skipped"]
        # After a crash the rest of a part never runs.
        missing = {reported(line) for line in wanted} - set().union(*names.values())
        return {"exit": code, "compiled": True, **{key: sorted(found) for key, found in names.items()}, "not_run": sorted(missing), "unsteady": sorted(unsteady)}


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
    if tree.telegram:
        tree.git("sparse-checkout", "set", "packages")
    result = {"base": values["BASE_SHA"], "head": values["HEAD_SHA"], "tests": values["TESTS"], "package": values["PACKAGE"], "os": "mac" if sys.platform == "darwin" else "linux",
              "system": platform.platform(), "swift": check.run(["swift", "--version"]).stdout.strip().splitlines()[0], "sides": {}}
    for side in ("base", "head"):
        tree.checkout(result[side])
        if tree.git("rev-parse", "HEAD").strip() != result[side]:
            raise SystemExit(f"compare: the {side} did not resolve to itself")
        found = result["sides"][side] = tree.test(side)
        print(f"{side}: compiled {found['compiled']}, passed {len(found['passed'])}, failed {found['failed']}, skipped {len(found['skipped'])}, not run {found['not_run']}, unsteady {found['unsteady']}", flush=True)
        (out / "result.json").write_text(json.dumps(result, indent=1) + "\n")
        if not found["compiled"] or not found["passed"]:
            print((out / f"{side}.log").read_text(errors="replace")[-8000:])
            raise SystemExit(f"compare: no test passed on the {side}")


if __name__ == "__main__":
    {"prepare": prepare, "build": build, "measure": measure, "tests": tests}[sys.argv[1]]()
