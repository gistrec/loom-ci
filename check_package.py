#!/usr/bin/env python3
"""Prove that one commit makes a telegram-macos package complete on Linux and leaves the Mac as it was.

One command per job: `engine`, `native`, `lint`, `linux`, `mac`, `verdict`. `libraries` unpacks the native libraries for `lint` and `mac`.
Reads BASE_SHA, HEAD_SHA, PACKAGE, SYSTEM and BREAKAGE from the environment.

Every job writes out/<job>.json and starts it as unfinished, so a job that stops halfway leaves a refusal behind.
`errors` are faults of the head. `upstream` are faults that the base already has. Only a run without either passes.
"""
import contextlib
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
IOS_BRANCH = "loom-macos-pin"
TOOL = "tools/lint-linux"
BASELINE = "tools/lint-linux.baseline.json"
ALLOW = "tools/lint-linux.allow.json"
SUBMODULES = ["packages/Loom", "submodules/libprisma", "submodules/tlottie", "submodules/tinyasr", "submodules/nova", "submodules/tgcalls", "third-party/twidget", "third-party/widget-sandbox"]
LEVEL = "chat"  # every library there is: lint-linux needs the headers of all of them
LINT_SWIFT = "swift-6.2.3-RELEASE"
JOBS = ("engine", "native", "lint", "linux", "mac")
SYSTEMS = ("linux",)
CHECKED = ("regular", "executable")
TEST_SECONDS = 2400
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
        """telegram-ios with its history, which stage.py reads. Returns the commit used and whether it is the pinned one."""
        folder = self.root / native.IOS
        shutil.rmtree(folder, ignore_errors=True)
        check.run(["git", "clone", "--quiet", "--filter=blob:none", "--no-checkout", "--single-branch", "--branch", IOS_BRANCH, native.IOS_URL, str(folder)])
        pinned = self.git("rev-parse", "HEAD:" + native.IOS).strip()
        for commit in (pinned, native.IOS_SUBSTITUTE):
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
    ios = native.sources(tree.root, LEVEL)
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
    native.sources(tree.root, LEVEL)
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


def drift(committed, generated):
    """How a committed baseline differs from the one --update-baseline writes, apart from the total."""
    old, new = json.loads(committed), json.loads(generated)
    found = set()
    for name, before, after in (("module", recorded_modules(old), recorded_modules(new)), ("package", set(old.get("packages", [])), set(new.get("packages", [])))):
        found |= {f"{name} {item} is not recorded" for item in after - before} | {f"{name} {item} should not be recorded" for item in before - after}
    if not found and with_true_total(committed)[0] != generated:
        found.add("the text is not what --update-baseline writes")
    return found


def package_state(report, package):
    """Whether a package compiles whole. Modules that only exist on the Mac don't count, but one real module must."""
    modules = {name: result["state"] for name, result in report["packages"].get(package, {}).items()}
    complete = "passed" in modules.values() and all(state in COMPLETE for state in modules.values())
    return {"complete": complete, "modules": modules}


def lint_verdict(part, package, base, head):
    """Compare two sides, each with `baseline`, `generated` and `report`."""
    for side, record in ((base, part.upstream), (head, part.error)):
        wrong = with_true_total(side["baseline"])[1]
        if wrong:
            record("baseline_total", f"{BASELINE} of the {side['label']} says {wrong[0]} modules and lists {wrong[1]}; {TOOL} refuses such a file. The other checks here ran on a copy with the right number")
    known = drift(base["baseline"], base["generated"])
    for text in sorted(drift(head["baseline"], head["generated"])):
        (part.upstream if text in known else part.error)("baseline_content", text + (" (the base has the same fault)" if text in known else ""))

    before, after = package_state(base["report"], package), package_state(head["report"], package)
    part.data["package_state"] = {"base": before, "head": after}
    if before["complete"]:
        part.error("already_complete", f"{package} compiles whole on the base")
    if not after["complete"]:
        waiting = sorted(name for name, state in after["modules"].items() if state not in COMPLETE)
        part.error("incomplete", f"{package} does not compile whole on the head: {', '.join(waiting) or 'no module compiles'}")
    hidden = sorted(f"{name}/{module}" for name, modules in head["report"]["packages"].items() for module, result in modules.items()
                    if result["state"] == "mac" and base["report"]["packages"].get(name, {}).get(module, {}).get("state") != "mac")
    for name in hidden:
        part.error("newly_mac_only", f"{name} is declared Mac only by the head, so its missing Linux side no longer counts")

    def state(side, name):
        owner, module = name.split("/", 1)
        return side["report"]["packages"].get(owner, {}).get(module, {}).get("state", "gone")

    changes = {name: (state(base, name), state(head, name)) for name in sorted(recorded_modules(json.loads(base["baseline"])))}
    part.data["recorded"] = {"modules": len(changes), "passed_on_head": sum(now == "passed" for _, now in changes.values())}
    for name, (then, now) in changes.items():
        if now != "passed":
            text = f"{name} is recorded as portable: {then} on the base, {now} on the head"
            (part.error if then == "passed" else part.upstream)("recorded_module", text)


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
    lint_verdict(part, tree.values["package"], *sides)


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


def target_result(listed, text, code):
    """The outcomes of one test target, with the listed tests that never finished."""
    # check.py takes the line "Test run started." for a test named run that never ends.
    text = re.sub(r"^.*\bTest run started\.\s*$", "", check.ANSI.sub("", text), flags=re.M)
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


def run_suite(tree, label, build_flags=(), environment=None):
    """Build a package with its tests and run every test target in a process of its own."""
    scratch = pathlib.Path(f"build-{label}").resolve()
    place = ["--package-path", str(tree.package), "--scratch-path", str(scratch), *build_flags]
    environment = {**os.environ, **(environment or {})}
    log = tree.out / f"{label}-build.log"
    began = time.time()
    with open(log, "w") as stream:
        code = subprocess.run(["swift", "build", "--build-tests", *place], cwd=tree.root, env=environment, stdout=stream, stderr=subprocess.STDOUT).returncode
    print(f"check: {label} build exited {code} after {time.time() - began:.0f} s", flush=True)
    suite = {"build_exit": code, "targets": {}}
    if code:
        suite["build_errors"] = build_errors(log.read_text(errors="replace"))
        return suite
    listing = check.run(["swift", "test", "list", "--skip-build", *place], cwd=tree.root, env=environment, check=False)
    (tree.out / f"{label}-list.log").write_text(listing.stdout + listing.stderr)
    if listing.returncode:
        raise SystemExit(f"check: swift test list on the {label} exited {listing.returncode}\n{listing.stderr[-1500:]}")
    targets = split_list(listing.stdout)
    suite["declared"] = []
    for target in dumped(tree.package, environment)["targets"]:
        if target["type"] == "test":
            suite["declared"].append(target["name"])
            names = objective_c_tests(tree.package / (target.get("path") or f"Tests/{target['name']}")) if sys.platform == "darwin" else set()
            if names and target["name"] not in targets:
                targets[target["name"]] = {"xctest": names, "swift_testing": 0, "objective_c": True}
    for name, listed in sorted(targets.items()):
        log = tree.out / f"{label}-{name}.log"
        command, variables = ["swift", "test", "--skip-build", *place, "--filter", f"^{name}\\."], environment
        if listed.get("objective_c"):
            command, variables = objective_c_command(place, environment, listed["xctest"])
        with open(log, "w") as stream:
            try:
                code = subprocess.run(command, cwd=tree.root, env=variables, stdout=stream, stderr=subprocess.STDOUT, timeout=TEST_SECONDS).returncode
            except subprocess.TimeoutExpired:
                code = 124
        result = suite["targets"][name] = target_result(listed, log.read_text(errors="replace"), code)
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


def mac_verdict(part, base, head):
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
    if "passed" not in after.values():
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
        suites[label] = part.data[label + "_suite"] = run_suite(tree, label, native.build_flags(tree.root))
        part.write()
    part.data["telegram_ios"] = check.run(["git", "rev-parse", "HEAD"], cwd=tree.root / native.IOS).stdout.strip()
    part.data["swift"] = check.run(["swift", "--version"]).stdout.strip().splitlines()[0]
    mac_verdict(part, suites["base"], suites["head"])


# --- linux


def dumped(folder, environment):
    return json.loads(check.run(["swift", "package", "--package-path", str(folder), "dump-package"], env=environment).stdout)


def as_on_mac(source):
    return re.sub(r"\bos\((\w+)\)", lambda match: "true" if match[1] == "macOS" else "false", source)


def code_targets(manifest):
    return {target["name"] for target in manifest["targets"] if target["type"] in CHECKED and "Tests" not in pathlib.PurePath(target.get("path") or "").parts}


def expected_targets(tree, environment):
    """Every module the package has on the Mac, without the ones the base allows to be Mac only."""
    with tempfile.TemporaryDirectory() as scratch:
        place = pathlib.Path(scratch) / tree.values["package"]
        place.mkdir()
        (place / "Package.swift").write_text(as_on_mac((tree.package / "Package.swift").read_text()))
        names = code_targets(dumped(place, environment))
    allowed = json.loads(tree.git("show", f"{tree.values['base']}:{ALLOW}", check_exit=False) or "{}").get("mac_only", {})
    return {name for name in names if f"{tree.values['package']}/{name}" not in allowed}


PROBE = """// swift-tools-version:5.9
import PackageDescription

let package = Package(name: "LinkProbe", dependencies: [.package(name: "%(package)s", path: "%(folder)s")], targets: [
    .executableTarget(name: "LinkProbe", dependencies: [.product(name: "LoomCIEverything", package: "%(package)s")], path: "Sources"),
])
"""


def link_everything(tree, targets, environment):
    """An executable with every library module of the package, because a library alone is never linked."""
    manifest = tree.package / "Package.swift"
    original = manifest.read_text()
    folder = pathlib.Path("probe").resolve()
    (folder / "Sources").mkdir(parents=True, exist_ok=True)
    (folder / "Sources/main.swift").write_text('print("linked")\n')
    (folder / "Package.swift").write_text(PROBE % {"package": tree.values["package"], "folder": tree.package})
    log = tree.out / "link.log"
    try:
        manifest.write_text(original + f"\npackage.products.append(.library(name: \"LoomCIEverything\", targets: {json.dumps(sorted(targets))}))\n")
        with open(log, "w") as stream:
            code = subprocess.run(["swift", "run", "--package-path", str(folder), "LinkProbe"], cwd=tree.root, env=environment, stdout=stream, stderr=subprocess.STDOUT).returncode
    finally:
        manifest.write_text(original)
    text = log.read_text(errors="replace")
    ran = "linked" in text.splitlines()
    return {"exit": code, "ran": ran, "targets": sorted(targets), "errors": [] if code == 0 and ran else build_errors(text) or [text[-600:]]}


def native_engine(folder):
    """The Rust library that a program with Postbox or TelegramCore links."""
    check.run(["bash", str(WHERE / "rust.sh")], cwd=folder)
    built = folder / "native/target/release"
    if not list(built.glob("libclient_native.*")):
        raise SystemExit("check: the engine has no Rust library")
    return built


def linux_verdict(part, expected, manifest, suite, linked):
    targets = code_targets(manifest)
    missing = sorted(expected - targets)
    part.data["targets"] = {"expected": sorted(expected), "on_linux": sorted(targets), "missing": missing}
    for name in missing:
        part.error("no_linux_target", f"SwiftPM has no target {name} on Linux, so it is neither built nor linked there")
    if suite["build_exit"]:
        part.error("build", f"the package does not build on Linux: {'; '.join(suite['build_errors'][:5])}")
    if linked["exit"] or not linked["ran"]:
        part.error("link", f"a program with every module of the package does not link or run: {'; '.join(linked['errors'][:5])}")
    if suite["build_exit"]:
        return
    for name in sorted(set(suite["declared"]) - suite["targets"].keys()):
        part.error("empty_test_target", f"{name} is in the Linux manifest and none of its tests was found")
    found = outcomes(suite)
    if "passed" not in found.values():
        part.error("no_tests", "no test passed on Linux")
    for name, now in sorted(found.items()):
        if now in ("failed", "not_run"):
            part.error(now, f"{name} {'failed' if now == 'failed' else 'is listed and never finished'} on Linux")


def linux(part, tree):
    if sys.platform != "linux":
        raise SystemExit("check: this job needs Linux")
    part.data.update(tree.clone())
    engine_folder = unpack_engine()
    environment = {**os.environ, "TELEGRAM_ENGINE": str(engine_folder)}
    tree.checkout("head")
    # Nothing here builds tgcalls for Linux. Without its sources the package leaves out what links it, and the verdict names those modules.
    part.data["absent"] = tree.submodules(without=("submodules/tgcalls",))
    part.data["telegram_ios"] = tree.ios()
    tree.damage()
    part.data["swift"] = check.run(["swift", "--version"]).stdout.strip().splitlines()[0]
    manifest = dumped(tree.package, environment)
    dependencies = check.run(["swift", "package", "--package-path", str(tree.package), "--scratch-path", str(pathlib.Path("build-linux").resolve()), "show-dependencies", "--format", "json"], env=environment).stdout
    part.data["uses_engine"] = str(engine_folder) in dependencies
    if part.data["uses_engine"]:
        library = native_engine(engine_folder)
        environment["LD_LIBRARY_PATH"] = ":".join(filter(None, [str(library), environment.get("LD_LIBRARY_PATH")]))
    suite = part.data["head_suite"] = run_suite(tree, "linux", environment=environment)
    part.write()
    libraries = {target["name"] for target in manifest["targets"] if target["type"] == "regular"}
    linked = part.data["link"] = link_everything(tree, libraries, environment)
    linux_verdict(part, expected_targets(tree, environment), manifest, suite, linked)


# --- verdict


def combine(values, needs, parts, run):
    """One result for the run. A job that is missing, red without a reason or about other commits is an error."""
    errors, upstream = [], []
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
    return {"verdict": "fail" if errors else "upstream" if upstream else "pass", **values, **run, "errors": errors, "upstream": upstream, "jobs": {job: parts.get(job) for job in JOBS}}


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
