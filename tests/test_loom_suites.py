import json
import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import loom_suites as ls

GOOD = {"BASE_SHA": "a" * 40, "HEAD_SHA": "b" * 40, "SIDE": "base"}


class LoomSuitesTests(unittest.TestCase):
    def test_the_inputs(self):
        self.assertEqual(ls.read_values(GOOD)["side"], "base")
        ls.read_values({**GOOD, "SIDE": ""}, side=False)
        for changes in ({"BASE_SHA": ""}, {"HEAD_SHA": "rust"}, {"HEAD_SHA": "a" * 40}, {"SIDE": ""}, {"SIDE": "red"}):
            with self.assertRaises(SystemExit, msg=changes):
                ls.read_values({**GOOD, **changes})

    def test_every_class_is_in_one_group_that_fits(self):
        names = {f"{group}Tests.test{number}" for group in "ABCDE" for number in range(10)}
        groups = ls.chunks("T", names, limit=350)
        self.assertGreater(len(groups), 1)
        self.assertEqual(sorted(group for part in groups for group in part), [f"{group}Tests" for group in "ABCDE"])
        for part in groups:
            self.assertLessEqual(sum(len(f"T.{name}") + 1 for name in names if name.split(".")[0] in part), 350)
        with self.assertRaises(SystemExit):
            ls.chunks("T", names, limit=20)

    def test_two_runs_are_compared_by_outcome(self):
        run = lambda passed, failed=(), not_run=(), code=0: {"exit": code, "passed": list(passed), "failed": list(failed), "skipped": [], "not_run": list(not_run)}
        self.assertEqual(ls.compared(run("ab"), run("ab"))["differ"], [])
        self.assertEqual(ls.compared(run("ab"), run("a", "b"))["differ"], ["b"])
        self.assertEqual(ls.compared(run("ab"), run("a", not_run="b"))["differ"], ["b"])
        self.assertEqual(ls.compared(run("ab"), run("ab", code=1))["differ"], ["exit codes 0 and 1"])

    ROWS = [("motion", "lib", "loom_motion", "loom_motion-1a"), ("motion", "test", "recorded", "recorded-2b"), ("charts", "test", "recorded", "recorded-3c"), ("motion", "bin", "recorded", "recorded-5e")]

    def programs(self):
        artifact = lambda package, kind, target, file: json.dumps({"reason": "compiler-artifact", "package_id": f"path+file:///w/source/rust/{package}#loom-{package}@0.1.0", "target": {"kind": [kind], "name": target}, "profile": {"test": True}, "executable": f"/w/rust-target/debug/deps/{file}"})
        return ls.executables("\n".join([*(artifact(*row) for row in self.ROWS), "warning: x", json.dumps({"reason": "build-finished", "success": True})]))

    def test_rust_tests_have_the_name_of_their_package(self):
        programs = self.programs()
        self.assertEqual(sorted(programs.values()), ["charts/test/recorded", "motion/bin/recorded", "motion/lib/loom_motion", "motion/test/recorded"])
        log = ("     Running unittests src/lib.rs (/w/rust-target/debug/deps/loom_motion-1a)\n\nrunning 3 tests\ntest a::one ... ok\ntest a::two - should panic ... ok\ntest a::slow ... ignored, takes long\n\ntest result: ok. 2 passed; 0 failed; 1 ignored; 0 measured; 0 filtered out\n"
               "     Running tests/recorded/main.rs (/w/rust-target/debug/deps/recorded-2b)\n\nrunning 1 test\ntest same ... FAILED\n\nfailures:\n\ntest result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured\n"
               "     Running tests/recorded.rs (/w/rust-target/debug/deps/recorded-3c)\n\nrunning 1 test\ntest same ... ok\n\ntest result: ok. 1 passed; 0 failed; 0 ignored; 0 measured\n   Doc-tests loom_motion\n\nrunning 1 test\ntest motion/src/lib.rs - f (line 3) ... ok\n\ntest result: ok. 1 passed; 0 failed; 0 ignored; 0 measured\n"
               "     Running unittests src/main.rs (/w/rust-target/debug/deps/recorded-5e)\n\nrunning 0 tests\n\ntest result: ok. 0 passed; 0 failed; 0 ignored; 0 measured\n")
        result = ls.rust_result(log, programs, 101)
        self.assertEqual(result["passed"], ["charts/test/recorded same", "loom_motion/doc motion/src/lib.rs - f (line 3)", "motion/lib/loom_motion a::one", "motion/lib/loom_motion a::two"])
        self.assertEqual((result["failed"], result["skipped"], result["not_run"], result["does_not_add_up"]), (["motion/test/recorded same"], ["motion/lib/loom_motion a::slow"], [], []))
        more = "\nrunning 1 test\ntest motion/src/lib.rs - g (line 9) ... ok\n\ntest result: ok. 1 passed; 0 failed; 0 ignored; 0 measured\n"
        two = log.replace("     Running unittests src/main.rs", more + "     Running unittests src/main.rs")
        self.assertEqual(ls.rust_result(two, programs, 101)["does_not_add_up"], [])
        self.assertIn("2 blocks begun and 1 ended", ls.rust_result(two.replace(more, more.split("test result")[0]), programs, 101)["does_not_add_up"][0])
        # A program that died in the middle, and one that never started.
        torn = ls.rust_result(log.split("test a::two")[0], programs, 101)
        self.assertEqual(torn["does_not_add_up"], ["motion/lib/loom_motion: 3 announced, 1 read, 1 blocks begun and 0 ended, with []", "cargo exited 101 and 0 tests failed"])
        # Every test was printed, and then the program died.
        ended = ls.rust_result(log.replace("test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured\n   Doc", "   Doc"), programs, 101)
        self.assertEqual(ended["does_not_add_up"], ["charts/test/recorded: 1 announced, 1 read, 1 blocks begun and 0 ended, with []"])
        for code in (0, 1, 124, -9):
            self.assertEqual(ls.rust_result(log, programs, code)["does_not_add_up"], [f"cargo exited {code} and 1 tests failed"])
        self.assertEqual(torn["not_run"], ["charts/test/recorded did not start", "motion/bin/recorded did not start", "motion/test/recorded did not start"])
        with self.assertRaises(SystemExit):
            ls.rust_result(log.replace("recorded-3c", "other-4d"), programs, 0)

    def test_the_table_names_what_is_missing(self):
        run = lambda *passed: {"exit": 0, "passed": list(passed), "failed": [], "skipped": [], "not_run": []}
        part = lambda *tests, **more: {"finished": True, "errors": [], "free_gb": 9.5, "steps": {"library": {"seconds": 60}, "build": {"seconds": 120}, "T-1-1": {"seconds": 30}, "T-1-2": {"seconds": 30}}, "results": {"T-1": ls.compared(run(*tests), run(*tests))}, **more}
        with tempfile.TemporaryDirectory() as folder:
            for name, data in (("swift-linux-base", part("A.one", "A.two")), ("swift-linux-head", part("A.one", "A.new", without_tests=["EmptyTests"])), ("rust-mac-base", part("A.one", errors=[{"text": "no last line"}], results={"T-1": ls.compared(run("A.one", "A.two"), run("A.one"))})), ("swift-mac-base", part(results={"T-1": ls.compared(run("A.one", "A.two"), run("A.one"))})), ("rust-mac-head", part("A.one", "A.two")), ("rust-linux-base", part(finished=False, errors=[{"text": "the tests do not build"}]))):
                place = pathlib.Path(folder) / f"part-{name}"
                place.mkdir()
                (place / "x.json").write_text(json.dumps(data))
            text = ls.table(pathlib.Path(folder), ls.JOBS)
        for words in ("| swift-linux-base | yes | 3.0 | 1.0 | 2 |", "| rust-linux-base | no |", "| rust-linux-head | no result |", "| rust-mac-base | with errors | 3.0 | 1.0 | ? | ? | ? | ? | ? |", "rust-mac: the sides are not compared", "swift-linux-head, in the manifest and without any test: EmptyTests", "rust-linux-base: the tests do not build", "swift-linux, only on the base: 1, T A.two", "swift-linux, only on the head: 1, T A.new"):
            self.assertIn(words, text)
        self.assertNotIn("rust-mac, only on", text)
        self.assertIn("swift-mac-base, runs differ: A.two", text)
        self.assertNotIn("rust-mac-base, runs differ", text)


if __name__ == "__main__":
    unittest.main()
