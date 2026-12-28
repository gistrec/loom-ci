#!/usr/bin/env python3
"""Runs the Python tests of the program that builds the Telegram app, on both sides of a change.

Reads REPO, HEAD_SHA, UPSTREAM and BASE_SHA from the environment. Three sides, each in a checkout of its own:
base  the base as it is
head  the head as it is
red   the head with only build.py put back to the base: a test of the change to build.py has to fail here
Every test file runs in a process of its own. Writes out/result.json and a log for every file and side.
Failed tests don't fail the job, whoever reads the result judges them. It fails when a file could not be loaded, died or ran out of time.
`host_tests.py run ROOT FILE TARGET` is one such process: it writes the outcome of every test to TARGET."""
import json, os, pathlib, re, subprocess, sys, unittest

REPO, UPSTREAM, BRANCH = "gistrec/telegram-macos", "TelegramMessenger/telegram-macos", "loom"
HOST, PACKAGE = "packages/TelegramHost", "tools/package-app/test_package.py"
PROGRAM, TESTS = f"{HOST}/build.py", f"{HOST}/test_build.py"
SECONDS = 1200
# Many of these tests read files of the submodules, or ask whether they are there. Without them they fail on every side and would hide what a change breaks.
SUBMODULES = ("packages/Loom", "submodules/libprisma", "submodules/tlottie", "submodules/tinyasr")


def cases(suite):
    for test in suite:
        if isinstance(test, unittest.TestSuite):
            yield from cases(test)
        else:
            yield test


class Outcomes(unittest.TextTestResult):
    """The outcome of every test by its name. A failure stays, whatever comes after it."""

    def __init__(self, *arguments, **options):
        super().__init__(*arguments, **options)
        self.found = {}

    def note(self, test, outcome):
        whole = re.fullmatch(r"(setUp|tearDown)(Class|Module) \((.+)\)", test.id())
        # The error of a class or a module has no test of its own: it counts for all tests in there.
        for name in [name for name in self.known if whole and name.startswith(whole[3] + ".")] or [test.id()]:
            if self.found.get(name) != "failed":
                self.found[name] = outcome

    def addSuccess(self, test):
        super().addSuccess(test)
        self.note(test, "passed")

    def addFailure(self, test, error):
        super().addFailure(test, error)
        self.note(test, "failed")

    def addError(self, test, error):
        super().addError(test, error)
        self.note(test, "failed")

    def addSkip(self, test, reason):
        super().addSkip(test, reason)
        self.note(getattr(test, "test_case", test), "skipped")

    def addExpectedFailure(self, test, error):
        super().addExpectedFailure(test, error)
        self.note(test, "skipped")

    def addUnexpectedSuccess(self, test):
        super().addUnexpectedSuccess(test)
        self.note(test, "failed")

    def addSubTest(self, test, part, error):
        super().addSubTest(test, part, error)
        if error is not None:
            self.note(test, "failed")


def run_here(root, file, target):
    file, target = pathlib.Path(root, file).resolve(), pathlib.Path(target).resolve()
    os.chdir(root)
    sys.path.insert(0, str(file.parent))
    loader = unittest.TestLoader()
    suite = loader.loadTestsFromName(file.stem)
    names, prefix = [test.id() for test in cases(suite)], file.stem + "."
    if loader.errors:
        sys.exit("host-tests: the file could not be loaded\n" + "\n".join(loader.errors))
    if len(names) != len(set(names)):
        sys.exit(f"host-tests: a name appears twice: {sorted({name for name in names if names.count(name) > 1})}")
    Outcomes.known = names
    found = unittest.TextTestRunner(stream=sys.stdout, verbosity=2, resultclass=Outcomes).run(suite).found
    extra = found.keys() - set(names)
    if extra:
        sys.exit(f"host-tests: outcomes without a test: {sorted(extra)}")
    tests = {name.removeprefix(prefix): found.get(name, "failed") for name in sorted(names)}
    code = int("failed" in tests.values())
    target.write_text(json.dumps({"exit": code, "ran": len(names), "tests": tests}))
    sys.exit(code)


def run_file(root, file, log, seconds=SECONDS):
    """The outcomes of one test file, or None and the reason."""
    target = log.with_suffix(".json")
    target.unlink(missing_ok=True)
    with open(log, "w") as output:
        try:
            code = subprocess.run([sys.executable, "-B", str(pathlib.Path(__file__).resolve()), "run", str(root), file, str(target)], stdout=output, stderr=subprocess.STDOUT, timeout=seconds).returncode
        except subprocess.TimeoutExpired:
            return None, f"ran out of time after {seconds} seconds"
    if not target.exists():
        return None, f"no result, exit {code}: {log.read_text()[-600:].strip()}"
    result = json.loads(target.read_text())
    target.unlink()
    return (result, None) if result["exit"] == code else (None, f"the process ended with {code} after its tests")


def git(*arguments, root):
    return subprocess.run(["git", "-C", str(root), *arguments], check=True, text=True, stdout=subprocess.PIPE).stdout.strip()


def clone(root, base, head):
    """Both commits. The base has to be on the branch of upstream and the head on top of it."""
    if (os.environ["REPO"], os.environ["UPSTREAM"]) != (REPO, UPSTREAM):
        raise SystemExit(f"host-tests: only {REPO} on {UPSTREAM}")
    if base == head or not all(re.fullmatch(r"[0-9a-f]{40}", commit) for commit in (base, head)):
        raise SystemExit("host-tests: base and head have to be two full commit hashes")
    subprocess.run(["git", "clone", "--quiet", "--filter=blob:none", "--no-checkout", "--single-branch", "--branch", BRANCH, f"https://github.com/{UPSTREAM}.git", str(root)], check=True)
    git("fetch", "--quiet", "--filter=blob:none", f"https://github.com/{REPO}.git", head, root=root)
    for older, newer, text in ((base, f"origin/{BRANCH}", f"the base is not a commit of {UPSTREAM}@{BRANCH}"), (base, head, "the base is not an ancestor of the head")):
        if subprocess.run(["git", "-C", str(root), "merge-base", "--is-ancestor", older, newer]).returncode:
            raise SystemExit("host-tests: " + text)


def checkout(source, side, base, head):
    """A checkout of its own for one side."""
    root = source.parent / f"side-{side}"
    git("worktree", "add", "--quiet", "--detach", str(root), base if side == "base" else head, root=source)
    if side == "red":
        git("checkout", "--quiet", base, "--", PROGRAM, root=root)
    return root


def shown(sides):
    """The tests of build.py that only the change to it lets pass. One that failed on the base already is left out."""
    base, red, head = (sides[side].get(TESTS, {"tests": {}})["tests"] for side in ("base", "red", "head"))
    return [name for name, outcome in head.items() if outcome == "passed" and red.get(name) == "failed" and base.get(name) != "failed"]


def main():
    base, head, out = os.environ["BASE_SHA"], os.environ["HEAD_SHA"], pathlib.Path("out").resolve()
    out.mkdir(exist_ok=True)
    source = pathlib.Path("source").resolve()
    clone(source, base, head)
    sides, errors = {}, []
    for side in ("base", "red", "head"):
        root = checkout(source, side, base, head)
        git("-c", "url.https://github.com/.insteadOf=git@github.com:", "submodule", "update", "--quiet", "--init", "--depth", "1", "--", *SUBMODULES, root=root)
        sides[side] = {}
        for file in [*sorted(f"{HOST}/{path.name}" for path in (root / HOST).glob("test_*.py")), PACKAGE]:
            result, reason = run_file(root, file, out / f"{side}-{pathlib.Path(file).stem}.log")
            if result:
                sides[side][file] = result
                values = list(result["tests"].values())
                print(side, file, *(f"{values.count(outcome)} {outcome}" for outcome in ("passed", "failed", "skipped")), flush=True)
            else:
                errors.append(f"{side}, {file}: {reason}")
                print("::error::" + errors[-1].splitlines()[0], flush=True)
    print("fails only with the old build.py:", *shown(sides))
    result = {"id": os.environ["ID"], "run": int(os.environ["GITHUB_RUN_ID"]), "ci_sha": os.environ["GITHUB_SHA"], "repo": REPO, "head": head, "upstream": UPSTREAM, "base": base,
              "finished": not errors, "errors": errors, "sides": sides}
    (out / "result.json").write_text(json.dumps(result, indent=1) + "\n")
    sys.exit(bool(errors))


if __name__ == "__main__":
    run_here(*sys.argv[2:]) if sys.argv[1:2] == ["run"] else main()
