import pathlib
import re
import sys
import tempfile
import time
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
        self.assertGreater(len(found), 2)
        self.assertEqual(sorted(line for part in found for line in part), sorted(lines))
        self.assertLess(max(sum(len(line) + 1 for line in part) for part in found), 100_000)
        self.assertTrue(all(len({line.split(".")[0] for line in part}) == 1 for part in found))
        self.assertEqual(compare.chunks(compare.picked(listing, r"BTests\.")), [["BTests.One/testA"]])
        self.assertEqual(compare.chunks(compare.picked(listing, r"CTests\.")), [])

    def suite(self, lines, behave):
        """Tree.test on a package whose tests do what `behave(line, attempt)` says. A crash or a hang ends the process."""
        self.patterns, attempts = [], {}

        def play(command, seconds, stdout=None, **options):
            self.patterns.append(command[-1])
            code = 0
            for line in lines:
                if not re.search(command[-1], line):
                    continue
                attempts[line] = attempts.get(line, 0) + 1
                name, word = compare.reported(line), behave(line, attempts[line])
                if not word:
                    continue
                stdout.write(f"Test Case '{name}' started\n")
                if word in ("crash", "hang"):
                    stdout.write("a.swift:1: Fatal error: Index out of range\n" if word == "crash" else "")
                    code = 1 if word == "crash" else compare.TIMED_OUT
                    break
                stdout.write(f"Test Case '{name}' {word}\n")
                code = code or int(word == "failed")
            stdout.flush()
            return code

        with tempfile.TemporaryDirectory() as box:
            box = pathlib.Path(box)
            tree = compare.Tree(box, box, "gistrec/Loom", ".", "")
            with mock.patch.object(compare, "limited", play), mock.patch.object(compare.subprocess, "run", lambda *a, **o: mock.Mock(returncode=0)), \
                    mock.patch.object(compare.check, "run", lambda *a, **o: mock.Mock(stdout="\n".join(lines) + "\n")):
                return tree.test("base")

    def test_the_rest_runs_after_a_test_that_crashes_or_hangs(self):
        lines = ["ATests.One/testA", "ATests.One/testB", "ATests.One/testC", "ATests.Two/testD", "ATests.Two/testE", "BTests.Three/testF"]
        for word, reason in (("crash", "Index out of range"), ("hang", "ran longer than")):
            found = self.suite(lines, lambda line, attempt: word if line[-1] in "BE" else "passed")
            self.assertEqual((found["passed"], found["failed"], found["not_run"], found["unsteady"]), (["One.testA", "One.testC", "Three.testF", "Two.testD"], ["One.testB", "Two.testE"], [], []))
            self.assertEqual(sorted(found["crashed"]), ["One.testB", "Two.testE"])
            self.assertTrue(all(reason in words for words in found["crashed"].values()), found["crashed"])

    def checkout(self, box, packages, links=("submodules/engine",)):
        """A tree with these packages. Each names others by path."""
        root = pathlib.Path(box).resolve()
        for name, needs in packages.items():
            (root / name).mkdir(parents=True)
            (root / name / "Package.swift").write_text("\n".join(needs))
        (root / "submodules/engine").mkdir(parents=True, exist_ok=True)
        tree = compare.Tree(root, root, "gistrec/telegram-macos", ".", "Money")
        tree.git = lambda *arguments: "".join(f"160000 commit {'0' * 40}\t{link}\n" for link in links)
        tree.package_command = lambda folder, *arguments, **options: {"dependencies": [{"fileSystem": [{"path": str(folder / need)}]} for need in (folder / "Package.swift").read_text().split()] + [{"sourceControl": [{}]}]}
        return tree

    def test_only_a_submodule_that_is_not_here_makes_a_package_unreachable(self):
        engine = "../../submodules/engine/Core"
        for packages, links, wanted in (
                ({"packages/Money": ["../Words"], "packages/Words": [engine, "../Money"]}, ("submodules/engine",), ["submodules/engine/Core"]),
                ({"packages/Money": ["../Words"], "packages/Words": []}, ("submodules/engine",), []),
                ({"packages/Money": [engine], "submodules/engine/Core": []}, ("submodules/engine",), []),
                ({"packages/Money": [engine], "submodules/engine/Other": []}, ("submodules/engine",), []),
                ({"packages/Money": [engine]}, (), []),
                ({"packages/Money": ["../Gone"]}, ("submodules/engine",), []),
                ({"packages/Money": ["../Gone", engine]}, ("submodules/engine",), []),
                ({"packages/Money": ["../../../outside"]}, ("submodules/engine",), [])):
            with tempfile.TemporaryDirectory() as box:
                self.assertEqual(self.checkout(box, packages, links).unreachable(), wanted, packages)

    def test_the_portable_build_is_chosen_only_when_every_commit_needs_it(self):
        for found, wanted in (({"a": ["x"], "b": ["x"], "c": ["x"]}, {"missing": ["x"], "sources": {}}), ({"a": [], "b": [], "c": []}, None), ({"a": [], "b": ["x"], "c": []}, SystemExit),
                              ({"a": ["x"], "b": ["x"], "c": []}, SystemExit), ({"a": ["x"], "b": ["x", "y"], "c": ["x"]}, SystemExit)):
            tree, places = compare.Tree(pathlib.Path(), pathlib.Path(), "gistrec/telegram-macos", ".", "Money"), []
            tree.checkout, tree.unreachable = places.append, lambda: found[places[-1]]
            if wanted is SystemExit:
                self.assertRaises(SystemExit, tree.choose_portable, ["a", "b", "c"])
                self.assertFalse(tree.portable)
            else:
                self.assertEqual((tree.choose_portable(["a", "b", "c"]), tree.portable), (wanted, wanted is not None))

    def test_the_environment_of_the_runner_does_not_choose_the_manifest(self):
        tree, seen = compare.Tree(pathlib.Path(), pathlib.Path(), "gistrec/telegram-macos", ".", "Money"), []
        with mock.patch.dict(compare.os.environ, {"LOOM_PORTABLE": "1", "TELEGRAM_ENGINE": "/engine"}), \
                mock.patch.object(compare.check, "run", lambda *a, env=None, **o: seen.append((env.get("LOOM_PORTABLE"), env.get("TELEGRAM_ENGINE"))) or mock.Mock(stdout='{"targets": [{"path": "Sources/Money", "sources": ["B.swift", "A.swift"]}]}')):
            tree.package_command("packages/Money", "dump-package")
            self.assertEqual(tree.portable_sources(), ["packages/Money/Sources/Money/A.swift", "packages/Money/Sources/Money/B.swift"])
        self.assertEqual(seen, [(None, None), ("1", None)])

    def test_a_test_that_never_reports_is_named(self):
        found = self.suite(["ATests.One/testA", "ATests.One/testB"], lambda line, attempt: "passed" if line.endswith("A") else "")
        self.assertEqual((found["passed"], found["failed"], found["not_run"], found["crashed"]), (["One.testA"], [], ["One.testB"], {}))

    def test_an_ordinary_failure_blames_no_other_test_for_a_crash(self):
        found = self.suite(["ATests.One/testA", "ATests.One/testB", "ATests.One/testC"], lambda line, attempt: {"A": "failed", "B": "", "C": "passed"}[line[-1]])
        self.assertEqual((found["failed"], found["not_run"], found["unsteady"], found["crashed"]), (["One.testA"], ["One.testB"], [], {}))

    def test_a_process_that_dies_without_a_failed_test_is_no_success(self):
        with mock.patch.object(compare, "chunks", lambda lines: [lines]):
            _, _, died = compare.settle(["ATests.One/testA"], lambda pattern, seconds: (1, "Test Case 'One.testA' started\nTest Case 'One.testA' passed\n"))
        self.assertTrue(died)

    def test_a_failed_test_has_to_pass_every_repeat(self):
        lines = ["ATests.One/testA", "ATests.One/testB"]
        for first in ("failed", "crash"):
            for repeats, steady in ((("passed",) * 3, True), (("passed", "failed", "passed"), False), (("failed",) * 3, False), (("passed", "passed", "skipped"), False), (("passed", "crash", "passed"), False)):
                words = (first, *repeats)
                found = self.suite(lines, lambda line, attempt: "passed" if line.endswith("B") else words[attempt - 1])
                self.assertEqual((found["unsteady"], found["failed"]), (["One.testA"], []) if steady else ([], ["One.testA"]), words)
                self.assertEqual(found["passed"], ["One.testA", "One.testB"] if steady else ["One.testB"])
                self.assertEqual(self.patterns[-1], r"^(ATests\.One/testA)(/|$)")

    def test_the_names_of_all_tests_on_one_line_are_searched_quickly(self):
        text = "error: Process 'xctest " + "ATests.One/testA," * 20_000 + "' exited with unexpected signal code 5\na.swift:1: Fatal error: Boom\n"
        began = time.monotonic()
        self.assertEqual(compare.last_words(text, 1, 0), "a.swift:1: Fatal error: Boom")
        self.assertLess(time.monotonic() - began, 5)

    def test_a_command_that_takes_too_long_is_stopped(self):
        self.assertEqual(compare.limited([sys.executable, "-c", "raise SystemExit(3)"], 20), 3)
        self.assertEqual(compare.limited([sys.executable, "-c", "import time; time.sleep(60)"], 0.5, stderr=compare.subprocess.DEVNULL), compare.TIMED_OUT)


if __name__ == "__main__":
    unittest.main()
