import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
import trial_unsteady_xcode as trial


def ended(name, outcome="passed", group=trial.GROUP):
    return f"Test Case '-[ChatUITests.{group} {name}]' started.\nnoise\nTest Case '-[ChatUITests.{group} {name}]' {outcome} (3.871 seconds).\n"


class TrialTests(unittest.TestCase):
    LOG = ended("testFirst", group="Other") + ended("testAnother") + ended(trial.TEST, "failed") + ended("testLater")

    OPEN = "Test Case '-[ChatUITests.Other testHangs]' started.\n"

    def test_the_forms(self):
        self.assertEqual(trial.before(self.LOG, 65), {"alone": [], "class": [(trial.GROUP, "testAnother")], "target": [("Other", "testFirst"), (trial.GROUP, "testAnother")]})
        with self.assertRaisesRegex(SystemExit, "0 times in the whole target"):
            trial.before(ended("testAnother"), 0)
        # A crash that Xcode went on after, a test that never ended, a timeout, or an exit code that no test explains.
        for text, code in (("", 0), (self.LOG + ended(trial.TEST), 65), (f"{self.LOG}{trial.cs.RESTART}\n", 65), (self.LOG + self.OPEN, 65), (self.LOG, trial.cp.TIMED_OUT), (self.LOG, 0), (self.LOG.replace("failed", "passed"), 65)):
            with self.subTest(code=code, text=text), self.assertRaisesRegex(SystemExit, "did not come to its end"):
                trial.before(text, code)
        rows = trial.schedule()
        self.assertEqual({form: sum(row[1] == form for row in rows) for form in trial.PASSES}, trial.PASSES)
        self.assertEqual(rows[:4], [(0, "alone"), (0, "class"), (0, "target"), (1, "alone")])

    def test_a_pass(self):
        row = trial.read_pass(ended(trial.TEST, "failed"), 65, [])
        self.assertEqual(row, {"whole": True, "outcome": "failed", "test_seconds": 3.871, "last": True, "others_failed": []})
        self.assertFalse(trial.read_pass(ended(trial.TEST) + ended("testAnother"), 0, [(trial.GROUP, "testAnother")])["last"])
        self.assertEqual(trial.read_pass(ended("testAnother", "failed") + ended(trial.TEST), 65, [(trial.GROUP, "testAnother")])["others_failed"], [f"{trial.GROUP}.testAnother"])
        # A crash, a test that is missing, one too many, or ours twice.
        for text, wanted in (("", []), (f"Test Case '-[ChatUITests.{trial.GROUP} {trial.TEST}]' started.\n", []), (ended(trial.TEST), [(trial.GROUP, "testAnother")]), (ended("testAnother") + ended(trial.TEST), []), (ended(trial.TEST) * 2, []), (f"{trial.cs.RESTART}\n{ended(trial.TEST)}", [])):
            self.assertFalse(trial.read_pass(text, 0, wanted)["whole"], text)
        two = [(trial.GROUP, "testA"), (trial.GROUP, "testB")]
        for order, answer in ((("testA", "testB"), True), (("testB", "testA"), False)):
            self.assertIs(trial.read_pass("".join(map(ended, order)) + ended(trial.TEST), 0, two)["whole"], answer)
        # It passed and then hung or died, or another test started and never ended.
        for text, code in ((ended(trial.TEST), trial.cp.TIMED_OUT), (ended(trial.TEST), 65), (ended(trial.TEST, "failed"), 0), (ended(trial.TEST, "failed"), 1), (self.OPEN + ended(trial.TEST), 0)):
            self.assertFalse(trial.read_pass(text, code, [])["whole"], (text, code))
        self.assertTrue(trial.read_pass(ended(trial.TEST), 0, [])["whole"])


if __name__ == "__main__":
    unittest.main()
