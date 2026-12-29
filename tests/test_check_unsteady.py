import collections
import json
import os
import pathlib
import re
import sys
import tempfile
import types
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import check_package as cp
import check_unsteady as cu

GOOD = {"BASE_SHA": "a" * 40, "HEAD_SHA": "b" * 40, "PACKAGE": "Demo", "CLASSES": "DemoTests.A DemoTests.B", "SYSTEM": "mac"}


def said(*rows):
    return "".join(f"Test Case '-[DemoTests.{name.replace('.', ' ')}]' started.\n" + (f"Test Case '-[DemoTests.{name.replace('.', ' ')}]' {word} ({spent} seconds).\n" if word else "") for name, word, spent in rows)


class UnsteadyTests(unittest.TestCase):
    def test_the_inputs(self):
        self.assertEqual(cu.read_values(GOOD)["classes"], GOOD["CLASSES"])
        # A control has the same commit on both sides.
        cu.read_values({**GOOD, "HEAD_SHA": "a" * 40, "SYSTEM": "linux"})
        for changes in ({"BASE_SHA": "loom"}, {"HEAD_SHA": ""}, {"PACKAGE": "../x"}, {"SYSTEM": "windows"}, {"SYSTEM": ""}, {"CLASSES": ""}, {"CLASSES": "A"}, {"CLASSES": "T.B T.A"}, {"CLASSES": "T.A T.A"}, {"CLASSES": "T.A  T.B"}, {"CLASSES": "T.A/testOne"}):
            with self.assertRaises(SystemExit, msg=changes):
                cu.read_values({**GOOD, **changes})
        for shard in ("", "0", str(cu.SHARDS + 1), "x"):
            with self.assertRaises(SystemExit, msg=shard):
                cu.read_shard({"SHARD": shard})

    def test_no_side_has_the_better_place(self):
        for shard in range(1, cu.SHARDS + 1):
            plan = cu.schedule(["T.A", "T.B"], shard)
            self.assertEqual(set(collections.Counter((name, side, place) for _, name, side, place in plan).values()), {cu.PAIRS // 2})
            self.assertEqual(len(plan), cu.PAIRS * 4)
            for first, second in zip(plan[::2], plan[1::2]):
                self.assertEqual((first[:2], first[3], second[3], {first[2], second[2]}), (second[:2], 1, 2, {"base", "head"}))
        self.assertNotEqual(cu.schedule(["T.A"], 1)[0], cu.schedule(["T.A"], 2)[0])

    def test_the_workflow_starts_every_part(self):
        text = (pathlib.Path(cu.__file__).parent / ".github/workflows/check-unsteady.yml").read_text()
        self.assertEqual(re.findall(r"shard: \[(.*)\]", text), [", ".join(map(str, range(1, cu.SHARDS + 1)))] * 2)

    def test_one_pass(self):
        row = cu.read_pass({"A.one", "A.two"}, said(("A.one", "passed", "0.609"), ("A.two", "failed", "1.250")) + "x.swift:4: error: -[DemoTests.A two] : late\n", 1, 2.5)
        self.assertEqual((row["tests"], row["not_run"], row["exit"], row["seconds"], len(row["said"])), ({"A.one": ["passed", 0.609], "A.two": ["failed", 1.25]}, [], 1, 2.5, 1))
        # A test that took the process down has no time, and those behind it did not run.
        row = cu.read_pass({"A.one", "A.two"}, said(("A.one", "", "")), -11, 1)
        self.assertEqual((row["tests"], row["not_run"]), ({"A.one": ["failed", None]}, ["A.two"]))
        self.assertIn(cp.check.PROCESS, cu.read_pass({"A.one"}, said(("A.one", "passed", "0.1")), 1, 1)["tests"])
        linux = cu.read_pass({"A.one"}, "Test Case 'A.one' started at 2026\nTest Case 'A.one' passed (0.61 seconds)\n", 0, 1)
        self.assertEqual(linux["tests"], {"A.one": ["passed", 0.61]})

    def test_both_sides_are_built_before_the_first_pass_and_all_passes_are_kept(self):
        with tempfile.TemporaryDirectory() as box:
            self.addCleanup(os.chdir, os.getcwd())
            os.chdir(box)
            out, steps, values = pathlib.Path(box), [], {**cu.read_values(GOOD), "breakage": ""}
            part = cp.Part("mac", values, out)

            def built(part, values, label, out):
                steps.append(label)
                with cu.in_place(label):
                    pathlib.Path("side/name").write_text(label)
                return {name: ([label, name], {}, out, {f"{name[-1]}.one"}) for name in values["classes"].split()}

            def timed(command, log, seconds, **options):
                self.assertEqual((pathlib.Path("side/name").read_text(), pathlib.Path(f"kept-{command[0]}").exists()), (command[0], False))
                steps.append(tuple(command))
                log.write_text(said((f"{command[1][-1]}.one", "failed" if command[0] == "head" else "passed", "0.5")))
                return int(command[0] == "head")

            with mock.patch.object(cu, "built_side", built), mock.patch.object(cp, "timed", timed), mock.patch.object(cu.time, "sleep", lambda seconds: steps.append(seconds)), mock.patch.object(cu.check, "run", lambda *_, **__: types.SimpleNamespace(stdout="Swift 6\n")):
                cu.measure(part, values, 2, out)
            part.write()
            self.assertEqual(steps[:3], ["base", "head", cu.SETTLE_SECONDS])
            passes = json.loads((out / "mac.json").read_text())["passes"]
            self.assertEqual([(row["round"], row["class"], row["side"], row["position"]) for row in passes], cu.schedule(["DemoTests.A", "DemoTests.B"], 2))
            self.assertEqual({(row["side"], row["exit"], *row["tests"][f"{row['class'][-1]}.one"]) for row in passes}, {("base", 0, "passed", 0.5), ("head", 1, "failed", 0.5)})

    def test_each_side_has_a_checkout_of_its_own_at_the_same_path(self):
        with tempfile.TemporaryDirectory() as box:
            self.addCleanup(os.chdir, os.getcwd())
            os.chdir(box)
            out, seen = pathlib.Path(box, "out").resolve(), []
            out.mkdir()
            values = {**cu.read_values({**GOOD, "SYSTEM": "linux"}), "breakage": ""}
            part = types.SimpleNamespace(data={"built": {}})

            def prepare(said, tree):
                return lambda label: seen.append((label, tree.root.parent.name, sorted(path.name for path in out.parent.glob("kept-*")), pathlib.Path("artifact").resolve().parent == out.parent)) or ((), None)

            def suite(tree, label, flags, environment, scratch):
                self.assertEqual(scratch, "build")
                (out / f"{label}-build.log").write_text("")
                return {"build_exit": 0}, ["--place"], self.targets

            for self.targets, error in (({"DemoTests": {"xctest": {"A.one", "B.one", "AB.one"}}}, None), ({"DemoTests": {"xctest": {"A.one"}}}, "no tests of XCTest in DemoTests.B"), ({}, "no tests of XCTest")):
                with mock.patch.object(cu.cs, "linux_prepare", prepare), mock.patch.object(cp, "build_suite", suite), mock.patch.object(cu, "xctest_on_linux", lambda place, environment, selection: ([selection], environment)):
                    if error:
                        with self.assertRaisesRegex(SystemExit, error):
                            cu.built_side(part, values, "base", out)
                        continue
                    calls = {label: cu.built_side(part, values, label, out) for label in cu.SIDES}
            self.assertEqual(seen[:2], [("base", "side", [], True), ("head", "side", ["kept-base"], True)])
            self.assertEqual(calls["head"]["DemoTests.A"][3], {"A.one"})
            self.assertEqual(part.data["built"]["base"]["tests"], {"DemoTests.A": ["A.one"], "DemoTests.B": ["B.one"]})


if __name__ == "__main__":
    unittest.main()
