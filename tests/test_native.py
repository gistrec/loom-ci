import pathlib
import subprocess
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import native

SCRIPT = """declare -a libs=("OpenH264" "OpenSSL")
declare -a libname=("OpenH264" "OpenSSLEncryption")
for pair in "${DIRECTORY_PAIRS[@]}"; do
    IFS=',' read -r SOURCE_DIR DEST_DIR <<< "$pair"
done
sh "$SCRIPT_DIR/sync-headers.sh" \\
    "$ROOT_DIR/td" \\
    "$ROOT_DIR/SharedHeaders/td"
sh "$ROOT_DIR/scripts/time-step.sh" tlottie sh "$ROOT_DIR/core-xprojects/tlottie/build.sh"
sh "$ROOT_DIR/scripts/time-step.sh" tinyasr sh "$ROOT_DIR/core-xprojects/tinyasr/build.sh"
sh "$ROOT_DIR/scripts/time-step.sh" litehtml-parser sh "$ROOT_DIR/core-xprojects/litehtml-parser/build.sh"
"""


class ConfigureTests(unittest.TestCase):
    def test_a_level_builds_only_its_libraries(self):
        text = native.configure_script(SCRIPT, "base")
        self.assertIn('declare -a libs=("OpenSSL" "mozjpeg" "libwebp")', text)
        self.assertIn('declare -a libname=("OpenSSLEncryption" "Mozjpeg" "libwebp")', text)
        self.assertNotIn("time-step.sh", text)
        self.assertNotIn("SharedHeaders/td", text)
        self.assertIn("tinyasr/build.sh", native.configure_script(SCRIPT, "media"))
        self.assertIn("SharedHeaders/td", native.configure_script(SCRIPT, "chat"))

    def test_a_changed_script_stops_the_build(self):
        with self.assertRaises(SystemExit):
            native.configure_script(SCRIPT.replace("declare -a libs", "libs"), "base")


class ManifestTests(unittest.TestCase):
    def test_signal_kit_has_one_address(self):
        with tempfile.TemporaryDirectory() as box:
            manifest = pathlib.Path(box, native.IOS, "submodules/ManagedFile/Package.swift")
            manifest.parent.mkdir(parents=True)
            manifest.write_text('.package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit"),\n')
            for _ in range(2):
                native.one_signal_kit(pathlib.Path(box))
                self.assertEqual(manifest.read_text(), '.package(name: "SSignalKit", path: "../SSignalKit"),\n')


class PackTests(unittest.TestCase):
    def test_libraries_and_headers_are_kept(self):
        for path in ("core-xprojects/libvpx/build/libvpx/lib/libvpx.a", "core-xprojects/libopus/build/libopus/lib/libopus.a", "core-xprojects/openssl/build/openssl/lib/libssl.a",
                     "core-xprojects/libwebp/build/libwebp/include/decode.h", "core-xprojects/openssl/build/.framework-stamp"):
            self.assertIsNone(native.SCRATCH.search(path), path)

    def test_intermediate_files_are_left_out(self):
        for path in ("core-xprojects/libvpx/build/arm64/libvpx.a", "core-xprojects/tlottie/build/lib/aarch64-apple-darwin/release/libtlottie.a", "core-xprojects/openssl/build/work-arm64/libssl.a",
                     "core-xprojects/openssl/build/openssl-3.5.10/README.md", "core-xprojects/webrtc/build/webrtc/a.o"):
            self.assertIsNotNone(native.SCRATCH.search(path), path)

    def test_only_what_is_never_packed_is_deleted(self):
        with tempfile.TemporaryDirectory() as folder, patch.dict(native.LEVELS, {"none": {"top": [], "ios": []}}), patch.object(native, "SWIFT_SUBMODULES", []):
            work = pathlib.Path(folder)
            root = work / "t"
            kept, dropped = ["core-xprojects/a/build/a/lib/liba.a", "core-xprojects/a/build/link.h"], ["core-xprojects/a/build/arm64/liba.a", "core-xprojects/a/b.o", ".build/debug/x"]
            for path in ("tracked.o", *kept[:1], *dropped):
                (root / path).parent.mkdir(parents=True, exist_ok=True)
                (root / path).write_text(path)
            (root / kept[1]).symlink_to("a/lib/liba.a")
            (root / native.IOS).mkdir(parents=True)
            for words in (["init", "-q"], ["add", "tracked.o"]):
                subprocess.run(["git", *words], cwd=root, check=True)
            subprocess.run(["git", "init", "-q"], cwd=root / native.IOS, check=True)
            native.pack(root, "none", work / "native/native.tar")
            with tarfile.open(work / "native/native.tar") as archive:
                self.assertEqual(sorted(archive.getnames()), sorted(kept))
            self.assertEqual([path for path in ("tracked.o", ".git/HEAD", native.IOS + "/.git/HEAD", *kept, *dropped) if (root / path).exists()], ["tracked.o", ".git/HEAD", native.IOS + "/.git/HEAD", *kept])


if __name__ == "__main__":
    unittest.main()
