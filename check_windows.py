#!/usr/bin/env python3
"""Build telegram-macos packages on Windows and run their tests, as tools/test-linux-packages does, plus the tests.

plan      prints the shards for a list of packages (all of GROUPS when the list is empty)
fetch     checks out COMMIT of REPO into W/t
engine    stages the engine of the commit into W/e and builds its Rust library
run       builds and tests PACKAGES, writes out/<package>.json and logs
summary   turns the results of all shards into one table; with STRICT=true exits 1 unless every package in PACKAGES
          builds whole, compiles all its tests and passes at least one with none failed or crashed
"""
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import time
import xml.etree.ElementTree as ElementTree

from check import ANSI, parse_tests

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
IOS_URL = "https://github.com/TelegramMessenger/Telegram-iOS.git"
IOS_BRANCH = "loom-macos-pin"
# The few folders of telegram-ios that portable manifests name directly; the rest comes from the staged engine.
IOS_FOLDERS = ["submodules/Utils/RangeSet", "submodules/TelegramUI/Components/PeerInfo/ProfileMusicAnalysis"]
TESTS = ["-Xcxx", "-D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH"]
if os.environ.get("NATIVE") == "true":  # PortablePOSIX of the staged engine uses pc_random without naming the library that has it
    libraries = [os.environ.get("TELEGRAM_ENGINE", "") + "/native/target/release/client_native.lib", *(name + ".lib" for name in "ole32 propsys ws2_32 userenv ntdll bcrypt advapi32 crypt32 user32".split())]
    TESTS += [flag for library in libraries for flag in ("-Xlinker", library)]
FLAGS = [*TESTS, "--disable-index-store"]  # SwiftPM finds the tests through the index store, so test builds keep it
ERROR = re.compile(r"(?:^|\s)(?:fatal )?error:|undefined symbol|LNK\d+|unable to|Fatal error", re.I)
NOISE = re.compile(r"command failed|nonzero exit code|^error: Build failed|^\| ")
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


def fetch():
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
    ios = output(["git", "ls-remote", IOS_URL, "refs/heads/" + IOS_BRANCH]).split()[0]
    tree = output(["git", "rev-parse", "HEAD:" + stage()[0].rsplit("/", 1)[0]], ROOT)
    with open(os.environ["GITHUB_OUTPUT"], "a") as file:
        file.write(f"key=windows-engine-1-{ios[:12]}-{tree[:12]}-{os.environ['SWIFT']}\nios={ios}\n")


def stage():
    """The engine moved from tools/portable-client to tools/engine on 2026-12-24."""
    if (ROOT / "tools/engine/stage.py").exists():
        return ["tools/engine/stage.py"]
    return ["tools/portable-client/stage.py", "--engine"]


def ios_folders():
    ios = ROOT / "submodules/telegram-ios"
    if ios.is_dir():
        ios.rmdir()
    run(["git", "clone", "--quiet", "--depth", "1", "--filter=blob:none", "--sparse", "--branch", IOS_BRANCH, IOS_URL, str(ios)], tries=3)
    run(["git", "sparse-checkout", "set", *IOS_FOLDERS], ios, 3)


def engine():
    ios = ROOT / "submodules/telegram-ios"
    if ios.is_dir():
        ios.rmdir()
    run(["git", "clone", "--quiet", "--filter=blob:none", "--single-branch", "--branch", IOS_BRANCH, IOS_URL, str(ios)], tries=2)
    run(["git", "checkout", "--quiet", "--detach", os.environ["IOS"]], ios)
    run(["git", "submodule", "update", "--init", "--", "third-party/mtproto-engine"], ios, 3)
    folder = W / "e"
    run([sys.executable, "-B", *stage(), str(folder)], ROOT)
    run(["cargo", "build", "--release", "--manifest-path", "native/Cargo.toml"], folder)
    shutil.rmtree(folder / "cache", ignore_errors=True)
    for name in ("deps", "build", ".fingerprint", "incremental"):
        shutil.rmtree(folder / "native/target/release" / name, ignore_errors=True)


def swift(package, log, *arguments, limit=5400):
    command = ["swift", *arguments[:1], "--package-path", str(ROOT / "packages" / package), "--scratch-path", str(W / "b"), *arguments[1:]]
    print("+", *command, flush=True)
    with open(log, "a", encoding="utf-8", errors="replace") as file:
        file.write(f"\n+ {' '.join(command)}\n")
        file.flush()
        start = file.tell()
        try:
            code = subprocess.run(command, stdout=file, stderr=subprocess.STDOUT, timeout=limit).returncode
        except subprocess.TimeoutExpired:
            code = 124
            subprocess.run(["taskkill", "/F", "/IM", "swift-build.exe", "/IM", "swift-test.exe", "/IM", "xctest.exe"], capture_output=True)
    with open(log, encoding="utf-8", errors="replace") as file:
        file.seek(start)
        return code, ANSI.sub("", file.read())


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


def outcomes(text, code):
    """parse_tests of check.py without the lines Swift Testing writes for the cases of a test with arguments."""
    text = re.sub(r"^.*\b(?:Test run started\.|Test case passing ).*$", "", text, flags=re.M)
    return parse_tests(re.sub(r" with \d+ test cases?(?= (?:passed|failed)\b)", "", text), code)


def tests(package, log):
    code, text = swift(package, log, "test", "--skip-build", *TESTS, limit=2400)
    result = {**outcomes(text, code), "separate": False}
    crashed = code and not re.search(r"Executed \d+ tests?", text) or "<process>" in result["failed"]
    if crashed:
        report = (OUT / f"{package}.xml").resolve()
        again, more = swift(package, log, "test", "--skip-build", *TESTS, "--parallel", "--num-workers", "4", "--xunit-output", str(report), limit=3600)
        cases = from_xml(report)
        if cases["passed"] or cases["failed"]:
            result = {**cases, "exit": again, "separate": True}
            text = more
    if result["failed"]:
        result["messages"] = errors(text)
    return result


def check(package):
    began, log = time.time(), OUT / f"{package}.log"
    recorded = json.loads((ROOT / "tools/lint-linux.baseline.json").read_text(encoding="utf-8"))["modules"].get(package, [])
    result = {"package": package, "commit": os.environ.get("COMMIT"), "recorded": recorded, "manifest": True, "whole": False, "tests_compile": False, "errors": [], "failed_targets": {}}
    code = subprocess.run(["swift", "package", "--package-path", str(ROOT / "packages" / package), "--scratch-path", str(W / "b"), "describe", "--type", "json"],
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, encoding="utf-8", errors="replace")
    if code.returncode:
        log.write_text(code.stderr, encoding="utf-8")
        return {**result, "manifest": False, "errors": errors(code.stderr), "seconds": round(time.time() - began)}
    targets = json.loads(code.stdout[code.stdout.index("{"):])["targets"]
    names = {target["name"]: target["type"] for target in targets}
    test_names = [name for name, kind in names.items() if kind == "test"]
    result["targets"] = sorted(set(names) - set(test_names))
    result["test_targets"] = test_names
    result["not_in_graph"] = sorted(set(recorded) - set(names))
    whole = ["--build-tests", *TESTS] if test_names else FLAGS
    code, text = swift(package, log, "build", *whole)
    if code and re.search(r"\.pcm-|index.store|being used by another process|permission denied", text, re.I):
        result["again"] = errors(text)
        code, text = swift(package, log, "build", *whole)
    if not code:
        result["whole"] = result["tests_compile"] = True
    else:
        result["errors"] = errors(text)
        if test_names:
            code, text = swift(package, log, "build", *FLAGS)
            result["whole"] = not code
            if code:
                result["errors"] = errors(text)
        for name in [*result["targets"], *test_names]:
            if name in result["targets"] and result["whole"] or names[name] in ("plugin", "macro"):
                continue
            code, text = swift(package, log, "build", "--target", name, *FLAGS)
            if code:
                result["failed_targets"][name] = errors(text)[:5]
        reached = needs(targets)
        lost = {name for name, group in reached.items() if group & set(result["failed_targets"])}
        if test_names and set(test_names) - lost and lost:
            drop(package, lost)
            code, text = swift(package, log, "build", "--build-tests", *TESTS)
            result["partial"] = not code
            result["left_out"] = sorted(lost)
            if code:
                result["errors"] += errors(text)
    if test_names and (result["tests_compile"] or result.get("partial")):
        result["tests"] = tests(package, log)
    result["seconds"] = round(time.time() - began)
    return result


def check_all():
    OUT.mkdir(exist_ok=True)
    ios_folders()
    print(output(["swift", "--version"]), flush=True)
    for package in os.environ["PACKAGES"].split():
        print(f"::group::{package}", flush=True)
        result = check(package)
        (OUT / f"{package}.json").write_text(json.dumps(result, indent=1), encoding="utf-8")
        print("::endgroup::")
        print(row(result), flush=True)
        for line in result["errors"][:6]:
            print("   ", line, flush=True)
        for name in result.get("tests", {}).get("failed", [])[:20]:
            print("    failed", name, flush=True)


def row(result):
    done = result.get("tests")
    counts = " | ".join(str(len(done[state])) for state in ("passed", "failed", "skipped")) if done else "- | - | -"
    built = "manifest fails" if not result["manifest"] else "yes" if result["whole"] else "no"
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
    {"plan": plan, "fetch": fetch, "engine": engine, "run": check_all, "summary": summary}[sys.argv[1]]()
