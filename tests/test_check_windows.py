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


class EngineCommitTests(unittest.TestCase):
    def fetch(self, ios):
        with tempfile.TemporaryDirectory() as folder:
            target = pathlib.Path(folder) / "output"
            values = {"REPO": "TelegramMessenger/telegram-macos", "COMMIT": "a" * 40, "IOS": ios, "SWIFT": "6.4.4", "GITHUB_OUTPUT": str(target)}
            answers = lambda command, cwd=None: "b" * 40 + "\trefs/heads/loom-macos-pin" if "ls-remote" in command else "c" * 40
            with patch.dict(os.environ, values), patch.object(windows, "ROOT", pathlib.Path(folder) / "t"), patch.object(windows, "run"), patch.object(windows, "output", answers):
                windows.fetch()
            return target.read_text()

    def test_a_given_commit_wins_over_the_branch(self):
        self.assertIn("ios=" + "d" * 40, self.fetch("d" * 40))
        self.assertIn("windows-engine-1-" + "d" * 12, self.fetch("d" * 40))
        self.assertIn("ios=" + "b" * 40, self.fetch(""))

    def test_a_branch_name_is_refused(self):
        with self.assertRaises(SystemExit):
            self.fetch("loom-macos-pin")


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
