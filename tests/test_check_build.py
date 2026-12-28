import json, pathlib, subprocess, sys, tempfile, unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
import check_build

SAMPLE = '''
import unittest
class T(unittest.TestCase):
    def test_good(self): pass
    def test_bad(self): self.fail()
    def test_raises(self): raise OSError
    @unittest.skip("no")
    def test_left(self): pass
    def test_part(self):
        for one in (1, 2):
            with self.subTest(one): self.assertEqual(one, 1)
class U(unittest.TestCase):
    @classmethod
    def setUpClass(cls): raise OSError
    def test_never(self): pass
'''


def run(passed=("a",), failed=(), skipped=()):
    return {"passed": list(passed), "failed": list(failed), "skipped": list(skipped)}


class CheckBuildTests(unittest.TestCase):
    def outcomes(self, text):
        with tempfile.TemporaryDirectory() as folder:
            file = pathlib.Path(folder, check_build.FILE)
            file.parent.mkdir(parents=True)
            file.write_text(text)
            target = pathlib.Path(folder, "result.json")
            subprocess.run([sys.executable, "-B", ROOT / "check_build.py", "run", folder, target], stdout=subprocess.DEVNULL, check=True)
            return check_build.outcomes(json.loads(target.read_text())["found"])

    def test_every_outcome_is_told_apart(self):
        self.assertEqual(self.outcomes(SAMPLE), {"passed": ["T.test_good"], "failed": ["T.test_bad", "T.test_part", "T.test_raises", "setUpClass (test_build.U)"], "skipped": ["T.test_left"]})

    def test_a_file_that_does_not_load_has_no_pass(self):
        found = self.outcomes("import nothing_like_this")
        self.assertEqual((found["passed"], len(found["failed"])), ([], 1))

    def test_only_what_got_worse_is_an_error(self):
        errors = lambda base, head: check_build.verdict({"base": base, "head": head, "red": [run(), run()]})
        self.assertEqual(errors([run(), run()], [run("ab"), run("ab")]), [])
        self.assertEqual(errors([run(failed="b"), run(failed="b")], [run(failed="b"), run(failed="b")]), [])
        for base, head in (([run("ab"), run("ab")], [run(failed="b"), run("ab")]), ([run(failed="b"), run("ab")], [run(failed="b"), run(failed="b")]),
                           ([run("ab"), run("ab")], [run(skipped="b"), run(skipped="b")]), ([run("ab"), run("ab")], [run(), run("ab")]),
                           ([run(), run()], [run(()), run(())]), ([run(), None], [run(), run()])):
            self.assertTrue(errors(base, head), (base, head))


if __name__ == "__main__":
    unittest.main()
