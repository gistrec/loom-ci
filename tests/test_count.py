import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import count

PROFILE = """\
version: 1
positions: line
events: Ir
summary: 160

ob=(1) /bin/driver
fl=(1) ???
fn=(1) main
0 10
cfn=(2) read
calls=1 0
0 150

fn=(2)
0 40
cfn=(3) item
calls=2 0
* 110
cfn=(4) read'2
calls=1 0
+0 20

fn=(3)
0 70
cfn=(2)
calls=1 0
0 40

totals: 160
"""


class CountTests(unittest.TestCase):
    def test_profile_separates_own_cost_from_calls(self):
        total, alone, calls = count.parse_callgrind(PROFILE.splitlines(True))
        self.assertEqual(total, 160)
        self.assertEqual(alone, {"main": 10, "read": 40, "item": 70})
        self.assertEqual(calls["read", "item"], 110)
        self.assertEqual(count.inclusive(alone, calls), {"main": 160, "read": 150, "item": 110})
        self.assertTrue(count.recursive("read", calls))
        self.assertFalse(count.recursive("main", calls))
        self.assertEqual(count.entered({"read", "item"}, calls), 150)

    def test_driver_imports_become_dependencies(self):
        targets = count.imported_targets("import Foundation\n@testable import LoomCore\nimport LoomSIMD\nimport LoomCore\n")
        self.assertEqual(targets, ["LoomCore", "LoomSIMD"])

    def test_cache_key_changes_with_everything_the_build_depends_on(self):
        keys = {count.cache_key(*values) for values in [("a", ["LoomCore"], False, "i"), ("b", ["LoomCore"], False, "i"), ("a", ["LoomSIMD"], False, "i"),
                                                        ("a", ["LoomCore"], True, "i"), ("a", ["LoomCore"], False, "j")]}
        self.assertEqual(len(keys), 5)


if __name__ == "__main__":
    unittest.main()
