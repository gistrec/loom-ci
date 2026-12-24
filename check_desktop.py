"""Run the tests of Devkit/desktop on Linux for a commit, for its base, and for the base with the tests of the commit.

Reads BASE_SHA, HEAD_SHA and FILTER from the environment. The filter is a regular expression over Module.Class/test.
Writes out/result.json, logs and the pictures that the tests drew. Exits 0 only when a test ran on the head.
"""
import hashlib
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import time

import check

HERE = pathlib.Path(__file__).resolve().parent
WORK = HERE / "work"
OUT = HERE / "out"
ROOT = WORK / "loom"
DESKTOP = ROOT / "Devkit/desktop"
TESTS = "Devkit/desktop/Tests/"
SOURCES = ("TelegramMessenger/Loom", "gistrec/Loom")
LIBRARY = WORK / "library"
LINKER = ["-Xswiftc", "-use-ld=lld"]
ARGUMENT = 100_000  # Linux takes at most 128 KiB in one argument, and the names of all tests need more.
RUN_LIMIT = 40 * 60
PICTURE_LIMIT = 400_000_000
KEPT = re.compile(r"kept picture (\S+\.png)")
STARTED = re.compile(r"Test Case '(?:\w+\.)?(\w+\.\w+)' started")


def inputs():
    values = {name: os.environ.get(name, "") for name in ("BASE_SHA", "HEAD_SHA", "FILTER")}
    if not check.SHA.fullmatch(values["BASE_SHA"]) or not check.SHA.fullmatch(values["HEAD_SHA"]) or not values["FILTER"]:
        raise SystemExit("check: bad base, head or filter")
    re.compile(values["FILTER"])
    return values["BASE_SHA"], values["HEAD_SHA"], values["FILTER"]


def git(*arguments):
    return check.run(["git", *arguments], cwd=ROOT).stdout


def library(sha):
    """The host library depends on these two folders alone."""
    trees = git("rev-parse", f"{sha}:Devkit/gpui", f"{sha}:Devkit/media")
    return hashlib.sha256(trees.encode()).hexdigest()[:16]


def fetch():
    base, head, _ = inputs()
    ROOT.mkdir(parents=True)
    git("init", "--quiet")
    for sha in dict.fromkeys((base, head)):
        for repo in SOURCES:
            if subprocess.run(["git", "fetch", "--quiet", "--depth", "1", f"https://github.com/{repo}.git", sha], cwd=ROOT).returncode == 0:
                break
        else:
            raise SystemExit(f"check: {sha} is in neither repository")
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print(f"base={library(base)}\nhead={library(head)}", file=output)


def logged(command, name, **options):
    began = time.monotonic()
    path = OUT / name
    with open(path, "a", errors="replace") as log:
        code = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT, **options).returncode
    print(f"check: {name} exited {code} after {time.monotonic() - began:.0f} s", flush=True)
    return code, path.read_text(errors="replace")


def build_libraries():
    """Build libloom_gpui.so for both sides, with the options of upstream's package.sh."""
    base, head, _ = inputs()
    OUT.mkdir(exist_ok=True)
    for sha in dict.fromkeys((base, head)):
        target = WORK / "libraries" / library(sha) / "libloom_gpui.so"
        if target.exists():
            print(f"check: the library of {sha} is there")
            continue
        git("checkout", "--quiet", "--force", "--detach", sha)
        command = ("set -o pipefail; cargo rustc --release --locked --lib --crate-type cdylib --features capture --message-format=json-render-diagnostics"
                   " -- -C link-arg=-Wl,-soname,libloom_gpui.so | python3 ../desktop/package-library.py libloom_gpui.so > \"$FOUND\"")
        found = WORK / "found"
        code, text = logged(["bash", "-c", command], f"library-{sha[:8]}.log", cwd=ROOT / "Devkit/gpui", env={**os.environ, "CARGO_PROFILE_RELEASE_LTO": "thin", "FOUND": str(found)})
        if code:
            raise SystemExit(text[-6000:] + "\ncheck: the host library failed to build")
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(pathlib.Path(found.read_text()) / target.name, target)


def use(sha):
    LIBRARY.mkdir(exist_ok=True)
    shutil.copyfile(WORK / "libraries" / library(sha) / "libloom_gpui.so", LIBRARY / "libloom_gpui.so")


def build(label):
    code, text = logged(["swift", "build", "--build-tests", *LINKER], f"{label}-build.log", cwd=DESKTOP, env={**os.environ, "LOOM_HOST_LIBRARY": str(LIBRARY)})
    return code, text


def short(name):
    """Module.Class/test as check.parse_tests writes it."""
    return name.split(".", 1)[1].replace("/", ".")


def chunks(names):
    part, size = [], 0
    for name in names:
        if part and size + len(name) + 1 > ARGUMENT:
            yield part
            part, size = [], 0
        part.append(name)
        size += len(name) + 1
    if part:
        yield part


def run_tests(label, pattern):
    """Run what the filter picks. After a crash the tests that did not get their turn run in a new process."""
    environment = {**os.environ, "LOOM_HOST_LIBRARY": str(LIBRARY), "LD_LIBRARY_PATH": str(LIBRARY)}
    listed = check.run(["swift", "test", "list", "--skip-build", *LINKER], cwd=DESKTOP, env=environment).stdout.split()
    names = [name for name in listed if re.fullmatch(r"\w+\.\w+/\w+", name) and re.search(pattern, name)]
    folder = WORK / "runs" / label
    for part in ("tmp", "home", "run", "pictures"):
        (folder / part).mkdir(parents=True)
    (folder / "run").chmod(0o700)
    environment.update(TMPDIR=str(folder / "tmp"), HOME=str(folder / "home"), XDG_RUNTIME_DIR=str(folder / "run"), LC_ALL="C.UTF-8")
    bundle = DESKTOP / ".build/debug/LoomDesktopPackageTests.xctest"
    result = {"compiled": True, "selected": len(names), "exit": 0, "passed": [], "failed": [], "skipped": []}
    path, whole = OUT / f"{label}.log", ""
    began = time.monotonic()
    waiting = list(chunks(names))
    while waiting:
        part = waiting.pop(0)
        with open(WORK / "part.log", "w+", errors="replace") as log:
            try:
                code = subprocess.run(["xvfb-run", "-a", "env", f"LD_PRELOAD={WORK / 'keep_pictures.so'}", f"KEEP_PICTURES={folder / 'pictures'}", str(bundle), ",".join(part)],
                                      cwd=DESKTOP, env=environment, stdout=log, stderr=subprocess.STDOUT, timeout=RUN_LIMIT).returncode
            except subprocess.TimeoutExpired:
                code = 124
            log.seek(0)
            text = log.read()
        whole += text
        outcome = check.parse_tests(text, code)
        result["exit"] = result["exit"] or code
        for key in ("passed", "failed", "skipped"):
            result[key] += outcome[key]
        done = {name for key in ("passed", "failed", "skipped") for name in outcome[key]}
        left = [name for name in part if short(name) not in done]
        if left and len(left) < len(part):
            waiting.insert(0, left)
        elif left:
            result["failed"] += [short(name) for name in left]
    path.write_text(whole)
    for key in ("passed", "failed", "skipped"):
        result[key] = sorted(set(result[key]))
    result["pictures"] = collect(label, whole, folder)
    print(f"check: {label} ran {len(names)} tests in {time.monotonic() - began:.0f} s: {len(result['passed'])} passed, {len(result['failed'])} failed, {len(result['skipped'])} skipped", flush=True)
    return result


def collect(label, text, folder):
    """Copy the kept pictures under the names of their tests. Returns how many there are."""
    test, number, size, count = "unknown", 0, 0, 0
    target = OUT / "pictures" / label
    for line in check.ANSI.sub("", text).splitlines():
        started, kept = STARTED.search(line), KEPT.search(line)
        if started:
            test, number = started[1], 0
        if kept and (folder / "pictures" / kept[1]).exists():
            number, count = number + 1, count + 1
            file = folder / "pictures" / kept[1]
            size += file.stat().st_size
            if size <= PICTURE_LIMIT:
                target.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(file, target / f"{test}-{number}.png")
    return count


def names_in(text, module, pattern):
    """Names of the selected tests in one Swift test file."""
    found, current = [], None
    for line in text.splitlines():
        owner = re.search(r"\b(?:class|extension) (\w+)", line)
        test = re.search(r"\bfunc (test\w*)\(", line)
        if owner:
            current = owner[1]
        elif test and current:
            found.append((current, test[1]))
    return [f"{owner}.{test}" for owner, test in found if re.search(pattern, f"{module}.{owner}/{test}")]


def red_run(base, head, pattern):
    """The base with the tests of the head. A test file that needs the change to compile is put back to the base and named."""
    changes = [line.split("\t") for line in git("diff", "--name-status", "--no-renames", base, head, "--", TESTS).splitlines()]
    for status, path in changes:
        if status == "D":
            (ROOT / path).unlink()
        else:
            git("checkout", "--quiet", head, "--", path)
    broken = {}
    code, text = build("red")
    while code:
        errors = {path for status, path in changes if path not in broken and status != "D" and re.search(re.escape(path) + r":\d+:\d+: error:", text)}
        if not errors:
            return {"compiled": False, "tests_from_head": [path for _, path in changes], "not_compiling": broken, "passed": [], "failed": [], "skipped": []}
        for path in errors:
            broken[path] = names_in((ROOT / path).read_text(), path[len(TESTS):].split("/")[0], pattern)
            if ["A", path] in changes:
                git("rm", "--quiet", "--force", "--cached", "--", path)
                (ROOT / path).unlink()
            else:
                git("checkout", "--quiet", base, "--", path)
        (OUT / "red-build.log").rename(OUT / f"red-build-failed-{len(broken)}.log")
        code, text = build("red")
    return {**run_tests("red", pattern), "tests_from_head": [path for _, path in changes], "not_compiling": broken}


def main():
    base, head, pattern = inputs()
    OUT.mkdir(exist_ok=True)
    check.run(["clang", "-O2", "-Wall", "-Werror", "-shared", "-fPIC", "-o", str(WORK / "keep_pictures.so"), str(HERE / "keep_pictures.c")])
    empty = {"compiled": False, "passed": [], "failed": [], "skipped": []}
    result = {"base": base, "head": head, "filter": pattern, "swift": check.run(["swift", "--version"]).stdout.strip().splitlines()[0]}

    git("checkout", "--quiet", "--force", "--detach", base)
    use(base)
    result["on_base"] = empty if build("base")[0] else run_tests("base", pattern)
    result["red"] = red_run(base, head, pattern)
    git("reset", "--quiet", "--hard", head)
    use(head)
    result["green"] = empty if build("green")[0] else run_tests("green", pattern)

    green, red = set(result["green"]["passed"]), result["red"]
    uncompiled = {name for names in red["not_compiling"].values() for name in names}
    result["proven"] = {"fail_on_base": sorted(green & set(red["failed"])), "do_not_compile_on_base": sorted((green & uncompiled) - set(red["passed"]) - set(red["failed"]))}
    (OUT / "result.json").write_text(json.dumps(result, indent=1) + "\n")
    text = report(result)
    print(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
            summary.write(text)
    if not set(result["green"]["passed"] + result["green"]["failed"]) - {check.PROCESS}:
        raise SystemExit("check: no test ran on the head")


def report(result):
    lines = [f"LoomDesktop tests, base {result['base'][:8]}, head {result['head'][:8]}, filter `{result['filter']}`", "",
             "| Side | Compiled | Passed | Failed | Skipped | Pictures |", "|---|---|---:|---:|---:|---:|"]
    for key, title in (("green", "Head"), ("on_base", "Base"), ("red", "Base with the tests of the head")):
        side = result[key]
        compiled = "yes" if side["compiled"] else "no"
        if side.get("not_compiling"):
            compiled += f", without {len(side['not_compiling'])} test files"
        lines.append(f"| {title} | {compiled} | {len(side['passed'])} | {len(side['failed'])} | {len(side['skipped'])} | {side.get('pictures', 0)} |")
    for title, names in (("Pass on the head, fail on the base", result["proven"]["fail_on_base"]), ("Pass on the head, do not compile on the base", result["proven"]["do_not_compile_on_base"]),
                         ("Fail on the head", result["green"]["failed"]), ("Fail on the base", result["on_base"]["failed"]), ("Skipped on the head", result["green"]["skipped"])):
        if names:
            lines += ["", f"**{title}:** {', '.join(f'`{name}`' for name in names[:60])}{' …' if len(names) > 60 else ''}"]
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    {"fetch": fetch, "library": build_libraries, "test": main}[sys.argv[1]]()
