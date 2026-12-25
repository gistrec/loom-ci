import pathlib
import re
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import compare

MANIFEST = {"targets": [
    {"name": "Store", "type": "regular", "dependencies": [{"product": ["LoomCore", "Loom", None, None]}, {"byName": ["Wire", None]}]},
    {"name": "Wire", "type": "regular", "dependencies": []}, {"name": "StoreTests", "type": "test", "dependencies": []}]}


class CompareTests(unittest.TestCase):
    def test_a_driver_depends_on_targets_and_products_that_it_imports(self):
        self.assertEqual(compare.dependencies(MANIFEST, "import Foundation\n@testable import Store\nimport LoomCore\nimport StoreTests\n"), ['.product(name: "LoomCore", package: "Loom")', '"Store"'])

    def test_every_random_input_has_a_line(self):
        self.assertEqual(compare.rows_of("1f ok 2 0\nab error 3 1\n", 2), [("1f", "ok", "2", "0"), ("ab", "error", "3", "1")])
        for text in ("1f ok 2 0\n", "1f ok 2 0\nnoise\n", ""):
            with self.assertRaises(SystemExit):
                compare.rows_of(text, 2)

    def test_differences_are_counted_in_results_and_in_errors(self):
        base = [("1", "ok", "5", "0"), ("2", "ok", "6", "0"), ("2", "error", "7", "1")]
        other = [("1", "ok", "5", "0"), ("2", "error", "6", "0"), ("2", "error", "8", "1")]
        found = compare.compared({"1": {"base": base, "head": base, "mutant": other}, "2": {"base": base[:2], "head": base[:2], "mutant": base[:2]}})
        self.assertEqual(found["1"], {"inputs": 3, "new_inputs": 2, "damaged": 1, "errors": 1, "differences": {"head": 0, "mutant": 2}})
        self.assertEqual(found["2"]["new_inputs"], 0)
        with self.assertRaises(SystemExit):
            compare.compared({"1": {"base": base, "head": base, "mutant": [("9", *row[1:]) for row in base]}})

    def test_every_listed_test_is_in_one_chunk(self):
        lines = [f"ATests.Case{n}/test{m}" for n in range(300) for m in range(20)] + ["ATests.free()", "BTests.One/testA"]
        listing = "Building for debugging...\n" + "\n".join(lines) + "\n"
        found = compare.chunks(compare.picked(listing, "."))
        self.assertGreater(len(found), 1)
        for line in lines:
            self.assertEqual(sum(re.search(pattern, line) is not None for pattern in found), 1, line)
        self.assertLess(max(sum(len(line) + 1 for line in lines if re.search(pattern, line)) for pattern in found), 100_000)
        self.assertEqual(compare.chunks(compare.picked(listing, r"BTests\.")), [r"^(BTests\.One)(/|$)"])
        self.assertEqual(compare.chunks(compare.picked(listing, r"CTests\.")), [])

    def test_a_test_that_a_crash_kept_from_running_is_named(self):
        with tempfile.TemporaryDirectory() as box:
            box = pathlib.Path(box)
            tree = compare.Tree(box, box, "gistrec/Loom", ".", "")
            listing = "ATests.One/testA\nATests.One/testB\nATests.One/testC\nATests.free()\n"

            def play(command, stdout=None, **options):
                if "--filter" in command:
                    stdout.write("◇ Test run started.\n◇ Test free() started.\n✔ Test free() passed after 0.1 seconds.\nTest Case 'One.testA' started\nTest Case 'One.testA' passed\nTest Case 'One.testB' started\nFatal error\n")
                    stdout.flush()
                return mock.Mock(returncode=1 if "--filter" in command else 0)

            with mock.patch.object(compare.subprocess, "run", play), mock.patch.object(compare.check, "run", lambda *a, **o: mock.Mock(stdout=listing)):
                found = tree.test("base")
        self.assertEqual((found["passed"], found["failed"], found["not_run"], found["unsteady"]), (["One.testA", "free()"], ["One.testB"], ["One.testC"], []))

    def test_a_failed_test_has_to_pass_every_repeat(self):
        for repeats, steady in ((("passed",) * 3, True), (("passed", "failed", "passed"), False), (("failed",) * 3, False), (("passed", "passed", "skipped"), False), (("passed", "passed", ""), False)):
            outcomes, patterns = iter(("failed", *repeats)), []
            with tempfile.TemporaryDirectory() as box:
                box = pathlib.Path(box)
                tree = compare.Tree(box, box, "gistrec/Loom", ".", "")

                def play(command, stdout=None, **options):
                    if "--filter" not in command:
                        return mock.Mock(returncode=0)
                    patterns.append(command[-1])
                    word = next(outcomes)
                    stdout.write(f"Test Case 'One.testA' started\nTest Case 'One.testA' {word}\n" if word else "No matching test cases were run\n")
                    stdout.write("Test Case 'One.testB' started\nTest Case 'One.testB' passed\n" if len(patterns) == 1 else "")
                    stdout.flush()
                    return mock.Mock(returncode=int(word == "failed"))

                with mock.patch.object(compare.subprocess, "run", play), mock.patch.object(compare.check, "run", lambda *a, **o: mock.Mock(stdout="ATests.One/testA\nATests.One/testB\n")):
                    found = tree.test("head")
            self.assertEqual(patterns[1:], [r"^(ATests\.One/testA)$"] * 3)
            self.assertEqual((found["unsteady"], found["failed"]), (["One.testA"], []) if steady else ([], ["One.testA"]), repeats)
            self.assertEqual(found["passed"], ["One.testA", "One.testB"] if steady else ["One.testB"])


if __name__ == "__main__":
    unittest.main()
