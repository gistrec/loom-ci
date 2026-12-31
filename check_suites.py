#!/usr/bin/env python3
"""Run the whole test suite of one telegram-macos package on chosen commits, with the engine and the native libraries that it needs.

One command per job: `engine`, `native`, `linux`, `mac`. `libraries` unpacks the native libraries for `mac`.
Reads BASE_SHA, HEAD_SHA, RED_SHA, MUTANT_SHA, PACKAGE, MAC and LINUX from the environment.

With RED_SHA or MUTANT_SHA the tests run on the head and on those commits, which must lie on top of it. Without them they run on the base and the head.
This script judges nothing: a failed test or a file that does not compile is a result, and the job is green. It is red when it does not know what happened.
"""
import hashlib
import json
import os
import pathlib
import platform
import re
import shutil
import sys

import check
import check_package as cp
import native


def read_values(environment):
    values = {key: environment.get(name, "") for key, name in (("base", "BASE_SHA"), ("head", "HEAD_SHA"), ("red", "RED_SHA"), ("mutant", "MUTANT_SHA"), ("package", "PACKAGE"), ("mac", "MAC"), ("linux", "LINUX"))}
    commits = [values[key] for key in ("base", "head", "red", "mutant") if values[key] or key in ("base", "head")]
    if not all(check.SHA.fullmatch(commit) for commit in commits) or len(set(commits)) != len(commits):
        raise SystemExit("check: base, head, red and mutant must be different full commit hashes")
    if not re.fullmatch(r"\w+", values["package"]) or not {values["mac"], values["linux"]} <= {"true", "false"}:
        raise SystemExit("check: bad package, mac or linux")
    if values["mac"] == "true" and (values["red"] or values["mutant"]):
        raise SystemExit("check: the Mac runs only the base and the head")
    if values["linux"] == "false" and values["mac"] == "false":
        raise SystemExit("check: without Linux and the Mac nothing would run")
    return values


def sides(values):
    return ["head", *(key for key in ("red", "mutant") if values[key])] if values["red"] or values["mutant"] else ["base", "head"]


class Tree(cp.Tree):
    def clone(self):
        """All commits of the run. The red commit and the mutant have the head as their only parent."""
        found = super().clone()
        for key in ("red", "mutant"):
            commit = self.values[key]
            if commit:
                self.git("fetch", "--quiet", "--filter=blob:none", f"https://github.com/{cp.FORK}.git", commit)
                if self.git("rev-list", "--parents", "-n", "1", commit).split() != [commit, self.values["head"]]:
                    raise SystemExit(f"check: the only parent of {key} must be the head")
        return found


def known_failure(suite, log, label):
    """Refuse a build that failed for a reason that may not lie in the code: then nobody knows what the tests say."""
    if not suite["build_exit"]:
        return
    if suite["build_exit"] == cp.TIMED_OUT:
        raise SystemExit(f"check: the build of the {label} timed out after {cp.BUILD_SECONDS} s, its log ends with: {(cp.plain_log(log).strip().splitlines() or ['nothing'])[-1][:200]}")
    faults = cp.machine_faults(log)
    if faults or not any(cp.PLACED.search(line) for line in suite["build_errors"]):
        raise SystemExit(f"check: the build failed and no line of the code is to blame: {'; '.join([*faults, *suite['build_errors']][:5]) or 'no error in the log'}")


def failed_twice(result, first, again):
    """The XCTest tests that both runs report as failed. In `failed` there are also tests that took the process down, or that the second run did not reach."""
    if "exits" not in result:
        return []
    said = [{f"{match[1] or match[3]}.{match[2] or match[4]}" for match in re.finditer(r"Test Case '(?:-\[(?:\w+\.)?(\w+) (\w+)\]|(?:\w+\.)?(\w+)\.(\w+))' failed ", cp.plain_log(log.read_text(errors="replace")))} for log in (first, again)]
    return sorted(set(result["failed"]) & said[0] & said[1])


def alone(tree, label, name, result, flags, environment):
    """Fill in the tests that a crash kept from finishing in both runs: each of their classes runs in a process of its own, twice if it goes wrong. An outcome that the whole target gave stays."""
    result["alone"] = {}
    command = ["swift", "test", "--skip-build", "--package-path", str(tree.package), "--scratch-path", str(pathlib.Path(f"build-{label}").resolve()), *flags]
    for group in sorted({test.split(".")[0] for test in result["not_run"] if re.fullmatch(r"\w+\.\w+", test)}):
        listed = {"xctest": {test for test in result["not_run"] if test.startswith(f"{group}.")}, "swift_testing": 0}
        logs, runs = [tree.out / f"{label}-{name}-{group}{end}.log" for end in ("", "-again")], []
        for log in logs:
            code = cp.timed([*command, "--filter", f"^{name}\\.{group}/"], log, cp.TEST_SECONDS, cwd=tree.root, env=environment)
            runs.append(cp.target_result(listed, log.read_text(errors="replace"), code))
            if code == cp.TIMED_OUT or not (runs[0]["failed"] or runs[0]["not_run"]):
                break
        result["alone"][group] = [run["exit"] for run in runs]
        if cp.TIMED_OUT in result["alone"][group]:
            continue
        found = cp.steady(*runs, [log.read_text(errors="replace") for log in logs]) if len(runs) == 2 else runs[0]
        if check.PROCESS in found["failed"]:
            continue  # every test ended and the process still failed, so nobody knows whose fault it is
        if "apart" in found:
            result["apart"] = True
        for key in ("passed", "failed", "skipped"):
            result[key] = sorted({*result[key], *(listed["xctest"] & set(found[key]))})
        result["unsteady"] = sorted({*result.get("unsteady", ()), *(listed["xctest"] & set(found.get("unsteady", ())))})
        result["failed_twice"] = sorted({*result["failed_twice"], *(listed["xctest"] & set(failed_twice(found, *logs)))})
        result["not_run"] = sorted(set(result["not_run"]) - {*found["passed"], *found["failed"], *found["skipped"]})


def crash_reports(out, label, folder=pathlib.Path.home() / "Library/Logs/DiagnosticReports"):
    """Keep what macOS wrote about test processes that died, because their own output does not say where. For a person to read, nothing is judged by it."""
    for path in sorted(folder.glob("xctest*.ips")):
        shutil.move(str(path), str(out / f"{label}-crash-{path.name}"))


SCHEMES = "Telegram-Mac.xcworkspace/xcshareddata/xcschemes"
BUILT = "** TEST BUILD SUCCEEDED **"


def xcode_scheme(tree):
    """The Xcode scheme with which upstream tests this package on the Mac, None when it has none on one of the sides.

    SwiftPM links LoomUI both into libSharedCore.dylib and into the test bundle, and then a test that shows a view may crash. Xcode links it once."""
    found = set()
    for label in sides(tree.values):
        text = tree.git("show", f"{tree.values[label]}:packages/{tree.values['package']}/Tests/run-tests.sh", check_exit=False)
        # StoriesUI and four others carry a copy of the shared script instead of a call.
        match = re.search(r'''(?:/scripts/xcodebuild-package-tests\.sh" |exec xcodebuild test .* -workspace Telegram-Mac\.xcworkspace -scheme )(\w+) (?:-destination 'platform=macOS,arch=arm64' "OTHER_LDFLAGS=\\\$\(inherited\) \$\{flags\[\*\]\}" )?"\$@"\s*$''', text)
        found.add(match[1] if match and tree.git("ls-tree", tree.values[label], f"{SCHEMES}/{match[1]}.xcscheme").strip() else None)
    if len(found) != 1:
        raise SystemExit(f"check: the sides are tested in different ways on the Mac: {found}")
    return found.pop()


def every_target(text, package, targets):
    """The scheme with all test targets of the package. Upstream's leaves some out and names some of other packages."""
    rows = "".join(f'''<TestableReference skipped = "NO"><BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{name}" BuildableName = "{name}" BlueprintName = "{name}" ReferencedContainer = "container:packages/{package}"></BuildableReference></TestableReference>''' for name in targets)
    text, count = re.subn(r"<Testables>.*</Testables>", f"<Testables>{rows}</Testables>", text, flags=re.S)
    if count != 1:
        raise SystemExit("check: the scheme has no list of tests")
    return text


def by_scheme(root, package, scheme, targets):
    """{scheme: its test targets}. A target that the package's scheme leaves out has its own scheme or joins the package's.

    StoryCreationTests of StoriesUI has its own. Beside the others Xcode makes a framework of Colors, and the target does not link it (run 52102274824)."""
    def names(text, target):
        return re.search(rf'BlueprintIdentifier = "{target}"[^>]*ReferencedContainer = "container:packages/{package}"', text)
    found, text = {scheme: []}, (root / SCHEMES / f"{scheme}.xcscheme").read_text()
    for target in targets:
        own = root / SCHEMES / f"{target}.xcscheme"
        apart = not names(text, target) and own.exists() and names(own.read_text(), target)
        found.setdefault(target if apart else scheme, []).append(target)
    return {name: mine for name, mine in found.items() if mine}


def enumerated(data):
    """{target: its tests} from `xcodebuild -enumerate-tests`."""
    found, names = {}, [row["identifier"] for value in data["values"] for row in value["enabledTests"]]
    # A class without tests of its own, like the base class of others, stands there as `target/class`.
    names = [name for name in names if not re.fullmatch(r"\w+/\w+", name)]
    odd = [*data["errors"], *(name for name in names if name.count("/") != 2)]
    if odd:
        raise SystemExit(f"check: Xcode's list of the tests can't be read: {str(odd[0])[:300]}")
    for name in names:
        target, group, test = name.split("/")
        found.setdefault(target, set()).add(f"{group}.{test[:-2] if test.endswith('()') else test}")
    return found


RESTART = "Restarting after unexpected exit, crash, or test timeout"


def xcode_result(listed, text, code):
    """The outcomes of one test target. After a crash Xcode starts the process again and goes on, so a crash may not get lost behind the tests that follow."""
    result, open_, died = cp.target_result({"xctest": listed, "swift_testing": 0}, text, code), None, set()
    for match in map(check.XCTEST.search, cp.plain_log(text).splitlines()):
        if match:
            name = f"{match[1] or match[3]}.{match[2] or match[4]}"
            # The tests run one after the other, so a test that is still open when any starts has died.
            died |= {open_} if match[5] == "started" and open_ else set()
            open_ = name if match[5] == "started" else None
    died |= {open_} if open_ else set()
    failed = {*result["failed"], *died}
    # A crash between two tests belongs to none of them.
    if text.count(RESTART) > len(died):
        failed.add(check.PROCESS)
    return {**result, "passed": sorted(set(result["passed"]) - failed), "skipped": sorted(set(result["skipped"]) - failed), "failed": sorted(failed)}


TRIES = 3
# What decides the order in which Xcode builds the modules. A path right under packages/ or third-party/ is a submodule, and its manifest comes with it.
ORDER = re.compile(r"(?:^|/)Package(?:@swift-[\d.]+)?\.(?:swift|resolved)$|\.(?:xcodeproj|xcworkspace)/|\.(?:xcscheme|xcconfig)$|^(?:scripts|submodules)/|^(?:packages|third-party)/[^/]+$")


def order_changed(tree):
    """The files of the change that say what is built and in which order."""
    return [path for path in tree.git("diff", "--name-only", "--no-renames", "-z", tree.values["base"], tree.values["head"]).split("\0") if ORDER.search(path)]


# Xcode's words when a test bundle links a target into itself that a dynamic library of its package holds as well. packages/PeerInfoUI does so since 65a0e26c.
REFUSED_LINK = re.compile(r"error: Swift package target '\w+' is linked as a static library by '[\w-]+' and '[\w-]+', but cannot be built dynamically because there is a package product with the same name\.")


def refused_link(suite, log):
    """Why Xcode did not even begin to build the tests, when that is its only complaint. What a target before it did, or a fault of the machine, must not get lost."""
    errors = suite.get("build_errors", [])
    alone = suite["build_exit"] not in (0, cp.TIMED_OUT) and suite.get("nothing_ran") is True and len(errors) == 1 and not cp.machine_faults(log)
    return errors[0] if alone and REFUSED_LINK.fullmatch(errors[0]) else ""


def swiftpm_suite(tree, label):
    """What cp.run_suite gives. SwiftPM builds the package once more when it stopped only at a module that a manifest does not name, and builds this module first."""
    flags, went_on = native.build_flags(tree.root), []
    for left in reversed(range(TRIES)):
        suite = cp.run_suite(tree, label, flags, repeat=True)
        log = tree.out / f"{label}-build.log"
        text = log.read_text(errors="replace")
        missing = [] if suite["build_exit"] in (0, cp.TIMED_OUT) or cp.machine_faults(text) else undeclared(tree, text)
        if not missing:
            return {**suite, "runner": "swiftpm", **({"went_on": went_on} if went_on else {})}
        if not left:
            raise SystemExit(f"check: the build of the {label} stopped {TRIES} times at a module that the manifest does not name on either side: {'; '.join(missing)}")
        print(f"check: the build of the {label} goes on after {'; '.join(missing)}, which the manifest does not name on either side", flush=True)
        went_on.append(missing)
        shutil.move(str(log), str(tree.out / f"{label}-stop-{len(went_on)}.log"))
        for module in sorted({line.rpartition(": ")[2] for line in missing}):
            first = tree.out / f"{label}-{module}-first-{len(went_on)}.log"
            code = cp.timed(["swift", "build", "--package-path", str(tree.package), "--scratch-path", str(pathlib.Path(f"build-{label}").resolve()), *flags, "--target", module], first, cp.BUILD_SECONDS, cwd=tree.root)
            faults = cp.machine_faults(first.read_text(errors="replace"))
            if code == cp.TIMED_OUT or faults:
                raise SystemExit(f"check: {module} could not be built first on the {label}: {'; '.join(faults) or 'timed out'}")
            # Another failure shows in the next build, which stops at the same place then.


def xcode_or_swiftpm(part, tree, scheme):
    """How a side is tested: by Xcode, or by SwiftPM when Xcode refuses to link the tests on the base already and the change edits no manifest.

    Then Xcode has to refuse the head with the same words. SwiftPM's own build system links such a bundle, but a test that shows a view may crash there."""
    def run(tree, label):
        suite = xcode_suite(tree, label, scheme)
        why, before = refused_link(suite, (tree.out / f"{label}-build.log").read_text(errors="replace")), part.data.get("xcode_refused", "")
        if label == "base" and why and not order_changed(tree):
            part.data["xcode_refused"] = why
        elif before and why != before:
            raise SystemExit(f"check: Xcode refuses to link the tests of the base and says something else about the {label}: {why or suite.get('build_errors') or 'it builds'}")
        elif not before:
            return suite
        print(f"check: Xcode refuses to link the tests of the {label}, so SwiftPM runs them: {why}", flush=True)
        shutil.move(str(tree.out / f"{label}-build.log"), str(tree.out / f"{label}-xcode.log"))
        shutil.rmtree(f"build-{label}", ignore_errors=True)
        return swiftpm_suite(tree, label)

    return run


def names_module(tree, path, module):
    """Whether the manifest names this module for the target that has the file. True as well when no target can be found, because then nobody knows."""
    package = "/".join(path.split("/")[:2])
    homes = {}
    for target in cp.dumped(tree.root / package, dict(os.environ))["targets"]:
        place = target.get("path") or f"{'Tests' if target['type'] == 'test' else 'Sources'}/{target['name']}"
        if path.startswith(f"{package}/{place.strip('/')}/"):
            homes[len(place)] = target
    if not homes:
        return True
    return any(names[0] == module for dependency in homes[max(homes)]["dependencies"] for names in dependency.values())


def undeclared(tree, build):
    """The imports at which a build stopped because a manifest does not name their module, when that is its only fault and the change edits neither these files nor what decides the order of the build.

    Then it is luck whether the module is compiled in time. Xcode starts again at the same target and stops there again, so it first has to build the rest. packages/TelegramUtils has such an import since 1b08655c."""
    found, errors = set(), cp.build_errors(build)
    # build_errors keeps 40 lines, so a full list may hide another error.
    if len(errors) >= 40:
        return []
    for line in errors:
        match = re.search(r"(?:^|/source/)(packages/[^:]+):\d+:\d+: error: (?:Unable to resolve module dependency:|no such module) '(\w+)'", line)
        if match:
            found.add((match[1], match[2]))
        # SwiftPM says it again under the line of the code and for the command.
        elif not re.match(r"error: Clang dependency scanning failure:|error: emit-module command failed with exit code 1 |\|\s*`- error: no such module '\w+'$", line):
            return []
    changed = tree.git("diff", "--name-only", "--no-renames", "-z", tree.values["base"], tree.values["head"]).split("\0")
    if order_changed(tree) or any(path in changed or names_module(tree, path, module) for path, module in found):
        return []
    return sorted(f"{path}: {module}" for path, module in found)


def xcode_suite(tree, label, scheme):
    """What cp.run_suite gives, by upstream's own script: every test target in a call and with an exit code of its own."""
    place, package = pathlib.Path(f"build-{label}").resolve(), tree.values["package"]
    suite = {"runner": "xcodebuild", "build_exit": 0, "targets": {}, "declared": [target["name"] for target in cp.dumped(tree.package, dict(os.environ))["targets"] if target["type"] == "test"]}
    schemes = by_scheme(tree.root, package, scheme, suite["declared"])
    scheme_of = {target: name for name, targets in schemes.items() for target in targets}
    for name, targets in schemes.items():
        path = tree.root / SCHEMES / f"{name}.xcscheme"
        path.write_text(every_target(path.read_text(), package, targets))
    flags = ["-derivedDataPath", str(place), "MACOSX_DEPLOYMENT_TARGET=12.0", "CODE_SIGNING_ALLOWED=NO", "COMPILER_INDEX_STORE_ENABLE=NO", "-skipMacroValidation"]

    def tests(name, end="", more=()):
        """The exit code of one target, and what the log says before and after its build was done. The first call builds nearly everything."""
        log = tree.out / f"{label}-{name}{end}.log"
        code = cp.timed(["bash", "scripts/xcodebuild-package-tests.sh", scheme_of[name], *flags, f"-only-testing:{name}", *more], log, cp.BUILD_SECONDS + cp.TEST_SECONDS, cwd=tree.root)
        build, built, text = log.read_text(errors="replace").partition(BUILT)
        with open(tree.out / f"{label}-build.log", "a") as stream:
            stream.write(build)
        log.write_text(text)
        return code, build, built, text

    def one_scheme(scheme, targets):
        """Tests these targets, or gives the fields of a build that failed. A build with another scheme replaces files that these bundles load, so nothing of them may come after it."""
        said, listed = {}, tree.out / f"{label}-{scheme}-list.json"
        for name in targets:
            for left in reversed(range(TRIES)):
                code, build, built, text = tests(name)
                if built:
                    break
                missing = [] if code == cp.TIMED_OUT else undeclared(tree, build)
                if not missing:
                    return {"build_exit": code or 1, "build_errors": cp.build_errors(build), "targets": {}, "nothing_ran": not said and not suite["targets"] and "went_on" not in suite}
                if not left:
                    raise SystemExit(f"check: the build of the {label} stopped {TRIES} times at a module that the manifest does not name on either side: {'; '.join(missing)}")
                print(f"check: the build of the {label} goes on after {'; '.join(missing)}, which the manifest does not name on either side", flush=True)
                suite.setdefault("went_on", []).append(missing)
                # Past the error, so that the module is there for the next call. Only a call without this setting says anything.
                tests(name, "-rest", ["-IDEBuildingContinueBuildingAfterErrors=YES"])
            said[name] = text, code
        check.run(["xcodebuild", "test-without-building", "-workspace", "Telegram-Mac.xcworkspace", "-scheme", scheme, "-destination", "platform=macOS,arch=arm64", "-derivedDataPath", str(place), "-disableAutomaticPackageResolution",
                   "-skipPackagePluginValidation", "-enumerate-tests", "-test-enumeration-style", "flat", "-test-enumeration-format", "json", "-test-enumeration-output-path", str(listed)], cwd=tree.root)
        names = enumerated(json.loads(listed.read_text()))
        if set(names) != set(targets):
            raise SystemExit(f"check: Xcode lists the tests of {sorted(names)} in {scheme}, the manifest has {sorted(targets)}")
        for name, (text, code) in said.items():
            result = xcode_result(names[name], text, code)
            if result["failed"] or result["not_run"]:
                again, _, _, second = tests(name, "-again")
                result = cp.steady(result, xcode_result(names[name], second, again), (text, second))
            suite["targets"][name] = result
            print(f"check: {label} {name}: exit {code}, " + ", ".join(f"{len(result[key])} {key}" for key in ("passed", "failed", "skipped", "not_run")), flush=True)
        return {}

    for name, targets in schemes.items():
        failed = one_scheme(name, targets)
        if failed:
            return {**suite, **failed}
    return suite


def run_sides(part, tree, prepare, run=None):
    """Every side in turn. A test target that goes wrong runs twice, and only what goes wrong twice counts."""
    part.data["sides"] = {}
    for label in sides(tree.values):
        flags, environment = prepare(label)
        suite = run(tree, label) if run else cp.run_suite(tree, label, flags, environment, repeat=True)
        known_failure(suite, (tree.out / f"{label}-build.log").read_text(errors="replace"), label)
        for name, result in suite["targets"].items():
            result["failed_twice"] = failed_twice(result, tree.out / f"{label}-{name}.log", tree.out / f"{label}-{name}-again.log")
            if result["not_run"] and suite.get("runner") != "xcodebuild":
                alone(tree, label, name, result, flags, {**os.environ, **(environment or {})})
        crash_reports(tree.out, label)
        part.data["sides"][label] = suite
        part.write()
        # Two builds with SharedCore do not fit on the disk of a runner.
        shutil.rmtree(f"build-{label}", ignore_errors=True)
    part.data["swift"] = check.run(["swift", "--version"]).stdout.strip().splitlines()[0]


CALLS = "TelegramCallsCore"
CALL_HEADER = f"packages/{CALLS}/Sources/CCallEngine/include/call_engine.h"


# The C type of the stand-in for every return type of the header, and what it gives. A pointer that is never null gets an empty text.
SAMPLES = r"typedef struct \{\s*uint32_t source;\s*int32_t sampleRate;\s*size_t byteCount;\s*\} CallEngineSamples;"
RETURNS = {"void": ("void", ""), **dict.fromkeys(("bool", "int64_t", "size_t", "CallEngineID", "CF_RETURNS_RETAINED CFDataRef _Nullable", "CF_RETURNS_RETAINED CVPixelBufferRef _Nullable"), ("long", "return 0;")),
           "double": ("double", "return 0;"), "const char *_Nonnull": ("const char *", 'return "";'), "CallEngineSamples": ("struct samples", "struct samples none = {0, 0}; return none;")}


def stand_in_text(header):
    """The source of a call engine that does nothing: every function returns zero of its type."""
    found = {name: kind.strip() for kind, name in re.findall(r"^CALL_ENGINE_API (.*?)\b(call_engine_\w+)\(", header, re.M)}
    unknown = sorted(set(found.values()) - RETURNS.keys())
    if not found or unknown or "CallEngineSamples" in found.values() and not re.search(SAMPLES, header):
        raise SystemExit(f"check: the header of the call engine has no function, or a return type that the stand-in does not know: {', '.join(unknown) or 'CallEngineSamples'}")
    rows = (f"{RETURNS[kind][0]} {name}(void) {{ {RETURNS[kind][1]} }}\n" for name, kind in sorted(found.items()))
    return "struct samples { long first, second; };\n" + "".join(rows), len(found)


def stand_in_for_calls(tree):
    """An empty libcall_engine.so, so that the tests of packages that only link the calls can run. No call works with it.

    One library for all sides, made from the header of the base."""
    if tree.git("rev-parse", f"{tree.values['base']}:{CALL_HEADER}") != tree.git("rev-parse", f"{tree.values['head']}:{CALL_HEADER}"):
        raise SystemExit("check: the commit changes the header of the call engine, and one empty library can't stand in for both")
    text, count = stand_in_text(tree.git("show", f"{tree.values['base']}:{CALL_HEADER}"))
    source = pathlib.Path("call_engine_stand_in.c")
    source.write_text(text)
    folder = check.run(["gcc", "-print-multiarch"]).stdout.strip()
    check.run(["gcc", "-shared", "-fPIC", "-Wl,-soname,libcall_engine.so", "-o", f"/usr/lib/{folder}/libcall_engine.so", str(source)])
    return {"functions": count, "sha256": hashlib.sha256(text.encode()).hexdigest()}


def linux_prepare(part, tree):
    """What has to be there before a side can be built on Linux: a function that checks it out and gives the flags and the environment."""
    if sys.platform != "linux":
        raise SystemExit("check: this job needs Linux")
    if tree.values["package"] == CALLS:
        raise SystemExit("check: the tests of the calls need the real call engine, which nothing builds here")
    part.data.update(tree.clone(), absent={}, uses_engine={}, links_calls={}, call_engine_stand_in=None, rust_library={})
    folder = cp.unpack_engine()
    environment, pins = {**os.environ, "TELEGRAM_ENGINE": str(folder)}, []

    def prepare(label):
        tree.checkout(label)
        # As in check_package.py: nothing builds tgcalls for Linux.
        absent = part.data["absent"][label] = tree.submodules(without=("submodules/tgcalls",))
        if absent:
            raise SystemExit(f"check: submodules can't be fetched, so an error in the build says nothing: {', '.join(absent)}")
        pin = tree.git("rev-parse", f"HEAD:{native.IOS}")
        if pins[-1:] != [pin]:
            pins.append(pin)
            part.data["telegram_ios"] = tree.ios()
        library = cp.rust_library(tree, label)
        part.data["rust_library"][label] = cp.rust_said(library)
        flags = cp.rust_link(library)
        found = check.run(["swift", "package", "--package-path", str(tree.package), "--scratch-path", str(pathlib.Path(f"build-{label}").resolve()), "show-dependencies", "--format", "json"], env=environment).stdout
        part.data["uses_engine"][label] = str(folder) in found
        part.data["links_calls"][label] = f"/packages/{CALLS}\"" in found
        if part.data["links_calls"][label] and not part.data["call_engine_stand_in"]:
            part.data["call_engine_stand_in"] = stand_in_for_calls(tree)
        if not part.data["uses_engine"][label]:
            return flags, environment
        return flags, {**environment, "LD_LIBRARY_PATH": ":".join(filter(None, [str(cp.native_engine(folder)), environment.get("LD_LIBRARY_PATH")]))}

    return prepare


def linux(part, tree):
    run_sides(part, tree, linux_prepare(part, tree))


def mac_prepare(part, tree):
    """The same on the Mac, for a package that SwiftPM tests there."""
    if sys.platform != "darwin":
        raise SystemExit("check: this job needs a Mac")
    part.data.update(tree.clone(), rust_library={})

    def prepare(label):
        cp.prepare_mac(tree, label)
        part.data["rust_library"][label] = cp.rust_said(cp.rust_library(tree, label))
        # The tests of TelegramXPC read its grammars. It is not in native.py, which has only what the libraries and the build need.
        native.update(tree.root, ["submodules/libprisma"])
        return native.build_flags(tree.root), None

    return prepare


def xcode_prepare(part, tree):
    """The same for a package that Xcode tests, after mac_prepare."""
    def prepare(label):
        cp.prepare_mac(tree, label)
        part.data["rust_library"][label] = cp.rust_said(cp.rust_library(tree, label))
        # Xcode resolves every package of the workspace, not only what this one needs.
        native.update(tree.root, [path for path in tree.git("config", "-f", ".gitmodules", "--get-regexp", r"\.path$").split()[1::2] if path != native.IOS])
        native.run(["bash", "scripts/xcode27.sh", "apply"], tree.root)
        if not (tree.root / native.IOS / "submodules/MTProtoRustEngine/MTProtoEngineFFI.xcframework").exists():
            native.update(tree.root / native.IOS, native.RUST)
            native.run(["sh", "core-xprojects/mtproto-engine/mtproto-engine/build.sh", f"{native.IOS}/third-party/mtproto-engine", "core-xprojects/mtproto-engine/build", f"{native.IOS}/submodules/MTProtoRustEngine"], tree.root)
        return native.build_flags(tree.root), None

    return prepare


def mac(part, tree):
    prepare, scheme = mac_prepare(part, tree), xcode_scheme(tree)
    if scheme:
        run_sides(part, tree, xcode_prepare(part, tree), xcode_or_swiftpm(part, tree, scheme))
    else:
        run_sides(part, tree, prepare)


def main(command):
    # check_package.py also knows a patch that breaks the head. There is none here.
    values = {**read_values(os.environ), "breakage": ""}
    out = pathlib.Path("out").resolve()
    out.mkdir(exist_ok=True)
    tree = Tree(values, out)
    if command == "libraries":
        return cp.libraries(tree)
    part = cp.Part(command, {**values, "id": os.environ["ID"], "run": os.environ["GITHUB_RUN_ID"], "ci_sha": os.environ["GITHUB_SHA"], "ios": native.named_ios()}, out)
    part.data["machine"] = platform.platform()
    with part.running():
        {"engine": cp.engine, "native": cp.native_libraries, "linux": linux, "mac": mac}[command](part, tree)
    part.exit()


if __name__ == "__main__":
    main(sys.argv[1])
