#!/usr/bin/env python3
"""Runs the tests of packages/TelegramHost/test_build.py of telegram-macos on both sides of a change.

Reads BASE_SHA and HEAD_SHA from the environment. Three sides, each runs twice:
base  the base as it is
head  the head as it is
red   the base with the test file of the head: a test of the change has to fail here
Writes out/result.json and a log for every run. It ends with 0 when all sides ran and nothing got worse on the head. The outcome of `red` is only reported.
`check_build.py run ROOT FILE` is one run in its own process: it writes the outcome of every test to FILE."""
import hashlib, json, os, pathlib, platform, re, subprocess, sys, unittest

UPSTREAM, FORK, BRANCH = "TelegramMessenger/telegram-macos", "gistrec/telegram-macos", "loom"
FOLDER, MODULE = "packages/TelegramHost", "test_build"
FILE = f"{FOLDER}/{MODULE}.py"
OUTCOMES = ("passed", "failed", "skipped")


class Outcomes(unittest.TextTestResult):
    """The outcome of every test by its name. The first one that is not a pass stays."""

    def __init__(self, *arguments, **options):
        super().__init__(*arguments, **options)
        self.found = {}

    def note(self, test, outcome):
        name = test.id().removeprefix(MODULE + ".")
        if outcome == "failed" or name not in self.found:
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
        self.note(test, "passed")

    def addUnexpectedSuccess(self, test):
        super().addUnexpectedSuccess(test)
        self.note(test, "failed")

    def addSubTest(self, test, part, error):
        super().addSubTest(test, part, error)
        if error is not None:
            self.note(test, "failed")


def run_here(root, target):
    folder = pathlib.Path(root, FOLDER).resolve()
    sys.path.insert(0, str(folder))
    os.chdir(root)
    result = unittest.TextTestRunner(stream=sys.stdout, verbosity=2, resultclass=Outcomes).run(unittest.defaultTestLoader.loadTestsFromName(MODULE))
    pathlib.Path(target).write_text(json.dumps({"ran": result.testsRun, "found": result.found}))


def outcomes(found):
    return {outcome: sorted(name for name, value in found.items() if value == outcome) for outcome in OUTCOMES}


def verdict(sides):
    """What is wrong with the head. A test counts as failed on a side when it failed in any run, and as failing before only when it failed in every run."""
    errors = [f"{side}: run {number} gave no result" for side, runs in sides.items() for number, run in enumerate(runs, 1) if not run]
    if errors:
        return errors
    base, head = sides["base"], sides["head"]
    names = lambda run: {name for outcome in OUTCOMES for name in run[outcome]}
    if not all(run["passed"] for runs in (base, head) for run in runs):
        errors.append("a side has no passing test")
    known = set.intersection(*(set(run["failed"]) for run in base))
    errors += [f"fails on the head: {name}" for name in sorted(set().union(*(run["failed"] for run in head)) - known)]
    errors += [f"skipped only on the head: {name}" for name in sorted(set().union(*(run["skipped"] for run in head)) & set().union(*(run["passed"] for run in base)))]
    errors += [f"gone on the head: {name}" for name in sorted(set().union(*map(names, base)) - set.intersection(*map(names, head)))]
    return errors


def git(*arguments, root=None):
    return subprocess.run(["git", *(["-C", str(root)] if root else []), *arguments], check=True, text=True, stdout=subprocess.PIPE).stdout.strip()


def clone(root, base, head):
    """Both commits. The base has to be on the branch of upstream, the head on top of the base; it may be in the fork."""
    for commit in (base, head):
        if not re.fullmatch(r"[0-9a-f]{40}", commit):
            raise SystemExit("check: base and head have to be full commit hashes")
    git("clone", "--quiet", "--filter=blob:none", "--no-checkout", "--single-branch", "--branch", BRANCH, f"https://github.com/{UPSTREAM}.git", str(root))
    git("fetch", "--quiet", "--filter=blob:none", f"https://github.com/{FORK}.git", head, root=root)
    for older, newer, text in ((base, f"origin/{BRANCH}", f"the base is not a commit of {UPSTREAM}@{BRANCH}"), (base, head, "the base is not an ancestor of the head")):
        if base == head or subprocess.run(["git", "-C", str(root), "merge-base", "--is-ancestor", older, newer]).returncode:
            raise SystemExit("check: " + text)


def main():
    base, head, out = os.environ["BASE_SHA"], os.environ["HEAD_SHA"], pathlib.Path("out").resolve()
    out.mkdir(exist_ok=True)
    root = pathlib.Path("source").resolve()
    clone(root, base, head)
    sides, hashes = {}, {}
    for side, commit in (("base", base), ("head", head), ("red", base)):
        place = root.parent / f"side-{side}"
        git("worktree", "add", "--quiet", "--detach", str(place), commit, root=root)
        if side == "red":
            git("checkout", "--quiet", head, "--", FILE, root=place)
        hashes[side] = hashlib.sha256((place / FILE).read_bytes()).hexdigest()
        sides[side] = []
        for number in (1, 2):
            target = out / f"{side}-{number}.json"
            with open(out / f"{side}-{number}.log", "w") as log:
                try:
                    subprocess.run([sys.executable, "-B", __file__, "run", str(place), str(target)], stdout=log, stderr=subprocess.STDOUT, timeout=1200)
                except subprocess.TimeoutExpired:
                    log.write("\ncheck: stopped after 20 minutes\n")
            run = json.loads(target.read_text()) if target.exists() else None
            sides[side].append(run and {"ran": run["ran"], **outcomes(run["found"])})
            print(side, number, run and {key: len(value) for key, value in outcomes(run["found"]).items()}, flush=True)
    errors = verdict(sides)
    result = {"id": os.environ.get("ID"), "base": base, "head": head, "file": FILE, "sha256": hashes, "python": platform.python_version(), "system": platform.platform(), "sides": sides, "errors": errors}
    (out / "result.json").write_text(json.dumps(result, indent=1) + "\n")
    if sides["head"][0] and sides["red"][0]:
        caught = set.intersection(*(set(run["failed"]) for run in sides["red"] if run)) - set(sides["base"][0]["failed"] if sides["base"][0] else [])
        print("fails with the build.py of the base:", *sorted(caught), sep="\n  ")
    print(*errors, sep="\n")
    sys.exit(bool(errors))


if __name__ == "__main__":
    run_here(*sys.argv[2:]) if sys.argv[1:2] == ["run"] else main()
