import gzip
import pathlib
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import check


class ParseTests(unittest.TestCase):
    def test_macos_lines(self):
        text = ("Test Case '-[LoomTests.IntegerTests testA]' started.\n"
                "Test Case '-[LoomTests.IntegerTests testA]' passed (0.001 seconds).\n"
                "Test Case '-[LoomTests.IntegerTests testB]' started.\n"
                "Test Case '-[LoomTests.IntegerTests testB]' failed (0.002 seconds).\n")
        self.assertEqual(check.parse_tests(text, 1), {"exit": 1, "passed": ["IntegerTests.testA"], "failed": ["IntegerTests.testB"], "skipped": []})

    def test_linux_lines_with_colour(self):
        text = ("\x1b[32mTest Case 'IntegerTests.testA' started at 2026-12-22 10:00:00.000\x1b[0m\n"
                "\x1b[32mTest Case 'IntegerTests.testA' passed (0.001 seconds)\x1b[0m\n"
                "\x1b[33mTest Case 'IntegerTests.testC' skipped (0.0 seconds)\x1b[0m\n")
        self.assertEqual(check.parse_tests(text, 0), {"exit": 0, "passed": ["IntegerTests.testA"], "failed": [], "skipped": ["IntegerTests.testC"]})

    def test_swift_testing_lines(self):
        text = "◇ Test ranges() started.\n✔ Test ranges() passed after 0.001 seconds.\n✘ Test other() failed after 0.1 seconds with 1 issue.\n✘ Test run with 2 tests failed after 0.1 seconds.\n"
        result = check.parse_tests(text, 1)
        self.assertEqual((result["passed"], result["failed"]), (["ranges()"], ["other()"]))

    def test_a_run_of_swift_testing_is_no_test(self):
        begun, ended = "◇ Test run started.\n", "✔ Test run with 0 tests in 0 suites passed after 0.001 seconds.\n"
        case = "Test Case 'A.testX' passed (0.1 seconds)\n"
        self.assertEqual(check.parse_tests(case + begun + ended + begun + ended, 0), {"exit": 0, "passed": ["A.testX"], "failed": [], "skipped": []})
        self.assertEqual(check.parse_tests(case + begun + ended + begun, 0)["failed"], [check.PROCESS])
        self.assertEqual(check.parse_tests("Test Case 'A.testY' failed (0.1 seconds)\n" + begun, 1)["failed"], ["A.testY", check.PROCESS])
        self.assertEqual(check.parse_tests("◇ Test run() started.\n✔ Test run() passed after 0.001 seconds.\n", 0)["passed"], ["run()"])

    def test_crash_blames_the_unfinished_test(self):
        text = "Test Case 'A.testX' passed (0.1 seconds)\nTest Case 'A.testY' started at now\nFatal error: overflow\n"
        self.assertEqual(check.parse_tests(text, 132)["failed"], ["A.testY"])

    def test_crash_before_any_test_is_a_failure(self):
        self.assertEqual(check.parse_tests("Fatal error\n", 1)["failed"], [check.PROCESS])
        self.assertEqual(check.parse_tests("Test Case 'A.testX' passed (0.1 seconds)\n", 1)["failed"], [check.PROCESS])

    def test_no_tests_pass_nothing(self):
        self.assertEqual(check.parse_tests("warning: No matching test cases were run\n", 0)["passed"], [])

    def test_a_retry_does_not_hide_a_failure(self):
        text = "Test Case 'A.testX' failed (0.1 seconds)\nTest Case 'A.testX' passed (0.1 seconds)\n"
        self.assertEqual(check.parse_tests(text, 1)["failed"], ["A.testX"])


class WholePackageTests(unittest.TestCase):
    LISTED = {"A.testX", "A.testY", "B.testZ"}

    def found(self, code, **names):
        return {"exit": code, **{key: list(names.get(key, [])) for key in ("passed", "failed", "skipped")}}

    def test_the_list_has_the_names_of_the_log(self):
        self.assertEqual(check.listed_tests("StoreTests.A/testX\nStoreTests.A/testY\nOtherTests.B/testZ\n"), self.LISTED)
        for wrong in ("", "\n", "StoreTests.A/testX\nStoreTests.ranges()\n", "StoreTests.A/testX\nStoreTests.S/ranges()\n", "error: no tests\n"):
            with self.subTest(wrong), self.assertRaises(SystemExit):
                check.listed_tests(wrong)

    def test_every_listed_test_has_to_run(self):
        whole = self.found(0, passed=["A.testX", "B.testZ"], skipped=["A.testY"])
        self.assertEqual(check.require_all(whole, self.LISTED), whole)
        for code in (0, 1):
            with self.assertRaises(SystemExit):
                check.require_all(self.found(code, passed=[*self.LISTED, "C.testNew"]), self.LISTED)
        with self.assertRaises(SystemExit):
            check.require_all(self.found(0, passed=["A.testX", "A.testY"]), self.LISTED)

    def test_two_hosted_runs_of_platform_services(self):
        for run, passed in ((51811949584, 2549), (51811956416, 2557)):
            with self.subTest(run=run):
                listing, log = (gzip.decompress((pathlib.Path(__file__).parent / f"runs/{run}-{name}.log.gz").read_bytes()).decode() for name in ("green-list", "green"))
                listed = check.listed_tests(listing)
                found = check.require_all(check.parse_tests(log, 0), listed)
                self.assertEqual((len(listed), len(found["passed"]), found["failed"], len(found["skipped"])), (passed + 9, passed, [], 9))
                cut = log[:log.index("Test Suite 'All tests' passed")]
                with self.assertRaises(SystemExit):
                    check.require_all(check.parse_tests(cut, 0), listed)

    def test_a_target_that_never_started_does_not_hide_behind_a_failure(self):
        self.assertEqual(check.require_all(self.found(1, passed=["A.testX"], failed=["A.testY"]), self.LISTED)["failed"], ["A.testY", check.PROCESS])
        self.assertEqual(check.require_all(self.found(1, failed=[check.PROCESS]), self.LISTED)["failed"], [check.PROCESS])
        self.assertEqual(check.require_all(self.found(1, passed=["A.testX", "B.testZ"], failed=["A.testY"]), self.LISTED)["failed"], ["A.testY"])

    def test_only_a_whole_package_on_linux_runs_without_a_filter(self):
        for system, pattern, filtered in (("linux", ".", False), ("linux", "A", True), ("darwin", ".", True)):
            with self.subTest(system=system, pattern=pattern), tempfile.TemporaryDirectory() as folder:
                commands = []

                def play(command, stdout, **_):
                    commands.append(command)
                    if "test" in command:
                        stdout.write("Test Case 'A.testX' passed (0.1 seconds)\n")
                        stdout.flush()
                    return mock.Mock(returncode=0)

                tree = check.Checkout(pathlib.Path(folder), pathlib.Path(folder), "gistrec/telegram-macos", pattern, "Store")
                with mock.patch.object(check.sys, "platform", system), mock.patch.object(check.subprocess, "run", play), mock.patch.object(check, "run", return_value=mock.Mock(stdout="StoreTests.A/testX\n")) as listing:
                    self.assertEqual(tree.test("green"), {"exit": 0, "passed": ["A.testX"], "failed": [], "skipped": [], "compiled": True})
                self.assertEqual("--filter" in commands[-1], filtered)
                self.assertEqual(listing.called, not filtered)


class ManifestTests(unittest.TestCase):
    MANIFEST = ('let portableTargets = linuxTargets.union(["LoomCore", "LoomSIMD"])\n'
                'package.targets.append(.testTarget(name: "LoomTests", dependencies: ["LoomCore", "LoomSIMD"]))\n')

    def test_host_only_files_are_excluded(self):
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            tests = root / "Tests/LoomTests"
            tests.mkdir(parents=True)
            (tests / "A.swift").write_text("import XCTest\n@testable import LoomCore\nclass ATests: XCTestCase { func testA() {} }\n")
            (tests / "B.swift").write_text("@testable import LoomTools\nclass BTests: XCTestCase { func testB() {} }\n")
            (tests / "C.swift").write_text("#if canImport(LoomTools)\nimport LoomTools\n#endif\n")
            self.assertEqual(check.host_tests(root, self.MANIFEST), ["B.swift"])
            self.assertEqual(set(check.matched_targets(root, "ATests")), {"LoomTests"})
            self.assertEqual(check.matched_targets(root, "NoSuch"), {})
        self.assertIn('"LoomSIMD"], exclude: ["B.swift"]))', check.exclude_in_manifest(self.MANIFEST, ["B.swift"]))
        listed = self.MANIFEST.replace('"LoomSIMD"]))', '"LoomSIMD"],\n    exclude: ["A.swift", "B.swift"]))')
        self.assertIn('"LoomSIMD"], exclude: ["A.swift", "B.swift", "C.swift"]))', check.exclude_in_manifest(listed, ["C.swift", "B.swift"]))

    def test_an_unknown_manifest_stops_the_check(self):
        with self.assertRaises(SystemExit):
            check.exclude_in_manifest("let package = 1\n", [])


class PathTests(unittest.TestCase):
    def test_test_paths(self):
        self.assertTrue(check.is_test_path("Tests/LoomTests/A.swift"))
        self.assertTrue(check.is_test_path("packages/X/Tests/XTests/A.swift"))
        self.assertFalse(check.is_test_path("Sources/LoomCore/Tests.swift"))


if __name__ == "__main__":
    unittest.main()
