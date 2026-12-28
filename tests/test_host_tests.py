import pathlib, sys, tempfile, unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import host_tests

HEAD = "import os, time, unittest\n"
OUTCOMES = HEAD + '''
class T(unittest.TestCase):
    def test_good(self): pass
    def test_bad(self): self.fail()
    def test_raises(self): raise OSError
    def test_leaves(self): raise SystemExit(0)
    @unittest.skip("no")
    def test_skipped(self): pass
    @unittest.expectedFailure
    def test_known(self): self.fail()
    @unittest.expectedFailure
    def test_surprise(self): pass
    def test_part(self):
        for one in (1, 2):
            with self.subTest(one): self.assertEqual(one, 1)
    def test_cleaned(self): self.addCleanup(self.fail)
class SetUp(unittest.TestCase):
    @classmethod
    def setUpClass(cls): raise OSError
    def test_never(self): pass
class TearDown(unittest.TestCase):
    @classmethod
    def tearDownClass(cls): raise OSError
    def test_before(self): pass
class Left(unittest.TestCase):
    @classmethod
    def setUpClass(cls): raise unittest.SkipTest("no")
    def test_left(self): pass
'''
KNOWN = {"T.test_good": "passed", "T.test_skipped": "skipped", "T.test_known": "skipped", "Left.test_left": "skipped"}


class HostTests(unittest.TestCase):
    def run_text(self, text, seconds=30):
        with tempfile.TemporaryDirectory() as folder:
            pathlib.Path(folder, "test_sample.py").write_text(text)
            return host_tests.run_file(folder, "test_sample.py", pathlib.Path(folder, "sample.log"), seconds)

    def test_every_outcome_is_told_apart(self):
        result, reason = self.run_text(OUTCOMES)
        self.assertIsNone(reason)
        self.assertEqual({name: outcome for name, outcome in result["tests"].items() if outcome != "failed"}, KNOWN)
        self.assertEqual((result["ran"], len(result["tests"]), result["exit"]), (12, 12, 1))

    def test_a_good_file_ends_with_nothing(self):
        self.assertEqual(self.run_text(HEAD + "class T(unittest.TestCase):\n    def test_a(self): pass\n"), ({"exit": 0, "ran": 1, "tests": {"T.test_a": "passed"}}, None))

    def test_a_file_without_a_whole_result_is_an_error(self):
        case = HEAD + "class T(unittest.TestCase):\n    def test_a(self): "
        twice = "\ndef load_tests(loader, tests, pattern): return unittest.TestSuite([tests, tests])\n"
        for text, says in (("import nothing_like_this", "could not be loaded"), (case + "os._exit(0)", "no result, exit 0"), (case + "os.abort()", "no result, exit -"), (case + "pass" + twice, "twice")):
            result, reason = self.run_text(text)
            self.assertIsNone(result, text)
            self.assertIn(says, reason)
        self.assertEqual(self.run_text(case + "time.sleep(60)", 2), (None, "ran out of time after 2 seconds"))


if __name__ == "__main__":
    unittest.main()
