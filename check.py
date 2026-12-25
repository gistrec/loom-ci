#!/usr/bin/env python3
"""Prove one commit: tests pass on it, fail without its fix, and it adds no unsafe code.

Reads REPO, HEAD_SHA, UPSTREAM, BASE_SHA, FILTER, PACKAGE, NATIVE from the environment.
NATIVE names the level of native libraries for a telegram-macos package that depends on SharedCore, see native.py.
`check.py sources` only fetches the sources for that level and names the cache key of its libraries.
Writes out/result.json and logs. Exits 0 only when at least one test passed on the head.
"""
import json
import os
import pathlib
import platform
import re
import subprocess
import sys
import time

import native

ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")
XCTEST = re.compile(r"Test Case '(?:-\[(?:\w+\.)?(\w+) (\w+)\]|(?:\w+\.)?(\w+)\.(\w+))' (started|passed|failed|skipped)")
SWIFT_TESTING = re.compile(r"^\S+\s+Test (?!run with |run started\.|Case |Suite )(.+?) (started|passed|failed|skipped)\b")
SWIFT_TESTING_RUN = re.compile(r"^\S+\s+Test run (?:(started)\.|with \d+ tests?\b.* (?:passed|failed)\b)", re.M)
SHA = re.compile(r"[0-9a-f]{40}")
REPOS = {"gistrec/Loom": "TelegramMessenger/Loom", "gistrec/telegram-macos": "TelegramMessenger/telegram-macos"}
PROCESS = "<process>"
UNSAFE_SCRIPT = "scripts/unsafe-diff.sh"


def parse_tests(text, exit_code):
    """Outcomes by test name. A test that started and never ended crashed."""
    last, text = {}, ANSI.sub("", text)
    for line in text.splitlines():
        match = XCTEST.search(line)
        if match:
            name = f"{match[1] or match[3]}.{match[2] or match[4]}"
            outcome = match[5]
        else:
            match = SWIFT_TESTING.search(line)
            if not match:
                continue
            name, outcome = match[1], match[2]
        if last.get(name) != "failed":
            last[name] = outcome
    result = {"exit": exit_code, "passed": [], "failed": [], "skipped": []}
    for name, outcome in sorted(last.items()):
        result["failed" if outcome == "started" else outcome].append(name)
    runs = [match[1] for match in SWIFT_TESTING_RUN.finditer(text)]
    if exit_code != 0 and not result["failed"] or runs.count("started") > runs.count(None):
        result["failed"].append(PROCESS)
    return result


def listed_tests(listing):
    """What `swift test list` names, as parse_tests writes it. The names of Swift Testing are other ones in a log, so they stop the check."""
    lines = listing.split("\n")
    names = [re.fullmatch(r"\w+\.(\w+)/(\w+)", line.strip()) for line in lines if line.strip()]
    if not names or None in names:
        raise SystemExit("check: swift test list named no tests or some that are not XCTest")
    return {f"{name[1]}.{name[2]}" for name in names}


def require_all(found, listed):
    """Every listed test ran and no other. SwiftPM starts one process for each test target, so a target that never started may hide behind a failure in another one."""
    ran = {name for key in ("passed", "failed", "skipped") for name in found[key]} - {PROCESS}
    if ran - listed or listed - ran and found["exit"] == 0:
        raise SystemExit(f"check: {len(listed)} tests are listed and {len(ran)} ran, the difference starts with {sorted(ran ^ listed)[:3]}")
    if listed - ran and PROCESS not in found["failed"]:
        found["failed"].append(PROCESS)
    print(f"check: {len(ran)} of {len(listed)} listed tests ran", flush=True)
    return found


def is_test_path(path):
    return "Tests" in path.split("/")[:-1]


def matched_targets(root, pattern):
    """Test files with a test selected by the filter, keyed by their test target."""
    found = {}
    for path in sorted(root.glob("Tests/*/**/*.swift")) + sorted(root.glob("Benchmarks/*/Tests/**/*.swift")):
        text = path.read_text(errors="replace")
        parts = path.relative_to(root).parts
        target = parts[1] if parts[0] == "Tests" else parts[1] + "Tests"
        for name in re.findall(r"class (\w+)\s*:", text):
            names = [f"{target}.{name}"] + [f"{target}.{name}/{test}" for test in re.findall(r"func (test\w*)", text)]
            if any(re.search(pattern, n) for n in names):
                found.setdefault(target, set()).add(path)
                break
    return found


def host_tests(root, manifest):
    """LoomTests files that import a module the portable package leaves out."""
    declared = re.search(r"let portableTargets = \w+\.union\(\[(.*?)\]\)", manifest)
    if not declared:
        raise SystemExit("check: Package.swift has no portableTargets list")
    portable = set(re.findall(r'"(\w+)"', declared[1]))
    folder = root / "Tests/LoomTests"
    result = []
    for path in sorted(folder.rglob("*.swift")):
        text = path.read_text(errors="replace")
        imports = re.findall(r"^(?:@\w+(?:\([^)]*\))? )*import (Loom\w*)", text, re.M)
        if "canImport(Loom" not in text and any(name not in portable for name in imports):
            result.append(str(path.relative_to(folder)))
    return result


def exclude_in_manifest(manifest, names):
    pattern = r'(package\.targets\.append\(\.testTarget\(name: "LoomTests", dependencies: \[[^\]]*\])(?:,\s*exclude: (\[[^\]]*\]))?\)\)'
    changed, count = re.subn(pattern, lambda m: f"{m[1]}, exclude: {json.dumps(sorted({*names, *json.loads(m[2] or '[]')}))}))", manifest)
    if count != 1:
        raise SystemExit("check: the portable LoomTests target was not found in Package.swift")
    return changed


def run(command, cwd=None, stdin=None, check=True, env=None):
    done = subprocess.run(command, cwd=cwd, input=stdin, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, errors="replace")
    if check and done.returncode:
        raise SystemExit(f"check: {' '.join(command)} exited {done.returncode}\n{done.stderr[-3000:]}")
    return done


class Checkout:
    def __init__(self, root, out, repo, pattern, package, level=""):
        self.root, self.out, self.pattern, self.package, self.level = root, out, pattern, package, level
        self.telegram = repo.endswith("/telegram-macos")
        self.portable = False

    def git(self, *arguments):
        return run(["git", *arguments], cwd=self.root).stdout

    def checkout(self, sha):
        self.git("checkout", "--quiet", "--force", "--detach", sha)
        if self.level:
            native.update(self.root, native.SWIFT_SUBMODULES)
            native.finish_checkout(self.root)
        elif self.telegram:
            self.git(*native.HTTPS, "submodule", "update", "--init", "--depth", "1", "--", "packages/Loom")

    def choose_mode(self):
        if self.telegram:
            return
        if sys.platform != "darwin":
            self.portable = True
            return
        found = matched_targets(self.root, self.pattern)
        hosts = {self.root / "Tests/LoomTests" / name for name in host_tests(self.root, (self.root / "Package.swift").read_text())}
        self.portable = set(found) == {"LoomTests"} and not found["LoomTests"] & hosts

    def test(self, label):
        """Build and run the filter on the files as they are now."""
        manifest = self.root / "Package.swift"
        original = None
        if self.portable and sys.platform == "darwin":
            original = manifest.read_text()
            manifest.write_text(exclude_in_manifest(original, host_tests(self.root, original)))
        environment = {**os.environ, **({"LOOM_PORTABLE": "1"} if self.portable else {})}
        place = ["--package-path", str(self.root / "packages" / self.package)] if self.telegram else []
        links = native.build_flags(self.root) if self.level else []
        try:
            with open(self.out / f"{label}.log", "w+", errors="replace") as log:
                began = time.time()
                built = subprocess.run(["swift", "build", "--build-tests", *place, *links], cwd=self.root, env=environment, stdout=log, stderr=subprocess.STDOUT).returncode
                print(f"check: {label} build exited {built} after {time.time() - began:.0f} s", flush=True)
                if built:
                    return {"exit": built, "compiled": False, "passed": [], "failed": [], "skipped": []}
                # A filter makes SwiftPM hand over the names of all tests in one argument, which Linux limits to 128 KiB.
                whole = self.pattern == "." and sys.platform != "darwin"
                if whole:
                    listing = run(["swift", "test", "list", "--skip-build", *place, *links], cwd=self.root, env=environment).stdout
                    (self.out / f"{label}-list.log").write_text(listing)
                    listed = listed_tests(listing)
                start = log.tell()
                code = subprocess.run(["swift", "test", "--skip-build", *place, *links, *([] if whole else ["--filter", self.pattern])], cwd=self.root, env=environment, stdout=log, stderr=subprocess.STDOUT).returncode
                log.seek(start)
                found = parse_tests(log.read(), code)
                return {**(require_all(found, listed) if whole else found), "compiled": True}
        finally:
            if original is not None:
                manifest.write_text(original)


def set_up():
    """The checked out head and base of one commit, cloned once."""
    values = {name: os.environ.get(name, "") for name in ("REPO", "HEAD_SHA", "UPSTREAM", "BASE_SHA", "FILTER", "PACKAGE", "NATIVE")}
    head, base = values["HEAD_SHA"], values["BASE_SHA"]
    if REPOS.get(values["REPO"]) != values["UPSTREAM"] or not SHA.fullmatch(head) or not SHA.fullmatch(base) or not values["FILTER"]:
        raise SystemExit("check: bad repo, upstream, sha or filter")
    if values["REPO"].endswith("/telegram-macos") and not re.fullmatch(r"\w+", values["PACKAGE"]):
        raise SystemExit("check: telegram-macos needs a package")
    if values["NATIVE"] and (values["NATIVE"] not in native.LEVELS or not values["REPO"].endswith("/telegram-macos")):
        raise SystemExit("check: bad native level")
    out = pathlib.Path("out").resolve()
    out.mkdir(exist_ok=True)
    root = pathlib.Path("source").resolve()
    if root.exists():
        return values, Checkout(root, out, values["REPO"], values["FILTER"], values["PACKAGE"], values["NATIVE"])
    run(["git", "clone", "--quiet", "--filter=blob:none", "--no-checkout", f"https://github.com/{values['REPO']}.git", str(root)])
    tree = Checkout(root, out, values["REPO"], values["FILTER"], values["PACKAGE"], values["NATIVE"])
    tree.git("fetch", "--quiet", "origin", head)
    tree.git("remote", "add", "upstream", f"https://github.com/{values['UPSTREAM']}.git")
    tree.git("fetch", "--quiet", "--filter=blob:none", "upstream", base)
    if tree.telegram and not tree.level:
        tree.git("sparse-checkout", "set", "packages")
    for sha in (head, base):
        if tree.git("rev-parse", "--verify", sha + "^{commit}").strip() != sha:
            raise SystemExit(f"check: {sha} did not resolve to itself")
    run(["git", "merge-base", "--is-ancestor", base, head], cwd=root)
    return values, tree


def fetch_sources():
    """The native libraries are built from the base, so code of the commit under test never reaches the cache."""
    values, tree = set_up()
    tree.git("checkout", "--quiet", "--force", "--detach", values["BASE_SHA"])
    ios = native.sources(tree.root, tree.level)
    key = native.key(tree.root, tree.level, values["BASE_SHA"], ios)
    if key != native.key(tree.root, tree.level, values["HEAD_SHA"], ios):
        raise SystemExit("check: the commit changes the inputs of the native libraries, which are built from the base")
    print(f"telegram-ios {ios}, cache {key}")
    with open(os.environ["GITHUB_OUTPUT"], "a") as stream:
        stream.write(f"key={key}\n")
        seed = native.LEVELS[tree.level]["seed"]
        if seed:
            stream.write(f"seed={native.key(tree.root, seed, values['BASE_SHA'], ios)}\n")


def main():
    values, tree = set_up()
    head, base, root, out = values["HEAD_SHA"], values["BASE_SHA"], tree.root, tree.out
    tree.checkout(head)
    tree.choose_mode()
    green = tree.test("green")

    base_failed = []
    if green["failed"]:
        tree.checkout(base)
        base_failed = tree.test("base")["failed"]
        tree.checkout(head)

    changes = [line.split("\t") for line in tree.git("diff", "--name-status", "--no-renames", base, head).splitlines()]
    fix = [(status, path) for status, path in changes if not is_test_path(path)]
    if fix:
        here = [(status, path) for status, path in fix if not tree.telegram or path.startswith("packages/")]
        for status, path in here:
            if status == "A":
                (root / path).unlink()
            else:
                tree.git("checkout", "--quiet", base, "--", path)
        reverted = [path for _, path in here]
    else:
        tree.checkout(base)
        reverted = [path for _, path in changes]
    red = tree.test("red")

    script = root if not tree.telegram else root / "packages/Loom"
    revision = base if not tree.telegram else "HEAD"
    (out / "unsafe-diff.sh").write_text(run(["git", "show", f"{revision}:{UNSAFE_SCRIPT}"], cwd=script).stdout)
    diff = tree.git("diff", "--unified=0", "--no-color", "--no-ext-diff", base, head)
    unsafe = run(["bash", str(out / "unsafe-diff.sh"), "-"], stdin=diff, check=False)
    if unsafe.returncode not in (0, 1):
        raise SystemExit("check: unsafe-diff.sh did not run\n" + unsafe.stderr)
    (out / "unsafe.log").write_text(unsafe.stdout)

    result = {
        "head": head, "base": base, "repo": values["REPO"], "filter": values["FILTER"], "package": values["PACKAGE"] or None,
        **({"native": tree.level, "telegram_ios": run(["git", "rev-parse", "HEAD"], cwd=root / native.IOS).stdout.strip()} if tree.level else {}),
        "os": "mac" if sys.platform == "darwin" else "linux", "system": platform.platform(),
        "swift": run(["swift", "--version"]).stdout.strip().splitlines()[0], "portable": tree.portable,
        "green": {key: green[key] for key in ("exit", "passed", "failed", "skipped")}, "base_failed": base_failed,
        "red": {"exit": red["exit"], "compiled": red["compiled"], "failed": red["failed"], "reverted": reverted},
        "unsafe": len(unsafe.stdout.splitlines()) if unsafe.returncode else 0,
    }
    if unsafe.returncode and not result["unsafe"]:
        raise SystemExit("check: unsafe-diff.sh failed without naming a line")
    (out / "result.json").write_text(json.dumps(result, indent=1) + "\n")
    print(json.dumps({**result, "green": {**result["green"], "passed": len(green["passed"])}}, indent=1))
    if not green["passed"]:
        raise SystemExit("check: no test passed on the head")


if __name__ == "__main__":
    fetch_sources() if sys.argv[1:] == ["sources"] else main()
