#!/usr/bin/env python3
"""Build telegram-macos packages on Windows and run their tests, as tools/test-linux-packages does, plus the tests.

plan      prints the shards for a list of packages (all of GROUPS when the list is empty)
fetch     checks out COMMIT of REPO into W/t
engine    stages the engine of the commit into W/e and builds its Rust library
run       builds and tests PACKAGES, writes out/<package>.json and logs
summary   turns the results of all shards into one table; with STRICT=true exits 1 unless every package in PACKAGES
          builds whole, compiles all its tests and passes at least one with none failed or crashed
"""
import hashlib
import json
import os
import pathlib
import posixpath
import re
import shutil
import subprocess
import sys
import time
import xml.etree.ElementTree as ElementTree

import native
from check import ANSI, SWIFT_TESTING, XCTEST, parse_tests

GROUPS = {
    "bottom": "FoundationUtils Strings Localization TelegramLinks",
    "theme": "TelegramTheme TelegramContext TelegramUtils",
    "settings": "ColorPalette CurrencyFormat InAppSettings ThemeSettings TelegramMediaResources SharedCore AppAnalytics",
    "small": "ApiCredentials BoundedInflate BroadcastPlayback ChatHistoryPosition HLSPlayback HotKey NumberPluralization RingBuffer Svg SwiftMath TelegramIconsTheme UniqueGiftRenderer WalletEngine",
    "services": "PlatformServices PlatformIsolation ImageDecodePortable WidgetRenderXPC",
    "decoders": "ImageDecodeXPC DocumentXPC MediaDecodeXPC LiveCaptions TelegramXPC",
    "media": "HiddenChats LottiePlayer OnDeviceSpeech MediaPlayerCore TelegramHelpers LocalAnimations",
    "history": "ChatModeTypes InlineStickerLayer ChatHistoryModel TelegramMediaImages UniqueGiftBackground",
    "input": "InputView InputTextView LockdownMode RichTextEditorViews SceneEffects InstantPageRendering InstantPageUI",
    "chat": "ChatCore ChatCompactRows ChatDrawnRows ChatExportUI ChatHeaderPanels ChatInputPanel ChatListUI ChatMessageContent ChatUI",
    "screens-a": "DataUsageUI EntertainmentUI FeatureScreensUI GalleryUI HTMLBubbles ImageCanvasUI NewsUI",
    "screens-b": "PeerInfoUI PeerMediaUI PeerModerationUI PollResultsUI PreviewSenderUI QrStudioUI",
    "screens-c": "SettingsUI StarsUI StatisticsUI StoriesUI WebAppUI",
    "loom": "Loom",
    "loom-telegram": "LoomTelegram LoomTelegramAPI LoomTelegramCLI LoomWidgets",
    "loom-tools": "LoomStore LoomCompilerXPC LoomPlugins LoomApps",
    "calls": "NeuralActivityViews MediaRecorder ModelPreviewUI CallsMediaIsolation TelegramCallsCore TelegramMedia",
    "assistant": "AIAssistantUI AssistantStudio TelegramCoreBackend",
}
SUBMODULES = ["packages/Loom", "submodules/libprisma", "third-party/twidget", "third-party/widget-sandbox", "submodules/tinyasr", "tools/agent-harness"]
IOS_URL = native.IOS_URL
LOOM_URL, LOOM_BRANCH = "https://github.com/TelegramMessenger/telegram-macos.git", "loom"
# Folders of telegram-ios that portable manifests name directly. linked_folders adds those that links of the packages point to; the rest comes from the staged engine.
IOS_FOLDERS = ["submodules/Utils/RangeSet", "submodules/TelegramUI/Components/PeerInfo/ProfileMusicAnalysis"]
TESTS = ["-Xcxx", "-D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH"]
if os.environ.get("NATIVE") == "true":  # PortablePOSIX of the staged engine uses pc_random without naming the library that has it
    libraries = [os.environ.get("TELEGRAM_ENGINE", "") + "/native/target/release/client_native.lib", *(name + ".lib" for name in "ole32 propsys ws2_32 userenv ntdll bcrypt advapi32 crypt32 user32".split())]
    TESTS += [flag for library in libraries for flag in ("-Xlinker", library)]
FLAGS = [*TESTS, "--disable-index-store"]  # SwiftPM finds the tests through the index store, so test builds keep it
ERROR = re.compile(r"(?:^|\s)(?:fatal )?error:|undefined symbol|LNK\d+|unable to|Fatal error", re.I)
NOISE = re.compile(r"command failed|nonzero exit code|^error: Build failed|^\| ")
# Lines that show a fault of the machine and not of the code. The log also echoes compiler command lines and source lines, ECHO finds those.
ECHO = re.compile(r"^\+ |^\s*\d*\s*\||\s-frontend\s|\s-cc1\s|\s-index-store-path\s|Command line:")
LOCKED = re.compile(r"being used by another process|permission denied|unable to rename temporary|\.pcm\b.*(?:not found|out of date|modified since|malformed)", re.I)
FULL = re.compile(r"no space left on device|not enough space|os error 112\b|out of memory|bad_alloc|bad allocation|cannot allocate memory|paging file is too small|not enough memory|insufficient system resources", re.I)
CRASHED = re.compile(r"^Stack dump:|submit a bug report|failed due to (?:signal|exception)|unable to execute command|LLVM ERROR|error in backend|^\*\*\* Exception |exit code (?:-107\d{7}|322\d{7})\b", re.I)
NETWORK = re.compile(r"could not resolve host|unable to access 'https?:|connection (?:timed out|was reset|reset|refused)|operation timed out|failed to (?:clone|fetch|connect)|RPC failed|early EOF|SSL_ERROR", re.I)
FAULTS = []  # of the package that is checked now
W = pathlib.Path(os.environ.get("W", "work"))
ROOT = W / "t"
OUT = pathlib.Path("out")


def run(command, cwd=None, tries=1):
    for attempt in range(tries):
        print("+", *command, flush=True)
        code = subprocess.run([str(part) for part in command], cwd=cwd).returncode
        if not code:
            return
        time.sleep(10 * (attempt + 1))
    raise SystemExit(f"check_windows: {command[0]} exited {code}")


def output(command, cwd=None):
    return subprocess.run(command, cwd=cwd, check=True, stdout=subprocess.PIPE, text=True).stdout.strip()


def plan():
    asked = os.environ.get("PACKAGES", "").split()
    if bad := [name for name in asked if not re.fullmatch(r"\w+", name)]:
        raise SystemExit(f"check_windows: bad package names {bad}")
    shards = []
    for name, packages in GROUPS.items():
        chosen = [package for package in packages.split() if not asked or package in asked]
        if chosen:
            shards.append({"name": name, "packages": " ".join(chosen)})
    known = " ".join(GROUPS.values()).split()
    shards += [{"name": package, "packages": package} for package in asked if package not in known]
    print("matrix=" + json.dumps({"include": shards}))


def checkout():
    """telegram-macos alone, for the tests of the parsers, which need no engine."""
    repo, commit = os.environ["REPO"], os.environ["COMMIT"]
    if repo not in ("TelegramMessenger/telegram-macos", "gistrec/telegram-macos") or not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise SystemExit("check_windows: bad repo or commit")
    for key, value in (("core.longpaths", "true"), ("core.symlinks", "true"), ("core.autocrlf", os.environ.get("CRLF") or "true"), ("url.https://github.com/.insteadOf", "git@github.com:")):
        run(["git", "config", "--global", key, value])
    ROOT.mkdir(parents=True)
    run(["git", "init", "--quiet"], ROOT)
    run(["git", "remote", "add", "origin", f"https://github.com/{repo}.git"], ROOT)
    run(["git", "fetch", "--quiet", "--depth", "1", "origin", commit], ROOT, 4)
    run(["git", "checkout", "--quiet", "--detach", commit], ROOT)
    run(["git", "submodule", "update", "--init", "--depth", "1", "--", *SUBMODULES], ROOT, 4)


def fetch():
    checkout()
    # The engine job picks the commit and hands it to the jobs after it.
    ios = os.environ.get("IOS") or ios_commit()
    tree = output(["git", "rev-parse", "HEAD:" + stage()[0].rsplit("/", 1)[0]], ROOT)
    with open(os.environ["GITHUB_OUTPUT"], "a") as file:
        file.write(f"key=windows-engine-1-{ios[:12]}-{tree[:12]}-{os.environ['SWIFT']}\nios={ios}\n")


def loom_base():
    """A repository with the newest commit of loom in COMMIT, and that commit. A run knows only one commit, and one of ours is later than its base, but both sides have to get the same engine."""
    folder = W / "loom-commits"
    run(["git", "init", "--quiet", "--bare", str(folder)])
    # Only the commits, without a single file.
    run(["git", "fetch", "--quiet", "--filter=tree:0", LOOM_URL, f"{LOOM_BRANCH}:{LOOM_BRANCH}"], folder, 4)
    run(["git", "fetch", "--quiet", "--filter=tree:0", output(["git", "remote", "get-url", "origin"], ROOT), os.environ["COMMIT"]], folder, 4)
    return folder, output(["git", "merge-base", LOOM_BRANCH, os.environ["COMMIT"]], folder)


def ios_commit():
    """The commit of telegram-ios that the Linux checks take too: the pinned one when it is public, otherwise the public one of the day of the base."""
    pinned = output(["git", "rev-parse", "HEAD:" + native.IOS], ROOT)
    # In a repository of its own, because the filter stays in the settings of the one that fetches.
    asked = W / "ios-commit"
    run(["git", "init", "--quiet", "--bare", str(asked)])
    run(["git", "remote", "add", "origin", IOS_URL], asked)
    return native.choose_ios(asked, pinned, lambda: native.ios_of_the_day(*loom_base()), "--depth", "1", "--filter=tree:0")


def links():
    """Every link in the packages: {its path: the path it points to}, both from the root of telegram-macos."""
    rows = [row.split("\t", 1) for row in output(["git", "ls-files", "-s", "-z", "--", "packages"], ROOT).split("\0") if row.startswith("120000 ")]
    return {path: posixpath.normpath(posixpath.join(posixpath.dirname(path), output(["git", "cat-file", "blob", head.split()[1]], ROOT))) for head, path in rows}


def linked_folders(found):
    """The folders inside telegram-ios that these links need."""
    inside = [target[len(native.IOS) + 1:] for target in found.values() if target.startswith(native.IOS + "/")]
    return sorted({posixpath.dirname(target) if posixpath.splitext(target)[1] else target for target in inside})


def broken_links(package):
    """Links of a package, or of one that it reaches through its manifest, that lead nowhere. SwiftPM leaves such a file out and only warns, so the build then fails in a file that has no fault."""
    reached, pending = set(), [package]
    while pending:
        name = pending.pop()
        manifest = ROOT / "packages" / name / "Package.swift"
        if name not in reached and manifest.exists():
            reached.add(name)
            pending += re.findall(r'"\.\./(\w+)"', manifest.read_text(encoding="utf-8"))
    return [f"broken link: {path} -> {target}" for path, target in sorted(links().items()) if path.split("/")[1] in reached and not (ROOT / target).exists()]


def stage():
    """The engine moved from tools/portable-client to tools/engine on 2026-12-24."""
    if (ROOT / "tools/engine/stage.py").exists():
        return ["tools/engine/stage.py"]
    return ["tools/portable-client/stage.py", "--engine"]


def ios_folders():
    ios = ROOT / "submodules/telegram-ios"
    if ios.is_dir():
        ios.rmdir()
    run(["git", "init", "--quiet", str(ios)])
    run(["git", "remote", "add", "origin", IOS_URL], ios)
    found = links()
    run(["git", "sparse-checkout", "set", *IOS_FOLDERS, *linked_folders(found)], ios)
    run(["git", "fetch", "--quiet", "--depth", "1", "--filter=blob:none", "origin", os.environ["IOS"]], ios, 4)
    run(["git", "checkout", "--quiet", "--detach", os.environ["IOS"]], ios, 3)
    # Windows has links to files and links to folders, and Git could not know which one while the target was missing.
    again = [path for path, target in found.items() if target.startswith(native.IOS + "/")]
    for path in again:
        (ROOT / path).unlink()
    if again:
        run(["git", "checkout", "--quiet", "--", *again], ROOT)


def engine():
    ios = ROOT / "submodules/telegram-ios"
    if ios.is_dir():
        ios.rmdir()
    run(["git", "clone", "--quiet", "--filter=blob:none", "--single-branch", "--branch", native.IOS_BRANCH, IOS_URL, str(ios)], tries=2)
    run(["git", "fetch", "--quiet", "--filter=blob:none", "origin", os.environ["IOS"]], ios, 4)
    run(["git", "checkout", "--quiet", "--detach", os.environ["IOS"]], ios)
    run(["git", "submodule", "update", "--init", "--", "third-party/mtproto-engine"], ios, 3)
    folder = W / "e"
    run([sys.executable, "-B", *stage(), str(folder)], ROOT)
    run(["cargo", "build", "--release", "--manifest-path", "native/Cargo.toml"], folder)
    shutil.rmtree(folder / "cache", ignore_errors=True)
    for name in ("deps", "build", ".fingerprint", "incremental"):
        shutil.rmtree(folder / "native/target/release" / name, ignore_errors=True)


RUST = {}  # the library in Rust of this commit


def rust_library():
    """Build the library in Rust of the app, which packages link since 83dd0ecd6 and SwiftPM does not build. An older commit has none.

    With TELEGRAM_ENGINE the manifest of TelegramRust leaves it out, because in the app it is a part of the library of the window. So every program gets it here."""
    app, built = ROOT / "rust/app", W / "r"
    if not (app / "build.sh").is_file():
        return
    # Bash can't read a script with CRLF, and rust/encodings does not compile when its tables have it (run 52162797098).
    for repository in (ROOT, ROOT / "packages/Loom"):
        if (repository / "rust").is_dir():
            shutil.rmtree(repository / "rust")
            run(["git", "-c", "core.autocrlf=false", "checkout", "--quiet", "HEAD", "--", "rust"], repository)
    log = OUT / "rust.log"
    code, text = execute([shutil.which("bash") or "bash", "build.sh"], log, 2400, cwd=app, env={**os.environ, "CARGO_TARGET_DIR": built.resolve().as_posix()})
    shutil.rmtree(built, ignore_errors=True)
    library = app / "build/loom_bridge.lib"
    if code or not library.is_file():
        said = [line.strip() for line in text.splitlines() if line.strip()]
        raise SystemExit(f"check_windows: the library in Rust was not built, exit code {code}, so the packages can't be linked: {'; '.join([line for line in said if line.startswith('error')][:5] or said[-3:]) or 'the log is empty'}")
    # The library of the engine has this function too, and a program that takes both does not link (run 52175483668). Upstream renames it in the same way in its build.sh of wallet-engine and speech-native.
    library.write_bytes(library.read_bytes().replace(b"rust_eh_personality", b"rust_eh_personal_lb"))
    RUST.update(sha256=hashlib.sha256(library.read_bytes()).hexdigest(), bytes=library.stat().st_size)
    flags = [flag for name in (library.resolve().as_posix(), "ntdll.lib", "userenv.lib", "ws2_32.lib", "dbghelp.lib") for flag in ("-Xlinker", name)]
    # The plugin of Loom does not see on Windows that it stands inside the app, and looks for a library of its own (run 52169601003). Upstream names the folder in tools/test-linux-parsers too.
    os.environ["LOOM_RUST_LIBRARY"] = library.resolve().parent.as_posix()
    TESTS.extend(flags)
    FLAGS.extend(flags)


def note(command, code, text, limit):
    """Add the faults of the machine that a failed swift command shows to FAULTS, one line for each kind."""
    if code == 124:
        FAULTS.append(f"{command}: stopped after its time limit of {limit} s")
    elif code < 0 or code >= 0x80000000:
        FAULTS.append(f"{command}: crashed with exit code {code}")
    if not code:
        return
    # What a test prints about its network or its own crash says nothing about the machine.
    kinds = {"no space or memory": FULL}
    if not command.startswith("swift test"):
        kinds.update({"the compiler crashed": CRASHED, "network": NETWORK, "locked file": LOCKED})
    for kind, pattern in kinds.items():
        if line := first(pattern, text):
            FAULTS.append(f"{command}: {kind}: {line[:300]}")


def first(pattern, text):
    return next((line.strip() for line in text.splitlines() if pattern.search(line) and not ECHO.search(line)), None)


def build(package, log, *arguments):
    """swift build, once more after a locked file. The lock is no fault if the repeat succeeds."""
    known = len(FAULTS)
    code, text = swift(package, log, "build", *arguments)
    if not code or not first(LOCKED, text):
        return code, text, []
    seen = FAULTS[known:]
    again, more = swift(package, log, "build", *arguments)
    if not again:
        FAULTS[known:] = [fault for fault in seen if ": locked file: " not in fault]
    return again, more, errors(text)


def execute(command, log, limit, **options):
    """Exit code and output of a command; the output also goes to the log. Code 124 means the time limit."""
    with open(log, "a", encoding="utf-8", errors="replace") as file:
        file.write(f"\n+ {' '.join(command)}\n")
        file.flush()
        start = file.tell()
        try:
            code = subprocess.run(command, stdout=file, stderr=subprocess.STDOUT, timeout=limit, **options).returncode
        except subprocess.TimeoutExpired:
            code = 124
            subprocess.run(["taskkill", "/F", "/IM", "swift-build.exe", "/IM", "swift-test.exe", "/IM", "xctest.exe"], capture_output=True)
    with open(log, encoding="utf-8", errors="replace") as file:
        file.seek(start)
        return code, ANSI.sub("", file.read())


def swift(package, log, *arguments, limit=5400):
    command = ["swift", *arguments[:1], "--package-path", str(ROOT / "packages" / package), "--scratch-path", str(W / "b"), *arguments[1:]]
    print("+", *command, flush=True)
    code, text = execute(command, log, limit)
    note(" ".join(["swift", *arguments])[:200], code, text, limit)
    for line in text.splitlines():
        if "broken symlink" in line and (fault := f"broken link: {line.strip()[:300]}") not in FAULTS:
            FAULTS.append(fault)
    return code, text


def errors(text):
    found = []
    for line in text.replace(str(ROOT), "").replace(ROOT.as_posix(), "").splitlines():
        line = line.strip()
        if ERROR.search(line) and not NOISE.search(line) and line[:300] not in found:
            found.append(line[:300])
    return found[:12] or [line[:300] for line in text.strip().splitlines()[-6:]]


def needs(targets):
    """Targets of the package each target needs, itself included."""
    direct = {target["name"]: set(target.get("target_dependencies") or []) for target in targets}
    found = {}
    for name in direct:
        reached, pending = set(), [name]
        while pending:
            item = pending.pop()
            if item not in reached:
                reached.add(item)
                pending += direct.get(item, ())
        found[name] = reached
    return found


def drop(package, names):
    """Leave targets out, so that the tests of the others can still run. Only for the report, never as a fix."""
    manifest = ROOT / "packages" / package / "Package.swift"
    listed = ", ".join(json.dumps(name) for name in sorted(names))
    with open(manifest, "a", encoding="utf-8") as file:
        file.write(f"\npackage.products = []\npackage.targets.removeAll {{ [{listed}].contains($0.name) }}\n")


def from_xml(path):
    result = {"passed": [], "failed": [], "skipped": []}
    for report in (path, path.with_name(path.stem + "-swift-testing.xml")):
        if report.exists():
            for case in ElementTree.parse(report).iter("testcase"):
                name = f"{case.get('classname')}.{case.get('name')}"
                state = "skipped" if case.find("skipped") is not None else "failed" if case.find("failure") is not None or case.find("error") is not None else "passed"
                result[state].append(name)
    return result


def readable(text):
    """Without the lines Swift Testing writes for the cases and the issues of a test: they look like tests with other names."""
    text = re.sub(r"^.*\b(?:Test run started\.|Test case passing |Test .+ recorded an? (?:known issue|issue|warning)\b).*$", "", text, flags=re.M)
    return re.sub(r" with \d+ test cases?(?= (?:passed|failed)\b)", "", text)


def outcomes(text, code):
    return parse_tests(readable(text), code)


def pattern(name):
    """A --filter for one test, named Class.test, test(argument:) or either with the module in front."""
    return r"(^|[./])" + "[./]".join(map(re.escape, re.split(r"[./]", name))) + "(/|$)"


def run_tests(package, log, separate, names=()):
    filters = [part for name in names for part in ("--filter", pattern(name))]
    if not separate:
        code, text = swift(package, log, "test", "--skip-build", *TESTS, *filters, limit=2400)
        return outcomes(text, code), text
    report = (OUT / f"{package}{'-again' if names else ''}.xml").resolve()
    for old in (report, report.with_name(report.stem + "-swift-testing.xml")):
        old.unlink(missing_ok=True)
    code, text = swift(package, log, "test", "--skip-build", *TESTS, *filters, "--parallel", "--num-workers", "4", "--xunit-output", str(report), limit=3600)
    return {**from_xml(report), "exit": code}, text


def failed_twice(package, log, result):
    """The failed tests that fail again. A test counts only if it ran again; a crash keeps the ones after it from running, so those get another start."""
    left, found = [name for name in result["failed"] if name != "<process>"], []
    while left:
        names, left = left[:100], left[100:]  # the command line on Windows is limited
        again, _ = run_tests(package, log, result["separate"], names)
        ran = {name for state in ("passed", "failed", "skipped") for name in again[state]}
        found += [name for name in names if name in again["failed"]]
        if again["exit"] == 124:
            break
        if missed := [name for name in names if name not in ran]:
            left += missed if len(missed) < len(names) else []
    return sorted(found)


def tests(package, log):
    result, text = run_tests(package, log, False)
    result["separate"] = False
    crashed = result["exit"] and not re.search(r"Executed \d+ tests?", text) or "<process>" in result["failed"]
    if crashed:
        cases, more = run_tests(package, log, True)
        if cases["passed"] or cases["failed"]:
            result, text = {**cases, "separate": True}, more
    if result["failed"]:
        result["messages"] = errors(text)
    result["failed_twice"] = failed_twice(package, log, result)
    return result


# Windows ends a process with one of these when it can't load its libraries: missing, wrong entry point, failed start, wrong image.
NOT_STARTED = (0xC0000135, 0xC0000138, 0xC0000139, 0xC0000142, 0xC000007B)
NO_TESTS_FOUND = 1168
ONE_TEST_LIMIT = 600
WORST_FIRST = ("crashed", "failed", "not_run", "skipped", "passed")


def test_name(identifier):
    """The name that the console output of a test has, from its line in swift test list."""
    identifier = re.sub(r"/[^/]+\.swift:\d+:\d+$", "", identifier).split(".", 1)[-1]
    if "(" in identifier:
        return identifier.rsplit("/", 1)[-1]
    return identifier.replace("/", ".")


def test_environment():
    """What SwiftPM gives a test program: no colours, and the folders of XCTest.dll and Testing.dll."""
    environment = {**os.environ, "NO_COLOR": "1"}
    if root := os.environ.get("SDKROOT"):
        libraries = sorted(pathlib.Path(root).parents[1].glob("Library/*/usr/bin64"))
        environment["PATH"] = os.pathsep.join([*map(str, libraries), environment.get("PATH", "")])
    return environment


def test_program(identifier):
    """Swift 6.4 builds one program for each test target, named after it."""
    module = identifier.split(".", 1)[0]
    found = [path for path in (W / "b").glob("out/Products/Debug*/*-test-runner.exe") if re.sub(r"\W", "_", path.name[:-len("-test-runner.exe")]) == module]
    return found[0].resolve() if len(found) == 1 else None


def run_one(package, log, identifier, environment):
    """The outcome of one test in a process of its own, how the process crashed, and its output."""
    program = test_program(identifier)
    if not program:
        FAULTS.append(f"test {identifier}: its program is missing")
        return "not_run", "", ""
    if "(" in identifier:
        # Swift Testing adds the source line to the name it compares with the filter, the list has it only for overloads.
        end = "$" if re.search(r"\.swift:\d+:\d+$", identifier) else "(/|$)"
        arguments = ["--filter", f"^{re.escape(identifier)}{end}", "--testing-library", "swift-testing"]
    else:
        arguments = [identifier]
    code, text = execute([str(program), *arguments], log, ONE_TEST_LIMIT, env=environment, cwd=ROOT / "packages" / package)
    code &= 0xFFFFFFFF
    # A crash of the test is its result and no fault, so note only gets to see that the program failed.
    note(f"swift test {identifier}", 124 if code == 124 else int(code != 0), text, ONE_TEST_LIMIT)
    if code in NOT_STARTED:
        FAULTS.append(f"test {identifier}: its program can't start, exit code 0x{code:08X}")
    if code == 124 or code in NOT_STARTED or code == NO_TESTS_FOUND:
        return "not_run", "", text
    last = {}
    for line in readable(text).splitlines():
        if match := XCTEST.search(line) or SWIFT_TESTING.search(line):
            last[match[match.lastindex - 1]] = match[match.lastindex]
    if "started" in last.values() or not last and code >= 0x80000000:
        reason = first(re.compile(r"Fatal error|^\*\*\* |crashed", re.I), text) or "no message"
        return "crashed", f"exit code {hex_code(code)}: {re.sub(r': Backtracing from .*', '', reason)[:300]}", text
    if "failed" in last.values():
        return "failed", "", text
    if not code and last:
        return ("passed" if "passed" in last.values() else "skipped"), "", text
    return "not_run", "", text


def hex_code(code):
    return f"0x{code:08X}" if code >= 0x80000000 else str(code)


def isolated_tests(package, log, targets):
    """Every test of swift test list in a process of its own, the failed and crashed ones in a second one too."""
    code, text = swift(package, log, "test", "list", "--skip-build", *TESTS, limit=1800)
    modules = "|".join(re.sub(r"\W", "_", target) for target in targets)
    identifiers = sorted(set(re.findall(rf"^(?:{modules})\.\S.*$", text, re.M)))
    if code or not identifiers:
        FAULTS.append(f"swift test list: exit code {code}, {len(identifiers)} tests, so the list may lack some")
    by_name, states, twice, crashes, messages, environment = {}, {}, set(), {}, [], test_environment()
    for identifier in identifiers:
        name = test_name(identifier)
        by_name.setdefault(name, []).append(identifier)
        state, crash, text = run_one(package, log, identifier, environment)
        if state in ("failed", "crashed"):
            messages.append(text)
            if run_one(package, log, identifier, environment)[0] == state:
                twice.add((name, state))
        if crash:
            crashes.setdefault(name, crash)
        states[name] = min(states.get(name, "passed"), state, key=WORST_FIRST.index)
    result = {"isolated": True, "listed": sorted(states)}
    for state in ("passed", "failed", "skipped", "crashed", "not_run"):
        result[state] = sorted(name for name in states if states[name] == state)
    for state in ("failed", "crashed"):
        result[f"{state}_twice"] = [name for name in result[state] if (name, state) in twice]
    result["crashes"] = {name: crashes[name] for name in result["crashed"]}
    result["same_name"] = sorted(name for name, same in by_name.items() if len(same) > 1)
    result["separate"] = False
    result["exit"] = int(bool(code or not identifiers or result["failed"] or result["crashed"] or result["not_run"]))
    if messages:
        result["messages"] = errors("\n".join(messages))
    return result


def check(package):
    FAULTS.clear()
    began, log = time.time(), OUT / f"{package}.log"
    recorded = json.loads((ROOT / "tools/lint-linux.baseline.json").read_text(encoding="utf-8"))["modules"].get(package, [])
    result = {"package": package, "commit": os.environ.get("COMMIT"), "ios": os.environ.get("IOS"), "recorded": recorded, "manifest": True, "whole": False, "tests_compile": False, "errors": [], "failed_targets": {}, "faults": FAULTS, "rust_library": RUST or None}
    FAULTS.extend(broken_links(package))
    if FAULTS:
        log.write_text("\n".join(FAULTS), encoding="utf-8")
        return {**result, "whole": None, "tests_compile": None, "seconds": 0}
    describe = ["swift", "package", "--package-path", str(ROOT / "packages" / package), "--scratch-path", str(W / "b"), "describe", "--type", "json"]
    try:
        done = subprocess.run(describe, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, encoding="utf-8", errors="replace", timeout=1800)
        code, text, problems = done.returncode, done.stdout, done.stderr
    except subprocess.TimeoutExpired:
        code, text, problems = 124, "", "error: swift package describe did not end"
    note("swift package describe", code, problems, 1800)
    if code:
        log.write_text(problems, encoding="utf-8")
        return {**result, "manifest": False, "errors": errors(problems), "seconds": round(time.time() - began)}
    targets = json.loads(text[text.index("{"):])["targets"]
    names = {target["name"]: target["type"] for target in targets}
    test_names = [name for name, kind in names.items() if kind == "test"]
    result["targets"] = sorted(set(names) - set(test_names))
    result["test_targets"] = test_names
    result["not_in_graph"] = sorted(set(recorded) - set(names))
    whole = ["--build-tests", *TESTS] if test_names else FLAGS
    code, text, again = build(package, log, *whole)
    if again:
        result["again"] = again
    if not code:
        result["whole"] = result["tests_compile"] = True
    else:
        result["errors"] = errors(text)
        if test_names:
            code, text, _ = build(package, log, *FLAGS)
            result["whole"] = not code
            if code:
                result["errors"] = errors(text)
        for name in [*result["targets"], *test_names]:
            if name in result["targets"] and result["whole"] or names[name] in ("plugin", "macro"):
                continue
            code, text, _ = build(package, log, "--target", name, *FLAGS)
            if code:
                result["failed_targets"][name] = errors(text)[:5]
        reached = needs(targets)
        lost = {name for name, group in reached.items() if group & set(result["failed_targets"])}
        if test_names and set(test_names) - lost and lost:
            drop(package, lost)
            code, text, _ = build(package, log, "--build-tests", *TESTS)
            result["partial"] = not code
            result["left_out"] = sorted(lost)
            if code:
                result["errors"] += errors(text)
    if test_names and (result["tests_compile"] or result.get("partial")):
        isolated = os.environ.get("ISOLATED") == "true"
        result["tests"] = isolated_tests(package, log, test_names) if isolated else tests(package, log)
    result["seconds"] = round(time.time() - began)
    return result


def check_all():
    OUT.mkdir(exist_ok=True)
    ios_folders()
    print(output(["swift", "--version"]), flush=True)
    rust_library()
    broken = []
    for package in os.environ["PACKAGES"].split():
        print(f"::group::{package}", flush=True)
        result = check(package)
        (OUT / f"{package}.json").write_text(json.dumps(result, indent=1), encoding="utf-8")
        print("::endgroup::")
        print(row(result), flush=True)
        for line in result["errors"][:6]:
            print("   ", line, flush=True)
        for line in result["faults"]:
            print("    fault of the machine:", line, flush=True)
        for state in ("crashed", "failed", "not_run"):
            for name in result.get("tests", {}).get(state, [])[:20]:
                print("   ", state, name, flush=True)
        broken += [fault for fault in result["faults"] if fault.startswith("broken link")]
    if broken:
        raise SystemExit("check_windows: this run proves nothing, a link of a package leads nowhere: " + "; ".join(broken[:5]))


def row(result):
    done = result.get("tests")
    counts = " | ".join(str(len(done[state])) for state in ("passed", "failed", "skipped")) if done else "- | - | -"
    if done and done.get("isolated"):
        counts = f"{len(done['passed'])} | {len(done['failed'])}, {len(done['crashed'])} crashed, {len(done['not_run'])} not run | {len(done['skipped'])}"
    built = "manifest fails" if not result["manifest"] else "yes" if result["whole"] else "not tried" if result["whole"] is None else "no"
    compiled = "none" if not result.get("test_targets") else "yes" if result["tests_compile"] else "partly" if result.get("partial") else "no"
    first = (result["errors"] or [""])[0].replace("|", "\\|")
    return f"| {result['package']} | {built} | {compiled} | {counts} | {', '.join(result.get('not_in_graph', []))} | {result['seconds']} | {first} |"


def summary():
    results = [json.loads(path.read_text(encoding="utf-8")) for path in sorted(pathlib.Path("results").rglob("*.json"))]
    lines = ["| Package | Builds whole | Tests compile | Passed | Failed | Skipped | Recorded, not in the graph | Seconds | First error |", "|" + " --- |" * 9]
    lines += [row(result) for result in results]
    print("\n".join(lines))
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as file:
        file.write("\n".join(lines) + "\n")
    if os.environ.get("STRICT") == "true":
        asked = os.environ.get("PACKAGES", "").split() or " ".join(GROUPS.values()).split()
        proven = {result["package"] for result in results if proves(result)}
        if missing := [name for name in asked if name not in proven]:
            raise SystemExit(f"check_windows: not proven: {', '.join(missing)}")


def proves(result):
    done = result.get("tests") or {}
    return bool(result["whole"] and result["tests_compile"] and done.get("passed")) and not (done["failed"] or done["exit"] or done["separate"])


if __name__ == "__main__":
    {"plan": plan, "checkout": checkout, "fetch": fetch, "engine": engine, "run": check_all, "summary": summary}[sys.argv[1]]()
