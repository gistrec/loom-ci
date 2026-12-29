#!/usr/bin/env python3
"""Prove that one commit makes a telegram-macos package complete on Linux and leaves the Mac as it was.

One command per job: `engine`, `native`, `lint`, `linux`, `mac`, `verdict`. `libraries` unpacks the native libraries for `lint` and `mac`.
Reads BASE_SHA, HEAD_SHA, PACKAGE, SYSTEM and BREAKAGE from the environment.

Every job writes out/<job>.json and starts it as unfinished, so a job that stops halfway leaves a refusal behind.
`errors` are faults of the head. `upstream` are faults that the base already has. Only a run without either passes.
"""
import contextlib
import hashlib
import json
import os
import pathlib
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import time

import check
import native

UPSTREAM = "TelegramMessenger/telegram-macos"
FORK = "gistrec/telegram-macos"
BRANCH = "loom"
TOOL = "tools/lint-linux"
BASELINE = "tools/lint-linux.baseline.json"
ALLOW = "tools/lint-linux.allow.json"
SUBMODULES = ["packages/Loom", "submodules/libprisma", "submodules/tlottie", "submodules/tinyasr", "submodules/nova", "submodules/tgcalls", "third-party/twidget", "third-party/widget-sandbox", "tools/agent-harness"]
LEVEL = "chat"  # every library there is: lint-linux needs the headers of all of them
LINT_SWIFT = "swift-6.2.3-RELEASE"
JOBS = ("engine", "native", "lint", "linux", "mac")
SYSTEMS = ("linux", "windows")  # windows: the package was whole on Linux before, and must stay so. Windows itself is checked elsewhere
CHECKED = ("regular", "executable")
TEST_SECONDS = 2400
BUILD_SECONDS = 7200
TIMED_OUT = 124
COMPLETE = ("passed", "mac")
WHERE = pathlib.Path(__file__).resolve().parent


class Part:
    """The result of one job. Unfinished until the job reached its end."""

    def __init__(self, job, values, out):
        self.path = out / f"{job}.json"
        self.data = {"job": job, "finished": False, **values, "errors": [], "upstream": []}
        self.write()

    def write(self):
        self.path.write_text(json.dumps(self.data, indent=1) + "\n")

    def error(self, code, text):
        print(f"error [{code}]: {text}", flush=True)
        self.data["errors"].append({"code": code, "text": text})

    def upstream(self, code, text):
        print(f"upstream error [{code}]: {text}", flush=True)
        self.data["upstream"].append({"code": code, "text": text})

    @contextlib.contextmanager
    def running(self):
        try:
            yield self
            self.data["finished"] = True
        except (Exception, SystemExit) as error:
            text = f"{type(error).__name__}: {error}"
            self.error("stopped", text if len(text) <= 2000 else f"{text[:300]} … {text[-1700:]}")
            raise
        finally:
            self.write()

    def exit(self):
        sys.exit(1 if self.data["errors"] or self.data["upstream"] or not self.data["finished"] else 0)


def read_values(environment):
    values = {"base": environment.get("BASE_SHA", ""), "head": environment.get("HEAD_SHA", ""), "package": environment.get("PACKAGE", ""),
              "system": environment.get("SYSTEM", ""), "breakage": environment.get("BREAKAGE", "")}
    if not check.SHA.fullmatch(values["base"]) or not check.SHA.fullmatch(values["head"]) or values["base"] == values["head"]:
        raise SystemExit("check: base and head must be two full commit hashes")
    if not re.fullmatch(r"\w+", values["package"]) or values["system"] not in SYSTEMS:
        raise SystemExit("check: bad package or system")
    if values["breakage"] and not (re.fullmatch(r"[\w-]+", values["breakage"]) and (WHERE / "breakages" / (values["breakage"] + ".patch")).is_file()):
        raise SystemExit("check: no such breakage")
    return values


class Tree:
    def __init__(self, values, out):
        self.values, self.out = values, out
        self.root = pathlib.Path("source").resolve()
        self.package = self.root / "packages" / values["package"]

    def git(self, *arguments, check_exit=True):
        return check.run(["git", *arguments], cwd=self.root, check=check_exit).stdout

    def clone(self):
        """Both commits. The base must be a commit of upstream's branch, the head may still be in the fork."""
        base, head = self.values["base"], self.values["head"]
        if not self.root.exists():
            check.run(["git", "clone", "--quiet", "--filter=blob:none", "--no-checkout", "--single-branch", "--branch", BRANCH, f"https://github.com/{UPSTREAM}.git", str(self.root)])
            if check.run(["git", "cat-file", "-e", head + "^{commit}"], cwd=self.root, check=False).returncode:
                self.git("fetch", "--quiet", "--filter=blob:none", f"https://github.com/{FORK}.git", head)
        for commit in (base, head):
            if self.git("rev-parse", "--verify", commit + "^{commit}").strip() != commit:
                raise SystemExit(f"check: {commit} did not resolve to itself")
        for ancestor, commit, text in ((base, "origin/" + BRANCH, f"the base is not a commit of {UPSTREAM}@{BRANCH}"), (base, head, "the base is not an ancestor of the head")):
            if check.run(["git", "merge-base", "--is-ancestor", ancestor, commit], cwd=self.root, check=False).returncode:
                raise SystemExit("check: " + text)
        return {"landed": not check.run(["git", "merge-base", "--is-ancestor", head, "origin/" + BRANCH], cwd=self.root, check=False).returncode}

    def checkout(self, label):
        self.git("checkout", "--quiet", "--force", "--detach", self.values[label])

    def submodules(self, without=()):
        """The submodules that exist at this commit. Returns the ones that can't be fetched, for example because they are private."""
        known = re.findall(r"^\s*path = (.+)$", (self.root / ".gitmodules").read_text(), re.M)
        absent = []
        for path in SUBMODULES:
            if path in known and path not in without and subprocess.run(["git", *native.HTTPS, "submodule", "update", "--init", "--force", "--depth", "1", "--", path], cwd=self.root).returncode:
                absent.append(path)
        return absent

    def damage(self):
        """Break the head on purpose. Such a run can never pass, whatever it finds."""
        name = self.values["breakage"]
        if name:
            check.run(["git", "apply", "--whitespace=nowarn", str(WHERE / "breakages" / (name + ".patch"))], cwd=self.root)

    def ios(self):
        """telegram-ios with its history, which stage.py reads. Both sides get the one of the base. Returns the commit used and whether it is the pinned one."""
        folder = self.root / native.IOS
        shutil.rmtree(folder, ignore_errors=True)
        check.run(["git", "clone", "--quiet", "--filter=blob:none", "--no-checkout", "--single-branch", "--branch", native.IOS_BRANCH, native.IOS_URL, str(folder)])
        pinned = self.git("rev-parse", "HEAD:" + native.IOS).strip()
        for commit in (pinned, native.ios_of_the_day(self.root, self.values["base"])):
            known = check.run(["git", "cat-file", "-e", commit + "^{commit}"], cwd=folder, check=False).returncode == 0
            if known or check.run(["git", "fetch", "--quiet", "--filter=blob:none", "origin", commit], cwd=folder, check=False).returncode == 0:
                check.run(["git", "checkout", "--quiet", "--force", "--detach", commit], cwd=folder)
                return {"commit": commit, "pinned": commit == pinned}
        raise SystemExit("check: no telegram-ios commit can be fetched")


# --- engine


def engine(part, tree):
    part.data.update(tree.clone())
    tree.checkout("base")
    part.data["absent"] = tree.submodules()
    part.data["telegram_ios"] = tree.ios()
    native.update(tree.root / native.IOS, native.RUST)
    folder = pathlib.Path("engine").resolve()
    # Upstream moved the script on 24 December. Commits before that still have the old one.
    script = ["tools/engine/stage.py"] if (tree.root / "tools/engine/stage.py").is_file() else ["tools/portable-client/stage.py", "--engine"]
    check.run([sys.executable, "-B", *script, str(folder)], cwd=tree.root)
    if not (folder / "Package.swift").is_file():
        raise SystemExit("check: stage.py left no engine")
    shutil.rmtree(folder / "cache", ignore_errors=True)
    check.run(["tar", "-czf", str(tree.out / "engine.tar.gz"), "-C", str(folder.parent), folder.name])


def unpack_engine():
    folder = pathlib.Path("engine").resolve()
    if not folder.exists():
        check.run(["tar", "-xzf", str(next(pathlib.Path("artifact").rglob("engine.tar.gz"))), "-C", str(folder.parent)])
    if not (folder / "Package.swift").is_file():
        raise SystemExit("check: the engine did not arrive")
    return folder


# --- native libraries


def native_libraries(part, tree):
    """Name the libraries of the base and find an earlier run that built them. They never come from the head."""
    part.data.update(tree.clone())
    tree.checkout("base")
    ios = native.sources(tree.root, LEVEL, tree.values["base"])
    key = native.key(tree.root, LEVEL, tree.values["base"], ios)
    if key != native.key(tree.root, LEVEL, tree.values["head"], ios):
        raise SystemExit("check: the commit changes the inputs of the native libraries, which are built from the base")
    listing = json.loads(check.run(["gh", "api", f"repos/{os.environ['GITHUB_REPOSITORY']}/actions/artifacts?name={key}&per_page=100"]).stdout)
    earlier = built_before(listing, key, os.environ["GITHUB_REF_NAME"])
    part.data["libraries"] = {"name": key, "run": earlier or os.environ["GITHUB_RUN_ID"], "telegram_ios": ios}
    with open(os.environ["GITHUB_OUTPUT"], "a") as stream:
        stream.write(f"name={key}\nrun={part.data['libraries']['run']}\nbuild={'' if earlier else 'yes'}\n")


def built_before(listing, key, branch):
    """The run of the newest artifact with these libraries, only from this repository and branch."""
    found = [item for item in listing["artifacts"] if item["name"] == key and not item["expired"] and item["workflow_run"]["head_branch"] == branch
             and item["workflow_run"]["head_repository_id"] == item["workflow_run"]["repository_id"]]
    return max(found, key=lambda item: item["id"])["workflow_run"]["id"] if found else None


def libraries(tree):
    """The sources the libraries were built next to, and the libraries."""
    tree.clone()
    tree.checkout("base")
    native.sources(tree.root, LEVEL, tree.values["base"])
    archive = pathlib.Path("artifact/libraries/native.tar").resolve()
    native.run(["tar", "-xf", str(archive)], tree.root)
    archive.unlink()


# --- lint


def recorded_modules(baseline):
    return {f"{package}/{name}" for package, names in baseline["modules"].items() for name in names}


def with_true_total(text):
    """The baseline with the total its own list has, and the wrong total if there was one."""
    data = json.loads(text)
    count = sum(len(names) for names in data["modules"].values())
    if data["total"] == count:
        return text, None
    changed, replaced = re.subn(r'("total": )\d+', lambda match: match[1] + str(count), text, count=1)
    if replaced != 1:
        raise SystemExit("check: the baseline has no total")
    return changed, (data["total"], count)


def written(data):
    """The text the tool writes for these modules and packages, as in its write_baseline."""
    modules = {package: sorted(set(names)) for package, names in data["modules"].items() if names}
    rows = ",\n".join(f"    {json.dumps(package)}: {json.dumps(names)}" for package, names in sorted(modules.items()))
    packages = json.dumps(sorted(set(data.get("packages", []))), indent=4).replace("\n]", "\n  ]")
    return f'{{\n  "total": {sum(map(len, modules.values()))},\n  "packages": {packages},\n  "modules": {{\n{rows}\n  }}\n}}\n'


def drift(committed, generated):
    """How a committed baseline differs from the one --update-baseline writes, apart from the total."""
    old, new = json.loads(committed), json.loads(generated)
    if written(new) != generated:
        raise SystemExit(f"check: {TOOL} writes {BASELINE} in another format than this checker knows")
    found = set()
    for name, before, after in (("module", recorded_modules(old), recorded_modules(new)), ("package", set(old.get("packages", [])), set(new.get("packages", [])))):
        found |= {f"{name} {item} is not recorded" for item in after - before} | {f"{name} {item} should not be recorded" for item in before - after}
    if with_true_total(committed)[0] != written(old):
        found.add("the text is not what --update-baseline writes")
    return found


def package_state(report, package):
    """Whether a package compiles whole. Modules that only exist on the Mac don't count, but one real module must."""
    modules = {name: result["state"] for name, result in report["packages"].get(package, {}).items()}
    complete = "passed" in modules.values() and all(state in COMPLETE for state in modules.values())
    return {"complete": complete, "modules": modules}


def leftover(package, base, head, changed, kind, name):
    """The modules that an old fault of upstream lies in, when the change can't have to do with it, else None. Whether the package uses one of them is up to the verdict, which has the list of the Linux job.

    The fault has to be the same on both sides with its errors, lie in another package, and the change may touch neither that package nor its entry in the baseline. What is not clear is no leftover."""
    old, new = (json.loads(side["baseline"]) for side in (base, head))
    if kind == "package":
        owner, listed = name, all(name in side.get("packages", []) for side in (old, new))
        modules = [f"{name}/{module}" for module, state in package_state(head["report"], name)["modules"].items() if state not in COMPLETE]
    else:
        owner, listed, modules = name.rsplit("/", 1)[0], all(name in recorded_modules(side) for side in (old, new)), [name]
    folder = "packages/" + owner.split("/")[0]
    if not modules or not listed or folder == f"packages/{package}" or any(path == folder or path.startswith(folder + "/") for path in changed):
        return None
    for module in modules:
        place, _, short = module.rpartition("/")
        then, now = ({key: value for key, value in side["report"]["packages"].get(place, {}).get(short, {"state": "gone"}).items() if key != "seconds"} for side in (base, head))
        if then != now or now["state"] not in ("gone", "failed", "blocked"):
            return None
    return sorted(modules)


def lint_verdict(part, package, base, head, system="linux", changed=None):
    """Compare two sides, each with `baseline`, `generated` and `report`. Without the list of the changed files no fault is a leftover."""
    part.data["leftovers"] = []

    def old_fault(code, text, kind, name):
        modules = None if changed is None else leftover(package, base, head, changed, kind, name)
        if modules is None:
            return part.upstream(code, text)
        print(f"leftover [{code}]: {text}", flush=True)
        part.data["leftovers"].append({"code": code, "text": text, "modules": modules})

    for side, record in ((base, part.upstream), (head, part.error)):
        wrong = with_true_total(side["baseline"])[1]
        if wrong:
            record("baseline_total", f"{BASELINE} of the {side['label']} says {wrong[0]} modules and lists {wrong[1]}; {TOOL} refuses such a file. The other checks here ran on a copy with the right number")
    known = drift(base["baseline"], base["generated"])
    # Upstream records new modules late, and its tool accepts that. Only the checked package must be recorded in full.
    late = {text for text in known if text.endswith(" is not recorded") and not text.startswith((f"module {package}/", f"package {package} "))}
    found = drift(head["baseline"], head["generated"])
    part.data["unrecorded_on_base"] = sorted(text.removesuffix(" is not recorded") for text in found & late)
    for text in sorted(found - late):
        stale = re.fullmatch(r"(module|package) (\S+) should not be recorded", text)
        if text not in known:
            part.error("baseline_content", text)
        elif stale:
            old_fault("baseline_content", text + " (the base has the same fault)", *stale.groups())
        else:
            part.upstream("baseline_content", text + " (the base has the same fault)")

    before, after = package_state(base["report"], package), package_state(head["report"], package)
    part.data["package_state"] = {"base": before, "head": after}
    if system == "windows" and not before["complete"]:
        part.error("not_complete_yet", f"{package} does not compile whole for Linux on the base")
    if not after["complete"]:
        waiting = sorted(name for name, state in after["modules"].items() if state not in COMPLETE)
        part.error("incomplete", f"{package} does not compile whole on the head: {', '.join(waiting) or 'no module compiles'}")
    hidden = sorted(f"{name}/{module}" for name, modules in head["report"]["packages"].items() for module, result in modules.items()
                    if result["state"] == "mac" and base["report"]["packages"].get(name, {}).get(module, {}).get("state") != "mac")
    for name in hidden:
        part.error("newly_mac_only", f"{name} is declared Mac only by the head, so its missing Linux side no longer counts")

    def state(side, name):
        owner, module = name.rsplit("/", 1)
        return side["report"]["packages"].get(owner, {}).get(module, {}).get("state", "gone")

    changes = {name: (state(base, name), state(head, name)) for name in sorted(recorded_modules(json.loads(base["baseline"])))}
    part.data["recorded"] = {"modules": len(changes), "passed_on_head": sum(now == "passed" for _, now in changes.values())}
    for name, (then, now) in changes.items():
        if now != "passed":
            text = f"{name} is recorded as portable: {then} on the base, {now} on the head"
            part.error("recorded_module", text) if then == "passed" else old_fault("recorded_module", text, "module", name)


def lint_side(tree, tool, label, engine_folder, cache, part):
    tree.checkout(label)
    part.data.setdefault("absent", {})[label] = tree.submodules()
    if label == "head":
        tree.damage()
    path = tree.root / BASELINE
    committed = path.read_text()
    (tree.out / f"baseline-{label}.json").write_text(committed)
    path.write_text(with_true_total(committed)[0])
    reports = {}
    for name, extra in (("report", ["--all"]), ("update", ["--update-baseline"])):
        began = time.time()
        done = check.run([sys.executable, "-B", str(tool), "--root", str(tree.root), "--json", "--errors", "0", "--engine", str(engine_folder), "--cache", str(cache), *extra], check=False)
        (tree.out / f"lint-{label}-{name}.json").write_text(done.stdout)
        print(f"check: {TOOL} {extra[0]} on the {label} exited {done.returncode} after {time.time() - began:.0f} s", flush=True)
        if done.returncode not in (0, 1):
            raise SystemExit(f"check: {TOOL} on the {label} exited {done.returncode}: {(done.stdout + done.stderr)[-1500:]}")
        reports[name] = json.loads(done.stdout)
        if bool(reports[name]["failed"]) != bool(done.returncode):
            raise SystemExit(f"check: {TOOL} on the {label} exited {done.returncode} but names {len(reports[name]['failed'])} broken modules")
    generated = path.read_text()
    (tree.out / f"generated-{label}.json").write_text(generated)
    tree.git("checkout", "--quiet", "--force", "HEAD", "--", ".")
    return {"label": label, "baseline": committed, "generated": generated, "report": reports["report"]}


def lint(part, tree):
    if sys.platform != "darwin":
        raise SystemExit(f"check: {TOOL} reads manifests as the machine it runs on, and {BASELINE} is made on a Mac")
    part.data.update(tree.clone())
    engine_folder = unpack_engine()
    tool = tree.out / "lint-linux"
    tool.write_text(tree.git("show", f"{tree.values['base']}:{TOOL}"))
    part.data["head_changes_tool"] = bool(tree.git("diff", "--name-only", tree.values["base"], tree.values["head"], "--", TOOL))
    ios = tree.root / native.IOS
    # The edits for Xcode 27 must not reach the manifests that the lint reads.
    check.run(["git", "checkout", "--quiet", "--force", "HEAD", "--", "."], cwd=ios)
    part.data["telegram_ios"] = check.run(["git", "rev-parse", "HEAD"], cwd=ios).stdout.strip()
    cache = pathlib.Path("cache").resolve()
    sides = [lint_side(tree, tool, label, engine_folder, cache, part) for label in ("base", "head")]
    part.data["toolchain"] = sides[1]["report"]["toolchain"]
    if LINT_SWIFT not in part.data["toolchain"]:
        raise SystemExit(f"check: {TOOL} used {part.data['toolchain']}")
    changed = [path for path in tree.git("diff", "--name-only", "--no-renames", "-z", tree.values["base"], tree.values["head"]).split("\0") if path]
    lint_verdict(part, tree.values["package"], *sides, tree.values["system"], changed)


# --- tests, on both systems


def split_list(text):
    """`swift test list` by test target: the names of XCTest and the number of Swift Testing tests."""
    found = {}
    for line in check.ANSI.sub("", text).splitlines():
        match = re.fullmatch(r"(\w+)\.(\S.*)", line.strip())
        if match:
            target = found.setdefault(match[1], {"xctest": set(), "swift_testing": 0})
            if "(" in match[2]:
                target["swift_testing"] += 1
            else:
                target["xctest"].add(match[2].replace("/", "."))
    return found


# SwiftPM prints these to the same log as the tests, also into the middle of a line of theirs.
INSERTED = re.compile(r"(?<=[^\n])(?:warning: '--build-system native' has been deprecated and will be removed in a future release; please report an issue at https://github\.com/swiftlang/swift-package-manager/issues if you are unable to adopt the default build system\.|error: Process '[^\n]*' exited with unexpected signal code \d+)\n")


def plain_log(text):
    """A log without colours, and with the lines whole that SwiftPM's own sentence cut in two. Any other cut stays, so such a test has no outcome and does not count as passed."""
    return INSERTED.sub("", check.ANSI.sub("", text))


def target_result(listed, text, code):
    """The outcomes of one test target, with the listed tests that never finished."""
    # check.py takes the line "Test run started." for a test named run that never ends.
    text = re.sub(r"^.*\bTest run started\.\s*$", "", plain_log(text), flags=re.M)
    outcome = check.parse_tests(text, code)
    missing = sorted(listed["xctest"] - {name for key in ("passed", "failed", "skipped") for name in outcome[key]})
    # Two suites may have a test with the same name, and the output names no suite. So these are counted.
    finished = sum(bool(match) and match[2] != "started" for match in map(check.SWIFT_TESTING.search, text.splitlines()))
    if finished < listed["swift_testing"]:
        missing.append(f"{listed['swift_testing'] - finished} Swift Testing tests")
    return {**outcome, "not_run": missing, "listed": len(listed["xctest"]) + listed["swift_testing"]}


def objective_c_tests(folder):
    """The XCTest methods of a test target in Objective-C, which `swift test list` leaves out."""
    found = set()
    for path in sorted([*folder.rglob("*.m"), *folder.rglob("*.mm")]):
        text = path.read_text(errors="replace")
        cases = set(re.findall(r"@interface\s+(\w+)\s*:\s*XCTestCase", text))
        for name, body in re.findall(r"@implementation\s+(\w+)(.*?)^@end", text, re.S | re.M):
            if name in cases:
                found |= {f"{name}.{test}" for test in re.findall(r"^-\s*\(void\)\s*(test\w*)\s*\{", body, re.M)}
    return found


def objective_c_command(place, environment, names):
    """`swift test` can't select these tests, so xctest itself runs their classes."""
    folder = pathlib.Path(check.run(["swift", "build", "--show-bin-path", *place], env=environment).stdout.strip())
    bundles = sorted(folder.glob("*.xctest"))
    if len(bundles) != 1:
        raise SystemExit(f"check: {len(bundles)} test bundles in {folder}")
    platform_folder = check.run(["xcrun", "--sdk", "macosx", "--show-sdk-platform-path"]).stdout.strip()
    libraries = {"DYLD_FRAMEWORK_PATH": platform_folder + "/Developer/Library/Frameworks", "DYLD_LIBRARY_PATH": platform_folder + "/Developer/usr/lib"}
    return [check.run(["xcrun", "--find", "xctest"]).stdout.strip(), "-XCTest", ",".join(sorted({name.split(".")[0] for name in names})), str(bundles[0])], {**environment, **libraries}


def timed(command, log, seconds, **options):
    """The exit code of a command that writes to a log, TIMED_OUT when it took too long."""
    with open(log, "w") as stream:
        try:
            return subprocess.run(command, stdout=stream, stderr=subprocess.STDOUT, timeout=seconds, **options).returncode
        except subprocess.TimeoutExpired:
            return TIMED_OUT


def steady(first, second):
    """What went wrong in both runs of a test target. A test that went wrong in one of them is unsteady and counts as passed."""
    once, twice = ({*result["failed"], *result["not_run"]} for result in (first, second))
    if once and twice and not once & twice:
        raise SystemExit(f"check: two runs of the tests went wrong in different places, so nobody knows what they say: {', '.join(sorted(once)[:3])}, then {', '.join(sorted(twice)[:3])}")
    wrong = {key: sorted(set(first[key]) & twice) for key in ("failed", "not_run")}
    unsteady = sorted(once ^ twice)
    passed = sorted({*first["passed"], *(name for name in unsteady if name in second["passed"])})
    return {**first, **wrong, "passed": passed, "unsteady": unsteady, "exits": [first["exit"], second["exit"]]}


def run_suite(tree, label, build_flags=(), environment=None, repeat=False):
    """Build a package with its tests and run every test target in a process of its own. With `repeat`, a target that goes wrong runs twice."""
    scratch = pathlib.Path(f"build-{label}").resolve()
    place = ["--package-path", str(tree.package), "--scratch-path", str(scratch), *build_flags]
    environment = {**os.environ, **(environment or {})}
    log = tree.out / f"{label}-build.log"
    began = time.time()
    code = timed(["swift", "build", "--build-tests", *place], log, BUILD_SECONDS, cwd=tree.root, env=environment)
    print(f"check: {label} build exited {code} after {time.time() - began:.0f} s", flush=True)
    suite = {"build_exit": code, "targets": {}}
    if code:
        suite["build_errors"] = build_errors(log.read_text(errors="replace"))
        return suite
    declared = [target for target in dumped(tree.package, environment)["targets"] if target["type"] == "test"]
    suite["declared"] = [target["name"] for target in declared]
    if not declared:
        return suite  # `swift test list` may refuse a package without tests
    listing = check.run(["swift", "test", "list", "--skip-build", *place], cwd=tree.root, env=environment, check=False)
    (tree.out / f"{label}-list.log").write_text(listing.stdout + listing.stderr)
    if listing.returncode:
        raise SystemExit(f"check: swift test list on the {label} exited {listing.returncode}\n{listing.stderr[-1500:]}")
    targets = split_list(listing.stdout)
    for target in declared:
        names = objective_c_tests(tree.package / (target.get("path") or f"Tests/{target['name']}")) if sys.platform == "darwin" else set()
        if names and target["name"] not in targets:
            targets[target["name"]] = {"xctest": names, "swift_testing": 0, "objective_c": True}
    for name, listed in sorted(targets.items()):
        log = tree.out / f"{label}-{name}.log"
        command, variables = ["swift", "test", "--skip-build", *place, "--filter", f"^{name}\\."], environment
        if listed.get("objective_c"):
            command, variables = objective_c_command(place, environment, listed["xctest"])
        code = timed(command, log, TEST_SECONDS, cwd=tree.root, env=variables)
        result = target_result(listed, log.read_text(errors="replace"), code)
        if repeat and (result["failed"] or result["not_run"]):
            again = tree.out / f"{label}-{name}-again.log"
            code = timed(command, again, TEST_SECONDS, cwd=tree.root, env=variables)
            result = steady(result, target_result(listed, again.read_text(errors="replace"), code))
        suite["targets"][name] = result
        print(f"check: {label} {name}: exit {code}, " + ", ".join(f"{len(result[key])} {key}" for key in ("passed", "failed", "skipped", "not_run")), flush=True)
    return suite


def build_errors(text):
    lines = [line.strip() for line in check.ANSI.sub("", text).splitlines() if re.search(r"(?:^|\s)(?:fatal )?error: |undefined (?:reference|symbol)|Undefined symbols", line) and " warning: " not in line]
    return list(dict.fromkeys(lines))[:40]


def outcomes(suite):
    """Names without their target, because a test may move to another one. A name in two targets keeps its worst outcome."""
    found = {}
    for outcome in ("passed", "skipped", "failed", "not_run"):
        for target, result in suite["targets"].items():
            for name in result[outcome]:
                found[f"{target}:{name}" if name == check.PROCESS or "Swift Testing tests" in name else name] = outcome
    return found


def mac_verdict(part, base, head, system="linux"):
    if base["build_exit"]:
        part.upstream("base_build", f"the base does not build on the Mac: {'; '.join(base['build_errors'][:3])}")
    if head["build_exit"]:
        part.error("build", f"the head does not build on the Mac: {'; '.join(head['build_errors'][:5])}")
    if base["build_exit"] or head["build_exit"]:
        return
    empty = {suite: set(record["declared"]) - record["targets"].keys() for suite, record in (("base", base), ("head", head))}
    for name in sorted(empty["head"]):
        (part.upstream if name in empty["base"] else part.error)("empty_test_target", f"{name} is in the manifest and none of its tests was found")
    before, after = outcomes(base), outcomes(head)
    # A port to Windows may be of a package that never had tests on the Mac. Both sides still have to build there.
    untested = system == "windows" and not base["declared"] and not head["declared"]
    if "passed" not in after.values() and not untested:
        part.error("no_tests", "no test passed on the Mac")
    for name, now in sorted(after.items()):
        then = before.get(name)
        if now == "failed" and then != "failed":
            part.error("newly_failed", f"{name} fails on the head and was {then or 'not there'} on the base")
        elif now == "skipped" and then != "skipped":
            part.error("newly_skipped", f"{name} is skipped on the head and was {then or 'not there'} on the base")
        elif now == "not_run":
            (part.upstream if then == "not_run" else part.error)("not_run", f"{name} is listed on the head and never finished; it was {then or 'not there'} on the base")
    for name, then in sorted(before.items()):
        if name not in after and not (name.endswith(":" + check.PROCESS) or "Swift Testing tests" in name):
            part.error("disappeared", f"{name} was {then} on the base and does not exist on the head")
    # Tests with the same name in two suites share one outcome, so a lost one of them shows only in the count.
    counts = [sum(result["listed"] for result in suite["targets"].values()) for suite in (base, head)]
    if counts[1] < counts[0] and not any(row["code"] == "disappeared" for row in part.data["errors"]):
        part.error("disappeared", f"the base lists {counts[0]} tests and the head {counts[1]}")
    part.data["failed_on_both"] = sorted(name for name, now in after.items() if now == "failed" and before.get(name) == "failed")


# --- mac


def prepare_mac(tree, label):
    tree.checkout(label)
    native.update(tree.root, native.SWIFT_SUBMODULES)
    native.finish_checkout(tree.root)
    if label == "head":
        tree.damage()


def mac(part, tree):
    if sys.platform != "darwin":
        raise SystemExit("check: this job needs a Mac")
    part.data.update(tree.clone())
    suites = {}
    for label in ("base", "head"):
        prepare_mac(tree, label)
        part.data.setdefault("rust_library", {})[label] = rust_said(rust_library(tree, label))
        exists = label == "head" or (tree.package / "Package.swift").is_file()
        suites[label] = part.data[label + "_suite"] = run_suite(tree, label, native.build_flags(tree.root)) if exists else {"build_exit": 0, "declared": [], "targets": {}}
        part.write()
    part.data["telegram_ios"] = check.run(["git", "rev-parse", "HEAD"], cwd=tree.root / native.IOS).stdout.strip()
    part.data["swift"] = check.run(["swift", "--version"]).stdout.strip().splitlines()[0]
    mac_verdict(part, suites["base"], suites["head"], tree.values["system"])


# --- the library in Rust


RUST_SECONDS = 2400


def rust_library(tree, label):
    """The library in Rust of the app, built from nothing out of the side that is checked out, or None when that commit has none. Since 83dd0ecd6 packages link it, and SwiftPM does not build it."""
    app, built = tree.root / "rust/app", pathlib.Path(f"rust-{label}").resolve()
    # Git ignores this folder, so the library of the other side would stay in it.
    for folder in (app / "build", built):
        shutil.rmtree(folder, ignore_errors=True)
    if not (app / "build.sh").is_file():
        return None
    log = tree.out / f"{label}-rust.log"
    began = time.time()
    code = timed(["bash", str(WHERE / "rust-app.sh"), str(pathlib.Path("rust-tools").resolve())], log, RUST_SECONDS, cwd=app, env={**os.environ, "CARGO_TARGET_DIR": str(built)})
    print(f"check: {label} library in Rust exited {code} after {time.time() - began:.0f} s", flush=True)
    shutil.rmtree(built, ignore_errors=True)
    library = app / "build" / ("libloom_bridge.dylib" if sys.platform == "darwin" else "libloom_bridge.a")
    if code or not library.is_file():
        # rustup complains about $HOME in the container and goes on.
        said = [line.strip() for line in check.ANSI.sub("", log.read_text(errors="replace")).splitlines() if line.strip() and not re.match(r"error: (?:\$HOME |euid-obtained )", line)]
        raise SystemExit(f"check: the library in Rust of the {label} was not built, exit code {code}, so its packages can't be linked: {'; '.join([line for line in said if line.startswith('error')][:5] or said[-3:]) or 'the log is empty'}")
    return library


def rust_link(library):
    """The flags that link this library into every program and every bundle of tests on Linux.

    With TELEGRAM_ENGINE the manifest of TelegramRust leaves it out, because in the app it is a part of the library of the window. SwiftPM puts these flags behind the objects and the libraries of the program,
    so the linker takes from the archive what is still missing, and nothing where a manifest already links it. All of it would then be there twice (run 52162793422).
    It needs the mathematics of the system, which only a program with Foundation has anyway (run 52189592743)."""
    return ("-Xlinker", str(library), "-Xlinker", "-lm") if library else ()


def rust_said(library):
    """What the result says about it."""
    return {"sha256": hashlib.sha256(library.read_bytes()).hexdigest(), "bytes": library.stat().st_size} if library else None


# --- linux


def dumped(folder, environment):
    return json.loads(check.run(["swift", "package", "--package-path", str(folder), "dump-package"], env=environment).stdout)


def as_on_mac(source):
    return re.sub(r"\bos\((\w+)\)", lambda match: "true" if match[1] == "macOS" else "false", source)


def code_targets(manifest):
    return {target["name"] for target in manifest["targets"] if target["type"] in CHECKED and "Tests" not in pathlib.PurePath(target.get("path") or "").parts}


def test_targets(manifest):
    return {target["name"] for target in manifest["targets"] if target["type"] == "test"}


def expected_targets(tree, environment):
    """The modules the package has on the Mac, without the ones the base allows to be Mac only, and its test targets there."""
    with tempfile.TemporaryDirectory() as scratch:
        place = pathlib.Path(scratch) / tree.values["package"]
        place.mkdir()
        (place / "Package.swift").write_text(as_on_mac((tree.package / "Package.swift").read_text()))
        manifest = dumped(place, environment)
    allowed = json.loads(tree.git("show", f"{tree.values['base']}:{ALLOW}", check_exit=False) or "{}").get("mac_only", {})
    return {name for name in code_targets(manifest) if f"{tree.values['package']}/{name}" not in allowed}, test_targets(manifest)


PROBE = """// swift-tools-version:5.9
import PackageDescription

let package = Package(name: "LinkProbe", dependencies: [.package(name: "%(package)s", path: "%(folder)s")], targets: [
    .executableTarget(name: "LinkProbe", dependencies: [.product(name: "LoomCIEverything", package: "%(package)s")], path: "Sources"),
])
"""


def link_everything(tree, label, targets, environment, flags=()):
    """An executable with every library module of the package, because a library alone is never linked."""
    manifest = tree.package / "Package.swift"
    original = manifest.read_text()
    folder = pathlib.Path(f"probe-{label}").resolve()
    (folder / "Sources").mkdir(parents=True, exist_ok=True)
    (folder / "Sources/main.swift").write_text('print("linked")\n')
    (folder / "Package.swift").write_text(PROBE % {"package": tree.values["package"], "folder": tree.package})
    log = tree.out / f"{label}-link.log"
    try:
        manifest.write_text(original + f"\npackage.products.append(.library(name: \"LoomCIEverything\", targets: {json.dumps(sorted(targets))}))\n")
        code = timed(["swift", "run", "--package-path", str(folder), *flags, "LinkProbe"], log, BUILD_SECONDS, cwd=tree.root, env=environment)
    finally:
        manifest.write_text(original)
    text = log.read_text(errors="replace")
    ran = "linked" in text.splitlines()
    return {"exit": code, "ran": ran, "targets": sorted(targets), "errors": [] if code == 0 and ran else build_errors(text) or [text[-600:]]}


def native_engine(folder):
    """The Rust library that a program with Postbox or TelegramCore links."""
    built = folder / "native/target/release"
    if not list(built.glob("libclient_native.*")):
        check.run(["bash", str(WHERE / "rust.sh")], cwd=folder)
    if not list(built.glob("libclient_native.*")):
        raise SystemExit("check: the engine has no Rust library")
    return built


# A source line of a compiler message, for example "/…/source/packages/Demo/Sources/A.swift:3:8: error: …".
PLACED = re.compile(r"(?:^|/source/)(packages/[^:]+):\d+:\d+: (?:fatal )?error: ")
# SwiftPM about a manifest, for example "error: 'demo': product 'X' required by package 'demo' target 'Demo' not found".
MANIFEST = re.compile(r"\bproduct '|\btarget '|\bdependency '|\bSource files for target\b|\binvalid custom path\b|\bpublic headers\b", re.I)
UNDEFINED = re.compile(r"undefined (?:reference|symbol)", re.I)
# Faults of the machine, the network or the compiler itself. They say nothing about a package.
MACHINE = re.compile(r"No space left|out of memory|Could not resolve|Connection (?:reset|refused|timed out)|timed out|unable to access|[Ff]ailed to clone|[Ff]ailed downloading|"
                     r"due to signal|Stack dump|\bKilled\b|Resource temporarily unavailable|Too many open files|SwiftPM crashed")


def machine_faults(text):
    """Lines about the machine. Lines with source code are left out, because code may have the same words."""
    return [line.strip() for line in check.ANSI.sub("", text).splitlines() if MACHINE.search(line) and not PLACED.search(line) and not re.match(r"\s*(?:\d+\s*)?\|", line)][:10]


def cause(line, package, changed):
    """Why an error line is a fault of the package or of something the head changes, or None."""
    names = {package.lower(), *(path.split("/")[1].lower() for path in changed if path.startswith("packages/"))}
    placed = PLACED.search(line)
    if placed:
        return "compile_error" if placed[1].startswith(f"packages/{package}/") or placed[1] in changed else None
    if MANIFEST.search(line) and any(f"'{name}'" in line.lower() for name in names):
        return "manifest_error"
    return "undefined_symbol" if UNDEFINED.search(line) else None


def passed_tests(suite):
    return {name for name, outcome in outcomes(suite).items() if outcome == "passed"} if suite else set()


def base_proof(package, changed, base, head):
    """Whether the package does not build or test whole on the base, for a reason that lies in the code.

    `proven` has such a reason. `partial` builds whole and passes, but the head runs more tests; the verdict compares them with the Mac.
    `whole` leaves nothing to port. `unclear` failed for a reason that may be the machine's, which proves nothing.
    """
    reasons, suite, linked = [], base["suite"], base["link"]

    def reason(code, text):
        reasons.append({"code": code, "text": text})

    if not base["exists"]:
        reason("no_package", f"packages/{package} does not exist on the base")
    for kind, code in (("targets", "no_linux_target"), ("test_targets", "no_linux_tests")):
        for name in sorted(set(base[kind]["missing"]) & set(head[kind]["on_linux"])):
            reason(code, f"{name} is in the Mac manifest of the base and SwiftPM leaves it out on Linux")
    broken = bool(base["stopped_at"] or suite and suite["build_exit"] or linked and (linked["exit"] or not linked["ran"]))
    for line in base["first_errors"]:
        code = cause(line, package, changed)
        if code and broken:
            reason(code, line)
    now = passed_tests(head["suite"])
    tests_broken = False
    if suite and not suite["build_exit"]:
        for name in sorted(set(suite["declared"]) - suite["targets"].keys()):
            if head["suite"] and head["suite"]["targets"].get(name, {}).get("passed"):
                reason("no_linux_tests", f"{name} has no test on Linux on the base")
        for name, outcome in sorted(outcomes(suite).items()):
            if outcome in ("failed", "not_run"):
                tests_broken = True
                if name in now:
                    reason("test_" + outcome, f"{name} {'fails' if outcome == 'failed' else 'never finishes'} twice on the base and passes on the head")
    new = sorted(now - passed_tests(suite))
    timeouts = [name for name, target in (suite or {"targets": {}})["targets"].items() if TIMED_OUT in target.get("exits", [target["exit"]])]
    unclear = [*base["machine_faults"], *(f"{name} took longer than {TEST_SECONDS} s" for name in timeouts)]
    if TIMED_OUT in (suite and suite["build_exit"], linked and linked["exit"]):
        unclear.append(f"a build took longer than {BUILD_SECONDS} s")
    if unclear or (broken or tests_broken) and not reasons:
        state = "unclear"
    elif reasons:
        state = "proven"
    else:
        state = "partial" if new else "whole"
    return {"state": state, "reasons": reasons[:40], "first_errors": base["first_errors"], "machine_faults": unclear, "new_tests": new}


def linux_verdict(part, package, changed, base, head, system="linux"):
    """The head must be whole. The base must not be, for a reason in the code; for a port to Windows it must be whole too."""
    # A port to Windows must lose nothing on Linux. What the base lacks there too is only reported.
    lacking = set(base["targets"]["missing"]) if system == "windows" else set()
    part.data["missing_on_both"] = sorted(lacking & set(head["targets"]["missing"]))
    for name in sorted(set(head["targets"]["missing"]) - lacking):
        part.error("no_linux_target", f"SwiftPM has no target {name} on Linux, so it is neither built nor linked there")
    suite, linked = head["suite"], head["link"]
    if head["stopped_at"]:
        part.error("build", f"SwiftPM can't read the {head['stopped_at']} of the head on Linux: {'; '.join(head['first_errors'][:5])}")
    elif suite["build_exit"]:
        part.error("build", f"the package does not build on Linux: {'; '.join(suite['build_errors'][:5])}")
    if linked and (linked["exit"] or not linked["ran"]):
        part.error("link", f"a program with every module of the package does not link or run: {'; '.join(linked['errors'][:5])}")
    if suite and not suite["build_exit"]:
        for name in sorted(set(suite["declared"]) - suite["targets"].keys()):
            part.error("empty_test_target", f"{name} is in the Linux manifest and none of its tests was found")
        found = outcomes(suite)
        if "passed" not in found.values():
            part.error("no_tests", "no test passed on Linux")
        for name, now in sorted(found.items()):
            if now in ("failed", "not_run"):
                part.error(now, f"{name} {'failed' if now == 'failed' else 'is listed and never finished'} on Linux")
        for name in sorted(passed_tests(base["suite"]) - found.keys()):
            part.error("disappeared", f"{name} passes on Linux on the base and does not exist on the head")
    proof = part.data["base_proof"] = base_proof(package, changed, base, head)
    if system == "windows" and proof["state"] == "proven":
        part.error("not_complete_yet", f"{package} is not whole on Linux on the base: {'; '.join(row['text'] for row in proof['reasons'][:5])}")
    elif system == "linux" and proof["state"] == "whole":
        part.error("already_complete", f"{package} builds, links and passes the same tests on Linux on the base")
    elif proof["state"] == "unclear":
        part.error("base_unclear", f"the base failed for a reason that may not lie in the code: {'; '.join([*proof['machine_faults'], *proof['first_errors']][:5]) or 'no error was found in the logs'}")


def used_modules(folder, environment, packages):
    """Every module that the targets and tests of a package need on Linux, as `package/module` for those below `packages`, read from the manifests.

    It follows a product into every package that has one of that name and ignores conditions, so the list may be too long and never too short. A name that nothing has stops it."""
    root, manifests, waiting = os.path.realpath(folder), {}, [os.path.realpath(folder)]
    while waiting:
        place = waiting.pop()
        if place in manifests:
            continue
        manifest = manifests[place] = dumped(place, environment)
        for dependency in manifest["dependencies"]:
            (kind, value), = dependency.items()
            if kind != "fileSystem":
                raise ValueError(f"{place} depends on a package that is no folder: {kind}")
            waiting.append(os.path.realpath(value[0]["path"]))
    targets = {(place, target["name"]): target for place, manifest in manifests.items() for target in manifest["targets"]}
    products = {}
    for place, manifest in manifests.items():
        for product in manifest["products"]:
            products.setdefault(product["name"], set()).update((place, name) for name in product["targets"])
        for target in manifest["targets"]:
            if target["type"] == "plugin":
                products.setdefault(target["name"], set()).add((place, target["name"]))
    found, waiting = set(), [key for key in targets if key[0] == root]
    while waiting:
        key = waiting.pop()
        if key in found:
            continue
        found.add(key)
        for dependency in [*targets[key]["dependencies"], *(targets[key].get("pluginUsages") or [])]:
            (kind, value), = dependency.items()
            if kind not in ("target", "byName", "product", "plugin"):
                raise ValueError(f"{key[1]} depends on something unknown: {kind}")
            own = (key[0], value[0])
            needs = {own} if kind != "product" and own in targets else products.get(value[0])
            if not needs or not needs <= targets.keys():
                raise ValueError(f"{key[1]} depends on {value[0]}, which no manifest has")
            waiting += needs
    inside = os.path.realpath(packages) + os.sep
    return sorted(f"{place[len(inside):]}/{name}" for place, name in found if place.startswith(inside))


def linux_side(tree, label, engine_folder, environment):
    """Build, link and test one commit with SwiftPM. A step that fails is a result here, not an exception."""
    nothing = {"expected": [], "on_linux": [], "missing": []}
    side = {"exists": (tree.package / "Package.swift").is_file(), "stopped_at": None, "targets": nothing, "test_targets": nothing, "uses_engine": False, "suite": None, "link": None,
            "first_errors": [], "machine_faults": [], "modules": None}
    if not side["exists"]:
        return side
    library = rust_library(tree, label)
    side["rust_library"], flags = rust_said(library), rust_link(library)
    scratch = pathlib.Path(f"build-{label}").resolve()
    manifests = ["swift", "package", "--package-path", str(tree.package), "--scratch-path", str(scratch)]
    for step, command in (("manifest", ["dump-package"]), ("dependencies", ["show-dependencies", "--format", "json"])):
        done = check.run([*manifests, *command], env=environment, check=False)
        if done.returncode:
            text = done.stdout + done.stderr
            (tree.out / f"{label}-{step}.log").write_text(text)
            return {**side, "stopped_at": step, "first_errors": build_errors(text), "machine_faults": machine_faults(text)}
        if step == "manifest":
            manifest = json.loads(done.stdout)
            for key, there, here in zip(("targets", "test_targets"), expected_targets(tree, environment), (code_targets(manifest), test_targets(manifest))):
                side[key] = {"expected": sorted(there), "on_linux": sorted(here), "missing": sorted(there - here)}
        else:
            side["uses_engine"] = str(engine_folder) in done.stdout
            if label == "head":
                # Without the list the verdict accepts no old fault of upstream.
                try:
                    side["modules"] = used_modules(tree.package, environment, tree.root / "packages")
                except (Exception, SystemExit) as error:
                    print(f"check: the modules of the package can't be listed: {type(error).__name__}: {str(error)[:600]}", flush=True)
    if side["uses_engine"]:
        native_library = native_engine(engine_folder)
        environment = {**environment, "LD_LIBRARY_PATH": ":".join(filter(None, [str(native_library), environment.get("LD_LIBRARY_PATH")]))}
    suite = side["suite"] = run_suite(tree, label, flags, environment, repeat=label == "base")
    linked = side["link"] = link_everything(tree, label, {target["name"] for target in manifest["targets"] if target["type"] == "regular"}, environment, flags)
    side["first_errors"] = list(dict.fromkeys([*suite.get("build_errors", []), *linked["errors"]]))[:40]
    for name, broken in (("build", suite["build_exit"]), ("link", linked["errors"])):
        if broken:
            side["machine_faults"] += machine_faults((tree.out / f"{label}-{name}.log").read_text(errors="replace"))
    for folder in (scratch, pathlib.Path(f"probe-{label}")):
        shutil.rmtree(folder, ignore_errors=True)
    return side


def linux(part, tree):
    if sys.platform != "linux":
        raise SystemExit("check: this job needs Linux")
    part.data.update(tree.clone())
    engine_folder = unpack_engine()
    environment = {**os.environ, "TELEGRAM_ENGINE": str(engine_folder)}
    part.data["swift"] = check.run(["swift", "--version"]).stdout.strip().splitlines()[0]
    part.data["absent"], sides = {}, {}
    for label in ("base", "head"):
        tree.checkout(label)
        # Nothing here builds tgcalls for Linux. Without its sources the package leaves out what links it, and the verdict names those modules.
        part.data["absent"][label] = tree.submodules(without=("submodules/tgcalls",))
        if label == "base" or tree.git("rev-parse", f"{tree.values['base']}:{native.IOS}") != tree.git("rev-parse", f"HEAD:{native.IOS}"):
            part.data["telegram_ios"] = tree.ios()
        if label == "head":
            tree.damage()
        sides[label] = linux_side(tree, label, engine_folder, environment)
        part.data.update({f"{label}_{key}" if label == "base" or key == "suite" else key: value for key, value in sides[label].items()})
        part.write()
    changed = tree.git("diff", "--name-only", tree.values["base"], tree.values["head"]).splitlines()
    linux_verdict(part, tree.values["package"], changed, sides["base"], sides["head"], tree.values["system"])


# --- verdict


def combine(values, needs, parts, run):
    """One result for the run. A job that is missing, red without a reason or about other commits is an error."""
    errors, upstream, accepted = [], [], []
    if values["breakage"]:
        errors.append({"job": "verdict", "code": "breakage", "text": f"the head was broken on purpose with {values['breakage']}"})
    for job in JOBS:
        conclusion, part = needs.get(job, {}).get("result", "missing"), parts.get(job)

        def refuse(code, text):
            errors.append({"job": job, "code": code, "text": text})

        if part is None:
            refuse("no_result", f"the job left no result, its conclusion is {conclusion}")
            continue
        if part.get("job") != job or {key: part.get(key) for key in values} != values:
            refuse("other_run", "the result is about another job, package or commit")
        if part.get("finished") is not True:
            refuse("unfinished", f"the job stopped before its end, its conclusion is {conclusion}")
        found = part.get("errors"), part.get("upstream")
        if not all(isinstance(rows, list) for rows in found):
            refuse("bad_result", "the result has no lists of errors")
            continue
        for rows, target in zip(found, (errors, upstream)):
            target += [{"job": job, **row} for row in rows]
        if conclusion != ("failure" if any(found) else "success"):
            refuse("conclusion", f"the job is {conclusion} with {len(found[0])} errors and {len(found[1])} upstream errors")
    leftovers, used = (parts.get("lint") or {}).get("leftovers"), (parts.get("linux") or {}).get("modules")
    if not isinstance(leftovers, list):
        if parts.get("lint"):
            errors.append({"job": "lint", "code": "bad_result", "text": "the result has no list of old faults"})
        leftovers = []
    known = isinstance(used, list) and any(str(name).startswith(values["package"] + "/") for name in used)
    for row in leftovers:
        row = {"job": "lint", **row}
        if known and row.get("modules") and not set(row["modules"]) & set(used):
            accepted.append(row)
        else:
            upstream.append({**row, "why": "the package uses this module" if known else "nobody knows which modules the package uses"})
    proof = dict((parts.get("linux") or {}).get("base_proof") or {"state": "none"})
    on_mac = passed_tests((parts.get("mac") or {}).get("base_suite"))
    if values["system"] == "linux" and proof["state"] == "partial":
        proof["ported_tests"] = sorted(on_mac & set(proof["new_tests"]))
        if not proof["ported_tests"]:
            errors.append({"job": "linux", "code": "already_complete", "text": "the base builds whole on Linux, and no new test there is one that the Mac ran before"})
    elif proof["state"] == "none" and not errors:
        errors.append({"job": "linux", "code": "no_proof", "text": "the job says nothing about the base"})
    proof["mac_tests_not_on_linux"] = sorted(on_mac - passed_tests((parts.get("linux") or {}).get("head_suite")))
    return {"verdict": "fail" if errors else "upstream" if upstream else "pass", **values, **run, "proof": proof, "errors": errors, "upstream": upstream, "accepted": accepted, "jobs": {job: parts.get(job) for job in JOBS}}


def verdict(values, out):
    parts = {}
    for job in JOBS:
        with contextlib.suppress(OSError, ValueError):
            parts[job] = json.loads((pathlib.Path("artifact") / f"part-{job}" / f"{job}.json").read_text())
    result = combine(values, json.loads(os.environ["NEEDS"]), parts, {"id": os.environ["ID"], "run": os.environ["GITHUB_RUN_ID"], "ci_sha": os.environ["GITHUB_SHA"]})
    (out / "result.json").write_text(json.dumps(result, indent=1) + "\n")
    print(json.dumps({key: value for key, value in result.items() if key != "jobs"}, indent=1))
    sys.exit(result["verdict"] != "pass")


def main(command):
    values = read_values(os.environ)
    out = pathlib.Path("out").resolve()
    out.mkdir(exist_ok=True)
    if command == "verdict":
        verdict(values, out)
    tree = Tree(values, out)
    if command == "libraries":
        return libraries(tree)
    part = Part(command, values, out)
    part.data["machine"] = platform.platform()
    with part.running():
        {"engine": engine, "native": native_libraries, "lint": lint, "linux": linux, "mac": mac}[command](part, tree)
    part.exit()


if __name__ == "__main__":
    main(sys.argv[1])
