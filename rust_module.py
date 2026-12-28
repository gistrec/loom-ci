"""Measure a module of telegram-macos in Swift, record its answers, and hold a Rust crate against it.

With REFERENCE=crate the crate at the base takes the place of Swift: the same driver runs against the old and the new code.

Steps: fetch, build, check, mutant, compare, measure, report. Each writes out/<step>.json, and only `report` fails on what the others found.
`systems` compares the recorded answers of Linux and the Mac.
"""
import collections
import json
import os
import pathlib
import platform
import posixpath
import re
import shutil
import statistics
import struct
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
WORK = HERE / "work"
OUT = HERE / "out"
SOURCES = ("TelegramMessenger/telegram-macos", "gistrec/telegram-macos")
SHA = re.compile(r"[0-9a-f]{40}")
LINUX = sys.platform == "linux"
KINDS = ("ordinary", "extreme", "random", "damaged")
RECORDED_RANDOM, RECORDED_SEED = 2000, 1
CASES_PER_LINE = 64
SAMPLES, LEAST_NANOSECONDS = 5, 20_000_000
MOST_CRASHES = 50
SHOWN = 20
SMALL_INPUTS = 20 << 20
TOKENS = re.compile(
    r"""(?P<comment>//[^\n]*|/\*.*?(?:\*/|\Z))
    |\b(?:b|c)?r(?P<hashes>\#*)".*?"(?P=hashes)
    |(?:\b[bc])?"(?:\\.|[^"\\])*"
    |(?:\bb)?'(?:\\(?:u\{[^}]*\}|x..|.)|[^\\'])'
    |'\w+""", re.S | re.X)
FORBID = re.compile(r"#!\[forbid\([^)]*\bunsafe_code\b[^)]*\)\]")


def run(command, cwd=None, shown=False, errors=True):
    """The output of a command that has to succeed. Without `errors` they go to the log alone."""
    done = subprocess.run([str(part) for part in command], cwd=cwd, text=True, errors="replace", stdout=subprocess.PIPE, stderr=subprocess.STDOUT if errors else None)
    if done.returncode or shown:
        print(f"$ {' '.join(map(str, command))}\n{done.stdout[-12000:]}", flush=True)
    if done.returncode:
        raise SystemExit(f"rust-module: exit {done.returncode}")
    return done.stdout


def inputs():
    values = {name: os.environ.get(name, "") for name in ("BASE_SHA", "MODULE", "CRATE_SHA", "MUTANT_SHA", "RANDOM_INPUTS", "SEED", "PAIRS")}
    values["REFERENCE"] = os.environ.get("REFERENCE") or "swift"
    if values["REFERENCE"] not in ("swift", "crate") or values["REFERENCE"] == "crate" and not values["CRATE_SHA"]:
        raise SystemExit("rust-module: the reference is swift or crate, and crate needs a crate")
    if not SHA.fullmatch(values["BASE_SHA"]) or values["CRATE_SHA"] and not SHA.fullmatch(values["CRATE_SHA"]) or values["MUTANT_SHA"] and not SHA.fullmatch(values["MUTANT_SHA"]):
        raise SystemExit("rust-module: base, crate and mutant are full commit hashes")
    if values["MUTANT_SHA"] and not values["CRATE_SHA"]:
        raise SystemExit("rust-module: a mutant needs a crate")
    if not re.fullmatch(r"[\w-]+", values["MODULE"]) or not (HERE / "modules" / values["MODULE"] / "module.json").is_file():
        raise SystemExit("rust-module: no such folder in modules/")
    if not all(re.fullmatch(r"\d{1,9}", values[name]) for name in ("RANDOM_INPUTS", "SEED", "PAIRS")) or int(values["PAIRS"]) < 1:
        raise SystemExit("rust-module: random, seed and pairs are numbers")
    return values


def module_of(values):
    folder = HERE / "modules" / values["MODULE"]
    module = json.loads((folder / "module.json").read_text())
    if values["REFERENCE"] == "crate":
        module.setdefault("targets", [{"name": "Measure", "files": []}])
    if module["targets"][-1]["name"] != "Measure":
        raise SystemExit("rust-module: the last target has to be Measure, the driver goes there")
    return folder, module


def save(name, value):
    OUT.mkdir(exist_ok=True)
    (OUT / f"{name}.json").write_text(json.dumps(value, indent=1))


def saved(name):
    path = OUT / f"{name}.json"
    return json.loads(path.read_text()) if path.is_file() else None


# Swift sources


def cut(text, keep):
    """The lines that sed would print: one pattern keeps every line with it, two keep the first range without its last line, null as the second goes to the end."""
    lines, result = text.splitlines(), []
    for rule in keep:
        places = [index for index, line in enumerate(lines) if re.search(rule[0], line)]
        if not places:
            raise SystemExit(f"rust-module: no line has {rule[0]!r}")
        if len(rule) == 1:
            result += [lines[index] for index in places]
            continue
        end = len(lines)
        if rule[1] is not None:
            end = next((index for index in range(places[0] + 1, end) if re.search(rule[1], lines[index])), None)
            if end is None:
                raise SystemExit(f"rust-module: no line after {rule[0]!r} has {rule[1]!r}")
        result += lines[places[0]:end]
    return "\n".join(result) + "\n"


def paths_of(module):
    files = [file for target in module["targets"] for file in target["files"]]
    return [file if isinstance(file, str) else file["path"] for file in files] + module.get("also", [])


def fetch_tree(sha, folder, paths, sources=SOURCES):
    folder.mkdir(parents=True, exist_ok=True)
    git = lambda *arguments: run(["git", *arguments], cwd=folder)
    git("init", "--quiet")
    git("sparse-checkout", "set", "--no-cone", *[f"/{path}" for path in paths])
    for index, repo in enumerate(sources):
        git("remote", "add", f"source{index}", f"https://github.com/{repo}.git")
        if subprocess.run(["git", "fetch", "--quiet", "--depth", "1", "--filter=blob:none", f"source{index}", sha], cwd=folder).returncode == 0:
            break
    else:
        raise SystemExit(f"rust-module: {sha} is in none of {', '.join(sources)}")
    git("checkout", "--quiet", "--force", "--detach", sha)
    if git("rev-parse", "HEAD").strip() != sha:
        raise SystemExit(f"rust-module: {sha} did not resolve to itself")


def fetch_loom(folder, also=()):
    """Since rust/app is in the workspace, cargo needs the crates of the Loom submodule too, at the commit that the checkout names."""
    app = folder / "rust" / "app" / "Cargo.toml"
    if not app.is_file() or "packages/Loom/" not in app.read_text():
        return
    sha = run(["git", "rev-parse", "HEAD:packages/Loom"], cwd=folder).strip()
    fetch_tree(sha, folder / "packages" / "Loom", ["rust", *also], ("TelegramMessenger/Loom",))


def read_files(sources, known):
    """What the crates read outside of rust/, files and folders, and what the compiler needs there but the commit doesn't have."""
    folders = {str(parent) for path in known for parent in pathlib.PurePosixPath(path).parents}
    found, missing = set(), []
    for path, text in sources.items():
        crate = "/".join(path.split("/")[:2])
        found |= {name for name in re.findall(r'"([^"\\\n]+/[^"\\\n]+)"', text) if name in known}
        for literal in re.finditer(r'"([^"\\\n]*\.\./[^"\\\n]+)"', text):
            # include_str! and the like start at the file, everything else at the crate, where cargo runs tests and build scripts.
            included = re.search(r'(?:\binclude(?:_str|_bytes)?!\s*\(\s*(?:concat!\s*\(\s*)?|#\[path\s*=\s*)(env!\s*\(\s*"CARGO_MANIFEST_DIR"\s*\)\s*,\s*)?$', text[:literal.start()])
            start = posixpath.dirname(path) if included and not included[1] else crate
            name = posixpath.normpath(posixpath.join(start, literal[1].lstrip("/")))
            if name in known or name in folders and name != ".":
                found.add(name)
            elif not name.startswith("rust/") and (included or path == f"{crate}/build.rs" and "{" not in name):
                missing.append(f"{path} reads {name}")
    return sorted(name for name in found if name != "rust" and not name.startswith("rust/")), missing


def fetch_read_files(folder):
    """The crates read files from elsewhere in the repository: templates, fonts for the tests, sources for a build script."""
    known = set(run(["git", "ls-tree", "-r", "--name-only", "HEAD"], cwd=folder).splitlines())
    found, missing = read_files({path.relative_to(folder).as_posix(): path.read_text() for path in (folder / "rust").rglob("*.rs")}, known)
    # What lies in a submodule isn't in the tree of the commit, but fetch_loom may have brought it.
    if missing := [line for line in missing if not (folder / line.split(" reads ")[1]).exists()]:
        raise SystemExit("rust-module: the commit doesn't have a file that a crate needs: " + "; ".join(missing))
    if found:
        run(["git", "sparse-checkout", "add", *[f"/{path}" for path in found]], cwd=folder)


def changed_paths(folder, sha):
    """What differs between a commit and the checkout. It compares the trees, so no file is fetched."""
    remote = run(["git", "remote"], cwd=folder).split()[-1]
    run(["git", "fetch", "--quiet", "--depth", "1", "--filter=blob:none", remote, sha], cwd=folder)
    return run(["git", "diff-tree", "-r", "--no-renames", "--name-only", sha, "HEAD"], cwd=folder).splitlines()


def write_program(rust, manifest, driver, pinned):
    """A program of the harness and the driver around the crate of one checkout. Gives the name of the crate."""
    name = re.search(r'^name = "([\w-]+)"', manifest.read_text(), re.M).group(1)
    (rust / "src").mkdir(parents=True)
    shutil.copyfile(HERE / "harness" / "main.rs", rust / "src" / "main.rs")
    shutil.copyfile(driver, rust / "src" / "driver.rs")
    (rust / "Cargo.toml").write_text(
        '[package]\nname = "measure"\nversion = "0.0.0"\nedition = "2024"\n\n[workspace]\n\n'
        f'[dependencies]\n{name} = {{ path = "{manifest.parent}" }}\n\n'
        '[profile.checked]\ninherits = "release"\noverflow-checks = true\ndebug-assertions = true\n')
    # The compiler that the repository asks for, where it does.
    if pinned.is_file():
        shutil.copyfile(pinned, rust / pinned.name)
    return name


def write_package(folder, module, tree, package, main="harness"):
    earlier, targets, lines = [], [], 0
    for target in module["targets"]:
        name = target["name"]
        place = package / "Sources" / name
        place.mkdir(parents=True)
        for number, file in enumerate(target["files"]):
            rule = {"path": file} if isinstance(file, str) else file
            source = tree / rule["path"]
            found = sorted(source.rglob("*.swift")) if source.is_dir() else [source]
            if not found or not all(path.is_file() for path in found):
                raise SystemExit(f"rust-module: {rule['path']} has no Swift files at the base. A link to a file outside needs its target in \"also\"")
            for path in found:
                text = path.read_text()
                if "keep" in rule:
                    text = cut(text, rule["keep"])
                lines += len(text.splitlines())
                text = "".join(part + "\n" for part in (rule.get("before"), text, rule.get("after")) if part)
                (place / f"{number}-{'-'.join(path.relative_to(source).parts) if source.is_dir() else path.name}").write_text(text)
        kind = "target"
        if name == "Measure":
            kind = "executableTarget"
            for path in folder.glob("*.swift"):
                shutil.copyfile(path, place / path.name)
            shutil.copyfile(HERE / "harness" / "Harness.swift", place / "Harness.swift")
            (place / "main.swift").write_text(f"{main}(Driver.self)\n")
        flags = json.dumps(target.get("flags", []))
        targets.append(f'.{kind}(name: "{name}", dependencies: {json.dumps(earlier)}, swiftSettings: [.unsafeFlags({flags})])')
        earlier.append(name)
    (package / "Package.swift").write_text(
        "// swift-tools-version:6.0\nimport PackageDescription\n"
        f'let package = Package(name: "Measure", platforms: [.macOS(.v15)], targets: [{", ".join(targets)}], swiftLanguageModes: [.v5])\n')
    return lines


def fetch():
    values = inputs()
    folder, module = module_of(values)
    save("inputs", {"base": values["BASE_SHA"], "module": values["MODULE"], "crate": values["CRATE_SHA"], "mutant": values["MUTANT_SHA"], "random": int(values["RANDOM_INPUTS"]),
                    "seed": int(values["SEED"]), "reference": values["REFERENCE"], "pairs": int(values["PAIRS"]), "run": os.environ.get("GITHUB_RUN_ID", ""), "loom_ci": os.environ.get("GITHUB_SHA", "")})
    paths = paths_of(module)
    fetch_tree(values["BASE_SHA"], WORK / "base", [*paths, *(["rust"] if values["CRATE_SHA"] else [])])
    result = {"swift_lines": write_package(folder, module, WORK / "base", WORK / "swift", "harness" if values["REFERENCE"] == "swift" else "inputs")}
    if values["CRATE_SHA"]:
        fetch_tree(values["CRATE_SHA"], WORK / "crate", ["rust", *paths])
        for tree in (WORK / "base", WORK / "crate"):
            fetch_loom(tree)
            fetch_read_files(tree)
        manifest = WORK / "crate" / "rust" / module["crate"] / "Cargo.toml"
        pinned = WORK / "crate" / "rust" / "rust-toolchain.toml"
        name = write_program(WORK / "rust", manifest, folder / "driver.rs", pinned)
        result["package"] = name
        result["changed"] = changed_paths(WORK / "crate", values["BASE_SHA"])
        if values["REFERENCE"] == "crate":
            before = WORK / "base" / "rust" / module["crate"] / "Cargo.toml"
            if not before.is_file():
                raise SystemExit(f"rust-module: the base has no rust/{module['crate']}")
            if not any(path.startswith(f"rust/{module['crate']}/src/") for path in result["changed"]):
                raise SystemExit(f"rust-module: nothing in rust/{module['crate']}/src differs from the base")
            # Both with the compiler of the new code, so that another compiler is no speed-up.
            write_program(WORK / "old", before, folder / "driver.rs", pinned)
    save("fetch", result)


def swift_program():
    return WORK / "swift" / ".build" / "release" / "Measure"


def rust_program(profile="release"):
    return WORK / "rust" / "target" / profile / "measure"


def reference_of(values):
    """The side that gives the right answers, and its program."""
    return ("swift", swift_program()) if values["REFERENCE"] == "swift" else ("old", WORK / "old" / "target" / "release" / "measure")


def build():
    values = inputs()
    print(run(["swift", "build", "-c", "release", "--product", "Measure"], cwd=WORK / "swift")[-3000:])
    if values["CRATE_SHA"]:
        for profile in ("release", "checked"):
            run(["cargo", "build", "--offline", "--profile", profile], cwd=WORK / "rust", shown=True)
    if values["REFERENCE"] == "crate":
        run(["cargo", "build", "--offline", "--release"], cwd=WORK / "old", shown=True)


# Rules for the crate


def code_and_comments(text):
    """The Rust code with empty strings in place of its strings, and the lines with a comment."""
    comments = []

    def replaced(match):
        if match["comment"]:
            comments.append(text.count("\n", 0, match.start()) + 1)
            return " "
        return match[0] if re.fullmatch(r"'\w+", match[0]) else '""'

    return TOKENS.sub(replaced, text), comments


def broken_rules(crate, metadata):
    problems = []
    library = crate / "src" / "lib.rs"
    if not library.is_file() or not FORBID.search(code_and_comments(library.read_text())[0]):
        problems.append("src/lib.rs has no #![forbid(unsafe_code)]")
    for path in sorted(crate.rglob("*.rs")):
        code, comments = code_and_comments(path.read_text())
        name = path.relative_to(crate)
        problems += [f"{name}:{line} has a comment" for line in comments]
        if re.search(r"\bunsafe\b", code):
            problems.append(f"{name} has unsafe code")
    packages = {package["id"]: package for package in metadata["packages"]}
    nodes = {node["id"]: node["dependencies"] for node in metadata["resolve"]["nodes"]}
    waiting = [key for key, package in packages.items() if pathlib.Path(package["manifest_path"]).parent == crate]
    seen = set()
    while waiting:
        key = waiting.pop()
        if key in seen:
            continue
        seen.add(key)
        waiting += nodes[key]
        package = packages[key]
        if package["source"] is not None:
            problems.append(f"{package['name']} is an outside package")
        for target in package["targets"]:
            if {"custom-build", "proc-macro"} & set(target["kind"]):
                problems.append(f"{package['name']} has a {target['kind'][0]}")
    return problems


def touched_crates(changed, metadata, rust, module_crate):
    """The folders in rust/ that the commit changes, the crate of the module, and every crate that depends on one of them."""
    folders = {package["id"]: pathlib.Path(package["manifest_path"]).parent for package in metadata["packages"] if package["source"] is None}
    names = {key: folder.name for key, folder in folders.items() if folder.parent == rust}
    wanted = {path.split("/")[1] for path in changed if re.match(r"rust/[^/]+/", path)} | {module_crate}
    found = {key for key, name in names.items() if name in wanted}
    while True:
        more = {node["id"] for node in metadata["resolve"]["nodes"] if node["id"] in names and found & set(node["dependencies"])} - found
        if not more:
            return {names[key]: next(package["name"] for package in metadata["packages"] if package["id"] == key) for key in sorted(found, key=names.get)}
        found |= more


def tests_of(output):
    """The names in the output of cargo test, with the test file in front, and whether they are as many as its totals say."""
    tests, place = {"passed": [], "failed": [], "ignored": []}, "?"
    for line in output.splitlines():
        if match := re.match(r"\s+Running (?:unittests )?(\S+)\.rs \(", line):
            parts = match[1].replace("\\", "/").split("/")
            place = parts[-2] if parts[-1] == "main" and parts[-2] != "src" else parts[-1]
        elif re.match(r"\s+Doc-tests ", line):
            place = "doc"
        elif match := re.match(r"test (.+?)(?: - should panic)? \.\.\. (ok|FAILED|ignored)\b", line):
            tests[{"ok": "passed", "FAILED": "failed", "ignored": "ignored"}[match[2]]].append(f"{place}::{match[1]}")
    totals = re.findall(r"^test result: \w+\. (\d+) passed; (\d+) failed; (\d+) ignored", output, re.M)
    return tests, [len(names) for names in tests.values()] == [sum(map(int, column)) for column in zip(*totals)] if totals else not any(tests.values())


def ran(name, command, cwd):
    # Offline comes from the environment, so that the command is the one a reader can repeat.
    done = subprocess.run(command, cwd=cwd, env={**os.environ, "CARGO_NET_OFFLINE": "true"}, text=True, errors="replace", stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    print(f"== {name}: exit {done.returncode}\n{done.stdout[-6000:]}", flush=True)
    return done


def workspace(rust):
    return json.loads(run(["cargo", "metadata", "--format-version", "1", "--locked", "--offline"], cwd=rust, errors=False))


def attempt(name, command, cwd):
    return {"name": name, "passed": ran(name, command, cwd).returncode == 0}


def attempt_tests(name, command, cwd, copy=None):
    done = ran(name, command, cwd)
    if copy:
        copy.write_text(f"$ {' '.join(command)}\n{done.stdout}")
    tests, is_whole = tests_of(done.stdout)
    text = ", ".join(f"{len(names)} {outcome}" for outcome, names in tests.items()) + ("" if is_whole else ", and the totals of cargo say something else")
    return {"name": name, "passed": done.returncode == 0 and is_whole, "text": text, "tests": tests}


def is_old(command, theirs, ours):
    """Whether everything that a command finds wrong is wrong at the base too."""
    if "test" in command:
        (before, is_whole), (now, is_whole_now) = tests_of(theirs), tests_of(ours)
        return is_whole and is_whole_now and bool(now["failed"]) and set(now["failed"]) <= set(before["failed"])
    if "clippy" in command:
        found = lambda output: collections.Counter(line for line in output.splitlines() if line.startswith("error") and "could not compile" not in line)
        return bool(found(ours)) and not found(ours) - found(theirs)
    # A changed crate may have been out of format before, but not in more places of a file.
    found = lambda output: collections.Counter(re.findall(r"^Diff in \S*?/rust/(\S+?):\d+", output, re.M))
    return bool(found(ours)) and not found(ours) - found(theirs)


def recorded_again(folder, tree):
    steps, recorder = [], folder / "recorder"
    if recorder.is_dir():
        for path in recorder.iterdir():
            shutil.copy(path, tree / path.name)
        steps.append(attempt("the Swift program from the request writes the recorded file again", ["sh", "run.sh"], tree))
    # The program may leave new files, for example answers that it compares. What the commit holds has to stay as it is.
    left = run(["git", "status", "--porcelain", "--untracked-files=no", "--", "rust/"], cwd=tree).splitlines()
    steps.append({"name": "no file of the commit in rust/ changed", "passed": not left, "text": ", ".join(left)[:500] or "clean"})
    return steps


def old_tests(values, crate, package):
    """The tests and recorded answers of the base against the new code, so that no test is changed to fit a changed answer."""
    tree = WORK / "overlay"
    fetch_tree(values["CRATE_SHA"], tree, ["rust"])
    fetch_loom(tree)
    fetch_read_files(tree)
    before, now = WORK / "base" / "rust" / crate / "tests", tree / "rust" / crate / "tests"
    if now.is_dir():
        shutil.rmtree(now)
    if before.is_dir():
        shutil.copytree(before, now)
    step = attempt_tests("every test file of the base passes with the new code", ["cargo", "test", "--release", "-p", package], tree / "rust")
    if before.is_dir() and not any(not name.startswith(("lib::", "doc::")) for name in step["tests"]["passed"]):
        step.update(passed=False, text=f"{step['text']}, none of them from tests/")
    return step


def check():
    values = inputs()
    folder, module = module_of(values)
    if not values["CRATE_SHA"]:
        return
    tree = WORK / "crate"
    rust, crate, changed = tree / "rust", tree / "rust" / module["crate"], saved("fetch")["changed"]
    metadata, base = workspace(rust), WORK / "base" / "rust"
    base_metadata = workspace(base) if (base / "Cargo.toml").is_file() else None
    crates, own = {}, {path.split("/")[1] for path in changed if re.match(r"rust/[^/]+/", path)}
    for name, package in touched_crates(changed, metadata, rust, module["crate"]).items():
        commands = {
            "cargo fmt --check": ["cargo", "fmt", "-p", package, "--check"],
            "cargo clippy --all-targets -- -D warnings": ["cargo", "clippy", "-p", package, "--no-deps", "--all-targets", "--", "-D", "warnings"],
            "cargo test --release": ["cargo", "test", "--release", "-p", package],
            "cargo test (debug, with overflow checks)": ["cargo", "test", "-p", package],
        }
        steps = []
        for title, command in commands.items():
            if "test" in command:
                copy = OUT / "tests.txt" if name == module["crate"] and "--release" in command else None
                step = attempt_tests(title, command, rust, copy)
            else:
                step = attempt(title, command, rust)
            # A crate that is not the one of the module may have been broken before, rust/app too, which every switch changes.
            # The one of the module may only be as badly written as before, and only if the commit leaves it alone.
            if not step["passed"] and (name != module["crate"] or name not in own and "test" not in command) and (WORK / "base" / "rust" / name).is_dir():
                whole = [*command, "--no-fail-fast"] if "test" in command else command
                theirs, ours = (ran(f"{title}, {side}", whole, WORK / side / "rust") for side in ("base", "crate"))
                step["fails_at_base"] = theirs.returncode != 0 and is_old(command, theirs.stdout, ours.stdout)
            steps.append(step)
        crates[name] = {"changed": name in own, "problems": broken_rules(rust / name, metadata), "steps": steps}
        # rust/app depends on nearly every crate, so it has the build script of any of them. What another crate broke before doesn't count.
        if crates[name]["problems"] and name != module["crate"] and base_metadata and (base / name).is_dir():
            before = broken_rules(base / name, base_metadata)
            crates[name]["problems_at_base"] = [problem for problem in crates[name]["problems"] if problem in before]
            crates[name]["problems"] = [problem for problem in crates[name]["problems"] if problem not in before]
    steps = crates[module["crate"]]["steps"]
    if values["REFERENCE"] == "crate":
        steps.append(old_tests(values, module["crate"], saved("fetch")["package"]))
    else:
        steps += recorded_again(folder, tree)
    lines = {part: sum(len(path.read_text().splitlines()) for path in (crate / part).rglob("*.rs")) for part in ("src", "tests", "examples")}
    save("check", {"crates": crates, "changed": changed, "lines": lines})


def mutant():
    """The tests of the crate on a commit that is wrong on purpose. Linux is enough."""
    values = inputs()
    if not values["MUTANT_SHA"] or not LINUX:
        return
    crate, name, tree = module_of(values)[1]["crate"], saved("fetch")["package"], WORK / "mutant"
    fetch_tree(values["MUTANT_SHA"], tree, ["rust"])
    fetch_loom(tree)
    fetch_read_files(tree)
    # The commit object itself, because a shallow checkout hides the parents.
    parents = re.findall(r"^parent ([0-9a-f]{40})$", run(["git", "cat-file", "commit", "HEAD"], cwd=tree).split("\n\n")[0], re.M)
    if parents != [values["CRATE_SHA"]]:
        raise SystemExit("rust-module: the mutant has to be one commit on top of the crate")
    changed = changed_paths(tree, values["CRATE_SHA"])
    if not changed or not all(re.match(r"rust/[^/]+/src/", path) for path in changed):
        raise SystemExit(f"rust-module: the mutant may only change src of a crate, not {', '.join(changed) or 'nothing'}")
    command = ["cargo", "test", "--release", "-p", name]
    result = {"commit": values["MUTANT_SHA"], "crate": crate, "changed": changed, "passed": [], "failed": []}
    result["built"] = ran("the mutant builds", [*command, "--no-run"], tree / "rust").returncode == 0
    if result["built"]:
        tests, _ = tests_of(ran("the tests on the mutant", [*command, "--no-fail-fast"], tree / "rust").stdout)
        result.update(passed=tests["passed"], failed=tests["failed"])
    save("mutant", result)


# Answers


def corpus(path):
    """The inputs of a file that Harness.swift wrote: name, numbers, bytes."""
    with open(path, "rb") as file:
        number = lambda: struct.unpack("<q", file.read(8))[0]
        while head := file.read(8):
            name = file.read(struct.unpack("<q", head)[0]).decode()
            yield name, [number() for _ in range(number())], file.read(number())


def names_of(path):
    return [name for name, _, _ in corpus(path)]


def answers_of(program, path, count):
    """One row for each input: digest, outcome, microseconds. A process that dies gives X for that input, and the next one goes on behind it."""
    rows, crashes = [], []
    while len(rows) < count:
        done = subprocess.run([program, "answer", path, str(len(rows))], text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=3600)
        for line in done.stdout.splitlines():
            digest, outcome, time = line.split()
            rows.append((digest, outcome, int(time)))
        if done.returncode == 0:
            break
        crashes.append(f"input {len(rows)}: exit {done.returncode} {done.stderr.strip()[-300:]}")
        rows.append(("0", "X", 0))
        if len(crashes) == MOST_CRASHES:
            raise SystemExit(f"rust-module: {program.name} died {MOST_CRASHES} times\n" + "\n".join(crashes))
    if len(rows) != count:
        raise SystemExit(f"rust-module: {len(rows)} answers for {count} inputs")
    return rows, crashes


def folded(digests):
    state = 0xCBF29CE484222325
    for digest in digests:
        state = (state ^ int(digest, 16)) * 0x9E3779B97F4A7C15 & 0xFFFFFFFFFFFFFFFF
        state ^= state >> 32
    return f"{state:016x}"


def recorded_lines(names, rows):
    """Up to 64 inputs of one name in a line: name, place of the first among those of its name, outcome of each, and one digest of all their answers."""
    groups, lines = {}, []
    for name, row in zip(names, rows):
        groups.setdefault(name, []).append(row)
    for name, group in groups.items():
        for start in range(0, len(group), CASES_PER_LINE):
            part = group[start:start + CASES_PER_LINE]
            lines.append(f"{name} {start} {''.join(row[1] for row in part)} {folded(row[0] for row in part)}")
    return lines


def compared(names, swift, rust):
    """Inputs with other answers. Where the reference dies there is no answer to compare, but the new code has to give one."""
    different, without = [], 0
    for index, (theirs, ours) in enumerate(zip(swift, rust)):
        if ours[1] in "PX":
            different.append(index)
        elif theirs[1] in "PX":
            without += 1
        elif theirs[:2] != ours[:2]:
            different.append(index)
    return different, without


def summary(names, rows):
    result = {kind: {"inputs": 0, "accepted": 0} for kind in KINDS}
    for name, row in zip(names, rows):
        kind = result[name.split("/")[0]]
        kind["inputs"] += 1
        kind["accepted"] += row[1] == "+"
    slowest = max(range(len(rows)), key=lambda index: rows[index][2])
    return {"kinds": result, "slowest": {"name": names[slowest], "index": slowest, "microseconds": rows[slowest][2]}}


def compare():
    values = inputs()
    side, program = reference_of(values)
    WORK.joinpath("inputs").mkdir(exist_ok=True)
    OUT.mkdir(exist_ok=True)
    result = {}
    sets = {"recorded": (RECORDED_RANDOM, RECORDED_SEED, "fixed"), "random": (values["RANDOM_INPUTS"], values["SEED"], "only")}
    for name, (count, seed, fixed) in sets.items():
        if name == "random" and int(count) == 0:
            continue
        path = WORK / "inputs" / f"{name}.bin"
        run([swift_program(), "make", path, count, seed, fixed])
        names = names_of(path)
        answers, crashes = answers_of(program, path, len(names))
        entry = result[name] = {"inputs": len(names), "seed": int(seed), side: summary(names, answers), f"{side}_crashes": crashes}
        if name == "recorded":
            entry["repeats"] = [row[:2] for row in answers_of(program, path, len(names))[0]] == [row[:2] for row in answers]
            lines = recorded_lines(names, answers)
            (OUT / "answers.txt").write_text("\n".join(lines) + "\n")
            if path.stat().st_size <= SMALL_INPUTS:
                shutil.copyfile(path, OUT / "inputs.bin")
        if values["CRATE_SHA"]:
            entry["rust"] = {}
            for profile in ("release", "checked"):
                rust, crashes = answers_of(rust_program(profile), path, len(names))
                different, without = compared(names, answers, rust)
                entry["rust"][profile] = {**summary(names, rust), "different": len(different), "without_answer_of_swift": without, "crashes": crashes,
                                          "first": [{"index": index, "name": names[index], side: answers[index][:2], "rust": rust[index][:2]} for index in different[:SHOWN]]}
                wanted = set(different[:SHOWN])
                for index, (title, numbers, data) in enumerate(corpus(path) if wanted else ()):
                    if index in wanted and len(data) < SMALL_INPUTS:
                        folder = OUT / "different"
                        folder.mkdir(exist_ok=True)
                        (folder / f"{name}-{index}.bin").write_bytes(data)
                        (folder / f"{name}-{index}.txt").write_text(f"{title} {numbers}\n")
        save("compare", result)
        print(json.dumps(entry, indent=1), flush=True)


# Times


def timed(program, path, cores):
    """One new process. Milliseconds of processor time and from start to finish for each sample."""
    pin = (lambda: os.sched_setaffinity(0, cores)) if cores else None
    done = subprocess.run([program, "time", path, str(SAMPLES), str(LEAST_NANOSECONDS)], text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, preexec_fn=pin)
    if done.returncode:
        raise SystemExit(f"rust-module: {program.name} exited {done.returncode} on {path.name}\n{done.stderr[-2000:]}")
    lines = [line.split() for line in done.stdout.splitlines()]
    samples = [[int(value) / int(line[1]) / 1e6 for value in line[2:]] for line in lines if line[0] == "sample"]
    return lines[0][1:], [sample[1] for sample in samples], [sample[0] for sample in samples]


def peak_of(program, path, calls):
    """The peak of one new process in MiB. On Linux it is counted from the moment the input is ready."""
    command = [str(program), "peak", str(path), str(calls)]
    if LINUX:
        return int(run(command).split()[1]) / 1024
    return int(re.search(r"(\d+)\s+maximum resident set size", run(["/usr/bin/time", "-l", *command])).group(1)) / (1 << 20)


def spread(values):
    return {"median": statistics.median(values), "least": min(values), "worst": max(values)}


def times_faster(swift, rust):
    """The middle of all samples against each other, and the range over the pairs of runs."""
    pairs = [statistics.median(old) / statistics.median(new) for old, new in zip(swift, rust)]
    return {"median": statistics.median(sum(swift, [])) / statistics.median(sum(rust, [])), "least": min(pairs), "worst": max(pairs)}


def measure():
    values = inputs()
    folder = WORK / "large"
    folder.mkdir()
    run([swift_program(), "large", folder])
    reference, program = reference_of(values)
    programs = {reference: program, **({"rust": rust_program()} if values["CRATE_SHA"] else {})}
    modes = {"one": {max(os.sched_getaffinity(0))}, "all": None} if LINUX else {"all": None}
    rows = []
    for path in sorted(folder.iterdir()):
        name = names_of(path)[0].split("/", 1)[1]
        row = {"name": name, "bytes": path.stat().st_size, "answers": {}}
        for mode, cores in modes.items():
            samples = {side: {"cpu": [], "wall": []} for side in programs}
            for pair in range(int(values["PAIRS"])):
                for side in sorted(programs, reverse=pair % 2 == 0):
                    answer, cpu, wall = timed(programs[side], path, cores)
                    if row["answers"].setdefault(side, answer) != answer:
                        raise SystemExit(f"rust-module: {side} gave two answers for {name}")
                    samples[side]["cpu"].append(cpu)
                    samples[side]["wall"].append(wall)
            row[mode] = {side: {clock: spread(sum(runs, [])) for clock, runs in clocks.items()} for side, clocks in samples.items()}
            if "rust" in programs:
                row[mode]["faster"] = {clock: times_faster(samples[reference][clock], samples["rust"][clock]) for clock in ("cpu", "wall")}
            row[mode]["samples"] = samples
        row["peak"] = {side: {str(calls): statistics.median(peak_of(program, path, calls) for _ in range(3)) for calls in (0, 1)} for side, program in programs.items()}
        rows.append(row)
        print(name, json.dumps({key: value for key, value in row.items() if key == "peak" or key == "answers"}), flush=True)
        save("measure", {"machine": machine(), "pairs": int(values["PAIRS"]), "samples": SAMPLES, "rows": rows})


def machine(folder=WORK / "rust"):
    if LINUX:
        model = re.search(r"model name\s*:\s*(.*)", pathlib.Path("/proc/cpuinfo").read_text())
        name = f"{model.group(1) if model else platform.machine()}, {os.cpu_count()} processors, {platform.freedesktop_os_release()['PRETTY_NAME']}"
    else:
        name = f"{run(['sysctl', '-n', 'machdep.cpu.brand_string']).strip()}, {os.cpu_count()} processors, macOS {platform.mac_ver()[0]}"
    swift = re.search(r"Swift version (\S+)", run(["swift", "--version"])).group(1)
    rustc = run(["rustc", "--version"], cwd=folder if folder.is_dir() else None).splitlines()[-1].split()[1]
    return f"{name}, Swift {swift}, Rust {rustc}"


# Report


def number(value):
    return f"{value:,.0f}" if value >= 100 else f"{value:.3g}"


def duration(value):
    scale, unit = (1, "ms") if value["median"] >= 0.1 else (1000, "µs")
    return f"{number(value['median'] * scale)} ({number(value['least'] * scale)}–{number(value['worst'] * scale)}) {unit}"


def faster(value):
    return f"**{value['median']:.1f}x** ({value['least']:.1f}–{value['worst']:.1f})"


def table(rows, has_rust, reference="swift"):
    """One table: time on one core, time with all of them, memory."""
    title_of = {"swift": ("Swift", "Rust"), "old": ("Old", "New")}[reference]
    has_one = "one" in rows[0]
    columns = ([("one core, processor time", "one", "cpu")] if has_one else [("processor time", "all", "cpu")]) + [("all cores, start to finish", "all", "wall")]
    head = ["Input"]
    for title, _, _ in columns:
        head += [f"{title_of[0]}, {title}"] + ([title_of[1], "Faster"] if has_rust else [])
    head += [f"Peak memory, {title_of[0]}"] + ([title_of[1]] if has_rust else [])
    lines = [head, ["---"] * len(head)]
    for row in rows:
        line = [row["name"]]
        for _, mode, clock in columns:
            line.append(duration(row[mode][reference][clock]))
            if has_rust:
                line += [duration(row[mode]["rust"][clock]), faster(row[mode]["faster"][clock])]
        for side in (reference, "rust") if has_rust else (reference,):
            peak = row["peak"][side]
            line.append(f"{number(peak['1'])} MiB (+{number(max(0, peak['1'] - peak['0']))})")
        lines.append(line)
    return "\n".join(f"| {' | '.join(line)} |" for line in lines)


def problems_of(values, checked, answers, measured, broken=None):
    problems, side = [], "old" if values.get("REFERENCE") == "crate" else "swift"
    title = {"swift": "Swift", "old": "the old code"}[side]
    if values["CRATE_SHA"]:
        if checked is None:
            problems.append("the rules for the crate were not checked")
        else:
            for name, crate in checked["crates"].items():
                problems += [f"{name}: {problem}" for problem in crate["problems"]] + [f"{name}: failed: {step['name']}" for step in crate["steps"] if not step["passed"] and not step.get("fails_at_base")]
    if values.get("MUTANT_SHA") and LINUX:
        if broken is None:
            problems.append("the mutant was not tested")
        elif not broken["built"]:
            problems.append("the mutant does not build")
        elif not broken["failed"]:
            problems.append("no test fails on the mutant")
    if answers is None or "recorded" not in answers:
        problems.append("the answers were not recorded")
    for name, entry in (answers or {}).items():
        if not entry.get("repeats", True):
            problems.append(f"{title} gives other answers when it is asked again")
        for kind, count in entry[side]["kinds"].items():
            if name == "recorded" and count["inputs"] == 0:
                problems.append(f"no {kind} inputs")
            if kind == "random" and count["inputs"] and count["accepted"] == 0:
                problems.append(f"{name}: {title} refuses every random input, so they prove nothing")
        if values["CRATE_SHA"] and set(entry.get("rust", {})) != {"release", "checked"}:
            problems.append(f"{name}: not compared with Rust")
        problems += [f"{name}, {profile}: {rust['different']} answers differ" for profile, rust in entry.get("rust", {}).items() if rust["different"]]
    if measured is None or not measured["rows"]:
        problems.append("nothing was measured")
    else:
        problems += [f"other answers for {row['name']}" for row in measured["rows"] if len(set(map(tuple, row["answers"].values()))) > 1]
    return problems


def report():
    values = inputs()
    fetched, checked, answers, measured = saved("fetch"), saved("check"), saved("compare"), saved("measure")
    broken = saved("mutant")
    problems = problems_of(values, checked, answers, measured, broken)
    side, (theirs, ours) = ("swift", ("Swift", "Rust")) if values["REFERENCE"] == "swift" else ("old", ("the old code", "the new code"))
    text = [f"# {values['MODULE']}: {'FAILED' if problems else 'passed'}", "", f"{theirs[0].upper()}{theirs[1:]} from `{values['BASE_SHA']}`" + (f", crate from `{values['CRATE_SHA']}`" if values["CRATE_SHA"] else ", no crate")]
    if fetched and side == "swift":
        text[-1] += f", {fetched['swift_lines']:,} lines of Swift"
    text += ["", *[f"- {problem}" for problem in problems[:100]]]
    if measured:
        text += ["", "## Speed and memory", "", table(measured["rows"], bool(values["CRATE_SHA"]), side), "",
                 f"{measured['machine']}. {measured['pairs']} pairs of new processes in turns, {measured['samples']} samples each. Times are the median with the least and the worst, "
                 "\"Faster\" is the ratio of the medians with its range over the pairs. Memory is the peak of the process with the input, in brackets what one call adds."]
    if answers:
        text += ["", "## Answers", "", f"| Set | Inputs | Accepted by {theirs}: {', '.join(KINDS)} | {theirs[0].upper()}{theirs[1:]} ends the process | Slowest, {theirs} | Different, Release | Different, overflow checks | Slowest, {ours} |", "|---|---|---|---|---|---|---|---|"]
        for name, entry in answers.items():
            kinds = ", ".join(f"{entry[side]['kinds'][kind]['accepted']:,} of {entry[side]['kinds'][kind]['inputs']:,}" for kind in KINDS)
            rust = entry.get("rust", {})
            slowest = lambda one: f"{one['slowest']['microseconds'] / 1000:,.1f} ms"
            cells = [f"{name}, seed {entry['seed']}", f"{entry['inputs']:,}", kinds, str(len(entry[f"{side}_crashes"])), slowest(entry[side])]
            cells += [str(rust[profile]["different"]) if profile in rust else "–" for profile in ("release", "checked")]
            cells.append(slowest(rust["release"]) if "release" in rust else "–")
            text.append(f"| {' | '.join(cells)} |")
        if (OUT / "answers.txt").is_file():
            text += ["", f"The recorded answers are in `answers.txt`, {(OUT / 'answers.txt').stat().st_size:,} bytes."]
    if checked:
        lines = checked["lines"]
        text += ["", "## Crate", "", f"{lines['src']:,} lines in src, {lines['tests']:,} in tests, {lines['examples']:,} in examples.", ""]
        for name, crate in checked["crates"].items():
            text += [f"### {name}", "", f"- {'yes' if not crate['problems'] else 'NO'}: `#![forbid(unsafe_code)]`, no unsafe, no comments, no outside packages, no build script" + (f", but as at the base: {'; '.join(crate['problems_at_base'][:5])}" if crate.get("problems_at_base") else "")]
            text += [f"- {'yes' if step['passed'] else 'no, and the base fails in the same way' if step.get('fails_at_base') else 'NO'}: {step['name']}" + (f" ({step['text']})" if "text" in step else "") for step in crate["steps"]] + [""]
    if broken:
        text += ["## Mutant", "", f"`{broken['commit']}`: {'builds' if broken['built'] else 'does not build'}, {len(broken['passed'])} tests pass, {len(broken['failed'])} fail."]
        text += [f"- {name}" for name in broken["failed"][:SHOWN]]
    text = "\n".join(text) + "\n"
    OUT.mkdir(exist_ok=True)
    (OUT / "report.md").write_text(text)
    if summary_path := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(summary_path, "a") as file:
            file.write(text)
    print(text)
    if problems:
        raise SystemExit("rust-module: failed")


def systems():
    """The recorded answers of the two systems. The inputs come from the same program, so their places agree."""
    linux, mac = ((HERE / "results" / f"rust-module-{name}" / "answers.txt").read_text().splitlines() for name in ("linux", "mac"))
    different = [(theirs, ours) for theirs, ours in zip(linux, mac) if theirs != ours]
    print(f"{len(linux)} lines on Linux, {len(mac)} on the Mac, {len(different)} differ")
    for theirs, ours in different[:SHOWN]:
        print(f"Linux {theirs}\nMac   {ours}")
    if different or len(linux) != len(mac):
        raise SystemExit("rust-module: the reference answers differently on the two systems")


if __name__ == "__main__":
    {step.__name__: step for step in (fetch, build, check, mutant, compare, measure, report, systems)}[sys.argv[1]]()
