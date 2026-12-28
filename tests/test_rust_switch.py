import copy
import pathlib
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import rust_module
import rust_switch


class ModuleTests(unittest.TestCase):
    MODULE = {"crate": "a", "targets": [{"name": "Measure", "files": [
        "whole.swift", {"path": "a.swift", "before": {"old": "import A", "new": "import B"}, "after": {"old": "}", "new": "}"}, "keep": [["^a", None]]}]}]}

    def test_each_side_gets_its_own_text(self):
        texts = {side: rust_switch.of_side(self.MODULE, side)["targets"][0]["files"][1]["before"] for side in rust_switch.SIDES}
        self.assertEqual(texts, {"old": "import A", "new": "import B"})

    def test_only_what_really_differs_is_named(self):
        self.assertEqual(rust_switch.written_twice(self.MODULE), [{"path": "a.swift", "rule": "before", "old": "import A", "new": "import B"}])


class SideTests(unittest.TestCase):
    MODULE = {"crate": "a", "targets": [{"name": "Measure", "files": ["both.swift", {"path": "gone.swift", "only": "old"}, {"path": "made.swift", "only": "new"}]}]}

    def test_each_side_gets_its_own_files(self):
        paths = {side: rust_module.paths_of(rust_switch.of_side(self.MODULE, side)) for side in rust_switch.SIDES}
        self.assertEqual(paths, {"old": ["both.swift", "gone.swift"], "new": ["both.swift", "made.swift"]})
        self.assertEqual(rust_switch.on_one_side(self.MODULE), {"old": ["gone.swift"], "new": ["made.swift"]})

    def test_another_side_is_refused(self):
        with self.assertRaises(SystemExit):
            rust_switch.of_side({"crate": "a", "targets": [{"name": "Measure", "files": [{"path": "a.swift", "only": "neu"}]}]}, "old")

    def test_a_file_that_its_side_does_not_have_is_named(self):
        with tempfile.TemporaryDirectory() as folder:
            tree = pathlib.Path(folder)
            (tree / "a.swift").touch()
            self.assertEqual(rust_switch.missing(tree, ["a.swift", "b.swift"]), ["b.swift"])

    def test_a_missing_file_ends_the_fetch(self):
        with tempfile.TemporaryDirectory() as folder:
            values = {"BASE_SHA": "a" * 40, "CRATE_SHA": "b" * 40}
            trees = {side: pathlib.Path(folder) / side for side in rust_switch.SIDES}
            for side, name in {"old": "gone.swift", "new": "other.swift"}.items():
                trees[side].mkdir()
                (trees[side] / "both.swift").touch()
                (trees[side] / name).touch()
            with mock.patch.multiple(rust_switch.common, inputs=lambda: values, module_of=lambda _: (None, self.MODULE), fetch_tree=mock.DEFAULT, fetch_loom=mock.DEFAULT, fetch_read_files=mock.DEFAULT), \
                 mock.patch.multiple(rust_switch, SIDES=trees, write_side=mock.DEFAULT), self.assertRaisesRegex(SystemExit, "the new commit doesn't have made.swift"):
                rust_switch.fetch()


class FormatTests(unittest.TestCase):
    def test_one_more_place_in_a_file_is_a_new_fault(self):
        command, line = ["cargo", "fmt"], "Diff in /w/{}/rust/app/src/lib.rs:{}:\n"
        base = line.format("base", 3)
        self.assertTrue(rust_module.is_old(command, base, line.format("crate", 9)))
        self.assertFalse(rust_module.is_old(command, base, line.format("crate", 3) + line.format("crate", 9)))
        self.assertFalse(rust_module.is_old(command, base, "error: no such file"))


class VerdictTests(unittest.TestCase):
    BUILT = {"new_calls": ["telegram_a"]}
    CHECKED = {"crates": {"a": {"problems": [], "steps": [{"name": "x", "passed": True}, {"name": "y", "passed": False, "fails_at_base": True}]}}}
    ENTRY = {"same_inputs": True, "different": 0, "crashes": {"old": 0, "new": 0}, "cases": {"A.a": {"inputs": 3, "answered": 1}}}
    MEASURED = {"rows": [{"name": "a", "answers": {"old": ["1", "+"], "new": ["1", "+"]}}]}

    def problems(self, entry=None, built=BUILT, measured=MEASURED, checked=CHECKED):
        return rust_switch.problems_of(built, checked, {"recorded": self.ENTRY, "random": {**self.ENTRY, **(entry or {})}}, measured)

    def test_a_good_switch_passes(self):
        self.assertEqual(self.problems(), [])

    def test_each_fault_of_the_answers_is_named(self):
        for entry in ({"same_inputs": False}, {"different": 1}, {"crashes": {"old": 0, "new": 1}}, {"cases": {}}, {"cases": {"A.a": {"inputs": 3, "answered": 0}}}):
            self.assertEqual(len(self.problems(entry)), 1, entry)

    def test_a_switch_that_calls_nothing_new_fails(self):
        self.assertEqual(len(self.problems(built={"new_calls": []})), 1)

    def test_a_measured_call_has_to_give_the_same_answer(self):
        for old, new in ((["1", "+"], ["2", "+"]), (["0", "-"], ["0", "-"])):
            self.assertEqual(len(self.problems(measured={"rows": [{"name": "a", "answers": {"old": old, "new": new}}]})), 1)

    def test_a_new_fault_of_a_crate_fails(self):
        checked = copy.deepcopy(self.CHECKED)
        checked["crates"]["a"]["steps"][1]["fails_at_base"] = False
        self.assertEqual(len(self.problems(checked=checked)), 1)

    def test_a_run_without_evidence_fails(self):
        self.assertEqual(len(rust_switch.problems_of(None, None, None, None)), 5)


if __name__ == "__main__":
    unittest.main()
