import pathlib
import re
import sys
import unittest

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
        found = compare.chunks(listing, ".")
        self.assertGreater(len(found), 1)
        for line in lines:
            self.assertEqual(sum(re.search(pattern, line) is not None for pattern in found), 1, line)
        self.assertLess(max(sum(len(line) + 1 for line in lines if re.search(pattern, line)) for pattern in found), 100_000)
        self.assertEqual(compare.chunks(listing, r"BTests\."), [r"^(BTests\.One)(/|$)"])
        self.assertEqual(compare.chunks(listing, r"CTests\."), [])


if __name__ == "__main__":
    unittest.main()
