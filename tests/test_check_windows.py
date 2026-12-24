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


if __name__ == "__main__":
    unittest.main()
