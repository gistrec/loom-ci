import itertools
import hashlib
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

GOOD = {"BASE_SHA": "a" * 40, "HEAD_SHA": "b" * 40, "RED_SHA": "", "MUTANT_SHA": "", "PACKAGE": "Demo", "MAC": "false", "LINUX": "true"}
ERROR = "/x/source/packages/Demo/Tests/A.swift:3:8: error: cannot find 'fade' in scope"


class ValueTests(unittest.TestCase):
    def test_the_inputs(self):
        for changes, expected in (({}, ["base", "head"]), ({"MAC": "true"}, ["base", "head"]), ({"MAC": "true", "LINUX": "false"}, ["base", "head"]), ({"RED_SHA": "c" * 40}, ["head", "red"]), ({"MUTANT_SHA": "d" * 40}, ["head", "mutant"]), ({"RED_SHA": "c" * 40, "MUTANT_SHA": "d" * 40}, ["head", "red", "mutant"])):
            self.assertEqual(cs.sides(cs.read_values({**GOOD, **changes})), expected)
        for changes in ({"BASE_SHA": ""}, {"HEAD_SHA": "b" * 39}, {"HEAD_SHA": "a" * 40}, {"RED_SHA": "main"}, {"RED_SHA": "b" * 40}, {"RED_SHA": "c" * 40, "MUTANT_SHA": "c" * 40}, {"PACKAGE": "../x"}, {"PACKAGE": ""}, {"MAC": ""}, {"MAC": "true", "RED_SHA": "c" * 40},
                        {"MAC": "true", "MUTANT_SHA": "c" * 40}, {"LINUX": ""}, {"LINUX": "no"}, {"LINUX": "false"}, {"LINUX": "false", "RED_SHA": "c" * 40}, {"LINUX": "false", "MUTANT_SHA": "c" * 40},
                        {"LINUX": "false", "MAC": "true", "RED_SHA": "c" * 40}, {"LINUX": "false", "MAC": "true", "MUTANT_SHA": "c" * 40}):
            with self.assertRaises(SystemExit, msg=changes):
                cs.read_values({**GOOD, **changes})


class BuildTests(unittest.TestCase):
    def test_only_an_error_in_the_code_is_a_result(self):
        cs.known_failure({"build_exit": 0}, "", "base")
        cs.known_failure({"build_exit": 1, "build_errors": [ERROR]}, ERROR, "base")
        for suite, log in (({"build_exit": 1, "build_errors": []}, ""), ({"build_exit": 1, "build_errors": ["error: fatalError"]}, ""), ({"build_exit": 1, "build_errors": [ERROR]}, ERROR + "\nerror: No space left on device")):
            with self.assertRaisesRegex(SystemExit, "no line of the code is to blame", msg=suite):
                cs.known_failure(suite, log, "base")

    def test_a_build_that_ran_out_of_time_says_so(self):
        for log, words in ((ERROR + "\n[7/9] Compiling A B.swift\n", r"the build of the head timed out after \d+ s, its log ends with: \[7/9\] Compiling A B.swift$"), ("", "ends with: nothing")):
            with self.assertRaisesRegex(SystemExit, words):
                cs.known_failure({"build_exit": cp.TIMED_OUT, "build_errors": [ERROR]}, log, "head")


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
            return {"build_exit": 1, "build_errors": [ERROR], "targets": {}} if label == "red" else {"build_exit": 0, "targets": {"T": {"failed": [], "not_run": []}}}

        with mock.patch.object(cp, "run_suite", suite), mock.patch.object(cs.check, "run", lambda *a, **k: types.SimpleNamespace(stdout="Swift 6\n")):
            cs.run_sides(part, tree, lambda label: ((label,), {}))
        self.assertEqual(asked, [(side, (side,), {}, True) for side in ("head", "red", "mutant")])
        kept = json.loads((self.out / "linux.json").read_text())
        self.assertEqual([suite["build_exit"] for suite in kept["sides"].values()], [0, 1, 0])
        self.assertEqual(kept["sides"]["mutant"]["targets"]["T"]["failed_twice"], [])
        self.assertFalse(pathlib.Path("build-red").exists())

    def test_a_test_failed_twice_only_when_both_runs_say_so(self):
        first, again = self.out / "first.log", self.out / "again.log"
        line = lambda name, word: f"Test Case '{name}' started at 2026\n" + (f"Test Case '{name}' {word} (0.1 seconds)\n" if word else "")
        first.write_text(line("T.a", "failed") + line("T.b", "failed") + line("T.c", "failed") + line("T.d", "failed") + line("T.e", ""))
        again.write_text(line("T.a", "failed") + line("T.b", "passed") + line("T.e", "failed") + line("T.c", ""))
        self.assertEqual(cs.failed_twice({"failed": ["T.a", "T.b", "T.c", "T.d", "T.e"], "exits": [1, 1]}, first, again), ["T.a"])
        first.write_text("Test Case '-[DemoTests.T a]' failed (0.1 seconds).\n")
        self.assertEqual(cs.failed_twice({"failed": ["T.a"], "exits": [1, 1]}, first, again), ["T.a"])
        self.assertEqual(cs.failed_twice({"failed": []}, self.out / "none.log", self.out / "none.log"), [])

    def test_a_line_that_swiftpm_cut_in_two_is_read_whole(self):
        # From run 51844661094: SwiftPM wrote its warning before the word that says how the test ended.
        warning = "warning: '--build-system native' has been deprecated and will be removed in a future release; please report an issue at https://github.com/swiftlang/swift-package-manager/issues if you are unable to adopt the default build system.\n"
        name, owner = "testCommandsAndLinksShowTheTextThatRunsThem", "StudioStageLayoutTests"
        died = f"error: Process '/usr/bin/xctest -XCTest T.{owner}/{name},T.B/testB /w/T.xctest' exited with unexpected signal code 11\n"
        case = f"Test Case '-[AssistantStudioTests.{owner} {name}]' "
        listed = {"xctest": {f"{owner}.{name}"}, "swift_testing": 0}
        real = f"{case}started.\n{case}{warning}passed (0.000 seconds).\n"
        self.assertEqual(cp.target_result(listed, real, 0)["passed"], [f"{owner}.{name}"])
        first, again = self.out / "first.log", self.out / "again.log"
        for word in ("passed", "failed", "skipped"):
            whole = f"{case}started.\n{case}{word} (0.000 seconds).\n"
            expected = cp.target_result(listed, whole, 1)
            self.assertEqual(expected[word], [f"{owner}.{name}"])
            for sentence, place in itertools.product((warning, died), range(len(whole) + 1)):
                cut = whole[:place] + sentence + whole[place:]
                self.assertEqual(cp.target_result(listed, cut, 1), expected, cut)
                first.write_text(cut)
                again.write_text(whole)
                self.assertEqual(cs.failed_twice({"failed": [f"{owner}.{name}"], "exits": [1, 1]}, first, again), expected["failed"] if word == "failed" else [])
        for other in ("warning: something else\n", died.replace("unexpected", "another"), died.rstrip("\n"), warning.replace("future", "later"), warning.rstrip("\n"), warning[:40] + "\n"):
            result = cp.target_result(listed, f"{case}started.\n{case}{other}passed (0.000 seconds).\n", 0)
            self.assertEqual((result["passed"], result["failed"]), ([], [f"{owner}.{name}"]), other)
        lost = cp.target_result(listed, f"{case[:-3]}{warning}passed (0.000 seconds).\n", 0)
        self.assertEqual((lost["passed"], lost["not_run"]), ([], [f"{owner}.{name}"]))

    def test_lost_classes_run_alone_on_every_system(self):
        for system, given in (("darwin", None), ("linux", {"KEY": "1"})):
            suite = {"build_exit": 0, "targets": {"T": {"passed": [], "failed": ["A.a"], "skipped": [], "not_run": ["B.b"], "exits": [1, 1]}, "U": {"passed": ["C.c"], "failed": [], "skipped": [], "not_run": []}}}
            tree, seen, part = types.SimpleNamespace(values=cs.read_values(GOOD), out=self.out), [], cp.Part("mac", cs.read_values(GOOD), self.out)
            for label in ("base", "head"):
                for name in ("build", "T", "T-again"):
                    (self.out / f"{label}-{name}.log").write_text("")
            with mock.patch.object(cs.sys, "platform", system), mock.patch.object(cp, "run_suite", lambda *_, **__: suite), mock.patch.object(cs, "failed_twice", lambda *_: []), mock.patch.object(cs, "crash_reports", lambda *_: None), \
                    mock.patch.object(cs.check, "run", lambda *_, **__: types.SimpleNamespace(stdout="Swift")), mock.patch.object(cs, "alone", lambda tree, label, name, result, flags, environment: seen.append((label, name, environment.get("KEY")))):
                cs.run_sides(part, tree, lambda label: ((), given))
            self.assertEqual(seen, [(label, "T", "1" if given else None) for label in ("base", "head")])

    def test_crash_reports_go_to_the_side_that_ran(self):
        folder = self.out / "reports"
        folder.mkdir()
        for name in ("xctest-1.ips", "Dock-1.ips"):
            (folder / name).write_text(name)
        cs.crash_reports(self.out, "base", folder)
        cs.crash_reports(self.out, "head", folder)
        self.assertEqual(sorted(path.name for path in self.out.glob("*.ips")), ["base-crash-xctest-1.ips"])
        self.assertTrue((folder / "Dock-1.ips").exists())

    def test_the_mac_gets_the_grammars_too(self):
        steps = []
        with mock.patch.object(cs.sys, "platform", "darwin"), mock.patch.object(cp, "prepare_mac", lambda tree, label: steps.append(label)), mock.patch.object(cs.native, "update", lambda root, paths: steps.append(paths)), mock.patch.object(cs.native, "build_flags", lambda root: ["-x"]), \
                mock.patch.object(cs, "xcode_scheme", lambda tree: None), mock.patch.object(cs, "run_sides", lambda part, tree, prepare: steps.append(prepare("base"))):
            cs.mac(cp.Part("mac", cs.read_values(GOOD), self.out), types.SimpleNamespace(root=self.out, clone=lambda: {}))
        self.assertEqual(steps, ["base", ["submodules/libprisma"], (["-x"], None)])

    def test_upstreams_script_is_used_when_both_sides_have_it(self):
        script = 'exec /bin/bash "$repo_root/scripts/xcodebuild-package-tests.sh" DemoTests "$@"\n'
        def tree(texts, schemes=("a", "b")):
            def git(*arguments, check_exit=True):
                commit = arguments[1][0]
                return texts.get(commit, "") if arguments[0] == "show" else "blob" if commit in schemes and arguments[2].endswith("/DemoTests.xcscheme") else ""
            return types.SimpleNamespace(values=cs.read_values(GOOD), git=git)
        self.assertEqual(cs.xcode_scheme(tree({"a": script, "b": script})), "DemoTests")
        # The last line of packages/StoriesUI/Tests/run-tests.sh at f6902cd7.
        copy = """exec xcodebuild test ${plugin_flags[@]+"${plugin_flags[@]}"} -workspace Telegram-Mac.xcworkspace -scheme DemoTests -destination 'platform=macOS,arch=arm64' "OTHER_LDFLAGS=\\$(inherited) ${flags[*]}" "$@"\n"""
        self.assertEqual(cs.xcode_scheme(tree({"a": copy, "b": script})), "DemoTests")
        self.assertIsNone(cs.xcode_scheme(tree({side: copy.replace("${flags[*]}", "-lother") for side in "ab"})))
        for texts, schemes in (({}, "ab"), ({"a": "swift test\n", "b": "swift test\n"}, "ab"), ({"a": script, "b": script}, ""), ({"a": script + "true\n", "b": script + "true\n"}, "ab")):
            self.assertIsNone(cs.xcode_scheme(tree(texts, schemes)))
        for texts in ({"a": script}, {"b": script}, {"a": script, "b": script.replace("DemoTests", "OtherTests")}):
            with self.assertRaisesRegex(SystemExit, "in different ways"):
                cs.xcode_scheme(tree(texts))

    # The two targets of packages/TelegramUtils that matter here, as `swift package dump-package` gives them.
    UTILS = {"targets": [{"name": "UITestSupport", "type": "regular", "path": "Tests/UITestSupport", "dependencies": [{"product": ["LoomUI", "Loom", None, None]}, {"product": ["PlatformMac", "PlatformMac", None, None]}]},
                         {"name": "TelegramUtils", "type": "regular", "dependencies": [{"byName": ["LoomAppKit", None]}]}]}

    def xcode(self, *answers, listed=("T/A/one()", "T/A/two()", "U/B/one()"), declared=("T", "U"), changed=()):
        """The suite of a package with two test targets. Each answer is the exit code and the log of one call of the script."""
        root, answers, calls, self.all_calls = self.out / "tree", iter(answers), [], []
        (root / cs.SCHEMES).mkdir(parents=True, exist_ok=True)
        (root / cs.SCHEMES / "S.xcscheme").write_text("<Scheme><Testables>\n<TestableReference/>\n</Testables></Scheme>")
        def timed(command, log, seconds, **options):
            calls.append(command)
            self.all_calls.append(command)
            code, text = next(answers)
            pathlib.Path(log).write_text(text)
            return code
        def run(command, **options):
            self.all_calls.append(command)
            own = lambda target: target if (root / cs.SCHEMES / f"{target}.xcscheme").exists() else "S"
            mine = [name for name in listed if own(name.split("/")[0]) == command[command.index("-scheme") + 1]]
            pathlib.Path(command[-1]).write_text(json.dumps({"errors": [], "values": [{"enabledTests": [{"identifier": name} for name in mine], "disabledTests": []}]}))
        with mock.patch.object(cp, "timed", timed), mock.patch.object(cs.check, "run", run), mock.patch.object(cp, "dumped", lambda folder, *_: self.UTILS if folder.name == "TelegramUtils" else {"targets": [{"type": "test", "name": name} for name in declared] + [{"type": "regular", "name": "K"}]}):
            suite = cs.xcode_suite(types.SimpleNamespace(root=root, out=self.out, package=root / "packages/Demo", values=cs.read_values(GOOD), git=lambda *arguments: "\0".join([*changed, "packages/Demo/Sources/Demo/A.swift", ""])), "head", "S")
        self.assertIsNone(next(answers, None))
        return suite, calls, (root / cs.SCHEMES / "S.xcscheme").read_text()

    @staticmethod
    def said(*rows, built=True):
        lines = "".join(f"Test Case '-[{name}]' started.\n" + (f"Test Case '-[{name}]' {word} (0.1 seconds).\n" if word else "boom\nRestarting after unexpected exit, crash, or test timeout\n") for name, word in rows)
        return f"compiling\n{cs.BUILT if built else '/w/source/packages/Demo/A.swift:3:8: error: no'}\n{lines}"

    def test_a_suite_that_xcode_runs(self):
        t, u = [("T.A one", "passed"), ("T.A two", "skipped")], [("U.B one", "passed")]
        suite, calls, scheme = self.xcode((0, self.said(*t)), (0, self.said(*u)))
        self.assertEqual((suite["build_exit"], suite["runner"], [call[-1] for call in calls]), (0, "xcodebuild", ["-only-testing:T", "-only-testing:U"]))
        self.assertEqual([suite["targets"][name][key] for name in "TU" for key in ("exit", "passed", "failed", "skipped", "not_run")], [0, ["A.one"], [], ["A.two"], [], 0, ["B.one"], [], [], []])
        self.assertEqual([scheme.count(f'BlueprintIdentifier = "{name}"') for name in "TUK"], [1, 1, 0])
        self.assertIn('ReferencedContainer = "container:packages/Demo"', scheme)
        # One target goes wrong twice, by a failure and by a crash.
        bad = [("T.A one", "failed"), ("T.A two", "")]
        suite, calls, _ = self.xcode((65, self.said(*bad)), (0, self.said(*u)), (65, self.said(*bad)))
        self.assertEqual([call[-1] for call in calls][2:], ["-only-testing:T"])
        self.assertEqual((suite["targets"]["T"]["failed"], suite["targets"]["T"]["exits"], suite["targets"]["U"]["exit"]), (["A.one", "A.two"], [65, 65], 0))
        self.assertEqual(cs.failed_twice(suite["targets"]["T"], self.out / "head-T.log", self.out / "head-T-again.log"), ["A.one"])
        # Once only.
        suite, _, _ = self.xcode((65, self.said(*bad)), (0, self.said(*u)), (0, self.said(("T.A one", "passed"), ("T.A two", "passed"))))
        self.assertEqual((suite["targets"]["T"]["failed"], suite["targets"]["T"]["unsteady"]), ([], ["A.one", "A.two"]))
        # A test that never came is not lost.
        suite, _, _ = self.xcode((0, self.said(*t)), (65, self.said()), (65, self.said()))
        self.assertEqual(suite["targets"]["U"]["not_run"], ["B.one"])

    def test_no_crash_gets_lost_when_xcode_goes_on(self):
        t, u = [("T.A one", "failed"), ("T.A two", "passed")], self.said(("U.B one", "passed"))
        # The process of U dies after its last test, beside a target with a failure of its own.
        suite, _, _ = self.xcode((65, self.said(*t)), (65, u), (65, self.said(*t)), (65, u))
        self.assertEqual((suite["targets"]["T"]["failed"], suite["targets"]["U"]["failed"]), (["A.one"], [cp.check.PROCESS]))
        # The same inside a target with such a failure.
        dead = self.said(*t) + cs.RESTART + " in Demo\n"
        suite, _, _ = self.xcode((65, dead), (0, u), (65, dead))
        self.assertEqual(suite["targets"]["T"]["failed"], [cp.check.PROCESS, "A.one"])
        # A test that dies, starts again and passes, at once or after others.
        for rows in ([("T.A one", ""), ("T.A one", "passed"), ("T.A two", "passed")], [("T.A one", ""), ("T.A two", "passed"), ("T.A one", "passed")]):
            suite, _, _ = self.xcode((0, self.said(*rows)), (0, u), (0, self.said(*rows)))
            self.assertEqual((suite["targets"]["T"]["passed"], suite["targets"]["T"]["failed"]), (["A.two"], ["A.one"]))

    def test_two_runs_that_go_wrong_in_different_places(self):
        good = "".join(f"Test Case '-[T.A {name}]' started.\nTest Case '-[T.A {name}]' passed (0.1 seconds).\n" for name in ("one", "two"))
        between = f"{cs.BUILT}\n{good}{cs.RESTART}\n"
        one = {"listed": ("T/A/one()", "T/A/two()"), "declared": ("T",)}
        for first in (self.said(("T.A one", "failed"), ("T.A two", "passed")), between):
            with self.assertRaisesRegex(SystemExit, "in different places.*, then A.two"):
                self.xcode((65, first), (65, self.said(("T.A one", "passed"), ("T.A two", ""))), **one)
        with self.assertRaisesRegex(SystemExit, "in different places"):
            self.xcode((65, between), (65, self.said(("T.A one", "passed"), ("T.A two", "failed"))), **one)
        # Two plain failures are two unsteady tests, and nothing is lost.
        suite, _, _ = self.xcode((65, self.said(("T.A one", "failed"), ("T.A two", "passed"))), (65, self.said(("T.A one", "passed"), ("T.A two", "failed"))), **one)
        self.assertEqual([suite["targets"]["T"][key] for key in ("passed", "failed", "not_run", "unsteady", "exits")], [["A.one", "A.two"], [], [], ["A.one", "A.two"], [65, 65]])
        self.assertTrue(suite["targets"]["T"]["apart"])
        suite, _, _ = self.xcode((65, self.said(("T.A one", "failed"), ("T.A two", "passed"))), (0, self.said(("T.A one", "passed"), ("T.A two", "passed"))), **one)
        self.assertNotIn("apart", suite["targets"]["T"])

    def test_a_target_with_its_own_scheme_runs_with_it(self):
        row = '<BuildableReference\n BlueprintIdentifier = "{}"\n BlueprintName = "{}"\n ReferencedContainer = "container:packages/{}">\n</BuildableReference>'
        place = self.out / "tree" / cs.SCHEMES
        place.mkdir(parents=True)
        (place / "U.xcscheme").write_text(f"<Testables>{row.format('U', 'U', 'Demo')}</Testables>")
        t, u = self.said(("T.A one", "passed"), ("T.A two", "passed")), self.said(("U.B one", "passed"))
        suite, calls, scheme = self.xcode((0, t), (0, u))
        self.assertEqual([(call[2], call[-1]) for call in calls], [("S", "-only-testing:T"), ("U", "-only-testing:U")])
        self.assertEqual([suite["targets"][name]["passed"] for name in "TU"], [["A.one", "A.two"], ["B.one"]])
        # A scheme is finished with its list and its second run before the next one builds.
        bad = self.said(("T.A one", "failed"), ("T.A two", "passed"))
        suite, calls, _ = self.xcode((65, bad), (65, bad), (0, u))
        self.assertEqual([call[call.index("-scheme") + 1] + " list" if "-enumerate-tests" in call else call[2] for call in self.all_calls], ["S", "S list", "S", "U", "U list"])
        # The second scheme does not build: nothing of the first one counts.
        suite, _, _ = self.xcode((0, t), (65, self.said(built=False)))
        self.assertEqual((suite["build_exit"], suite["targets"]), (65, {}))
        self.assertEqual([text.count(f'BlueprintIdentifier = "{name}"') for text in (scheme, (place / "U.xcscheme").read_text()) for name in "TU"], [1, 0, 0, 1])
        # The package's scheme has it, or the scheme with its name is about another package.
        (place / "S.xcscheme").write_text(row.format("U", "U", "Demo"))
        self.assertEqual(cs.by_scheme(self.out / "tree", "Demo", "S", ["T", "U"]), {"S": ["T", "U"]})
        (place / "S.xcscheme").write_text("")
        (place / "U.xcscheme").write_text(row.format("U", "U", "Other"))
        self.assertEqual(cs.by_scheme(self.out / "tree", "Demo", "S", ["T", "U"]), {"S": ["T", "U"]})

    def test_a_build_goes_on_after_an_import_that_nobody_declared(self):
        # From run 52033532848.
        place, manifest = "packages/TelegramUtils/Tests/UITestSupport/TestWindow.swift", "packages/TelegramUtils/Package.swift"
        stop = (f"error: Clang dependency scanning failure:  (in target 'UITestSupport' from project 'TelegramUtils')\n/w/source/{place}:2:8: error: Unable to resolve module dependency: 'LoomAppKit' (in target 'UITestSupport' from project 'TelegramUtils')\n"
                "** TEST BUILD FAILED **\n")
        good = (0, self.said(("T.A one", "passed"), ("T.A two", "passed")))
        one = {"listed": ("T/A/one()", "T/A/two()"), "declared": ("T",)}
        # The pass over the rest stops there too, or gets through, and then says nothing about the tests.
        for rest in ((65, stop), (0, self.said(("T.A one", "failed"), ("T.A two", "")))):
            suite, calls, _ = self.xcode((65, stop), rest, good, **one)
            self.assertEqual((suite["build_exit"], suite["went_on"], suite["targets"]["T"]["passed"], suite["targets"]["T"]["failed"]), (0, [[f"{place}: LoomAppKit"]], ["A.one", "A.two"], []))
            self.assertEqual(["-IDEBuildingContinueBuildingAfterErrors=YES" in call for call in calls], [False, True, False])
        self.assertEqual(len(self.xcode((65, stop), (65, stop), (65, stop), (65, stop), good, **one)[0]["went_on"]), 2)
        self.assertNotIn("went_on", self.xcode(good, **one)[0])
        with self.assertRaisesRegex(SystemExit, "stopped 3 times .*LoomAppKit"):
            self.xcode(*[(65, stop)] * 5, **one)
        # Ours to answer for: a side changes the file or its manifest, or there is another error, or no place at all.
        order = (manifest, "packages/Demo/Package.swift", "packages/Other/Package.swift", "packages/Loom/Package.resolved", "packages/Loom", "third-party/twidget", "A.xcodeproj/project.pbxproj", f"{cs.SCHEMES}/S.xcscheme", "submodules/telegram-ios", "scripts/a.sh")
        for changed, text in (([place], stop), *(([path], stop) for path in order), ([], stop + ERROR + "\n"), ([], stop.splitlines()[0]), ([], "")):
            suite, calls, _ = self.xcode((65, text), changed=changed, **one)
            self.assertEqual((suite["build_exit"], suite["targets"], len(calls)), (65, {}, 1))
        self.assertEqual(self.xcode((cp.TIMED_OUT, stop), **one)[0]["build_exit"], cp.TIMED_OUT)
        # Another error that shows only when the module is there.
        self.assertEqual(self.xcode((65, stop), (65, stop), (65, ERROR), **one)[0]["build_exit"], 65)

    # From run 52859904767.
    REFUSED = "error: Swift package target 'PlatformServices' is linked as a static library by 'PeerInfoUITests-product' and 'PlatformServices-product', but cannot be built dynamically because there is a package product with the same name."

    def either(self, sides, changed=("packages/Demo/Sources/Demo/A.swift",), swiftpm=None, stops=(), manifest=None, first=(0, "built")):
        """Both sides of a package with a scheme. `sides` has what Xcode gives for each."""
        part, asked, stops = cp.Part("mac", cs.read_values(GOOD), self.out), [], list(stops)
        tree = types.SimpleNamespace(root=self.out, out=self.out, package=self.out / "packages/Demo", values=part.data, git=lambda *arguments: "\0".join([*changed, ""]))
        def by_xcode(tree, label, scheme):
            asked.append(("xcode", label))
            (self.out / f"{label}-build.log").write_text("\n".join([*sides[label].get("build_errors", []), *sides[label].get("log", [])]))
            return {"runner": "xcodebuild", "declared": ["T"], "targets": {}, "nothing_ran": True, **sides[label]}
        def by_swiftpm(tree, label, flags, environment=None, repeat=False):
            asked.append(("swiftpm", label, tuple(flags), repeat))
            (self.out / f"{label}-build.log").write_text("built")
            if stops:
                (self.out / f"{label}-build.log").write_text(stops.pop(0))
                return {"build_exit": 1, "targets": {}, "build_errors": ["error: stopped"]}
            return json.loads(json.dumps(swiftpm or {"build_exit": 0, "declared": ["T"], "targets": {"T": {"exit": 0, "passed": ["A.one"], "failed": [], "skipped": [], "not_run": [], "listed": 1}}}))
        def timed(command, log, seconds, **more):
            asked.append(("first", command[-2:]))
            log.write_text(first[1])
            return first[0]
        with mock.patch.object(cp, "dumped", lambda *_: manifest or self.UTILS), mock.patch.object(cs, "xcode_suite", by_xcode), mock.patch.object(cp, "run_suite", by_swiftpm), mock.patch.object(cp, "timed", timed), mock.patch.object(cs.native, "build_flags", lambda root: ["-x"]), mock.patch.object(cs, "crash_reports", lambda *_: None), \
                mock.patch.object(cs, "alone", lambda *given: asked.append(("alone", given[1], given[4]))), mock.patch.object(cs.check, "run", lambda *_, **__: types.SimpleNamespace(stdout="Swift 6.4\n")):
            try:
                cs.run_sides(part, tree, lambda label: (["-x"], None), cs.xcode_or_swiftpm(part, tree, "S"))
            except SystemExit as error:
                return str(error), asked, part.data
        return "", asked, part.data

    def test_swiftpm_runs_what_xcode_refuses_to_link_on_both_sides(self):
        refused, good = {"build_exit": 65, "build_errors": [self.REFUSED]}, {"build_exit": 0, "targets": {"T": {"exit": 0, "passed": ["A.one"], "failed": [], "skipped": [], "not_run": ["A.two"], "listed": 2}}}
        error, asked, data = self.either({"base": refused, "head": refused})
        self.assertEqual((error, data["xcode_refused"]), ("", self.REFUSED))
        self.assertEqual(asked, [step for label in ("base", "head") for step in (("xcode", label), ("swiftpm", label, ("-x",), True))])
        self.assertEqual([data["sides"][label]["runner"] for label in ("base", "head")], ["swiftpm"] * 2)
        self.assertEqual(((self.out / "base-xcode.log").read_text(), (self.out / "base-build.log").read_text()), (self.REFUSED, "built"))
        # A crash there is looked into as for any other package of SwiftPM, and not in Xcode's own result.
        torn = {"build_exit": 0, "declared": ["T"], "targets": {"T": {"exit": 1, "passed": [], "failed": [], "skipped": [], "not_run": ["A.one"], "listed": 1}}}
        self.assertEqual([step for step in self.either({"base": refused, "head": refused}, swiftpm=torn)[1] if step[0] == "alone"], [("alone", "base", ["-x"]), ("alone", "head", ["-x"])])
        error, asked, data = self.either({"base": good, "head": good})
        self.assertEqual((error, asked), ("", [("xcode", "base"), ("xcode", "head")]))
        self.assertNotIn("xcode_refused", data)

    # From run 52877694627.
    STOP = ("[5132/5170] Compiling UITestSupport TestWindow.swift\nerror: emit-module command failed with exit code 1 (use -v to see invocation)\n"
            "/w/source/packages/TelegramUtils/Tests/UITestSupport/TestWindow.swift:5:8: error: no such module 'LoomAppKit'\n 5 | import LoomAppKit\n   |        `- error: no such module 'LoomAppKit'\n")

    def test_swiftpm_builds_a_module_first_that_nobody_declared(self):
        refused = {"build_exit": 65, "build_errors": [self.REFUSED]}
        both, place = {"base": refused, "head": refused}, "packages/TelegramUtils/Tests/UITestSupport/TestWindow.swift"
        error, asked, data = self.either(both, stops=[self.STOP])
        self.assertEqual((error, [step[0] for step in asked]), ("", ["xcode", "swiftpm", "first", "swiftpm", "xcode", "swiftpm"]))
        self.assertIn(("first", ["--target", "LoomAppKit"]), asked)
        self.assertEqual((data["sides"]["base"]["went_on"], "went_on" in data["sides"]["head"]), ([[f"{place}: LoomAppKit"]], False))
        self.assertEqual((self.out / "base-stop-1.log").read_text(), self.STOP)
        self.assertIn("stopped 3 times", self.either(both, stops=[self.STOP] * 3)[0])
        # Another error, a fault of the machine, or a file that the change edits: no second build.
        for text, changed in ((self.STOP + ERROR + "\n", ()), (self.STOP + "   |  `- error: cannot find 'x' in scope\n", ()), (self.STOP + "write: No space left on device\n", ()), (self.STOP, (place,)), ("error: emit-module command failed with exit code 1 (use -v)\n", ())):
            with self.subTest(text=text, changed=changed):
                error, asked, _ = self.either(both, changed=(*changed, "packages/Demo/Sources/Demo/A.swift"), stops=[text])
                self.assertIn("no line of the code is to blame", error)
                self.assertEqual([step[0] for step in asked], ["xcode", "swiftpm"])

        # Another error behind the 40 lines that are kept.
        many = "".join(self.STOP.replace("LoomAppKit", f"M{number}") for number in range(20))
        # The manifest names the module after all, or nobody knows whose file this is.
        named = {"targets": [{**self.UTILS["targets"][0], "dependencies": [{"product": ["LoomAppKit", "LoomAppKit", None, None]}]}]}
        two = [self.STOP.replace("LoomAppKit", "LoomUI"), self.STOP]
        for text, manifest in (("".join(two), None), ("".join(reversed(two)), None), (many + ERROR + "\n", None), (self.STOP, named), (self.STOP, {"targets": self.UTILS["targets"][1:]})):
            with self.subTest(manifest=manifest):
                error, asked, _ = self.either(both, stops=[text], manifest=manifest)
                self.assertIn("no line of the code is to blame", error)
                self.assertEqual([step[0] for step in asked], ["xcode", "swiftpm"])
        for first, word in (((cp.TIMED_OUT, "compiling"), "timed out"), ((1, "write: No space left on device"), "No space left")):
            error, asked, _ = self.either(both, stops=[self.STOP], first=first)
            self.assertRegex(error, f"LoomAppKit could not be built first on the base: .*{word}")
            self.assertEqual([step[0] for step in asked], ["xcode", "swiftpm", "first"])

    def test_every_module_that_a_file_misses(self):
        tree = types.SimpleNamespace(root=self.out, values=cs.read_values(GOOD), git=lambda *_: "")
        with mock.patch.object(cp, "dumped", lambda *_: self.UTILS):
            self.assertEqual([line.rpartition(": ")[2] for line in cs.undeclared(tree, self.STOP + self.STOP.replace("LoomAppKit", "Other"))], ["LoomAppKit", "Other"])

    def test_who_names_a_module(self):
        tree, folder = types.SimpleNamespace(root=self.out), "packages/TelegramUtils"
        with mock.patch.object(cp, "dumped", lambda *_: self.UTILS):
            for path, module, answer in ((f"{folder}/Tests/UITestSupport/TestWindow.swift", "LoomAppKit", False), (f"{folder}/Tests/UITestSupport/TestWindow.swift", "LoomUI", True),
                                         (f"{folder}/Sources/TelegramUtils/A.swift", "LoomAppKit", True), (f"{folder}/Sources/TelegramUtils/A.swift", "LoomUI", False), (f"{folder}/Sources/Other/A.swift", "LoomUI", True)):
                self.assertIs(cs.names_module(tree, path, module), answer, (path, module))

    def test_xcode_is_not_passed_over_for_anything_else(self):
        refused, good = {"build_exit": 65, "build_errors": [self.REFUSED]}, {"build_exit": 0}
        other = {"build_exit": 65, "build_errors": [self.REFUSED.replace("PlatformServices", "Colors")]}
        for sides, word in (({"base": good, "head": refused}, "no line of the code is to blame"), ({"base": refused, "head": good}, "says something else about the head: it builds"), ({"base": refused, "head": other}, "says something else"),
                            ({"base": refused, "head": {"build_exit": 65, "build_errors": [self.REFUSED, ERROR]}}, "says something else"), ({"base": refused, "head": {"build_exit": 65, "build_errors": [ERROR]}}, "says something else"),
                            ({"base": {"build_exit": 65, "build_errors": [self.REFUSED, "error: no space"]}, "head": refused}, "no line of the code is to blame"), ({"base": {"build_exit": cp.TIMED_OUT, "build_errors": [self.REFUSED]}, "head": refused}, "timed out"),
                            ({"base": {"build_exit": 65, "build_errors": [self.REFUSED + " More."]}, "head": refused}, "no line of the code is to blame"),
                            # The machine had a fault of its own, or a target before it ran and its result would be lost.
                            *((wrong, word) for more in ({"log": ["write: No space left on device"]}, {"nothing_ran": False})
                              for wrong, word in (({"base": {**refused, **more}, "head": refused}, "no line of the code is to blame"), ({"base": refused, "head": {**refused, **more}}, "says something else about the head")))):
            with self.subTest(sides=sides):
                error, asked, _ = self.either(sides)
                self.assertIn(word, error)
                self.assertNotIn(("swiftpm", "head", ("-x",), True), asked)
        for path in ("packages/Demo/Package.swift", "packages/PlatformServices/Package.swift", f"{cs.SCHEMES}/S.xcscheme", "packages/Loom", "scripts/a.sh"):
            with self.subTest(path=path):
                error, asked, data = self.either({"base": refused, "head": refused}, changed=(path,))
                self.assertIn("no line of the code is to blame", error)
                self.assertEqual(asked, [("xcode", "base")])
                self.assertNotIn("xcode_refused", data)

    def test_xcode_says_whether_anything_ran_before_the_build_failed(self):
        bad, stop = self.said(("T.A one", "failed"), ("T.A two", "passed")), (65, self.REFUSED + "\n")
        suite, _, _ = self.xcode(stop)
        self.assertEqual((suite["nothing_ran"], cs.refused_link(suite, self.REFUSED)), (True, self.REFUSED))
        # A target failed, and then the next one does not link, in the same scheme or in another one.
        for answers in (((65, bad), stop), ((65, bad), (65, bad), stop)):
            if len(answers) == 3:
                row = '<BuildableReference\n BlueprintIdentifier = "U"\n BlueprintName = "U"\n ReferencedContainer = "container:packages/Demo">\n</BuildableReference>'
                (self.out / "tree" / cs.SCHEMES / "U.xcscheme").write_text(f"<Testables>{row}</Testables>")
            suite, _, _ = self.xcode(*answers)
            self.assertEqual((suite["build_errors"], suite["nothing_ran"], cs.refused_link(suite, self.REFUSED)), ([self.REFUSED], False, ""))

    def test_a_suite_of_xcode_that_nobody_can_judge(self):
        t, u = self.said(("T.A one", "passed"), ("T.A two", "passed")), self.said(("U.B one", "passed"))
        suite, _, _ = self.xcode((cp.TIMED_OUT, t), (0, u), (0, t))
        self.assertEqual(suite["targets"]["T"]["exits"][0], cp.TIMED_OUT)
        for answers in (((65, self.said(built=False)),), ((0, t), (65, self.said(built=False)))):
            suite, calls, _ = self.xcode(*answers)
            self.assertEqual((suite["build_exit"], suite["build_errors"], suite["targets"], len(calls)), (65, ["/w/source/packages/Demo/A.swift:3:8: error: no"], {}, len(answers)))
        suite, _, _ = self.xcode((cp.TIMED_OUT, "compiling\n"))
        self.assertEqual(suite["build_exit"], cp.TIMED_OUT)
        for listed, declared in ((("T/A/one()",), ("T", "U")), (("T/A/one()", "K/C/one()"), ("T",))):
            with self.assertRaisesRegex(SystemExit, "Xcode lists"):
                self.xcode(*[(0, t)] * len(declared), listed=listed, declared=declared)
        with self.assertRaisesRegex(SystemExit, r"can't be read: T/one\(\)"):
            self.xcode((0, t), listed=("T/one()",), declared=("T",))
        suite, _, _ = self.xcode((0, t), listed=("T/Base", "T/A/one()", "T/A/two()"), declared=("T",))
        self.assertEqual((suite["targets"]["T"]["passed"], suite["targets"]["T"]["not_run"]), (["A.one", "A.two"], []))
        with self.assertRaisesRegex(SystemExit, "can't be read: broken"):
            cs.enumerated({"errors": ["broken"], "values": []})
        with self.assertRaisesRegex(SystemExit, "no list of tests"):
            cs.every_target("<Scheme/>", "Demo", ["T"])

    def test_a_class_that_a_crash_kept_from_running_runs_alone(self):
        case = lambda name, word: f"Test Case '{name}' started at 2026\n" + (f"Test Case '{name}' {word} (0.1 seconds)\n" if word else "")
        said = {"A": [(1, case("A.a", "passed") + case("A.b", "failed")), (1, case("A.a", "passed") + case("A.b", "failed"))], "B": [(0, case("B.a", "passed") + case("B.b", "skipped"))], "C": [(1, case("C.a", "")), (1, case("C.a", ""))],
                "D": [(cp.TIMED_OUT, case("D.a", "passed"))], "E": [(1, case("E.a", "failed")), (0, case("E.a", "passed"))], "F": [(1, ""), (1, "")], "G": [(1, case("G.a", "passed")), (1, case("G.a", "passed"))]}
        asked = []

        def timed(command, log, seconds, **more):
            group = command[-1].partition(".")[2].rstrip("/")
            asked.append(command[-1])
            code, text = said[group].pop(0)
            log.write_text(text)
            return code

        tree = types.SimpleNamespace(out=self.out, package=self.out, root=self.out)
        result = {"passed": ["A.old"], "failed": ["A.c"], "skipped": [], "not_run": ["A.a", "A.b", "B.a", "B.b", "C.a", "D.a", "E.a", "F.a", "G.a", "2 Swift Testing tests"], "failed_twice": ["A.c"], "unsteady": ["A.old"]}
        with mock.patch.object(cp, "timed", timed):
            cs.alone(tree, "head", "T", result, (), {})
        self.assertEqual(asked, [f"^T\\.{group}/" for group in "AABCCDEEFFGG"])
        self.assertEqual(result, {"passed": ["A.a", "A.old", "B.a", "E.a"], "failed": ["A.b", "A.c", "C.a"], "skipped": ["B.b"], "not_run": ["2 Swift Testing tests", "D.a", "F.a", "G.a"], "failed_twice": ["A.b", "A.c"], "unsteady": ["A.old", "E.a"],
                                  "alone": {"A": [1, 1], "B": [0], "C": [1, 1], "D": [124], "E": [1, 0], "F": [1, 1], "G": [1, 1]}})

    def test_one_empty_call_engine_for_all_sides(self):
        values = cs.read_values({**GOOD, "RED_SHA": "c" * 40})
        header = "#define CALL_ENGINE_API\nCALL_ENGINE_API CallEngineID call_engine_call(int a);\nCALL_ENGINE_API void call_engine_start(int a);\n// call_engine_old()\n"
        ran = []

        def tree(package="Demo", marks=("1", "1"), text=header):
            blobs = dict(zip((values["base"], values["head"]), marks))
            return types.SimpleNamespace(values={**values, "package": package}, out=self.out, root=self.out, package=self.out, clone=lambda: {}, checkout=lambda label: None, submodules=lambda without: [], ios=lambda: {},
                                         git=lambda command, place: text if command == "show" else blobs.get(place.partition(":")[0], "x"))

        def run(links, **more):
            place = tree(**more)
            part = cp.Part("linux", values, self.out)
            answers = lambda command, **k: types.SimpleNamespace(stdout='"path" : "/x/source/packages/TelegramCallsCore"' if links and command[0] == "swift" else "multi\n") if not ran.append(command) else None
            with mock.patch.object(cs.sys, "platform", "linux"), mock.patch.object(cp, "unpack_engine", lambda: "engine"), mock.patch.object(cs.check, "run", answers), mock.patch.object(cs, "run_sides", lambda part, tree, prepare: [prepare(label) for label in cs.sides(tree.values)]):
                cs.linux(part, place)
            return part.data

        data = run(True)
        self.assertEqual((data["call_engine_stand_in"]["functions"], data["links_calls"]), (2, {"head": True, "red": True}))
        self.assertEqual(pathlib.Path("call_engine_stand_in.c").read_text(), "struct samples { long first, second; };\nlong call_engine_call(void) { return 0; }\nvoid call_engine_start(void) {  }\n")
        self.assertEqual(sum("-shared" in command for command in ran), 1)
        self.assertEqual((run(False)["call_engine_stand_in"], sum("-shared" in command for command in ran)), (None, 1))
        for more in ({"package": "TelegramCallsCore"}, {"marks": ("1", "2")}, {"text": "none"}):
            with self.assertRaises(SystemExit, msg=more):
                run(True, **more)

    def test_the_empty_functions_return_zero_of_their_type(self):
        samples = "typedef struct {\n    uint32_t source;\n    int32_t sampleRate;\n    size_t byteCount;\n} CallEngineSamples;\n"
        kinds = {"now": "double ", "next": "CallEngineSamples ", "name": "const char *_Nonnull ", "count": "size_t ", "stop": "void "}
        text, count = cs.stand_in_text(samples + "".join(f"CALL_ENGINE_API {kind}call_engine_{name}(int a);\n" for name, kind in kinds.items()))
        self.assertEqual(count, 5)
        pathlib.Path("lib.c").write_text(text)
        pathlib.Path("main.c").write_text("struct s { unsigned a; int b; unsigned long c; };\ndouble call_engine_now(void); struct s call_engine_next(void); const char *call_engine_name(void); unsigned long call_engine_count(void); void call_engine_stop(void);\n"
                                          "int main(void) { struct s s = call_engine_next(); call_engine_stop(); return call_engine_now() != 0 || s.a || s.b || s.c || *call_engine_name() || call_engine_count(); }\n")
        subprocess.run(["cc", "-o", "probe", "lib.c", "main.c"], check=True, capture_output=True)
        self.assertEqual(subprocess.run(["./probe"]).returncode, 0)
        for header in ("", "CALL_ENGINE_API float call_engine_a(int a);", "CALL_ENGINE_API CallEngineSamples call_engine_a(int a);", samples.replace("size_t", "double") + "CALL_ENGINE_API CallEngineSamples call_engine_a(int a);"):
            with self.assertRaises(SystemExit, msg=header):
                cs.stand_in_text(header)

    def rust(self, script=None):
        """A checkout whose rust/app/build.sh is this script, and a compiler that only says its name."""
        root, tools = self.out / "tree", self.out / "bin"
        (root / "rust/app").mkdir(parents=True, exist_ok=True)
        (root / "rust/app/build.sh").unlink(missing_ok=True) if script is None else (root / "rust/app/build.sh").write_text(script)
        tools.mkdir(exist_ok=True)
        for name, text in (("rustc", "echo rustc 1.96.1"), ("uname", "echo Darwin")):
            (tools / name).write_text(f"#!/bin/bash\n{text}\n")
            (tools / name).chmod(0o755)
        return types.SimpleNamespace(root=root, out=self.out)

    MADE = 'set -e; [ ! -e build ]; [ ! -e "$CARGO_TARGET_DIR" ]; mkdir -p build "$CARGO_TARGET_DIR"; echo %s > build/libloom_bridge.dylib; echo left > "$CARGO_TARGET_DIR/cache"\n'

    def test_each_side_gets_its_own_library_in_rust(self):
        with mock.patch.object(cs.sys, "platform", "darwin"), mock.patch.dict(cs.os.environ, PATH=f"{self.out / 'bin'}:{cs.os.environ['PATH']}"):
            said = []
            for script in (self.MADE % "base", self.MADE % "head", None):
                library = cp.rust_library(self.rust(script), "base")
                said.append(library.read_text().strip() if library else None)
            self.assertEqual(said, ["base", "head", None])
            # The library of the last side is gone too, or packages of a commit without one would link it.
            self.assertFalse((self.out / "tree/rust/app/build").exists())
            for script, words in (("echo 'error: $HOME directory: /github/home' >&2; echo 'error: could not compile demo' >&2; exit 3\n", "of the head was not built, exit code 3, so its packages can't be linked: error: could not compile demo"), ("exit 0\n", "exit code 0, .*rustc 1.96.1"), (self.MADE % "x" + "exit 1\n", "exit code 1")):
                with self.assertRaisesRegex(SystemExit, words):
                    cp.rust_library(self.rust(script), "head")

    def test_every_program_links_the_library_in_rust(self):
        library = self.out / "libloom_bridge.a"
        library.write_bytes(b"one")
        self.assertEqual((cp.rust_link(None), cp.rust_said(None)), ((), None))
        self.assertEqual(cp.rust_link(library), ("-Xlinker", str(library)))
        self.assertEqual(cp.rust_said(library), {"sha256": hashlib.sha256(b"one").hexdigest(), "bytes": 3})
        tree = types.SimpleNamespace(values=cs.read_values(GOOD), out=self.out, root=self.out, package=self.out, clone=lambda: {}, checkout=lambda label: None, submodules=lambda without: [], git=lambda *a: "x", ios=lambda: {})
        part, given = cp.Part("linux", cs.read_values(GOOD), self.out), []
        with mock.patch.object(cs.sys, "platform", "linux"), mock.patch.object(cp, "unpack_engine", lambda: "engine"), mock.patch.object(cs.check, "run", lambda *a, **k: types.SimpleNamespace(stdout="")), \
                mock.patch.object(cp, "rust_library", lambda tree, label: library if label == "head" else None), mock.patch.object(cs, "run_sides", lambda part, tree, prepare: given.extend(prepare(label)[0] for label in ("base", "head"))):
            cs.linux(part, tree)
        self.assertEqual(given, [(), cp.rust_link(library)])
        self.assertEqual(part.data["rust_library"], {"base": None, "head": cp.rust_said(library)})

    def test_a_submodule_that_does_not_arrive_stops_the_run(self):
        values = cs.read_values({**GOOD, "RED_SHA": "c" * 40})
        built = []
        for absent in (["submodules/tlottie"], []):
            tree = types.SimpleNamespace(values=values, out=self.out, root=self.out, package=self.out, clone=lambda: {}, checkout=lambda label: None, submodules=lambda without: absent, git=lambda *a: "x", ios=lambda: {})
            part = cp.Part("linux", values, self.out)
            with mock.patch.object(cs.sys, "platform", "linux"), mock.patch.object(cp, "unpack_engine", lambda: "engine"), mock.patch.object(cs.check, "run", lambda *a, **k: types.SimpleNamespace(stdout="")), \
                    mock.patch.object(cs, "run_sides", lambda part, tree, prepare: built.append(prepare("red"))):
                if absent:
                    with self.assertRaisesRegex(SystemExit, "tlottie"):
                        cs.linux(part, tree)
                else:
                    cs.linux(part, tree)
        self.assertEqual(len(built), 1)


if __name__ == "__main__":
    unittest.main()
