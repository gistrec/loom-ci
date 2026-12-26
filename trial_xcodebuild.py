"""Trial: the tests of ChatUI on the Mac by upstream's own way, packages/ChatUI/Tests/run-tests.sh. It proves nothing for a candidate."""
import os
import pathlib
import re
import subprocess

import check_package as cp
import check_suites as cs
import native

out = pathlib.Path("out").resolve()
out.mkdir(exist_ok=True)
tree = cp.Tree(cs.read_values(os.environ), out)
tree.clone()
tree.checkout("base")
paths = tree.git("config", "-f", ".gitmodules", "--get-regexp", r"\.path$").split()[1::2]
native.update(tree.root, [path for path in paths if path != native.IOS])
native.finish_checkout(tree.root)
# As upstream's workflow leaves them for Xcode: xcode27.sh applied in full.
native.run(["bash", "scripts/xcode27.sh", "apply"], tree.root)
print(tree.git("status", "--short", "--ignore-submodules=all"), flush=True)
# Xcode resolves every package of the workspace, so it also needs the engine that our libraries leave out.
ios = native.IOS + "/"
native.update(tree.root / native.IOS, native.RUST)
native.run(["sh", "core-xprojects/mtproto-engine/mtproto-engine/build.sh", ios + "third-party/mtproto-engine", "core-xprojects/mtproto-engine/build", ios + "submodules/MTProtoRustEngine"], tree.root)


def attempt(name):
    log, derived = tree.out / f"{name}.log", pathlib.Path("derived").resolve()
    command = ["bash", "packages/ChatUI/Tests/run-tests.sh", "-derivedDataPath", str(derived), "MACOSX_DEPLOYMENT_TARGET=12.0", "CODE_SIGNING_ALLOWED=NO", "COMPILER_INDEX_STORE_ENABLE=NO", "-skipMacroValidation"]
    code = cp.timed(command, log, 8400, cwd=tree.root, env=dict(os.environ))
    text = log.read_text(errors="replace")
    print(f"trial: {name}: exit {code}", flush=True)
    for line in list(dict.fromkeys(line.strip()[:300] for line in text.splitlines() if re.search(r"\berror: |Restarting after|signal|Fatal error|Executed \d+ tests|no such module|Undefined symbol|TEST (?:BUILD )?(?:FAILED|SUCCEEDED|EXECUTE)", line) and " warning: " not in line))[:80]:
        print("trial:  ", line, flush=True)
    done = {word: len(set(re.findall(rf"Test [Cc]ase '-?\[?([^']+?)\]?' {word}", text))) for word in ("started", "passed", "failed", "skipped")}
    print("trial:  ", done, "duplicate classes", text.count("is implemented in both"), flush=True)
    print("\n".join(text.splitlines()[-25:])[-4000:], flush=True)
    cs.crash_reports(tree.out, name)
    return text


text = attempt("unchanged")
if "no such module 'LoomAppKit'" in text:
    manifest = tree.root / "packages/TelegramUtils/Package.swift"
    source = manifest.read_text()
    for old, new in (('.package(name: "PlatformMac", path: "../PlatformMac"),', '.package(name: "LoomAppKit", path: "../LoomAppKit"), .package(name: "PlatformMac", path: "../PlatformMac"),'),
                     ('(portableOnly ? [] : [.product(name: "PlatformMac", package: "PlatformMac")])', '(portableOnly ? [] : [.product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "PlatformMac", package: "PlatformMac")])')):
        assert source.count(old) == 1, old
        source = source.replace(old, new)
    manifest.write_text(source)
    attempt("with-the-entry")
