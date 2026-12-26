#!/usr/bin/env python3
"""Sources and native libraries for telegram-macos packages that depend on SharedCore.

Upstream builds everything with scripts/configure_frameworks.sh. This runs the same script with only
the libraries of the chosen level, so a package gets what it links and nothing else.
"""
import hashlib
import json
import os
import pathlib
import re
import subprocess
import sys
import tarfile

IOS = "submodules/telegram-ios"
IOS_URL = "https://github.com/TelegramMessenger/Telegram-iOS.git"
# telegram-macos pins a telegram-ios commit that is not public. This is the tip of the public branch loom-macos-pin.
IOS_SUBSTITUTE = "9dc6a9106a16162e6935e90f8ee39864e4bfd2b1"
HTTPS = ["-c", "url.https://github.com/.insteadOf=git@github.com:"]
SWIFT_SUBMODULES = ["packages/Loom", "submodules/Sparkle", "submodules/tgcalls", "submodules/tlottie", "submodules/tinyasr", "third-party/twidget", "third-party/widget-sandbox", "tools/agent-harness"]
SCRIPTS = ["scripts/configure_frameworks.sh", "scripts/framework-inputs.sh", "scripts/sync-headers.sh", "scripts/xcode27.sh", "scripts/flatc",
           "scripts/prepare-telegram-api.py", "scripts/prepare-flat-serialization.py", "scripts/prepare-lean-sync-core.py"]
# library: (its Xcode project folder, its Xcode scheme)
LIBRARIES = {
    "OpenSSL": ("openssl", "OpenSSLEncryption"), "mozjpeg": ("Mozjpeg", "Mozjpeg"), "libwebp": ("libwebp", "libwebp"),
    "libopus": ("libopus", "libopus"), "libvpx": ("libvpx", "libvpx"), "dav1d": ("dav1d", "dav1d"), "ffmpeg": ("ffmpeg", "ffmpeg"),
    "nova-engine": ("nova-engine", "NovaEngine"), "OpenH264": ("OpenH264", "OpenH264"), "webrtc": ("webrtc", "webrtc"), "tde2e": ("tde2e", "tde2e"),
    "wallet-engine": ("wallet-engine", "WalletEngine"), "speech-native": ("speech-native", "SpeechNative"),
}
RUST = ["third-party/mtproto-engine"]  # its rust-toolchain.toml pins the compiler of every Rust library here
BASE = {"libraries": ["OpenSSL", "mozjpeg", "libwebp"], "rust": [], "top": [], "ios": [], "seed": None}
MEDIA = {"libraries": BASE["libraries"] + ["libopus", "libvpx", "dav1d", "ffmpeg", "speech-native"], "rust": ["tinyasr"], "top": [], "ios": RUST, "seed": "base"}
WIDGETS = {"libraries": MEDIA["libraries"] + ["nova-engine"], "rust": ["tlottie", "tinyasr", "litehtml-parser"], "top": ["submodules/nova"], "ios": RUST, "seed": "media"}
CALLS = {"libraries": ["OpenH264"] + MEDIA["libraries"] + ["webrtc", "tde2e"], "rust": ["tinyasr"], "top": ["submodules/tg_owt"], "ios": RUST + ["third-party/td/td"], "seed": "media"}
CHAT = {"libraries": CALLS["libraries"] + ["wallet-engine", "nova-engine"], "rust": WIDGETS["rust"], "top": CALLS["top"] + WIDGETS["top"],
        "ios": CALLS["ios"] + ["third-party/wallet-engine/wallet-engine"], "seed": "calls"}
LEVELS = {"base": BASE, "media": MEDIA, "widgets": WIDGETS, "calls": CALLS, "chat": CHAT}
SCRATCH = re.compile(r"\.(?:o|d|obj|rlib|rmeta|dia|log|swiftdeps)$|\.git(?:/|$)|^core-xprojects/[^/]+/build/(?:(?:arm64|x86_64|scratch|thin|target|lib|source|openh264|native-gen)/|work-|stage-|openssl-\d|libwebp-\d)")


def run(command, cwd, **options):
    print("+", " ".join(map(str, command))[:200], flush=True)
    subprocess.run(command, cwd=cwd, check=True, **options)


def output(command, cwd):
    return subprocess.run(command, cwd=cwd, check=True, capture_output=True, text=True).stdout


def update(folder, paths):
    if paths:
        run(["git", *HTTPS, "submodule", "update", "--init", "--force", "--recursive", "--depth", "1", "--jobs", "4", "--", *paths], folder)


def fetch_ios(root):
    """The pinned telegram-ios commit when it is public, otherwise the substitute. Returns the commit used."""
    folder = root / IOS
    if not (folder / ".git").exists():
        folder.mkdir(parents=True, exist_ok=True)
        run(["git", "init", "--quiet"], folder)
        run(["git", "remote", "add", "origin", IOS_URL], folder)
    pinned = output(["git", "rev-parse", "HEAD:" + IOS], root).strip()
    for commit in (pinned, IOS_SUBSTITUTE):
        if subprocess.run(["git", "fetch", "--quiet", "--depth", "1", "origin", commit], cwd=folder).returncode == 0:
            run(["git", "checkout", "--quiet", "--force", "--detach", commit], folder)
            return commit
    raise SystemExit("native: neither the pinned telegram-ios commit nor the substitute can be fetched")


def sources(root, level):
    """Everything `level` needs next to the commit checked out in root."""
    ios = fetch_ios(root)
    update(root, SWIFT_SUBMODULES + LEVELS[level]["top"])
    update(root / IOS, LEVELS[level]["ios"])
    finish_checkout(root)
    return ios


def finish_checkout(root):
    """Changes that upstream documents for Xcode 27 and SwiftPM. Repeated after each checkout."""
    manifest = root / IOS / "submodules/TelegramCore/Package.swift"
    text = manifest.read_text()
    if "ImplicitStrongCapture" not in text:
        # xcode27.sh makes this edit too, but it does not know the layout of the substitute commit.
        manifest.write_text(text.replace('.unsafeFlags(["-warnings-as-errors"])', '.unsafeFlags(["-warnings-as-errors", "-Wwarning", "ImplicitStrongCapture"])'))
    run(["bash", "scripts/xcode27.sh", "apply"], root)
    # The script also drops the .metal resources, for Xcode's sake. Without them SwiftPM's own build system makes no Bundle.module.
    run(["git", "checkout", "--quiet", "--", "packages/CallVideoLayer/Package.swift"], root)
    run(["git", "checkout", "--quiet", "--", "submodules/MetalEngine/Package.swift"], root / IOS)
    one_signal_kit(root)
    utils = root / "packages/TelegramUtils/Package.swift"
    text = utils.read_text()
    if "UITestSupport" in text and "LoomAppKit" not in text:
        for old, new in (('        .package(name: "PlatformMac", path: "../PlatformMac"),\n', '        .package(name: "LoomAppKit", path: "../LoomAppKit"),\n        .package(name: "PlatformMac", path: "../PlatformMac"),\n'),
                         ('(portableOnly ? [] : [.product(name: "PlatformMac", package: "PlatformMac")])', '(portableOnly ? [] : [.product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "PlatformMac", package: "PlatformMac")])')):
            assert text.count(old) == 1, old
            text = text.replace(old, new)
        utils.write_text(text)
        print("trial: UITestSupport names LoomAppKit", flush=True)
    ring = root / IOS / "submodules/RingBuffer"
    if not ring.is_symlink():
        # As in upstream's workflow: Xcode resolves RingBuffer to packages/RingBuffer, SwiftPM needs to be told.
        subprocess.run(["rm", "-rf", str(ring)], check=True)
        ring.symlink_to("../../../packages/RingBuffer")


def one_signal_kit(root):
    """ManagedFile names SSignalKit by a path that is only right from a package of telegram-macos.

    With two addresses for one package SwiftPM 6.4 walks every path of the dependency graph, more than an hour for ChatUI. Its main has the repair: swiftlang/swift-package-manager#10744."""
    manifest = root / IOS / "submodules/ManagedFile/Package.swift"
    manifest.write_text(manifest.read_text().replace('path: "../../submodules/telegram-ios/submodules/SSignalKit"', 'path: "../SSignalKit"'))


def key(root, level, commit, ios):
    folders = [LIBRARIES[name][0] for name in LEVELS[level]["libraries"]] + LEVELS[level]["rust"]
    paths = ["core-xprojects/" + name for name in folders] + SCRIPTS + LEVELS[level]["top"] + ["submodules/tinyasr", "submodules/tlottie", "third-party/twidget", "third-party/speech-native"]
    tree = output(["git", "ls-tree", commit, *paths], root)
    script = configure_script(output(["git", "show", commit + ":scripts/configure_frameworks.sh"], root), level)
    xcode = output(["xcodebuild", "-version"], root)
    return f"native-{level}-" + hashlib.sha256("\n".join([tree, ios, script, SCRATCH.pattern, xcode]).encode()).hexdigest()[:20]


def configure_script(text, level):
    """configure_frameworks.sh cut down to one level."""
    chosen = LEVELS[level]
    names = " ".join(f'"{name}"' for name in chosen["libraries"])
    schemes = " ".join(f'"{LIBRARIES[name][1]}"' for name in chosen["libraries"])

    def replace(pattern, value):
        nonlocal text
        text, count = re.subn(pattern, lambda match: value, text, flags=re.M)
        if count != 1:
            raise SystemExit(f"native: configure_frameworks.sh changed, {count} matches for {pattern}")

    replace(r"^declare -a libs=\(.*\)$", f"declare -a libs=({names})")
    replace(r"^declare -a libname=\(.*\)$", f"declare -a libname=({schemes})")
    replace(r'^    IFS=\',\' read -r SOURCE_DIR DEST_DIR <<< "\$pair"$', '    IFS=\',\' read -r SOURCE_DIR DEST_DIR <<< "$pair"\n    [ -d "$SOURCE_DIR" ] || { echo "no headers at this level: $SOURCE_DIR"; continue; }')
    if "tde2e" not in chosen["libraries"]:
        replace(r'^sh "\$SCRIPT_DIR/sync-headers\.sh" \\\n.*\\\n.*$', "")
    for name in ("tlottie", "tinyasr", "litehtml-parser"):
        if name not in chosen["rust"]:
            replace(rf'^sh "\$ROOT_DIR/scripts/time-step\.sh" {name} .*$', "")
    return text


def build(root, level, log):
    script = root / "scripts/loom-ci-frameworks.sh"
    script.write_text(configure_script((root / "scripts/configure_frameworks.sh").read_text(), level))
    timing = log.with_name("native-timing.tsv")
    environment = {**os.environ, "CMAKE_POLICY_VERSION_MINIMUM": "3.5", "CARGO_PROFILE_RELEASE_STRIP": "false", "BUILD_TIMING_LOG": str(timing)}
    with open(log, "w") as stream:
        code = subprocess.run(["bash", str(script)], cwd=root, env=environment, stdout=stream, stderr=subprocess.STDOUT).returncode
    script.unlink()
    if timing.exists():
        print(timing.read_text(), flush=True)
    if code:
        print(log.read_text(errors="replace")[-12000:])
        raise SystemExit(f"native: the native build exited {code}")


def pack(root, level, target):
    """Files that git does not track, without the intermediate objects."""
    folders = [".", IOS, *SWIFT_SUBMODULES, *LEVELS[level]["top"], *(f"{IOS}/{name}" for name in LEVELS[level]["ios"])]
    paths = set()
    for folder in folders:
        raw = subprocess.run(["git", "ls-files", "-o", "-z"], cwd=root / folder, check=True, capture_output=True).stdout
        paths.update(os.path.normpath(os.path.join(folder, os.fsdecode(name))) for name in raw.split(b"\0") if name)
    paths = sorted(path for path in paths if not SCRATCH.search(path) and (not path.startswith(".build/") or "-generation/" in path))
    target.parent.mkdir(exist_ok=True)
    with tarfile.open(target, "w") as archive:
        for path in paths:
            if os.path.lexists(root / path) and not ((root / path).is_dir() and not (root / path).is_symlink()):
                archive.add(root / path, arcname=path, recursive=False)
    print(len(paths), "files,", target.stat().st_size >> 20, "MB")


def build_flags(root):
    """The static libraries by path, as in upstream's workflow, and SwiftPM's own build system.

    The default one of Swift 6.4 refuses to link a library both into SharedCore and into a test bundle,
    which several packages do with Colors and BoundedMemory.
    """
    archives = []
    for folder in ("speech-native/build", "libvpx/build/libvpx/lib", "ffmpeg/build/ffmpeg/lib", "libopus/build/libopus/lib", "libwebp/build/libwebp/lib", "Mozjpeg/build",
                   "openssl/build/openssl/lib", "webrtc/build/webrtc", "OpenH264/build/output/lib", "dav1d/build/dav1d/lib", "tde2e/build/tde2e/lib"):
        archives += sorted((root / "core-xprojects" / folder).glob("*.a"))
    return ["--build-system", "native"] + [flag for item in [*map(str, archives), "-lbz2", "-liconv"] for flag in ("-Xlinker", item)]


def main():
    root, level = pathlib.Path("source").resolve(), os.environ["NATIVE"]
    archive = pathlib.Path("native").resolve() / "native.tar"
    if sys.argv[1:] == ["build"]:
        out = pathlib.Path("out").resolve()
        out.mkdir(exist_ok=True)
        build(root, level, out / "native.log")
        pack(root, level, archive)
    elif sys.argv[1:] == ["unpack"]:
        run(["tar", "-xf", str(archive)], root)
        archive.unlink()
    else:
        raise SystemExit("native: build or unpack")


if __name__ == "__main__":
    main()
