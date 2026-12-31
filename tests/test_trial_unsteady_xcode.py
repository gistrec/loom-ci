import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
import trial_unsteady_xcode as trial


def ended(name, outcome="passed", group=trial.GROUP):
    return f"Test Case '-[ChatUITests.{group} {name}]' started.\nnoise\nTest Case '-[ChatUITests.{group} {name}]' {outcome} (3.871 seconds).\n"


class TrialTests(unittest.TestCase):
    LOG = ended("testFirst", group="Other") + ended("testAnother") + ended(trial.TEST, "failed") + ended("testLater")

    def test_the_forms(self):
        self.assertEqual(trial.before(self.LOG), {"alone": [], "class": [(trial.GROUP, "testAnother")], "target": [("Other", "testFirst"), (trial.GROUP, "testAnother")]})
        for text in ("", self.LOG + ended(trial.TEST)):
            with self.assertRaisesRegex(SystemExit, "times in the whole target"):
                trial.before(text)
        rows = trial.schedule()
        self.assertEqual({form: sum(row[1] == form for row in rows) for form in trial.PASSES}, trial.PASSES)
        self.assertEqual(rows[:4], [(0, "alone"), (0, "class"), (0, "target"), (1, "alone")])

    def test_a_pass(self):
        row = trial.read_pass(ended(trial.TEST, "failed"), [])
        self.assertEqual(row, {"whole": True, "outcome": "failed", "test_seconds": 3.871, "last": True, "others_failed": []})
        self.assertFalse(trial.read_pass(ended(trial.TEST) + ended("testAnother"), [(trial.GROUP, "testAnother")])["last"])
        self.assertEqual(trial.read_pass(ended("testAnother", "failed") + ended(trial.TEST), [(trial.GROUP, "testAnother")])["others_failed"], [f"{trial.GROUP}.testAnother"])
        # A crash, a test that is missing, one too many, or ours twice.
        for text, wanted in (("", []), (f"Test Case '-[ChatUITests.{trial.GROUP} {trial.TEST}]' started.\n", []), (ended(trial.TEST), [(trial.GROUP, "testAnother")]), (ended("testAnother") + ended(trial.TEST), []), (ended(trial.TEST) * 2, []), (f"{trial.cs.RESTART}\n{ended(trial.TEST)}", [])):
            self.assertFalse(trial.read_pass(text, wanted)["whole"], text)


if __name__ == "__main__":
    unittest.main()
