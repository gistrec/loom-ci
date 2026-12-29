import itertools
import json
import os
import pathlib
import sys
import tempfile
import types
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import check
import check_package as cp

VALUES = {"base": "a" * 40, "head": "b" * 40, "package": "Demo", "system": "linux", "breakage": ""}


def baseline(total=None, packages=(), **modules):
    text = cp.written({"packages": packages, "modules": modules})
    return text if total is None else text.replace(f'"total": {sum(map(len, modules.values()))}', f'"total": {total}')


def side(label, text, generated=None, **states):
    packages = {package: {name: {"state": state} for name, state in modules.items()} for package, modules in states.items()}
    return {"label": label, "baseline": text, "generated": generated or cp.with_true_total(text)[0], "report": {"packages": packages}}


def suite(**targets):
    return {"build_exit": 0, "declared": list(targets), "targets": {name: {"exit": 0, "passed": [], "failed": [], "skipped": [], "not_run": [], "listed": sum(len(names) for names in result.values() if isinstance(names, list)), **result}
                                         for name, result in targets.items()}}


class PartCase(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.part = cp.Part("lint", VALUES, pathlib.Path(folder.name))

    def codes(self, kind="errors"):
        return sorted({row["code"] for row in self.part.data[kind]})


class LintTests(PartCase):
    OLD, NEW = baseline(Demo=["A"], Other=["X"]), baseline(packages=["Demo"], Demo=["A", "B"], Other=["X"])

    def judge(self, base=None, head=None):
        base = base or side("base", self.OLD, Demo={"A": "passed", "B": "failed"}, Other={"X": "passed"})
        head = head or side("head", self.NEW, Demo={"A": "passed", "B": "passed"}, Other={"X": "passed"})
        cp.lint_verdict(self.part, "Demo", base, head)

    def test_a_finished_package_passes(self):
        self.judge()
        self.assertEqual((self.codes(), self.codes("upstream")), ([], []))

    def test_wrong_total_on_the_base_is_an_upstream_error(self):
        self.judge(base=side("base", baseline(7, Demo=["A"], Other=["X"]), Demo={"A": "passed", "B": "failed"}, Other={"X": "passed"}))
        self.assertEqual((self.codes(), self.codes("upstream")), ([], ["baseline_total"]))
        self.assertIn("says 7 modules and lists 2", self.part.data["upstream"][0]["text"])

    def test_wrong_total_on_the_head_is_an_error_of_the_head(self):
        self.judge(head=side("head", baseline(9, ["Demo"], Demo=["A", "B"], Other=["X"]), Demo={"A": "passed", "B": "passed"}, Other={"X": "passed"}))
        self.assertEqual(self.codes(), ["baseline_total"])

    def test_forgotten_module_and_package(self):
        self.judge(head=side("head", self.OLD, self.NEW, Demo={"A": "passed", "B": "passed"}, Other={"X": "passed"}))
        self.assertEqual([row["text"] for row in self.part.data["errors"]], ["module Demo/B is not recorded", "package Demo is not recorded"])

    BASE_STATES, HEAD_STATES = dict(Demo={"A": "passed", "B": "failed"}, Other={"X": "passed"}), dict(Demo={"A": "passed", "B": "passed"}, Other={"X": "passed"})

    def drifted(self, base_text, base_generated, head_text, head_generated, head_states=None):
        """The codes when both sides may have a baseline that is not what --update-baseline writes."""
        self.judge(side("base", base_text, base_generated, **self.BASE_STATES), side("head", head_text, head_generated, **(head_states or self.HEAD_STATES)))
        return self.codes(), self.codes("upstream"), self.part.data["unrecorded_on_base"]

    def test_what_both_sides_have_not_recorded_is_only_reported(self):
        base, head = baseline(packages=["Other"], Demo=["A"], Other=["X", "Y"]), baseline(packages=["Demo", "Other"], Demo=["A", "B"], Other=["X", "Y"])
        self.assertEqual(self.drifted(self.OLD, base, self.NEW, head), ([], [], ["module Other/Y", "package Other"]))

    def test_late_records_do_not_hide_a_wrong_total(self):
        base, head = baseline(Demo=["A"], Other=["X", "Y"]), baseline(packages=["Demo"], Demo=["A", "B"], Other=["X", "Y"])
        self.assertEqual(self.drifted(baseline(9, Demo=["A"], Other=["X"]), base, baseline(9, ["Demo"], Demo=["A", "B"], Other=["X"]), head), (["baseline_total"], ["baseline_total"], ["module Other/Y"]))

    def test_late_records_do_not_hide_a_broken_or_deleted_module(self):
        base, head = baseline(Demo=["A"], Other=["X", "Y"]), baseline(packages=["Demo"], Demo=["A", "B"], Other=["X", "Y"])
        for state in ({"X": "failed"}, {}):
            self.part.data["errors"].clear()
            self.assertEqual(self.drifted(self.OLD, base, self.NEW, head, {**self.HEAD_STATES, "Other": state}), (["recorded_module"], [], ["module Other/Y"]))

    def test_another_layout_on_both_sides_is_red(self):
        self.assertEqual(self.drifted(json.dumps(json.loads(self.OLD)), self.OLD, json.dumps(json.loads(self.NEW)), self.NEW), ([], ["baseline_content"], []))

    def test_late_records_do_not_hide_another_text(self):
        base, head = baseline(Demo=["A"], Other=["X", "Y"]), baseline(packages=["Demo"], Demo=["A", "B"], Other=["X", "Y"])
        data = json.loads(self.NEW)
        for text in (self.NEW.replace("{", '{\n  "accepted": {"x": 1},', 1), json.dumps(data, indent=4) + "\n", json.dumps(dict(reversed(data.items())), indent=2), self.NEW.replace('    "Demo"\n', '    "Demo",\n    "Demo"\n'),
                     self.NEW.replace('"modules": {', '"modules": {"Gone": ["Z"]}, "modules": {'), self.NEW.replace('"modules": {', '"modules": {\n    "Empty": [],'), self.NEW.rstrip()):
            self.assertNotEqual(text, self.NEW)
            self.part.data["errors"].clear()
            self.assertEqual(self.drifted(self.OLD, base, text, head), (["baseline_content"], [], ["module Other/Y"]))

    def test_a_format_this_checker_does_not_know_stops_the_job(self):
        with self.assertRaises(SystemExit):
            cp.drift(self.NEW, json.dumps(json.loads(self.NEW)))

    def test_what_only_the_head_forgot_is_red(self):
        base, head = baseline(Demo=["A"], Other=["X", "Y"]), baseline(packages=["Demo"], Demo=["A", "B"], Other=["X", "Y", "Z"])
        self.assertEqual(self.drifted(self.OLD, base, self.NEW, head), (["baseline_content"], [], ["module Other/Y"]))
        self.assertEqual([row["text"] for row in self.part.data["errors"]], ["module Other/Z is not recorded"])

    def test_the_checked_package_must_be_recorded_even_when_the_base_forgot_it(self):
        grown = baseline(packages=["Demo"], Demo=["A", "B"], Other=["X"])
        self.assertEqual(self.drifted(self.OLD, grown, self.OLD, grown), ([], ["baseline_content"], []))
        self.assertEqual([row["text"].split(" (")[0] for row in self.part.data["upstream"]], ["module Demo/B is not recorded", "package Demo is not recorded"])

    def test_other_layout_of_the_same_list(self):
        self.assertEqual(cp.drift(json.dumps(json.loads(self.NEW)), self.NEW), {"the text is not what --update-baseline writes"})

    def test_a_package_that_the_lint_calls_complete_already_may_still_lack_its_build(self):
        self.judge(base=side("base", self.OLD, Demo={"A": "passed"}, Other={"X": "passed"}), head=side("head", self.NEW, Demo={"A": "passed", "B": "skipped"}, Other={"X": "passed"}))
        self.assertEqual(self.codes(), ["incomplete"])

    def test_a_port_to_windows_needs_a_complete_base(self):
        head = side("head", self.NEW, Demo={"A": "passed", "B": "passed"}, Other={"X": "passed"})
        for state, codes in (("failed", ["not_complete_yet"]), ("passed", [])):
            self.part.data["errors"].clear()
            cp.lint_verdict(self.part, "Demo", side("base", self.OLD, Demo={"A": "passed", "B": state}, Other={"X": "passed"}), head, "windows")
            self.assertEqual(self.codes(), codes)

    def test_a_package_that_is_gone_or_only_for_the_mac_is_not_complete(self):
        for modules in ({}, {"Demo": {"A": "mac"}}):
            self.assertFalse(cp.package_state(side("head", self.NEW, **modules)["report"], "Demo")["complete"])

    def test_hiding_a_module_as_mac_only(self):
        self.judge(head=side("head", self.NEW, Demo={"A": "passed", "B": "mac"}, Other={"X": "passed"}))
        self.assertEqual(self.codes(), ["newly_mac_only"])

    def test_broken_blocked_unchecked_and_deleted_recorded_modules(self):
        for state in ({"X": "failed"}, {"X": "blocked"}, {"X": "skipped"}, {"X": "mac"}, {}):
            self.part.data["errors"].clear()
            self.judge(head=side("head", self.NEW, Demo={"A": "passed", "B": "passed"}, Other=state))
            self.assertIn("recorded_module", self.codes())

    def test_recorded_modules_of_a_nested_package(self):
        # Loom/Devkit/desktop as in the lint report of run 51820042792, Loom/Tools made up for a name with two slashes.
        desktop = {"CLoomHost": "passed", "LoomDesktop": "blocked", "LoomDesktopMain": "blocked", "WindowsClipboard": "passed"}
        recorded = {"Loom/Devkit/desktop": ["CLoomHost", "WindowsClipboard"], "Loom/Tools": ["Probe"]}
        states = {"Loom": {"LoomCore": "passed"}, "Loom/Devkit/desktop": desktop, "Loom/Tools": {"Probe": "passed"}}
        base = side("base", baseline(Demo=["A"], **recorded), Demo={"A": "passed", "B": "failed"}, **states)
        for changed, texts in (({}, []),
                               ({"Loom/Devkit/desktop": {**desktop, "CLoomHost": "failed"}}, ["Loom/Devkit/desktop/CLoomHost is recorded as portable: passed on the base, failed on the head"]),
                               ({"Loom/Tools": {}}, ["Loom/Tools/Probe is recorded as portable: passed on the base, gone on the head"])):
            self.part.data["errors"].clear()
            self.judge(base, side("head", baseline(packages=["Demo"], Demo=["A", "B"], **recorded), Demo={"A": "passed", "B": "passed"}, **{**states, **changed}))
            self.assertEqual(([row["text"] for row in self.part.data["errors"]], self.codes("upstream")), (texts, []))

    def test_an_old_fault_that_the_change_has_nothing_to_do_with(self):
        broken = {"X": {"state": "failed", "errors": ["packages/Other/X.swift:3: no such module 'Glibc'"], "seconds": 1}, "Z": {"state": "blocked", "by": ["X"]}}

        def judge(changed=("packages/Demo/A.swift", cp.BASELINE), base=broken, head=broken, recorded=("X", "Y", "Z"), wrong=None):
            self.part.data.update(errors=[], upstream=[])
            texts = [baseline(wrong, packages=whole, Demo=demo, Other=names) for whole, demo, names in ((["Other"], ["A"], ["X", "Y", "Z"]), (["Demo", "Other"], ["A", "B"], recorded))]
            sides = []
            for label, text, other, demo in (("base", texts[0], base, "failed"), ("head", texts[1], head, "passed")):
                data = json.loads(text)
                made = cp.written({"packages": [name for name in data["packages"] if name != "Other"], "modules": {**data["modules"], "Other": [name for name in data["modules"]["Other"] if name != "Y"]}})
                one = side(label, text, made, Demo={"A": "passed", "B": demo})
                one["report"]["packages"]["Other"] = other
                sides.append(one)
            cp.lint_verdict(self.part, "Demo", *sides, changed=changed)
            return [(row["code"], row["modules"]) for row in self.part.data["leftovers"]], self.codes(), self.codes("upstream")

        # Y is in the baseline and in no manifest any more.
        found = [("baseline_content", ["Other/Y"]), ("baseline_content", ["Other/X", "Other/Z"]), ("recorded_module", ["Other/X"]), ("recorded_module", ["Other/Y"]), ("recorded_module", ["Other/Z"])]
        self.assertEqual(judge(), (found, [], []))
        # Another second is no other fault, another error is one.
        self.assertEqual(judge(head={**broken, "X": {**broken["X"], "seconds": 9}}), (found, [], []))
        self.assertEqual(judge(head={**broken, "X": {**broken["X"], "errors": ["other"]}})[0], [found[0], *found[3:]])
        self.assertEqual(judge(head={**broken, "Z": {"state": "failed", "errors": []}})[0], [found[0], *found[2:4]])
        # The change touches the package of the fault, or nobody says what it touches.
        for changed in (["packages/Other/A.swift"], ["packages/Other"], None):
            self.assertEqual(judge(changed=changed), ([], [], ["baseline_content", "recorded_module"]))
        self.assertEqual(judge(changed=["packages/Otherwise/A.swift"])[0], found)
        # A state that says nothing about the code.
        self.assertEqual(judge(base={**broken, "X": {"state": "skipped"}}, head={**broken, "X": {"state": "skipped"}})[0], [found[0], *found[3:]])
        # The change takes the entry away.
        self.assertNotIn(("recorded_module", ["Other/Z"]), judge(recorded=("X", "Y"))[0])
        # A wrong total belongs to no module.
        self.assertIn("baseline_total", judge(wrong=99)[2])

    def test_a_fault_of_the_checked_package_is_never_a_leftover(self):
        text = baseline(Demo=["A", "Gone"], Other=["X"])
        states = {"Demo": {"A": "passed"}, "Other": {"X": "passed"}}
        cp.lint_verdict(self.part, "Demo", side("base", text, **states), side("head", text, **states), changed=[])
        self.assertEqual((self.part.data["leftovers"], self.codes("upstream")), ([], ["recorded_module"]))

    def test_a_recorded_module_that_the_base_cannot_compile_is_upstream(self):
        self.judge(side("base", self.OLD, Demo={"A": "passed", "B": "failed"}, Other={"X": "failed"}), side("head", self.NEW, Demo={"A": "passed", "B": "passed"}, Other={"X": "failed"}))
        self.assertEqual((self.codes(), self.codes("upstream")), ([], ["recorded_module"]))


class SuiteTests(PartCase):
    def test_a_line_that_swiftpm_cut_in_two_is_read_whole(self):
        # From run 51844661094: SwiftPM wrote its warning before the word that says how the test ended.
        warning = "warning: '--build-system native' has been deprecated and will be removed in a future release; please report an issue at https://github.com/swiftlang/swift-package-manager/issues if you are unable to adopt the default build system.\n"
        name, owner = "testCommandsAndLinksShowTheTextThatRunsThem", "StudioStageLayoutTests"
        died = f"error: Process '/usr/bin/xctest -XCTest T.{owner}/{name},T.B/testB /w/T.xctest' exited with unexpected signal code 11\n"
        case = f"Test Case '-[AssistantStudioTests.{owner} {name}]' "
        listed = {"xctest": {f"{owner}.{name}"}, "swift_testing": 0}
        real = f"{case}started.\n{case}{warning}passed (0.000 seconds).\n"
        self.assertEqual(cp.target_result(listed, real, 0)["passed"], [f"{owner}.{name}"])
        for word in ("passed", "failed", "skipped"):
            whole = f"{case}started.\n{case}{word} (0.000 seconds).\n"
            expected = cp.target_result(listed, whole, 1)
            self.assertEqual(expected[word], [f"{owner}.{name}"])
            for sentence, place in itertools.product((warning, died), range(len(whole) + 1)):
                cut = whole[:place] + sentence + whole[place:]
                self.assertEqual(cp.target_result(listed, cut, 1), expected, cut)
        for other in ("warning: something else\n", died.replace("unexpected", "another"), died.rstrip("\n"), warning.replace("future", "later"), warning.rstrip("\n"), warning[:40] + "\n"):
            result = cp.target_result(listed, f"{case}started.\n{case}{other}passed (0.000 seconds).\n", 0)
            self.assertEqual((result["passed"], result["failed"]), ([], [f"{owner}.{name}"]), other)
        lost = cp.target_result(listed, f"{case[:-3]}{warning}passed (0.000 seconds).\n", 0)
        self.assertEqual((lost["passed"], lost["not_run"]), ([], [f"{owner}.{name}"]))

    def test_list_by_target(self):
        listed = cp.split_list("Building for debugging...\nDemoTests.SomeTests/testA\nDemoTests.SomeTests/testB\nDemoTests.Other/works()\nCoreTests.free()\n")
        self.assertEqual(listed, {"DemoTests": {"xctest": {"SomeTests.testA", "SomeTests.testB"}, "swift_testing": 1}, "CoreTests": {"xctest": set(), "swift_testing": 1}})

    def test_listed_tests_that_never_ran(self):
        listed = {"xctest": {"S.testA", "S.testB"}, "swift_testing": 2}
        text = "Test Case 'S.testA' started at x\nTest Case 'S.testA' passed (0.1 seconds)\n✔ Test one() passed after 0.1 seconds.\n"
        self.assertEqual(cp.target_result(listed, text, 0)["not_run"], ["S.testB", "1 Swift Testing tests"])
        self.assertEqual(cp.target_result(listed, text + "◇ Test one() started.\n✔ Test one() passed after 0.1 seconds.\n", 0)["not_run"], ["S.testB"])

    def test_the_start_of_a_run_is_not_a_test(self):
        text = "\x1b[34m◇ Test run started.\x1b[0m\n◇ Test a() started.\n✔ Test a() passed after 0.1 seconds.\n✔ Test run with 1 test passed after 0.1 seconds.\n"
        result = cp.target_result({"xctest": set(), "swift_testing": 1}, text, 0)
        self.assertEqual((result["passed"], result["failed"], result["not_run"]), (["a()"], [], []))

    def test_objective_c_tests_are_read_from_the_source(self):
        with tempfile.TemporaryDirectory() as folder:
            (pathlib.Path(folder) / "A.mm").write_text("@interface Case : XCTestCase\n@end\n@interface Helper : NSObject\n@end\n@implementation Case {\n}\n- (void)setUp {\n}\n- (void)testA {\n}\n"
                                                       "- (void)test:(int)x {\n}\n@end\n@implementation Helper\n- (void)testB {\n}\n@end\n")
            self.assertEqual(cp.objective_c_tests(pathlib.Path(folder)), {"Case.testA"})

    def test_a_target_whose_tests_are_not_found(self):
        found = suite(T={"passed": ["S.a"]})
        self.judge(found, {**found, "declared": ["T", "New"]})
        self.assertEqual(self.codes(), ["empty_test_target"])
        self.part.data["errors"].clear()
        self.judge({**found, "declared": ["T", "New"]}, {**found, "declared": ["T", "New"]})
        self.assertEqual((self.codes(), self.codes("upstream")), ([], ["empty_test_target"]))

    def test_build_errors_without_warnings(self):
        text = "a.swift:1:2: error: broken\nb.swift:1:2: warning: use archived:error: instead\nerror: no such module 'X'\nld: Undefined symbols:\n"
        self.assertEqual(cp.build_errors(text), ["a.swift:1:2: error: broken", "error: no such module 'X'", "ld: Undefined symbols:"])

    def judge(self, base, head):
        cp.mac_verdict(self.part, base, head)

    def test_the_same_tests_pass_even_after_a_move(self):
        self.judge(suite(OldTests={"passed": ["S.testA"]}), suite(NewTests={"passed": ["S.testA", "S.testB"]}))
        self.assertEqual((self.codes(), self.codes("upstream")), ([], []))

    def test_new_failure_skip_and_loss(self):
        base = suite(T={"passed": ["S.a", "S.b", "S.c", "S.d"]})
        self.judge(base, suite(T={"passed": ["S.e"], "failed": ["S.a"], "skipped": ["S.b"], "not_run": ["S.c"]}))
        self.assertEqual(self.codes(), ["disappeared", "newly_failed", "newly_skipped", "not_run"])

    def test_one_name_in_two_targets(self):
        self.judge(suite(A={"passed": ["S.a"]}, B={"passed": ["S.a"]}), suite(A={"failed": ["S.a"]}, B={"passed": ["S.a", "S.b"]}))
        self.assertEqual(self.codes(), ["newly_failed"])
        self.part.data["errors"].clear()
        self.judge(suite(A={"passed": ["S.a"]}, B={"passed": ["S.a"]}), suite(A={"passed": ["S.a"]}))
        self.assertEqual([row["text"] for row in self.part.data["errors"]], ["the base lists 2 tests and the head 1"])

    def test_a_new_test_must_run(self):
        self.judge(suite(T={"passed": ["S.a"]}), suite(T={"passed": ["S.a"], "skipped": ["S.new"]}))
        self.assertEqual(self.codes(), ["newly_skipped"])

    def test_a_crash_is_a_failure_of_its_target(self):
        self.judge(suite(T={"passed": ["S.a"]}, U={"failed": [check.PROCESS]}), suite(T={"passed": ["S.a"], "failed": [check.PROCESS]}, U={"failed": [check.PROCESS]}))
        self.assertEqual([row["text"] for row in self.part.data["errors"]], ["T:<process> fails on the head and was not there on the base"])

    def test_old_failures_are_listed_and_old_gaps_are_upstream(self):
        same = suite(T={"passed": ["S.a"], "failed": ["S.b"], "not_run": ["S.c"]})
        self.judge(same, same)
        self.assertEqual((self.codes(), self.codes("upstream"), self.part.data["failed_on_both"]), ([], ["not_run"], ["S.b"]))

    def test_builds(self):
        broken = {"build_exit": 1, "targets": {}, "build_errors": ["error: x"]}
        self.judge(suite(T={"passed": ["S.a"]}), broken)
        self.assertEqual(self.codes(), ["build"])
        self.part.data["errors"].clear()
        self.judge(broken, suite(T={"passed": ["S.a"]}))
        self.assertEqual((self.codes(), self.codes("upstream")), ([], ["base_build"]))

    def test_nothing_ran(self):
        self.judge(suite(), suite())
        self.assertEqual(self.codes(), ["no_tests"])

    def test_a_port_to_windows_of_a_package_without_mac_tests(self):
        declared = {**suite(), "declared": ["T"]}
        broken_build = {"build_exit": 1, "targets": {}, "build_errors": ["error: x"]}
        for base, head, codes in ((suite(), suite(), []), (suite(), declared, ["empty_test_target", "no_tests"]), (declared, suite(), ["no_tests"]), (suite(), broken_build, ["build"])):
            self.part.data["errors"].clear()
            cp.mac_verdict(self.part, base, head, "windows")
            self.assertEqual(self.codes(), codes)
        cp.mac_verdict(self.part, broken_build, suite(), "windows")
        self.assertEqual(self.codes("upstream"), ["base_build"])

    def test_a_package_without_test_targets_is_only_built(self):
        with tempfile.TemporaryDirectory() as folder:
            tree = types.SimpleNamespace(root=pathlib.Path(folder), package=pathlib.Path(folder), out=pathlib.Path(folder))
            with mock.patch.object(cp, "timed", return_value=0) as timed, mock.patch.object(cp, "dumped", return_value={"targets": [{"name": "Demo", "type": "regular"}]}), \
                    mock.patch.object(check, "run", side_effect=AssertionError("nothing to list")):
                self.assertEqual(cp.run_suite(tree, "base"), {"build_exit": 0, "targets": {}, "declared": []})
            self.assertEqual(timed.call_count, 1)


def linux(tests=None, missing=(), missing_tests=(), errors=(), **changes):
    """One commit on Linux: the package Demo with its modules and test targets."""
    tests = tests if tests is not None else suite(DemoTests={"passed": ["S.a"], "skipped": ["S.b"]})
    return {"exists": True, "stopped_at": None, "targets": {"expected": ["Demo", *missing], "on_linux": ["Demo"], "missing": list(missing)},
            "test_targets": {"expected": ["DemoTests", *missing_tests], "on_linux": ["DemoTests"], "missing": list(missing_tests)}, "suite": tests,
            "link": {"exit": 0, "ran": True, "errors": []}, "first_errors": list(errors), "machine_faults": [], **changes}


def broken(*errors, **changes):
    return linux({"build_exit": 1, "targets": {}, "build_errors": list(errors)}, errors=errors, **changes)


WHOLE = {**linux(), "targets": {"expected": ["Demo", "DemoUI"], "on_linux": ["Demo", "DemoUI"], "missing": []}, "test_targets": {"expected": ["DemoTests", "UITests"], "on_linux": ["DemoTests", "UITests"], "missing": []}}
OWN = "/w/source/packages/Demo/Sources/Demo/A.swift:3:8: error: no such module 'AppKit'"


class LinuxTests(PartCase):
    def judge(self, base=None, head=WHOLE, changed=("packages/Demo/Package.swift", "packages/Helper/Sources/B.swift"), system="linux"):
        self.part.data["errors"].clear()
        cp.linux_verdict(self.part, "Demo", changed, base or broken(OWN), head, system)
        return self.part.data["base_proof"]["state"], sorted({row["code"] for row in self.part.data["base_proof"]["reasons"]}), self.codes()

    def test_faults_of_the_code_prove_the_base(self):
        manifest = "error: 'demo': product 'Gone' required by package 'demo' target 'Demo' not found in package 'Other'"
        for error, code in ((OWN, "compile_error"), ("/w/source/packages/Helper/Sources/B.swift:1:1: error: x", "compile_error"), (manifest, "manifest_error")):
            self.assertEqual(self.judge(broken(error)), ("proven", [code], []))
        self.assertEqual(self.judge(linux(None, link={"exit": 1, "ran": False, "errors": ["x"]}, errors=["ld.lld: error: undefined symbol: f"])), ("proven", ["undefined_symbol"], []))
        self.assertEqual(self.judge(linux(missing=["DemoUI"])), ("proven", ["no_linux_target"], []))
        self.assertEqual(self.judge(linux(missing_tests=["UITests"])), ("proven", ["no_linux_tests"], []))
        self.assertEqual(self.judge(linux(stopped_at="dependencies", suite=None, link=None, errors=[manifest])), ("proven", ["manifest_error"], []))
        self.assertEqual(self.judge({**linux(suite=None, link=None), "exists": False}), ("proven", ["no_package"], []))

    def test_other_faults_prove_nothing(self):
        elsewhere = "/w/source/packages/Other/Sources/C.swift:1:1: error: x"
        for error in (elsewhere, "error: 'other': product 'X' required by package 'other' target 'Other' not found", "error: fatalError"):
            self.assertEqual(self.judge(broken(error)), ("unclear", [], ["base_unclear"]))
        self.assertEqual(self.judge(broken()), ("unclear", [], ["base_unclear"]))
        self.assertEqual(self.judge(linux(stopped_at="dependencies", suite=None, link=None))[0], "unclear")

    def test_a_fault_of_the_machine_spoils_the_proof(self):
        self.assertEqual(self.judge(broken(OWN, machine_faults=["error: No space left on device"]))[0], "unclear")
        self.assertEqual(self.judge(linux({"build_exit": cp.TIMED_OUT, "targets": {}, "build_errors": [OWN]}, errors=[OWN]))[0], "unclear")
        self.assertEqual(self.judge(linux(suite(DemoTests={"failed": ["S.a"], "exits": [1, cp.TIMED_OUT]})))[0], "unclear")

    def test_words_in_code_are_not_a_fault_of_the_machine(self):
        text = "/w/source/packages/Demo/A.swift:3:8: error: timed out\n 3 | print(\"timed out\")\nerror: Failed to clone repository x\n"
        self.assertEqual(cp.machine_faults(text), ["error: Failed to clone repository x"])

    def test_tests_that_go_wrong_only_on_the_base(self):
        self.assertEqual(self.judge(linux(suite(DemoTests={"failed": ["S.a"]}))), ("proven", ["test_failed"], []))
        self.assertEqual(self.judge(linux(suite(DemoTests={"passed": ["S.a"], "failed": ["S.gone"]}))), ("unclear", [], ["base_unclear"]))
        self.assertEqual(self.judge(linux({**suite(), "declared": ["DemoTests"]})), ("proven", ["no_linux_tests"], []))

    def test_an_unsteady_test_proves_nothing(self):
        first = {"exit": 1, "passed": ["S.b"], "failed": ["S.a"], "skipped": [], "not_run": [], "listed": 2}
        second = {"exit": 0, "passed": ["S.a", "S.b"], "failed": [], "skipped": [], "not_run": [], "listed": 2}
        result = cp.steady(first, second)
        self.assertEqual((result["passed"], result["failed"], result["unsteady"]), (["S.a", "S.b"], [], ["S.a"]))
        self.assertEqual(cp.steady(first, first)["failed"], ["S.a"])
        # Only the second run shows S.b: it is named too.
        both = {**first, "passed": [], "failed": ["S.a", "S.b"]}
        result = cp.steady(first, both)
        self.assertEqual((result["passed"], result["failed"], result["unsteady"]), (["S.b"], ["S.a"], ["S.b"]))
        for one, two in ((["S.a"], ["S.b"]), ([cp.check.PROCESS], ["S.b"])):
            with self.assertRaisesRegex(SystemExit, "in different places"):
                cp.steady({**first, "failed": one}, {**first, "failed": two})

    def test_a_whole_base(self):
        self.assertEqual(self.judge(WHOLE), ("whole", [], ["already_complete"]))
        self.assertEqual(self.judge(WHOLE, {**WHOLE, "suite": suite(DemoTests={"passed": ["S.a", "S.new"]})}), ("partial", [], []))
        self.assertEqual(self.part.data["base_proof"]["new_tests"], ["S.new"])

    def test_a_port_to_windows_needs_a_whole_base(self):
        self.assertEqual(self.judge(WHOLE, system="windows"), ("whole", [], []))
        self.assertEqual(self.judge(broken(OWN), system="windows")[2], ["not_complete_yet"])
        self.assertEqual(self.judge(broken(), system="windows")[2], ["base_unclear"])

    def test_a_port_to_windows_may_lack_on_linux_only_what_the_base_lacks(self):
        self.assertEqual(self.judge(linux(missing=["DemoUI"]), linux(missing=["DemoUI"]), system="windows"), ("whole", [], []))
        self.assertEqual(self.part.data["missing_on_both"], ["DemoUI"])
        self.assertEqual(self.judge(linux(missing=["DemoUI"]), linux(missing=["DemoUI", "New"]), system="windows")[2], ["no_linux_target"])
        self.assertEqual(self.judge(WHOLE, linux(missing=["DemoUI"]), system="windows")[2], ["no_linux_target"])
        self.assertEqual(self.judge(linux(missing=["DemoUI"]), linux(missing=["DemoUI"]))[2], ["already_complete", "no_linux_target"])

    def test_a_test_that_disappears(self):
        self.assertEqual(self.judge(linux(suite(DemoTests={"passed": ["S.a", "S.old"]}), missing=["DemoUI"]))[2], ["disappeared"])

    def test_the_head_must_be_whole(self):
        self.assertEqual(self.judge(head=linux(missing=["DemoUI"]))[2], ["no_linux_target"])
        for head, code in ((linux(link={"exit": 0, "ran": False, "errors": ["x"]}), "link"), (broken("error: y"), "build"), (linux(stopped_at="manifest", suite=None, link=None), "build"),
                           (linux({**suite(), "declared": ["DemoTests"]}), "empty_test_target"), (linux(suite()), "no_tests"), (linux(suite(DemoTests={"passed": ["S.a"], "failed": ["S.b"]})), "failed"),
                           (linux(suite(DemoTests={"passed": ["S.a"], "not_run": ["S.b"]})), "not_run")):
            self.assertIn(code, self.judge(head=head)[2])

    def test_manifest_as_on_the_mac(self):
        self.assertEqual(cp.as_on_mac("#if os(macOS)\n#elseif os(Linux) || os(Windows)"), "#if true\n#elseif false || false")


class ModulesTests(unittest.TestCase):
    """The modules that a package uses, from made-up manifests."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = pathlib.Path(folder.name).resolve()
        target = lambda name, *needs, kind="regular", **more: {"name": name, "type": kind, "dependencies": list(needs), **more}
        product = lambda name, package="other": {"product": [name, package, None, {"platformNames": ["macos"]}]}
        self.manifests = {
            "packages/Demo": (["packages/Other", "engine"], [], [target("Demo", {"byName": ["Rules", None]}, product("Other")), target("Rules"), target("DemoTests", {"target": ["Demo", None]}, {"byName": ["Fixtures", None]}, kind="test"),
                                                                 target("Tool", kind="executable", pluginUsages=[{"plugin": ["Make", "Other"]}])]),
            "packages/Other": (["packages/Demo"], [("Other", ["Core"]), ("Fixtures", ["Fixtures"]), ("Unused", ["Unused"])],
                               [target("Core", product("Engine", "engine")), target("Fixtures"), target("Unused"), target("Make", {"byName": ["Maker", None]}, kind="plugin"), target("Maker", kind="executable")]),
            "engine": ([], [("Engine", ["Engine"])], [target("Engine")])}
        for place in self.manifests:
            (self.root / place).mkdir(parents=True)

    def used(self):
        def dumped(folder, environment):
            needs, products, targets = self.manifests[os.path.relpath(folder, self.root)]
            return {"dependencies": [need if isinstance(need, dict) else {"fileSystem": [{"path": str(self.root / need)}]} for need in needs], "products": [{"name": name, "targets": names} for name, names in products], "targets": targets}

        with mock.patch.object(cp, "dumped", dumped):
            return cp.used_modules(self.root / "packages/Demo", {}, self.root / "packages")

    def test_everything_that_targets_tests_and_plugins_need(self):
        self.assertEqual(self.used(), ["Demo/Demo", "Demo/DemoTests", "Demo/Rules", "Demo/Tool", "Other/Core", "Other/Fixtures", "Other/Make", "Other/Maker"])

    def test_what_can_not_be_followed_stops_the_list(self):
        for need in ({"byName": ["Nowhere", None]}, {"product": ["Nowhere", "other", None, None]}, {"innerProduct": ["Other", None]}):
            self.manifests["packages/Other"][2][0]["dependencies"][:] = [need]
            with self.assertRaises(ValueError):
                self.used()
        self.manifests["packages/Other"][2][0]["dependencies"].clear()
        self.used()
        self.manifests["packages/Other"][0].append({"sourceControl": [{"identity": "x"}]})
        with self.assertRaises(ValueError):
            self.used()


class VerdictTests(unittest.TestCase):
    def combine(self, values=VALUES, needs=None, **changes):
        parts = {job: {"job": job, "finished": True, **values, "errors": [], "upstream": []} for job in cp.JOBS}
        parts["linux"].update(base_proof={"state": "proven", "new_tests": []}, modules=["Demo/A", "Other/X"])
        parts["lint"]["leftovers"] = []
        for job, change in changes.items():
            parts[job] = None if change is None else {**parts[job], **change}
        needs = {**{job: {"result": "failure" if parts[job] and (parts[job]["errors"] or parts[job]["upstream"]) else "success"} for job in cp.JOBS}, **(needs or {})}
        return cp.combine(values, needs, {job: part for job, part in parts.items() if part}, {"id": "x"})

    def codes(self, result):
        return [(row["job"], row["code"]) for row in result["errors"]]

    def test_everything_passed(self):
        self.assertEqual(self.combine()["verdict"], "pass")

    def test_a_result_without_a_proof(self):
        self.assertEqual(self.codes(self.combine(linux={"base_proof": None})), [("linux", "no_proof")])

    def test_new_tests_count_only_when_the_mac_ran_them_before(self):
        partial = {"base_proof": {"state": "partial", "new_tests": ["S.new", "S.old"]}, "head_suite": suite(T={"passed": ["S.new", "S.old"]})}
        result = self.combine(linux=partial, mac={"base_suite": suite(T={"passed": ["S.old", "S.window"]})})
        self.assertEqual((result["verdict"], result["proof"]["ported_tests"], result["proof"]["mac_tests_not_on_linux"]), ("pass", ["S.old"], ["S.window"]))
        self.assertEqual(self.codes(self.combine(linux=partial, mac={"base_suite": suite(T={"passed": ["S.window"]})})), [("linux", "already_complete")])

    def test_missing_unfinished_and_foreign_results(self):
        self.assertEqual(self.codes(self.combine(mac=None)), [("mac", "no_result")])
        self.assertEqual(self.codes(self.combine(linux={"finished": False}, needs={"linux": {"result": "cancelled"}})), [("linux", "unfinished"), ("linux", "conclusion")])
        for wrong in ({"head": "c" * 40}, {"package": "Other"}, {"job": "mac"}, {"breakage": "calls-types"}):
            self.assertEqual(self.codes(self.combine(lint=wrong)), [("lint", "other_run")])

    def test_red_job_without_a_reason_and_green_job_with_one(self):
        self.assertEqual(self.codes(self.combine(needs={"mac": {"result": "failure"}})), [("mac", "conclusion")])

    def test_all_jobs_used_one_engine(self):
        same = {job: {"ios": "a" * 40} for job in cp.JOBS}
        self.assertEqual(self.combine(**same)["verdict"], "pass")
        for other in ("b" * 40, None):
            self.assertEqual(self.codes(self.combine(**{**same, "mac": {"ios": other}})), [("verdict", "other_engine")])
        self.assertEqual(self.codes(self.combine(needs={"mac": {"result": "skipped"}})), [("mac", "conclusion")])
        self.assertIn(("lint", "conclusion"), self.codes(self.combine(lint={"errors": [{"code": "a", "text": "b"}]}, needs={"lint": {"result": "success"}})))

    def test_upstream_errors_are_not_a_pass(self):
        result = self.combine(lint={"upstream": [{"code": "baseline_total", "text": "t"}]})
        self.assertEqual((result["verdict"], result["errors"], result["upstream"][0]["job"]), ("upstream", [], "lint"))

    def test_an_old_fault_counts_unless_it_lies_in_a_module_that_the_package_does_not_use(self):
        old = {"code": "recorded_module", "text": "t", "modules": ["Other/Y"]}
        result = self.combine(lint={"leftovers": [old]})
        self.assertEqual((result["verdict"], result["upstream"], result["accepted"]), ("pass", [], [{"job": "lint", **old}]))
        for lint, linux in (({"leftovers": [old, {**old, "modules": ["Other/Y", "Other/X"]}]}, {}), ({"leftovers": [{**old, "modules": []}]}, {}), ({"leftovers": [{"code": "recorded_module", "text": "t"}]}, {}),
                            ({"leftovers": [old]}, {"modules": None}), ({"leftovers": [old]}, {"modules": []}), ({"leftovers": [old]}, {"modules": ["Other/X"]}), ({"leftovers": [old]}, {"modules": "Demo/A"})):
            result = self.combine(lint=lint, linux=linux)
            self.assertEqual((result["verdict"], len(result["upstream"])), ("upstream", 1), (lint, linux))
        result = self.combine(lint={"leftovers": [old]}, linux={"errors": [{"code": "build", "text": "t"}]})
        self.assertEqual(result["verdict"], "fail")
        self.assertEqual(self.codes(self.combine(lint={"leftovers": None})), [("lint", "bad_result")])

    def test_a_deliberate_breakage_never_passes(self):
        self.assertEqual(self.codes(self.combine(values={**VALUES, "breakage": "calls-types"})), [("verdict", "breakage")])

    def test_a_result_without_lists(self):
        self.assertEqual(self.codes(self.combine(mac={"errors": None}, needs={"mac": {"result": "success"}})), [("mac", "bad_result")])


class LibraryTests(unittest.TestCase):
    def test_only_libraries_of_this_branch(self):
        def item(number, **changes):
            values = {"name": "native-chat-1", "expired": False, "branch": "check-package", "repository": 1, **changes}
            return {"id": number, "name": values["name"], "expired": values["expired"],
                    "workflow_run": {"id": number * 10, "head_branch": values["branch"], "head_repository_id": values["repository"], "repository_id": 1}}

        wrong = [item(5, name="native-chat-2"), item(6, expired=True), item(7, branch="main"), item(8, repository=2)]
        self.assertIsNone(cp.built_before({"artifacts": wrong}, "native-chat-1", "check-package"))
        self.assertEqual(cp.built_before({"artifacts": [item(2), item(3), *wrong]}, "native-chat-1", "check-package"), 30)


class InputTests(unittest.TestCase):
    def test_inputs(self):
        good = {"BASE_SHA": "a" * 40, "HEAD_SHA": "b" * 40, "PACKAGE": "Demo", "SYSTEM": "linux", "BREAKAGE": "calls-types"}
        self.assertEqual(cp.read_values(good)["breakage"], "calls-types")
        for wrong in ({"BASE_SHA": "abc"}, {"HEAD_SHA": "a" * 40}, {"PACKAGE": "../x"}, {"SYSTEM": "macos"}, {"BREAKAGE": "../calls-types"}, {"BREAKAGE": "none"}):
            with self.assertRaises(SystemExit):
                cp.read_values({**good, **wrong})

    def test_a_stopped_job_leaves_a_refusal(self):
        with tempfile.TemporaryDirectory() as folder:
            part = cp.Part("mac", VALUES, pathlib.Path(folder))
            with self.assertRaises(SystemExit), part.running():
                raise SystemExit("check: broken")
            left = json.loads((pathlib.Path(folder) / "mac.json").read_text())
            self.assertEqual((left["finished"], left["errors"][0]["code"]), (False, "stopped"))


class RustTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.out = pathlib.Path(folder.name).resolve()
        self.addCleanup(cp.os.chdir, cp.os.getcwd())
        cp.os.chdir(self.out)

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
        with mock.patch.object(cp.sys, "platform", "darwin"), mock.patch.dict(cp.os.environ, PATH=f"{self.out / 'bin'}:{cp.os.environ['PATH']}"):
            said = []
            for script in (self.MADE % "base", self.MADE % "head", None):
                library = cp.rust_library(self.rust(script), "base")
                said.append(library.read_text().strip() if library else None)
            self.assertEqual(said, ["base", "head", None])
            # The library of the last side is gone too, or packages of a commit without one would link it.
            self.assertFalse((self.out / "tree/rust/app/build").exists())
            for script, words in (("echo 'error: could not compile demo' >&2; exit 3\n", "of the head was not built, exit code 3, .*error: could not compile demo"), ("exit 0\n", "exit code 0, .*rustc 1.96.1"), (self.MADE % "x" + "exit 1\n", "exit code 1")):
                with self.assertRaisesRegex(SystemExit, words):
                    cp.rust_library(self.rust(script), "head")

    def test_the_linker_gets_it(self):
        library = self.out / "libloom_bridge.a"
        library.write_bytes(b"one")
        self.assertEqual((cp.rust_link(None), cp.rust_said(None)), ((), None))
        self.assertEqual(cp.rust_link(library), ("-Xlinker", str(library), "-Xlinker", "-lm"))


if __name__ == "__main__":
    unittest.main()
