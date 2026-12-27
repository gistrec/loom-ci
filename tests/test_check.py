import pathlib
import sys
import tempfile
import unittest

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

    def test_a_test_with_arguments_is_one_test(self):
        text = '◇ Test mark(_:) started.\n◇ Test case passing 1 argument mark → "a" to mark(_:) started.\n◇ Test case passing 1 argument mark → "b" to mark(_:) started.\n'
        issue, end = '✘ Test mark(_:) recorded an issue with 1 argument mark → "a" at M.swift:3:9: Expectation failed: x\n', " Test mark(_:) with 2 test cases "
        for last, outcome in ((f"✔{end}passed after 0.001 seconds.\n", "passed"), (f"{issue}✘{end}failed after 0.001 seconds with 1 issue.\n", "failed"), (issue, "failed"), ("", "failed")):
            result = check.parse_tests(text + last, 0)
            self.assertEqual({key: result[key] for key in ("passed", "failed")}, {"passed": [], "failed": [], outcome: ["mark(_:)"]})
        self.assertEqual(check.parse_tests("✔ Test one(_:) with 1 test case passed after 0.1 seconds.\n", 0)["passed"], ["one(_:)"])

    def test_a_name_may_hold_the_word_of_an_outcome(self):
        for name in ('"Counts passed rows"', '"Shows skipped songs"', '"Keeps a started upload"', '"A failed "quote" passed on"', "`rows that passed`()", "`a skipped song`(_:)", "plain(_:)"):
            for cases in ("", " with 1 test case", " with 12 test cases"):
                for outcome, end in (("passed", "passed after 0.1 seconds."), ("failed", "failed after 0.1 seconds with 1 issue."), ("skipped", 'skipped: "not here, passed after all"'), ("skipped", "skipped."), ("failed", None)):
                    text = f"◇ Test {name} started.\n" + (f"✘ Test {name}{cases} {end}\n" if end else "")
                    with self.subTest(text=text):
                        found = check.parse_tests(text, 0)
                        self.assertEqual({key: found[key] for key in ("passed", "failed", "skipped")}, {"passed": [], "failed": [], "skipped": [], outcome: [name]})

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
