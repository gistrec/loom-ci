import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import check_windows as windows

COMPILE_ERROR = r"D:\w\t\packages\Svg\Sources\Svg\A.swift:3:9: error: cannot find 'localtime_r' in scope"
ECHOED = r"C:\swift-frontend.exe -frontend -c D:\w\t\packages\Svg\A.swift -index-store-path D:\w\b\index\store -o D:\w\b\A.pcm-1 permission denied"


class Swift:
    """Stands in for subprocess.run: takes the next prepared (code, output) for each swift command."""

    def __init__(self, *answers):
        self.answers, self.commands = list(answers), []

    def __call__(self, command, stdout=None, timeout=None, **options):
        if command[0] == "taskkill":
            return subprocess.CompletedProcess(command, 0)
        self.commands.append(command)
        code, text = self.answers.pop(0)
        stdout.write(text + "\n")
        stdout.flush()
        if code == "timeout":
            raise subprocess.TimeoutExpired(command, timeout)
        return subprocess.CompletedProcess(command, code)


class Case(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.log = pathlib.Path(folder.name) / "Svg.log"
        self.log.touch()
        windows.FAULTS.clear()

    def swift(self, *answers):
        fake = Swift(*answers)
        patcher = patch.object(windows.subprocess, "run", fake)
        patcher.start()
        self.addCleanup(patcher.stop)
        return fake


class FaultTests(Case):
    def test_a_compile_error_is_no_fault_and_is_not_repeated(self):
        fake = self.swift((1, f"{ECHOED}\n{COMPILE_ERROR}\n 3 | print(\"out of memory\")"))
        code, text, again = windows.build("Svg", self.log)
        self.assertEqual((code, again, windows.FAULTS, len(fake.commands)), (1, [], [], 1))
        self.assertIn(r"packages\Svg\Sources\Svg\A.swift:3:9", windows.errors(text)[0])

    def test_a_command_over_its_time_limit(self):
        self.swift(("timeout", "Compiling"))
        self.assertEqual(windows.build("Svg", self.log)[0], 124)
        self.assertEqual(len(windows.FAULTS), 1)
        self.assertIn("time limit of 5400 s", windows.FAULTS[0])

    def test_each_kind_of_fault_in_a_build(self):
        for code, line in ((1, "Stack dump:"), (1, "error: compile command failed due to exception 3221225477 (use -v to see invocation)"), (3221225725, "Compiling"),
                           (1, "error: No space left on device"), (1, "LLVM ERROR: out of memory"), (1, "fatal: unable to access 'https://github.com/a/b': Could not resolve host: github.com")):
            with self.subTest(line=line, code=code):
                windows.FAULTS.clear()
                self.swift((code, line))
                windows.build("Svg", self.log)
                self.assertTrue(windows.FAULTS)

    def test_a_locked_file_is_a_fault_unless_the_repeat_succeeds(self):
        locked = (1, "error: unable to rename temporary 'A.pcm-12.tmp' to output file 'A.pcm': permission denied")
        self.swift(locked, (0, ""))
        code, _, again = windows.build("Svg", self.log)
        self.assertEqual((code, windows.FAULTS, len(again)), (0, [], 1))
        self.swift(locked, (1, COMPILE_ERROR))
        self.assertEqual(windows.build("Svg", self.log)[0], 1)
        self.assertEqual(len(windows.FAULTS), 1)

    def test_a_crashing_test_is_no_fault_of_the_machine(self):
        self.swift((1, "Test Case 'A.testX' started\n*** Exception c00000fd: Backtracing\nconnection refused"))
        windows.run_tests("Svg", self.log, False)
        self.assertEqual(windows.FAULTS, [])


class LinkTests(Case):
    """Links of the packages into telegram-ios."""

    def setUp(self):
        super().setUp()
        self.root = self.log.parent / "t"
        self.git = lambda *words, cwd=None: subprocess.run(["git", "-c", "user.name=a", "-c", "user.email=a@b", *words], cwd=cwd or self.root, check=True, capture_output=True, text=True).stdout.strip()
        self.ios = self.log.parent / "ios"
        for folder in (self.root, self.ios):
            folder.mkdir()
            self.git("init", "-q", cwd=folder)
        for name in ("MediaPlayer/Sources/Tap.swift", "MediaPlayer/Sources/More.swift", "Orbit/Orbit.swift", "Unused/A.swift"):
            path = self.ios / "submodules" / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("let a = 1\n")
        self.git("add", "-A", cwd=self.ios)
        self.git("commit", "-q", "-m", "ios", cwd=self.ios)
        self.git("config", "uploadpack.allowAnySHA1InWant", "true", cwd=self.ios)
        self.tip = self.git("rev-parse", "HEAD", cwd=self.ios)
        for path, text in (("packages/Media/Package.swift", '.package(path: "../Theme")\n'), ("packages/Theme/Package.swift", "// none\n"), ("packages/Other/Package.swift", "// none\n")):
            (self.root / path).parent.mkdir(parents=True)
            (self.root / path).write_text(text)
        self.link("packages/Media/Sources/Tap.swift", "../../../submodules/telegram-ios/submodules/MediaPlayer/Sources/Tap.swift")
        self.link("packages/Media/Sources/Orbit", "../../../submodules/telegram-ios/submodules/Orbit")
        self.link("packages/Theme/Color.swift", "Package.swift")
        self.commit()
        for name, value in (("ROOT", self.root), ("W", self.log.parent), ("OUT", self.log.parent), ("IOS_URL", str(self.ios)), ("IOS_FOLDERS", ["submodules/Orbit"])):
            patcher = patch.object(windows, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def link(self, path, target):
        (self.root / path).parent.mkdir(parents=True, exist_ok=True)
        (self.root / path).symlink_to(target)

    def commit(self, pinned=None):
        self.git("add", "-A")
        self.git("update-index", "--add", "--cacheinfo", f"160000,{pinned or 'a' * 40},submodules/telegram-ios")
        self.git("commit", "-q", "--allow-empty", "-m", "macos")

    def test_the_folders_of_links_are_there(self):
        self.assertEqual(len(windows.broken_links("Media")), 2)
        with patch.dict(os.environ, {"IOS": self.tip}):
            windows.ios_folders()
        self.assertEqual(windows.broken_links("Media"), [])
        self.assertEqual((self.root / "packages/Media/Sources/Tap.swift").read_text(), "let a = 1\n")
        self.assertTrue((self.root / "packages/Media/Sources/Orbit/Orbit.swift").exists())
        self.assertFalse((self.root / "submodules/telegram-ios/submodules/Unused").exists())
        self.assertEqual(self.git("status", "--porcelain", "--", "packages"), "")

    def test_a_link_that_leads_nowhere_fails_the_run(self):
        with patch.dict(os.environ, {"IOS": self.tip, "PACKAGES": "Theme", "COMMIT": "c"}):
            windows.ios_folders()
            self.link("packages/Theme/Gone.swift", "../../submodules/telegram-ios/submodules/Gone.swift")
            self.commit()
            (self.root / "tools").mkdir()
            (self.root / "tools/lint-linux.baseline.json").write_text('{"modules": {}}')
            self.assertEqual(windows.broken_links("Other"), [])
            for package in ("Theme", "Media"):
                self.assertEqual(windows.broken_links(package), ["broken link: packages/Theme/Gone.swift -> submodules/telegram-ios/submodules/Gone.swift"])
            with patch.object(windows, "ios_folders"), patch.object(windows, "output", lambda command, cwd=None, real=windows.output: "6.4" if command[0] == "swift" else real(command, cwd)), patch.object(windows, "swift") as swift, self.assertRaisesRegex(SystemExit, "proves nothing.*Gone"):
                windows.check_all()
            swift.assert_not_called()
        result = json.loads((self.log.parent / "Theme.json").read_text())
        self.assertEqual((result["whole"], result["tests_compile"], len(result["faults"])), (None, None, 1))

    def test_a_warning_of_swiftpm_is_a_fault_even_when_the_build_passes(self):
        self.swift((0, "warning: 'media': ignoring broken symlink D:\\w\\t\\packages\\Media\\Sources\\Tap.swift"), (0, "warning: 'media': ignoring broken symlink D:\\w\\t\\packages\\Media\\Sources\\Tap.swift"))
        windows.build("Media", self.log)
        windows.build("Media", self.log)
        self.assertEqual(len(windows.FAULTS), 1)
        self.assertTrue(windows.FAULTS[0].startswith("broken link: "))

    def test_our_commit_gets_the_engine_of_its_base(self):
        loom, fork = self.log.parent / "loom", self.log.parent / "fork"
        loom.mkdir()
        self.git("init", "-q", "-b", "loom", cwd=loom)
        base = self.dated(loom, "2026-12-28T10:00:00Z")
        self.git("clone", "-q", str(loom), str(fork), cwd=loom)
        ours = self.dated(fork, "2026-12-29T10:00:00Z")
        self.dated(loom, "2026-12-28T12:00:00Z")
        for folder in (loom, fork):
            self.git("config", "uploadpack.allowAnySHA1InWant", "true", cwd=folder)
            self.git("config", "uploadpack.allowFilter", "true", cwd=folder)
        for name, remote, commit in (("a", loom, base), ("b", fork, ours)):
            with self.subTest(name), patch.object(windows, "W", self.log.parent / name), patch.object(windows, "LOOM_URL", loom.as_uri()), patch.dict(os.environ, {"COMMIT": commit}), \
                    patch.object(windows, "output", lambda command, cwd=None, real=windows.output: remote.as_uri() if "get-url" in command else real(command, cwd)):
                folder, found = windows.loom_base()
                self.assertEqual(found, base)
                self.assertEqual(self.git("show", "--no-patch", "--format=%ct", found, cwd=folder), "1798452000")

    def dated(self, folder, date):
        with patch.dict(os.environ, {"GIT_COMMITTER_DATE": date}):
            self.git("commit", "-q", "--allow-empty", "-m", date, cwd=folder)
        return self.git("rev-parse", "HEAD", cwd=folder)

    def test_the_commit_is_the_one_of_the_linux_checks(self):
        places = (patch.object(windows, "W", self.log.parent / name) for name in ("one", "two", "three"))
        with next(places), patch.object(windows.native, "ios_of_the_day", lambda *base: self.tip), patch.object(windows, "loom_base", lambda: ("folder", "base")):
            self.assertEqual(windows.ios_commit(), self.tip)
        self.git("commit", "-q", "--allow-empty", "-m", "newer", cwd=self.ios)
        pinned = self.git("rev-parse", "HEAD", cwd=self.ios)
        self.commit(pinned)
        with next(places), patch.object(windows.native, "ios_of_the_day", lambda *base: self.tip), patch.object(windows, "loom_base", lambda: ("folder", "base")):
            self.assertEqual(windows.ios_commit(), pinned)
        # Without an answer nobody knows whether the pinned commit is public.
        with next(places), patch.object(windows, "IOS_URL", str(self.log.parent / "nothing")), patch.object(windows.native, "ios_of_the_day", lambda *base: self.tip), patch.object(windows, "loom_base", lambda: ("folder", "base")), patch.object(windows.time, "sleep"), self.assertRaisesRegex(SystemExit, "did not say"):
            windows.ios_commit()


class RustTests(Case):
    def setUp(self):
        super().setUp()
        self.work = self.log.parent
        for name, value in (("ROOT", self.work / "t"), ("W", self.work), ("OUT", self.work), ("TESTS", ["-t"]), ("FLAGS", ["-f"]), ("RUST", {})):
            patcher = patch.object(windows, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        patcher = patch.dict(os.environ)
        patcher.start()
        self.addCleanup(patcher.stop)
        os.environ.pop("LOOM_RUST_LIBRARY", None)

    def script(self, text):
        """A commit with this rust/app/build.sh, checked out with CRLF."""
        git = lambda *words: subprocess.run(["git", "-C", str(self.work / "t"), "-c", "user.name=a", "-c", "user.email=a@b", "-c", "commit.gpgsign=false", *words], check=True, capture_output=True)
        path = self.work / "t/rust/app/build.sh"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        git("init", "-q")
        git("add", "-A")
        git("commit", "-q", "-m", "a")
        path.write_bytes(text.replace("\n", "\r\n").encode())
        (path.parent / "build").mkdir(exist_ok=True)

    def test_every_program_gets_the_library_in_rust(self):
        windows.rust_library()
        self.assertEqual((windows.TESTS, windows.FLAGS, windows.RUST), (["-t"], ["-f"], {}))
        self.script('set -e\n[ ! -e build ]\nmkdir -p build "$CARGO_TARGET_DIR"\nprintf "one rust_eh_personality two" > build/loom_bridge.lib\n')
        windows.rust_library()
        library = (self.work / "t/rust/app/build/loom_bridge.lib").resolve().as_posix()
        self.assertEqual(windows.TESTS, ["-t", *(flag for name in (library, "ntdll.lib", "userenv.lib", "ws2_32.lib", "dbghelp.lib") for flag in ("-Xlinker", name))])
        self.assertEqual((windows.FLAGS[1:], windows.RUST["bytes"]), (windows.TESTS[1:], 27))
        self.assertEqual(pathlib.Path(library).read_text(), "one rust_eh_personal_lb two")
        self.assertEqual(os.environ["LOOM_RUST_LIBRARY"], library.rpartition("/")[0])
        self.assertFalse((self.work / "r").exists())

    def test_a_library_in_rust_that_does_not_build_ends_the_run(self):
        for text, words in (("echo 'error: could not compile demo' >&2\nexit 3\n", "exit code 3, .*error: could not compile demo"), ("exit 0\n", "exit code 0, .*the log is empty")):
            self.script(text)
            with self.assertRaisesRegex(SystemExit, words):
                windows.rust_library()
        self.assertEqual((windows.TESTS, windows.RUST), (["-t"], {}))
        self.assertNotIn("LOOM_RUST_LIBRARY", os.environ)


class FailedTwiceTests(Case):
    FIRST = "Test Case 'A.testX' failed (0.1 seconds)\nTest Case 'A.testY' failed (0.1 seconds)\nTest Case 'A.testZ' passed (0.1 seconds)\nExecuted 3 tests"

    def test_only_the_tests_that_fail_again(self):
        fake = self.swift((1, self.FIRST), (1, "Test Case 'A.testX' passed (0.1 seconds)\nTest Case 'A.testY' failed (0.1 seconds)\nExecuted 2 tests"))
        result = windows.tests("Svg", self.log)
        self.assertEqual((result["failed"], result["failed_twice"]), (["A.testX", "A.testY"], ["A.testY"]))
        filters = [value for flag, value in zip(fake.commands[1], fake.commands[1][1:]) if flag == "--filter"]
        self.assertTrue(any(re.search(value, "SvgTests.A/testY") for value in filters))
        self.assertFalse(any(re.search(value, name) for value in filters for name in ("SvgTests.A/testZ", "SvgTests.A/testYes", "SvgTests.BA/testY")))

    def test_the_tests_after_a_crash_still_get_their_second_run(self):
        self.swift((1, self.FIRST), (1, "Test Case 'A.testX' started"), (1, "Test Case 'A.testY' failed (0.1 seconds)"))
        self.assertEqual(windows.tests("Svg", self.log)["failed_twice"], ["A.testX", "A.testY"])

    def test_a_test_that_does_not_run_again_is_not_listed(self):
        self.swift((1, self.FIRST), (0, "Executed 0 tests"))
        self.assertEqual(windows.tests("Svg", self.log)["failed_twice"], [])

    def test_the_list_is_there_when_all_pass(self):
        fake = self.swift((0, "Test Case 'A.testZ' passed (0.1 seconds)\nExecuted 1 test"))
        self.assertEqual(windows.tests("Svg", self.log)["failed_twice"], [])
        self.assertEqual(len(fake.commands), 1)

    def test_the_process_is_never_listed(self):
        with patch.object(windows, "OUT", self.log.parent):
            self.swift((1, "error: no tests"), (1, ""))
            result = windows.tests("Svg", self.log)
        self.assertEqual((result["failed"], result["failed_twice"]), (["<process>"], []))

    def test_filters_of_swift_testing(self):
        self.assertRegex("SvgTests.Shapes/packing(rtl:)/ShapeTests.swift:12:6", windows.pattern("packing(rtl:)"))
        self.assertRegex("SvgTests.Shapes/packing(rtl:)/ShapeTests.swift:12:6", windows.pattern("SvgTests.Shapes.packing(rtl:)"))
        self.assertNotRegex("SvgTests.Shapes/unpacking(rtl:)/ShapeTests.swift:12:6", windows.pattern("packing(rtl:)"))

    def test_an_issue_is_not_a_test(self):
        text = "✘ Test sizes() recorded an issue at A.swift:3:5: Expectation failed: 1 == 2\n✘ Test sizes() failed after 0.1 seconds with 1 issue."
        self.assertEqual(windows.outcomes(text, 1)["failed"], ["sizes()"])


PROGRAM = """#!/bin/sh
echo "$@" >> "$0.calls"
case "$*" in
  *.A/testPass) echo "Test Case 'A.testPass' started at now"; echo "Test Case 'A.testPass' passed (0.1 seconds)" ;;
  *.A/testFail) echo "Test Case 'A.testFail' started at now"; echo "A.swift:3: error: A.testFail : no"; echo "Test Case 'A.testFail' failed (0.1 seconds)"; exit 1 ;;
  *.A/testFailOnce) echo "Test Case 'A.testFailOnce' started at now"
    if [ -f "$0.once" ]; then echo "Test Case 'A.testFailOnce' passed (0.1 seconds)"; else touch "$0.once"; echo "Test Case 'A.testFailOnce' failed (0.1 seconds)"; exit 1; fi ;;
  *.A/testSkip) echo "Test Case 'A.testSkip' started at now"; echo "Test Case 'A.testSkip' skipped (0.0 seconds)" ;;
  *.A/testCrash) echo "Test Suite 'A' started at now"; echo "Test Case 'A.testCrash' started at now"; echo "*** Exception c00000fd: Backtracing from 0x7ffb... done ***"; kill -SEGV $$ ;;
  *.A/testLeaves) echo "Test Case 'A.testLeaves' started at now" ;;
  *.A/testBroken) echo "Test Case 'A.testBroken' started at now"; echo "Test Case 'A.testBroken' passed (0.1 seconds)"; exit 1 ;;
  *.A/testSlow) echo "Test Case 'A.testSlow' started at now"; exec sleep 20 ;;
  *"Two/same"*) echo "◇ Test same() started."; echo "✘ Test same() recorded an issue at A.swift:3:5: Expectation failed: 1 == 2"; echo "✘ Test same() failed after 0.1 seconds with 1 issue."; exit 1 ;;
  *"same"*) echo "◇ Test run started."; echo "◇ Test same() started."; echo "✔ Test same() passed after 0.1 seconds."; echo "✔ Test run with 1 test in 1 suite passed after 0.1 seconds." ;;
  *"packing"*) echo "◇ Test packing(rtl:) started."; echo "◇ Test case passing 1 argument rtl → true to packing(rtl:) started."; echo "✔ Test packing(rtl:) with 2 test cases passed after 0.1 seconds." ;;
  *"off"*) echo '➜ Test off() skipped: "not here"' ;;
esac
"""
LISTED = ["A/testPass", "A/testFail", "A/testFailOnce", "A/testSkip", "A/testCrash", "A/testLeaves", "A/testBroken", "A/testSlow", "A/testNothing", "One/same()", "Two/same()", "One/packing(rtl:)", "off()"]


@unittest.skipIf(os.name == "nt", "the test program is a shell script")
class IsolatedTests(Case):
    def setUp(self):
        super().setUp()
        folder = self.log.parent
        for name, value in (("W", folder), ("ROOT", folder / "t"), ("ONE_TEST_LIMIT", 1)):
            patcher = patch.object(windows, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        (folder / "t/packages/Svg").mkdir(parents=True)
        self.program = folder / "b/out/Products/Debug-windows-x86_64/Svg-Tests-test-runner.exe"
        self.program.parent.mkdir(parents=True)
        self.program.write_text(PROGRAM)
        self.program.chmod(0o755)

    def run_listed(self, names, code=0, prefix="Svg_Tests."):
        text = "[0/1] Planning build\n" + "\n".join(prefix + name for name in names)
        real = subprocess.run

        def run(command, **options):
            if command[0] == "swift":
                options["stdout"].write(text + "\n")
                options["stdout"].flush()
                return subprocess.CompletedProcess(command, code)
            return real(command, **options) if command[0] != "taskkill" else subprocess.CompletedProcess(command, 0)

        with patch.object(windows.subprocess, "run", run):
            return windows.isolated_tests("Svg", self.log, ["Svg-Tests"])

    def test_every_test_has_one_outcome(self):
        result = self.run_listed(LISTED)
        self.assertEqual(result["passed"], ["A.testPass", "packing(rtl:)"])
        self.assertEqual(result["failed"], ["A.testFail", "A.testFailOnce", "same()"])
        self.assertEqual(result["skipped"], ["A.testSkip", "off()"])
        self.assertEqual(result["crashed"], ["A.testCrash", "A.testLeaves"])
        self.assertEqual(result["not_run"], ["A.testBroken", "A.testNothing", "A.testSlow"])
        states = [name for state in ("passed", "failed", "skipped", "crashed", "not_run") for name in result[state]]
        self.assertEqual(sorted(states), result["listed"])
        self.assertEqual((result["failed_twice"], result["crashed_twice"]), (["A.testFail", "same()"], ["A.testCrash", "A.testLeaves"]))
        self.assertEqual(result["same_name"], ["same()"])
        self.assertEqual((result["isolated"], result["separate"], result["exit"]), (True, False, 1))
        self.assertIn("*** Exception c00000fd", result["crashes"]["A.testCrash"])
        self.assertNotIn("0x7ffb", result["crashes"]["A.testCrash"])
        self.assertEqual(sorted(result["crashes"]), result["crashed"])
        self.assertEqual(len(windows.FAULTS), 1)
        self.assertIn("A/testSlow: stopped after its time limit of 1 s", windows.FAULTS[0])

    def test_only_failed_and_crashed_tests_run_again_and_each_alone(self):
        self.run_listed(LISTED)
        calls = pathlib.Path(f"{self.program}.calls").read_text().splitlines()
        self.assertEqual(len(calls), len(LISTED) + 5)
        self.assertEqual(calls.count("Svg_Tests.A/testCrash"), 2)
        self.assertEqual(calls.count("Svg_Tests.A/testPass"), 1)
        self.assertIn(r"--filter ^Svg_Tests\.off\(\)(/|$) --testing-library swift-testing", calls)

    def test_exit_is_0_when_all_is_well(self):
        result = self.run_listed(["A/testPass", "A/testSkip"])
        self.assertEqual((result["exit"], result["failed_twice"], result["crashed_twice"], result["crashes"], windows.FAULTS), (0, [], [], {}, []))

    def test_a_list_that_may_lack_tests_is_a_fault(self):
        for names, code in (([], 0), (["A/testPass"], 1)):
            with self.subTest(code=code):
                windows.FAULTS.clear()
                self.assertEqual(self.run_listed(names, code)["exit"], 1)
                self.assertTrue(windows.FAULTS)

    def test_a_missing_program_is_a_fault(self):
        self.program.unlink()
        result = self.run_listed(["A/testPass"])
        self.assertEqual((result["not_run"], result["exit"], len(windows.FAULTS)), (["A.testPass"], 1, 1))

    def test_a_program_that_can_not_start_is_a_fault_and_no_crash(self):
        with patch.object(windows, "execute", lambda *a, **k: (0xC0000135, "")):
            self.assertEqual(windows.run_one("Svg", self.log, "Svg_Tests.A/testPass", {})[0], "not_run")
        self.assertEqual(len(windows.FAULTS), 1)

    def test_a_crash_before_the_first_line_of_the_test(self):
        with patch.object(windows, "execute", lambda *a, **k: (0xC00000FD, "Test Suite 'A' started at now")):
            state, crash, _ = windows.run_one("Svg", self.log, "Svg_Tests.A/testPass", {})
        self.assertEqual((state, crash, windows.FAULTS), ("crashed", "exit code 0xC00000FD: no message", []))

    def test_overloads_with_a_source_line_share_a_name(self):
        self.assertEqual(windows.test_name("Svg_Tests.One/same()/A.swift:3:6"), "same()")
        self.assertEqual(windows.test_name("Svg_Tests.off()"), "off()")
        self.assertEqual(windows.test_name("Svg_Tests.A/testPass"), "A.testPass")


if __name__ == "__main__":
    unittest.main()
