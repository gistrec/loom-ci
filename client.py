"""Upstream's portable client: the only place where telegram-macos builds TelegramCore on Linux.

The steps are those of tools/portable-client/README.md for a public checkout.
"""
import os
import subprocess

import native

PACKAGE = "portable-client"
FOLDER = "tools/portable-client"
CRATES = (("native", []), ("host/media", ["--lib"]), ("playback", ["--lib"]))


def sources(root):
    """telegram-ios with its history: stage.py takes the pure Swift generator from an older commit."""
    ios = root / native.IOS
    if not (ios / ".git").exists():
        native.run(["git", "clone", "--quiet", "--filter=blob:none", "--single-branch", "--branch", "loom-macos-pin", native.IOS_URL, str(ios)], root)
        native.run(["git", "checkout", "--quiet", "--detach", native.IOS_SUBSTITUTE], ios)
        native.update(ios, ["third-party/mtproto-engine", "third-party/libvpx/libvpx"])
    native.update(root, ["packages/Loom"])


def prepare(root, output, log):
    """Stage the client and build its Rust libraries. Returns the tree and the variables its manifest reads, or None."""
    tree = output / "tree"
    commands = [(root, ["python3", "-B", f"{FOLDER}/stage.py", str(output)])]
    commands += [(tree, ["cargo", "build", "--release", *flags, "--manifest-path", f"{crate}/Cargo.toml"]) for crate, flags in CRATES]
    commands.append((tree / "host/gpui", ["cargo", "rustc", "--locked", "--release", "--lib", "--crate-type", "cdylib", "--features", "capture"]))
    for folder, command in commands:
        if subprocess.run(command, cwd=folder, stdout=log, stderr=subprocess.STDOUT).returncode:
            return None
    release = {"CLIENT_NATIVE_LIBRARY": "native", "LOOM_HOST_LIBRARY": "host/gpui", "CLIENT_MEDIA_LIBRARY": "host/media", "CLIENT_PLAYBACK_LIBRARY": "playback"}
    return tree, {**os.environ, **{name: str(tree / crate / "target/release") for name, crate in release.items()}}
