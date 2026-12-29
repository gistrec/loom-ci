import contextlib
import copy
import io
import pathlib
import struct
import tempfile
import types
import unittest
from unittest import mock

import compare_code as cc


def mach_o(text, names, objects=(), relocation=None, strings=b"", kind=1):
    """A small Mach-O file for arm64 with one function per name, each of eight bytes."""
    sections, table, rows = [("__text", "__TEXT", text), ("__cstring", "__TEXT", strings)], b"\0", []
    for index, name in enumerate(names):
        rows.append(struct.pack("<IBBHQ", len(table), 0xF, 1, 0, 8 * index))
        table += name.encode() + b"\0"
    for name in objects:
        rows.append(struct.pack("<IBBHQ", len(table), 0x66, 0, 1, 0))
        table += name.encode() + b"\0"
    size = 72 + 80 * len(sections)
    place = 32 + size + 24
    body, headers, address = b"", b"", 0
    for name, segment, data in sections:
        count = 1 if relocation is not None and name == "__text" else 0
        headers += struct.pack("<16s16sQQIIIIIIII", name.encode(), segment.encode(), address, len(data), place + len(body), 2, place + len(text) + len(strings) if count else 0, count, 0, 0, 0, 0)
        body += data
        address += len(data)
    body += struct.pack("<II", 4, relocation | 1 << 27 | 2 << 28) if relocation is not None else b""
    command = struct.pack("<II16sQQQQIIII", 0x19, size, b"", 0, address, 0, 0, 7, 7, len(sections), 0) + headers
    symbols = struct.pack("<IIIIII", 2, 24, place + len(body), len(rows), place + len(body) + 16 * len(rows), len(table))
    return b"\xcf\xfa\xed\xfe" + struct.pack("<IIIIIII", 0x0100000C, 0, kind, 2, len(command) + 24, 0, 0) + command + symbols + body + b"".join(rows) + table


CODE = bytes(range(16))


class ImageTests(unittest.TestCase):
    def facts(self, data):
        with tempfile.TemporaryDirectory() as box:
            path = pathlib.Path(box, "a.o")
            path.write_bytes(data)
            return cc.object_facts(path)

    def test_the_folder_of_a_side_is_no_difference_and_code_is(self):
        one, _ = self.facts(mach_o(CODE, ["_a", "_b"], strings=b"/w/side-base/source/build-base/A.swift\0"))
        self.assertEqual(one, self.facts(mach_o(CODE, ["_a", "_b"], strings=b"/w/side-head/source/build-head/A.swift\0"))[0])
        for other in (mach_o(CODE[::-1], ["_a", "_b"], strings=b"/w/side-base/source/build-base/A.swift\0"), mach_o(CODE, ["_a", "_b"], strings=b"/w/side-base/source/build-base/B.swift\0")):
            self.assertNotEqual(one, self.facts(other)[0])

    def test_a_relocation_counts_by_the_name_of_its_symbol(self):
        first, _ = self.facts(mach_o(CODE, ["_a", "_b"], relocation=1))
        moved, _ = self.facts(mach_o(CODE, ["_c", "_a", "_b"], relocation=2))
        other, _ = self.facts(mach_o(CODE, ["_a", "_b"], relocation=0))
        self.assertEqual(first["run"]["__TEXT,__text"], moved["run"]["__TEXT,__text"])
        self.assertNotEqual(first["run"]["__TEXT,__text"], other["run"]["__TEXT,__text"])

    def test_the_same_bytes_under_other_names_are_other_code(self):
        self.assertNotEqual(self.facts(mach_o(CODE, ["_a", "_b"]))[0], self.facts(mach_o(CODE, ["_b", "_a"]))[0])

    def test_another_kind_of_file_is_refused(self):
        with self.assertRaises(ValueError):
            cc.Image(b"\xca\xfe\xba\xbe" + bytes(40))

    def test_the_place_of_a_function_and_the_order_of_the_objects(self):
        with tempfile.TemporaryDirectory() as box:
            path = pathlib.Path(box, "a")
            path.write_bytes(mach_o(CODE, ["_a", "_b"], ["/w/side-head/x.o", "/w/side-head/y.o"], kind=8))
            facts, symbols = cc.program_facts(path, {"_b"})
        self.assertEqual(facts["objects"], ["/w/side-side/x.o", "/w/side-side/y.o"])
        self.assertEqual({key: facts["functions"]["_b"][key] for key in ("address", "size", "line", "before", "after", "bytes")}, {"address": 8, "size": 8, "line": 8, "before": "_a", "after": "", "bytes": cc.digest(CODE[8:])})
        self.assertEqual([name for _, _, name in symbols], ["_a", "_b"])


class CompareTests(unittest.TestCase):
    def setUp(self):
        code = lambda value: {"run": {"__TEXT,__text": [[8, 4, value, ""]]}, "about": {"__DWARF,__debug_info": [[1, 1, "d", ""]]}}
        function = {"address": 8, "size": 8, "line": 8, "page": 8, "bytes": "x", "before": "_a", "after": "_c"}
        self.one = {"objects": {**{key: code("x") for key in cc.WATCHED}, "Other.build/A.swift.o": code("y")}, "beside": {"x": [1, "a"], "y": [1, "b"]}, "mapped": ["/usr/lib/a", "/w/lib.dylib"], "available": {"lib.dylib": {"mapped": True, "sha256": "1", **code("r")}},
                    "program": {"sections": {"__TEXT,__text": [0, 16, "p"]}, "libraries": ["/usr/lib/a"], "objects": ["x.o", "y.o"], "functions": {"_b": function}}}
        self.other = copy.deepcopy(self.one)

    def test_two_equal_builds(self):
        found = cc.compare(self.one, self.other)
        self.assertTrue(found["watched_code_equal"] and found["order_of_objects"]["equal"] and found["libraries_named"]["equal"])
        self.assertEqual((found["objects_with_other_code"], found["functions"], found["functions_moved"], found["program_sections"], found["available"], found["mapped"]["equal"], found["beside_the_program"]), ({}, {"_b": []}, 0, [], {"lib.dylib": {"mapped": [True, True], "same_file": True, "run": []}}, True, {}))

    def test_every_difference_has_its_own_place(self):
        self.other["objects"][cc.WATCHED[0]]["run"]["__TEXT,__text"][0][2] = "z"
        self.other["objects"][cc.WATCHED[1]]["about"] = {}
        self.other["objects"]["New.build/B.swift.o"] = self.other["objects"].pop("Other.build/A.swift.o")
        self.other["program"]["functions"]["_b"].update(address=24, line=24)
        self.other["program"]["objects"] = ["y.o", "x.o", "z.o"]
        self.other["available"]["lib.dylib"].update(sha256="2", mapped=None)
        self.other["mapped"] = None
        self.other["beside"] = {"x": [2, "c"], "y": [1, "b"]}
        found = cc.compare(self.one, self.other)
        self.assertFalse(found["watched_code_equal"])
        self.assertEqual(sorted(found["objects_with_other_code"]), ["New.build/B.swift.o", "Other.build/A.swift.o", cc.WATCHED[0]])
        self.assertEqual((found["objects_only_about"], found["functions"], found["moved_by"], found["functions_moved"]), ([cc.WATCHED[1]], {"_b": ["address", "line"]}, [16], 1))
        self.assertEqual(found["order_of_objects"], {"equal": False, "same_until": 0, "of": [2, 3], "only_first": [], "only_second": ["z.o"]})
        self.assertEqual((found["available"], found["mapped"], found["beside_the_program"]), ({"lib.dylib": {"mapped": [True, None], "same_file": False, "run": []}}, "no whole list from dyld", {"x": [[1, "a"], [2, "c"]]}))


class MappedTests(unittest.TestCase):
    COMMAND = ["/x/xctest", "-XCTest", "PlatformServicesTests.PlatformTimerTests", "/w/side-head/a.xctest"]

    def asked(self, said, code=0):
        with mock.patch.object(cc.subprocess, "run", return_value=types.SimpleNamespace(stdout="", stderr=said, returncode=code)) as run, contextlib.redirect_stdout(io.StringIO()):
            return cc.mapped(self.COMMAND, {"A": "1"}, "/w"), run.call_args

    def test_no_test_runs_and_every_image_is_named(self):
        whole = "dyld[12]: <9C2D-AB> /w/side-head/a.xctest/Contents/MacOS/a\ndyld[12]: /usr/lib/b.dylib\n"
        found, call = self.asked(whole)
        self.assertEqual(found, ["/w/side-head/a.xctest/Contents/MacOS/a", "/usr/lib/b.dylib"])
        self.assertEqual((call.args[0], call.kwargs["env"]), (["/x/xctest", "-XCTest", "PlatformServicesTests.NoSuchClass", "/w/side-head/a.xctest"], {"A": "1", "DYLD_PRINT_LIBRARIES": "1"}))
        self.assertEqual(self.asked(whole + "Executed 0 tests\n", 1)[0], found)
        # The launcher alone, another bundle, a crash, and an xctest that did not get to its end.
        for said, code in (("dyld[12]: /usr/lib/b.dylib\n", 0), (whole.replace("side-head", "side-base"), 0), (whole, -11), (whole, 1), ("", 0)):
            self.assertIsNone(self.asked(said, code)[0])
        with self.assertRaisesRegex(SystemExit, "a test ran"):
            self.asked("Test Case '-[T.PlatformTimerTests testX]' started\n")


class CollectTests(unittest.TestCase):
    def test_a_library_counts_as_mapped_by_its_path(self):
        with tempfile.TemporaryDirectory() as box:
            root = pathlib.Path(box).resolve()
            scratch = root / "side-head/build-head"
            debug, rust = scratch / "debug", root / "side-head/source/rust/app/build"
            for key in cc.WATCHED:
                (debug / key).parent.mkdir(parents=True, exist_ok=True)
                (debug / key).write_bytes(mach_o(CODE, ["_a", "_b"]))
            bundle = debug / "P.xctest"
            (bundle / "Contents/MacOS").mkdir(parents=True)
            (bundle / "Contents/MacOS/P.other").write_text("x")
            (bundle / "Contents/MacOS/P").write_bytes(mach_o(CODE, ["_a", "_b"], ["/w/x.o"], kind=8))
            rust.mkdir(parents=True)
            for place in (debug / "lib.dylib", rust / "lib.dylib"):
                place.write_bytes(mach_o(CODE, ["_r"], kind=6))
            (root / "out").mkdir()
            with mock.patch.object(cc, "listing", lambda path: b""):
                facts = cc.collect("head", bundle, scratch, root / "out", [str(rust / "lib.dylib"), "/usr/lib/lib.dylib"])
        self.assertEqual({name: row["mapped"] for name, row in facts["available"].items()}, {"build-side/debug/lib.dylib": False, "source/rust/app/build/lib.dylib": True})
        self.assertEqual({name: row[0] for name, row in facts["beside"].items()}, {"Contents/MacOS/P.other": 1})
        self.assertTrue(facts["mapped"][0].endswith("/side-side/source/rust/app/build/lib.dylib"))


class SideTests(unittest.TestCase):
    def tree(self):
        asked = []
        tree = cc.cp.Tree({"base": "b" * 40, "head": "h" * 40, "package": "P"}, pathlib.Path("out"))
        tree.git = lambda *words: asked.append(words[-1][0])
        return tree, asked

    def test_every_commit_goes_into_every_folder(self):
        self.assertEqual({(label, commit) for _, label, commit in cc.BUILDS}, {(a, b) for a in ("base", "head") for b in ("base", "head")})
        names = [name for name, _, _ in cc.BUILDS]
        self.assertTrue(all(one in names and other in names for one, other in cc.PAIRS))
        for label, commit in (("base", "head"), ("head", "base"), ("head", "head")):
            tree, asked = self.tree()
            with cc.side_of(commit):
                tree.checkout("base")
                tree.checkout(label)
            self.assertEqual(asked, ["b", commit[0]])

    def test_another_order_of_checkouts_is_refused(self):
        for labels in (["base"], ["head", "base"], ["base", "head", "head"]):
            tree, _ = self.tree()
            with self.assertRaisesRegex(SystemExit, "checked out"), cc.side_of("head"):
                for label in labels:
                    tree.checkout(label)

    def test_the_commits_that_were_built_are_read_back(self):
        values = {"base": "b" * 40, "head": "h" * 40}
        for there, ios, words in (("c" * 40, cc.MEASURED_IOS, "base was built from c"), ("b" * 40, "d" * 40, "with telegram-ios d")):
            part = types.SimpleNamespace(data={}, write=lambda: None)
            with mock.patch.object(cc, "machine", lambda: {"image": "1"}), mock.patch.dict(cc.os.environ, {"IMAGE": "1"}), mock.patch.object(cc, "side_of", lambda commit: mock.MagicMock()), mock.patch.object(cc.cu, "built_side", return_value={}), \
                    mock.patch.object(cc.check, "run", lambda command, cwd: types.SimpleNamespace(stdout=ios if str(cwd).endswith("telegram-ios") else there)), self.assertRaisesRegex(SystemExit, words):
                cc.mac(part, values, pathlib.Path("out"))

    def test_libraries_of_another_engine_are_refused(self):
        for ios, words in ((cc.MEASURED_IOS, None), ("d" * 40, "come from telegram-ios d")):
            with tempfile.TemporaryDirectory() as box, contextlib.chdir(box) if hasattr(contextlib, "chdir") else mock.patch.object(cc.pathlib.Path, "resolve", lambda path: pathlib.Path(box, path)), contextlib.redirect_stdout(io.StringIO()):
                values = {"BASE_SHA": "b" * 40, "HEAD_SHA": "c" * 40, "PACKAGE": "PlatformServices", "CLASSES": "PlatformServicesTests.PlatformTimerTests", "SYSTEM": "mac", "ID": "x", "GITHUB_RUN_ID": "1", "GITHUB_SHA": "s"}
                with mock.patch.dict(cc.os.environ, values), mock.patch.object(cc.cp, "native_libraries", lambda part, tree: part.data.update(libraries={"telegram_ios": ios})), self.assertRaises(SystemExit) as end:
                    cc.main("native")
                self.assertIn(words or "0", str(end.exception))

    def test_another_image_stops_before_the_first_build(self):
        for image, wanted in (("2", "1"), ("", "1"), ("1", "")):
            part = types.SimpleNamespace(data={}, write=lambda: None)
            with mock.patch.object(cc, "machine", lambda: {"image": image}), mock.patch.dict(cc.os.environ, {"IMAGE": wanted}), mock.patch.object(cc.cu, "built_side", side_effect=AssertionError), self.assertRaisesRegex(SystemExit, "the measurement ran on"):
                cc.mac(part, {}, pathlib.Path("out"))


if __name__ == "__main__":
    unittest.main()
