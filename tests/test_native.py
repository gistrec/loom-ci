import pathlib
import subprocess
import sys
import tarfile
import tempfile
import unittest
import unittest.mock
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


class EngineTests(unittest.TestCase):
    """The commit of telegram-ios by the date of the base, with a public branch of three commits."""

    def setUp(self):
        box = tempfile.TemporaryDirectory()
        self.addCleanup(box.cleanup)
        self.public, self.root = pathlib.Path(box.name, "public"), pathlib.Path(box.name, "source")
        for folder in (self.public, self.root):
            folder.mkdir()
            self.git(folder, "init", "-q", "-b", native.IOS_BRANCH)
        self.engines = [self.commit(self.public, day) for day in ("2026-12-21T10:00:00Z", "2026-12-28T10:00:00+04:00", "2026-12-29T00:05:41Z")]
        self.git(self.public, "config", "uploadpack.allowFilter", "true")
        where = patch.object(native, "IOS_URL", self.public.as_uri())
        where.start()
        self.addCleanup(where.stop)

    def git(self, folder, *words, date="2026-12-01T00:00:00Z"):
        names = {**native.os.environ, "GIT_AUTHOR_DATE": "2026-12-01T00:00:00Z", "GIT_COMMITTER_DATE": date, **{f"GIT_{who}_{what}": "t" for who in ("AUTHOR", "COMMITTER") for what in ("NAME", "EMAIL")}}
        return subprocess.run(["git", *words], cwd=folder, check=True, capture_output=True, text=True, env=names).stdout.strip()

    def commit(self, folder, date):
        self.git(folder, "commit", "-q", "--allow-empty", "-m", date, date=date)
        return self.git(folder, "rev-parse", "HEAD")

    def test_the_newest_public_commit_that_is_not_later_than_the_base(self):
        for day, wanted in (("2026-12-21T10:00:00Z", 0), ("2026-12-28T05:59:59Z", 0), ("2026-12-28T06:00:00Z", 1), ("2026-12-28T22:56:16Z", 1), ("2026-12-29T04:05:40+04:00", 1), ("2026-12-29T04:05:41+04:00", 2), ("2026-12-30T00:00:00Z", 2)):
            with self.subTest(day):
                self.assertEqual(native.ios_of_the_day(self.root, self.commit(self.root, day)), self.engines[wanted])

    def test_a_base_older_than_the_public_branch_is_refused(self):
        with self.assertRaisesRegex(SystemExit, "no commit for a base"):
            native.ios_of_the_day(self.root, self.commit(self.root, "2026-12-20T00:00:00Z"))

    def test_one_commit_for_the_whole_run(self):
        self.git(self.public, "config", "uploadpack.allowAnySHA1InWant", "true")
        self.git(self.root, "checkout", "-q", "-b", "loom")
        self.git(self.root, "config", "uploadpack.allowFilter", "true")
        for pinned, wanted in ((self.engines[0], self.engines[0]), ("1" * 40, self.engines[1])):
            with self.subTest(pinned), tempfile.TemporaryDirectory() as box, patch.object(native, "LOOM_URL", self.root.as_uri()):
                self.git(self.root, "update-index", "--add", "--cacheinfo", f"160000,{pinned},{native.IOS}")
                self.git(self.root, "commit", "-q", "-m", "Pin", date="2026-12-28T12:00:00Z")
                base = self.git(self.root, "rev-parse", "HEAD")
                # Later commits of loom change nothing for this base.
                self.commit(self.root, "2026-12-30T00:00:00Z")
                self.assertEqual(native.resolve_ios(base), wanted)
                told = pathlib.Path(box, "told")
                with patch.dict(native.os.environ, {"BASE_SHA": base, "GITHUB_OUTPUT": str(told)}), patch.object(native.sys, "argv", ["native.py", "ios"]):
                    native.main()
                self.assertEqual(told.read_text(), f"ios={wanted}\n")

    def test_every_job_takes_the_commit_that_was_named(self):
        self.git(self.public, "config", "uploadpack.allowAnySHA1InWant", "true")
        # The branch was rewritten since then, and the pin and the date would say something else.
        self.git(self.public, "reset", "-q", "--hard", self.engines[0])
        with patch.object(native, "ios_of_the_day", side_effect=AssertionError), patch.dict(native.os.environ, {"IOS": self.engines[1]}):
            for _ in range(2):
                self.assertEqual(native.fetch_ios(self.root), self.engines[1])
                self.assertEqual(self.git(self.root / native.IOS, "rev-parse", "HEAD"), self.engines[1])
        for named, words in (("", "was named"), ("main", "was named"), ("3" * 40, "not public any more")):
            with self.subTest(named), patch.dict(native.os.environ, {"IOS": named}), self.assertRaisesRegex(SystemExit, words):
                native.fetch_ios(self.root)

    def test_the_date_is_asked_only_after_the_pin_was_refused(self):
        self.git(self.public, "config", "uploadpack.allowAnySHA1InWant", "true")
        folder = self.root.parent / "ios"
        folder.mkdir()
        self.git(folder, "init", "-q")
        self.git(folder, "remote", "add", "origin", self.public.as_uri())
        broken = unittest.mock.Mock(side_effect=SystemExit("no date"))
        self.assertEqual(native.choose_ios(folder, self.engines[0], broken), self.engines[0])
        broken.assert_not_called()
        with self.assertRaisesRegex(SystemExit, "no date"):
            native.choose_ios(folder, "1" * 40, broken)
        broken.assert_called_once_with()
        self.assertEqual(native.choose_ios(folder, "1" * 40, lambda: self.engines[1]), self.engines[1])
        with self.assertRaisesRegex(SystemExit, "neither the pinned"):
            native.choose_ios(folder, "1" * 40, lambda: "2" * 40)

    def test_without_an_answer_the_day_does_not_stand_in_for_the_pin(self):
        folder = self.root.parent / "ios"
        folder.mkdir()
        self.git(folder, "init", "-q")
        self.git(folder, "remote", "add", "origin", (self.root.parent / "nothing").as_uri())
        broken = unittest.mock.Mock(side_effect=SystemExit("no date"))
        with patch.object(native.time, "sleep") as sleep, self.assertRaisesRegex(SystemExit, "did not say"):
            native.choose_ios(folder, self.engines[0], broken)
        self.assertEqual(sleep.call_count, 4)
        broken.assert_not_called()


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
