#!/usr/bin/env python3
"""Compile every module of tools/lint-linux.baseline.json on Windows, with the code of tools/lint-linux itself.

The tool only knows Linux toolchains. This loads its source from W/t, exchanges the lines that depend on
Linux, and calls it. Each exchanged line must still be there, so an upstream change stops the check
instead of silently changing its meaning.
"""
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tarfile
import types

from check_windows import ios_folders

W = pathlib.Path(os.environ["W"]).resolve()
ROOT = W / "t"
OUT = pathlib.Path("out").resolve()

EXCHANGES = [
    ('return (not names or "linux" in names)', 'return (not names or "windows" in names)'),
    ('    if linux or macos or "TELEGRAM_ENGINE" in source:\n        source = view(source, "Linux" if linux else "macOS")',
     '    source = view(source, "Windows" if linux else "macOS")'),
    # The total of the baseline on loom is behind its modules since #3203.
    ('or data.get("total") != sum(len(names) for names in modules.values())', ''),
    ("        place = scratch + folder\n", "        place = scratch + os.path.splitdrive(folder)[1]\n"),
    ('manifest = json.loads(done.stdout.replace(json.dumps(os.path.realpath(scratch))[1:-1], "").replace(json.dumps(scratch)[1:-1], ""))',
     'manifest = json.loads(relocated(done.stdout, scratch, folder))'),
    ('return relative[len("packages/"):] if relative.startswith("packages" + os.sep) else relative',
     'return relative[len("packages/"):] if relative.startswith("packages" + os.sep) else relative.replace(os.sep, "/")'),
    ('handle.write("\\n".join(json.dumps(argument) for argument in command[1:]))',
     'handle.write("\\n".join(json.dumps(argument.replace(os.sep, "/")) for argument in command[1:]))'),
    ("def uses_kernel_headers(path):", "def uses_kernel_headers(path):\n    return False\n\n\ndef unused_kernel_headers(path):"),
]

# With PROBES=1 the packages that fail lower down get stand-ins, only to see what fails above them. Never a fix.
PROBES = [
    ("packages/ImageDecodeXPC/Sources/ImageDecodeXPC/RemoteImageSource.swift", r"(let modified = info\.st_mtim\n)(\s*#endif)", r"\1    #else\n    let modified = (tv_sec: info.st_mtime, tv_nsec: 0)\n\2"),
    ("packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeMetadata.swift", r"#if os\(macOS\) \|\| os\(Linux\)\n.*?\n}\n", "#if true\n"),
    ("packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeMetadata.swift", r"        var info = stat\(\)\n.*?changeNanoseconds\)\"\n", "        return path\n"),
    ("packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeFailurePolicy.swift", r"        let descriptor = open.*?guard count == data\.count else { return }\n", "        let data = [UInt8](poisonFile.path.utf8)\n"),
    ("packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeInput.swift", r"(?:file\.)?handle\.fileDescriptor", "Int32(0)"),
    *((f"packages/{name}.swift", r"\Z", """
#if os(Windows)
private func localtime_r(_ time: UnsafePointer<time_t>, _ result: UnsafeMutablePointer<tm>) -> Int32 { localtime_s(result, time) }
#endif
""") for name in ("TelegramTheme/Sources/TelegramTheme/AppearanceGlobal", "TelegramUtils/Sources/LocalizedDateFormatting/LocalizedDateFormatting",
                  "TelegramUtils/Sources/TelegramUtils/PresenceStrings", "ChatModeTypes/Sources/MessageTypes/DateTimeEntityFormat")),
    ("packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift", r"(Int64\(info\.st_ctim\.tv_nsec\)\]\n)(\s*#endif)", r"\1    #else\n    return []\n\2"),
    ("packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift", r"\Z", """
#if os(Windows)
private let O_NOFOLLOW: Int32 = 0, O_NONBLOCK: Int32 = 0, O_CLOEXEC: Int32 = 0
private let S_IFMT: UInt16 = 0xF000, S_IFREG: UInt16 = 0x8000
private func lstat(_ path: String, _ info: UnsafeMutablePointer<stat>) -> Int32 { -1 }
#endif
"""),
    ("packages/LottiePlayer/Sources/LottiePlayer/LottiePlayer.swift", r"\Z", """
#if os(Windows)
private typealias pthread_mutex_t = Int32
private func pthread_mutex_init(_ lock: UnsafeMutablePointer<Int32>, _ attributes: Int?) {}
private func pthread_mutex_destroy(_ lock: UnsafeMutablePointer<Int32>) {}
private func pthread_mutex_lock(_ lock: UnsafeMutablePointer<Int32>) {}
private func pthread_mutex_unlock(_ lock: UnsafeMutablePointer<Int32>) {}
#endif
"""),
    ("packages/PlatformServices/Sources/PlatformServices/PlatformRegularFiles.swift", r"\Z", """
#if os(Windows)
extension PlatformRegularFiles {
    public func openReadOnlyWithIdentity(_ path: String, maximumBytes: Int64) -> (handle: FileHandle, size: Int64, identity: String)? { nil }
    public func readChunk(_ descriptor: Int32, at offset: Int64, count: Int, into bytes: inout [UInt8]) -> Int? { nil }
}
#endif
"""),
]


def relocated(text, scratch, folder):
    drive = os.path.splitdrive(folder)[0]
    for name in {os.path.realpath(scratch), scratch}:
        for spelling in (json.dumps(name)[1:-1], name.replace(os.sep, "/")):
            text = re.sub(re.escape(spelling), lambda _: drive, text, flags=re.I)
    return text


class Toolchain:
    def __init__(self, architecture):
        self.swiftc = shutil.which("swiftc")
        self.clang = str(pathlib.Path(self.swiftc).with_name("clang.exe"))
        self.flags = []
        sdk = os.environ["SDKROOT"].rstrip("\\/")
        self.clang_flags = ["-isystem", os.path.join(sdk, "usr", "lib", "swift"), "-isystem", os.path.join(sdk, "usr", "include"), "-D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH"]
        self.has_kernel_headers = True
        self.version = subprocess.run([self.swiftc, "--version"], capture_output=True, text=True, check=True).stdout.splitlines()[0]


def webp_headers():
    target = ROOT / "submodules/libwebp/SharedHeaders/libwebp/include"
    if not target.is_dir():
        target.mkdir(parents=True)
        with tarfile.open(ROOT / "core-xprojects/libwebp/libwebp-1.6.0.tar.gz") as archive:
            for member in archive.getmembers():
                if re.search(r"/src/webp/\w+\.h$", member.name):
                    (target / pathlib.PurePosixPath(member.name).name).write_bytes(archive.extractfile(member).read())


def main():
    OUT.mkdir(exist_ok=True)
    ios_folders()
    webp_headers()
    path = ROOT / "tools/lint-linux"
    source = path.read_text(encoding="utf-8")
    source = re.sub(r"^HOST_VIEW = \{(.*)\}$", lambda match: "HOST_VIEW = {" + match[1].replace("/", os.sep * 2) + "}", source, flags=re.M)
    for old, new in EXCHANGES:
        if source.count(old) != 1:
            raise SystemExit(f"check_modules: tools/lint-linux has changed, look at {old[:60]!r}")
        source = source.replace(old, new)
    probing = os.environ.get("PROBES") == "true"
    if probing:
        for name, old, new in PROBES:
            text, count = re.subn(old, new, (ROOT / name).read_text(encoding="utf-8"), flags=re.S)
            if not count:
                print(f"the probe of {name} does not apply")
            (ROOT / name).write_text(text, encoding="utf-8")
        source = source.replace("        if failures:\n", "        if failures:\n            print('C errors in', module.name, failures[:4], file=sys.stderr)\n        if False:\n")
    tool = types.ModuleType("lint_linux")
    tool.__file__ = str(path)
    exec(compile(source, str(path), "exec"), tool.__dict__)
    tool.relocated = relocated
    tool.Toolchain = Toolchain
    tool.Graph.check_allowlist = lambda self, cache: set()
    saved = sys.stdout
    names = os.environ.get("PACKAGES", "").split()
    with open(OUT / "modules.json", "w", encoding="utf-8") as sys.stdout:
        code = tool.main(["--ci", "--json", "--errors", "0", "--jobs", "3", "--cache", str(W / "c"), "--engine", str(W / "e"), *names])
    sys.stdout = saved
    text = (OUT / "modules.json").read_text(encoding="utf-8")
    try:
        found = json.loads(text)
    except ValueError:
        print(text)
        raise SystemExit(2)
    recorded = json.loads((ROOT / "tools/lint-linux.baseline.json").read_text(encoding="utf-8"))["modules"]
    lines, counts = ["| Module | State | Why |", "| --- | --- | --- |"], {}
    for package, modules in recorded.items():
        for name in modules:
            result = found["packages"].get(package, {}).get(name)
            if names and package not in names and name not in names:
                continue
            state = result["state"] if result else "not in the graph"
            counts[state] = counts.get(state, 0) + 1
            if state != "passed":
                why = "; ".join((result or {}).get("errors", [])[:4]) or "blocked by " + ", ".join((result or {}).get("by", []))
                lines.append(f"| {package}/{name} | {state} | {why[:900].replace('|', chr(92) + '|')} |")
    for name, errors in found["outside"].items():
        lines.append(f"| outside: {name} | failed | {'; '.join(errors[:4])[:900]} |")
    lines += ["", f"{found['toolchain']}: " + ", ".join(f"{count} {state}" for state, count in sorted(counts.items()))]
    print("\n".join(lines))
    if summary := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(summary, "a", encoding="utf-8") as file:
            file.write("\n".join(lines) + "\n")
    print("exit code of lint-linux:", code)


if __name__ == "__main__":
    main()
