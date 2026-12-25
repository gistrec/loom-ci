import json
import os
import pathlib
import subprocess
import sys
import tempfile
import types
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import check_package as cp
import check_suites as cs

GOOD = {"BASE_SHA": "a" * 40, "HEAD_SHA": "b" * 40, "RED_SHA": "", "MUTANT_SHA": "", "PACKAGE": "Demo", "MAC": "false"}
ERROR = "/x/source/packages/Demo/Tests/A.swift:3:8: error: cannot find 'fade' in scope"


class ValueTests(unittest.TestCase):
    def test_the_inputs(self):
        for changes, expected in (({}, ["base", "head"]), ({"MAC": "true"}, ["base", "head"]), ({"RED_SHA": "c" * 40}, ["red"]), ({"MUTANT_SHA": "d" * 40}, ["mutant"]), ({"RED_SHA": "c" * 40, "MUTANT_SHA": "d" * 40}, ["red", "mutant"])):
            self.assertEqual(cs.sides(cs.read_values({**GOOD, **changes})), expected)
        for changes in ({"BASE_SHA": ""}, {"HEAD_SHA": "b" * 39}, {"HEAD_SHA": "a" * 40}, {"RED_SHA": "main"}, {"RED_SHA": "b" * 40}, {"RED_SHA": "c" * 40, "MUTANT_SHA": "c" * 40}, {"PACKAGE": "../x"}, {"PACKAGE": ""}, {"MAC": ""}, {"MAC": "true", "RED_SHA": "c" * 40},
                        {"MAC": "true", "MUTANT_SHA": "c" * 40}):
            with self.assertRaises(SystemExit, msg=changes):
                cs.read_values({**GOOD, **changes})


class BuildTests(unittest.TestCase):
    def test_only_an_error_in_the_code_is_a_result(self):
        cs.known_failure({"build_exit": 0}, "")
        cs.known_failure({"build_exit": 1, "build_errors": [ERROR]}, ERROR)
        for suite, log in (({"build_exit": 1, "build_errors": []}, ""), ({"build_exit": 1, "build_errors": ["error: fatalError"]}, ""), ({"build_exit": 1, "build_errors": [ERROR]}, ERROR + "\nerror: No space left on device"),
                           ({"build_exit": cp.TIMED_OUT, "build_errors": [ERROR]}, ERROR)):
            with self.assertRaises(SystemExit, msg=suite):
                cs.known_failure(suite, log)


class RunTests(unittest.TestCase):
    def setUp(self):
        box = tempfile.TemporaryDirectory()
        self.addCleanup(box.cleanup)
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(box.name)
        self.out = pathlib.Path(box.name, "out")
        self.out.mkdir()

    def git(self, *arguments):
        return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", *arguments], cwd="source", check=True, capture_output=True, text=True).stdout.strip()

    def test_red_and_mutant_lie_right_on_the_head(self):
        pathlib.Path("source").mkdir()
        self.git("init", "-q")
        commit = lambda text: (self.git("commit", "-q", "--allow-empty", "-m", text), self.git("rev-parse", "HEAD"))[1]
        base, head, red = commit("base"), commit("head"), commit("red")
        late = commit("late")
        for name, sha, good in (("red", red, True), ("mutant", red, True), ("red", late, False), ("mutant", base, False)):
            tree = cs.Tree({"base": base, "head": head, "red": "", "mutant": "", "package": "Demo", name: sha}, self.out)
            fetched = []
            real = tree.git
            tree.git = lambda *arguments, **more: fetched.append(arguments[-1]) if arguments[0] == "fetch" else real(*arguments, **more)
            with mock.patch.object(cp.Tree, "clone", lambda self: {"landed": False}):
                if good:
                    self.assertEqual(tree.clone(), {"landed": False})
                else:
                    with self.assertRaises(SystemExit):
                        tree.clone()
            self.assertEqual(fetched, [sha])

    def test_every_side_runs_and_is_kept(self):
        values = cs.read_values({**GOOD, "RED_SHA": "c" * 40, "MUTANT_SHA": "d" * 40})
        tree, part, asked = types.SimpleNamespace(values=values, out=self.out), cp.Part("linux", values, self.out), []

        def suite(tree, label, flags, environment, repeat):
            asked.append((label, flags, environment, repeat))
            (self.out / f"{label}-build.log").write_text(ERROR if label == "red" else "")
            pathlib.Path(f"build-{label}").mkdir()
            return {"build_exit": 1, "build_errors": [ERROR], "targets": {}} if label == "red" else {"build_exit": 0, "targets": {}}

        with mock.patch.object(cp, "run_suite", suite), mock.patch.object(cs.check, "run", lambda *a, **k: types.SimpleNamespace(stdout="Swift 6\n")):
            cs.run_sides(part, tree, lambda label: ((label,), {}))
        self.assertEqual(asked, [("red", ("red",), {}, True), ("mutant", ("mutant",), {}, True)])
        kept = json.loads((self.out / "linux.json").read_text())
        self.assertEqual([suite["build_exit"] for suite in kept["sides"].values()], [1, 0])
        self.assertFalse(pathlib.Path("build-red").exists())


if __name__ == "__main__":
    unittest.main()
