import pathlib
import sys
import tempfile
import unittest
import unittest.mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import rust_module


class CutTests(unittest.TestCase):
    TEXT = "a1\na2\nb\nc\nend\nb\nd\n"

    def test_lines_ranges_and_the_end(self):
        self.assertEqual(rust_module.cut(self.TEXT, [["^a"], ["^b", "^end"], ["^d", None]]), "a1\na2\nb\nc\nd\n")

    def test_a_pattern_without_a_line_is_an_error(self):
        for keep in ([["x"]], [["^a", "x"]]):
            with self.assertRaises(SystemExit):
                rust_module.cut(self.TEXT, keep)


class RustCodeTests(unittest.TestCase):
    def test_comments_are_found_and_strings_are_not_comments(self):
        text = "fn a<'a>(x: &'a str) {\n let y = \"// no\"; let z = r#\"/* \"no\" */\"#; let q = '\"'; // yes\n b\"/*\"; '\\''; /* two\n lines */ }\n/// doc\n"
        code, comments = rust_module.code_and_comments(text)
        self.assertEqual(comments, [2, 3, 5])
        self.assertIn("&'a str", code)
        self.assertNotIn("no", code)

    def broken(self, files, dependencies=(), kind="lib"):
        with tempfile.TemporaryDirectory() as folder:
            crate = pathlib.Path(folder)
            for name, text in files.items():
                (crate / name).parent.mkdir(parents=True, exist_ok=True)
                (crate / name).write_text(text)
            packages = [{"id": "own", "name": "own", "source": None, "manifest_path": str(crate / "Cargo.toml"), "targets": [{"kind": [kind]}]}]
            packages += [{"id": name, "name": name, "source": source, "manifest_path": "/x/Cargo.toml", "targets": []} for name, source in dependencies]
            nodes = [{"id": package["id"], "dependencies": [name for name, _ in dependencies] if package["id"] == "own" else []} for package in packages]
            return rust_module.broken_rules(crate, {"packages": packages, "resolve": {"nodes": nodes}})

    def test_a_clean_crate(self):
        self.assertEqual(self.broken({"src/lib.rs": "#![forbid(unsafe_code)]\nconst A: &str = \"unsafe // text\";\n"}, [("sister", None)]), [])

    def test_each_broken_rule(self):
        self.assertEqual(self.broken({"src/lib.rs": "// #![forbid(unsafe_code)]\n"}), ["src/lib.rs has no #![forbid(unsafe_code)]", "src/lib.rs:1 has a comment"])
        self.assertEqual(self.broken({"src/lib.rs": "#![forbid(unsafe_code)]", "tests/a.rs": "unsafe fn a() {}"}), ["tests/a.rs has unsafe code"])
        self.assertEqual(self.broken({"src/lib.rs": "#![forbid(unsafe_code)]"}, [("rand", "registry+x")], "custom-build"), ["own has a custom-build", "rand is an outside package"])


class ReadFilesTests(unittest.TestCase):
    KNOWN = {"packages/A/Templates/x.css", "packages/A/words.swift", "fonts/a.ttf", "fonts/b.ttf", "rust/a/src/lib.rs", "rust/b/tests/swift.bin"}

    def test_files_and_folders_outside_of_rust(self):
        sources = {"rust/a/src/deep/template.rs": 'include_str!(concat!("../../../../packages/A/Templates/", $name))',
                   "rust/a/build.rs": 'const SOURCE: &str = "../../packages/A/words.swift";',
                   "rust/a/tests/font.rs": 'const FONT: &str = "/../../fonts/a.ttf"; read("fonts/b.ttf"); tokenize("../../swift"); include_bytes!("../../b/tests/swift.bin")'}
        self.assertEqual(rust_module.read_files(sources, self.KNOWN), (["fonts/a.ttf", "fonts/b.ttf", "packages/A/Templates", "packages/A/words.swift"], []))

    def test_what_the_compiler_needs_and_the_commit_lacks(self):
        sources = {"rust/a/src/lib.rs": 'include_bytes!(\n    "../../../fonts/c.ttf"\n)', "rust/a/build.rs": 'read("../../packages/A/gone.swift")',
                   "rust/a/src/b.rs": 'include_str!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../fonts/d.ttf"))'}
        self.assertEqual(rust_module.read_files(sources, self.KNOWN), ([], ["rust/a/src/lib.rs reads fonts/c.ttf", "rust/a/build.rs reads packages/A/gone.swift", "rust/a/src/b.rs reads fonts/d.ttf"]))


class AnswerTests(unittest.TestCase):
    def test_where_swift_ends_rust_still_has_to_answer(self):
        swift = [("1", "+", 5), ("0", "X", 0), ("0", "X", 0), ("2", "+", 1), ("0", "-", 1)]
        rust = [("1", "+", 9), ("7", "+", 1), ("0", "P", 1), ("3", "+", 1), ("0", "-", 1)]
        self.assertEqual(rust_module.compared(["a"] * 5, swift, rust), ([2, 3], 1))

    def test_a_panic_of_the_old_code_may_be_repaired_but_not_kept(self):
        self.assertEqual(rust_module.compared(["a"] * 2, [("0", "P", 0)] * 2, [("7", "+", 0), ("0", "P", 0)]), ([1], 1))

    def test_one_changed_answer_changes_only_its_line(self):
        names = ["random/a", "random/b"] * 70
        rows = [(f"{index:x}", "+", 0) for index in range(140)]
        lines = rust_module.recorded_lines(names, rows)
        self.assertEqual([line.split()[:2] for line in lines], [["random/a", "0"], ["random/a", "64"], ["random/b", "0"], ["random/b", "64"]])
        rows[139] = ("0", "-", 0)
        self.assertEqual([old == new for old, new in zip(lines, rust_module.recorded_lines(names, rows))], [True, True, True, False])


class CrateTests(unittest.TestCase):
    OUTPUT = ("     Running unittests src/lib.rs (target/release/deps/a-1)\n\ntest band::tests::one ... ok\n\ntest result: ok. 1 passed; 0 failed; 0 ignored; 0 measured\n"
              "     Running tests/color/main.rs (target/release/deps/color-1)\ntest looks::two ... FAILED\ntest slow ... ignored, takes long\n"
              "test result: FAILED. 0 passed; 1 failed; 1 ignored; 0 measured\n     Running tests/swift.rs (target/release/deps/swift-1)\n"
              "test stops - should panic ... ok\ntest result: ok. 1 passed; 0 failed; 0 ignored; 0 measured\n")

    def test_names_have_their_file(self):
        self.assertEqual(rust_module.tests_of(self.OUTPUT), ({"passed": ["lib::band::tests::one", "swift::stops"], "failed": ["color::looks::two"], "ignored": ["color::slow"]}, True))

    def test_a_lost_name_is_noticed(self):
        self.assertFalse(rust_module.tests_of(self.OUTPUT.replace("test looks::two ... FAILED\n", ""))[1])

    def test_only_a_fault_of_the_base_is_old(self):
        test = ["cargo", "test"]
        self.assertTrue(rust_module.is_old(test, self.OUTPUT, self.OUTPUT))
        self.assertFalse(rust_module.is_old(test, self.OUTPUT.replace("FAILED", "ok").replace("0 passed; 1 failed", "1 passed; 0 failed"), self.OUTPUT))
        self.assertFalse(rust_module.is_old(test, self.OUTPUT, "error: could not compile\n"))
        clippy = ["cargo", "clippy"]
        self.assertTrue(rust_module.is_old(clippy, "error: a\nerror: b\n", "error: a\n"))
        self.assertFalse(rust_module.is_old(clippy, "error: a\n", "error: a\nerror: a\n"))

    def test_crates_that_depend_on_a_changed_one_are_checked(self):
        rust = pathlib.Path("/r/rust")
        names = {"own": [], "shared": [], "user": ["shared"], "far": ["user"], "other": []}
        metadata = {"packages": [{"id": name, "name": f"telegram-{name}", "source": None, "manifest_path": f"/r/rust/{name}/Cargo.toml"} for name in names],
                    "resolve": {"nodes": [{"id": name, "dependencies": uses} for name, uses in names.items()]}}
        found = rust_module.touched_crates(["rust/Cargo.lock", "rust/shared/src/lib.rs", "rust/gone/src/lib.rs"], metadata, rust, "own")
        self.assertEqual(found, {name: f"telegram-{name}" for name in ("far", "own", "shared", "user")})


class VerdictTests(unittest.TestCase):
    def test_the_old_crate_takes_the_place_of_swift(self):
        values = {"CRATE_SHA": "a" * 40, "REFERENCE": "crate"}
        checked = {"crates": {"a": {"problems": [], "steps": [{"name": "x", "passed": True}]}}}
        entry = {"repeats": True, "old": {"kinds": {kind: {"inputs": 3, "accepted": 1} for kind in rust_module.KINDS}}, "rust": {"release": {"different": 0}, "checked": {"different": 0}}}
        measured = {"rows": [{"name": "a", "answers": {"old": ["1", "+"], "rust": ["1", "+"]}}]}
        self.assertEqual(rust_module.problems_of(values, checked, {"recorded": entry}, measured), [])
        measured["rows"][0]["answers"]["rust"] = ["2", "+"]
        self.assertEqual(rust_module.problems_of(values, checked, {"recorded": entry}, measured), ["other answers for a"])

    def test_a_crate_as_reference_needs_a_crate(self):
        environment = {"BASE_SHA": "a" * 40, "MODULE": "plain-pictures", "RANDOM_INPUTS": "1", "SEED": "1", "PAIRS": "1", "REFERENCE": "crate"}
        with unittest.mock.patch.dict(rust_module.os.environ, environment):
            self.assertRaises(SystemExit, rust_module.inputs)

    def test_a_mutant_that_no_test_sees_fails(self):
        values = {"CRATE_SHA": "", "MUTANT_SHA": "a" * 40}
        with unittest.mock.patch.object(rust_module, "LINUX", True):
            count = lambda broken: len(rust_module.problems_of(values, None, None, None, broken))
            seen = count({"built": True, "failed": ["swift::a"]})
            self.assertEqual([count(None), count({"built": False, "failed": []}), count({"built": True, "failed": []})], [seen + 1] * 3)

    def test_a_run_without_evidence_fails(self):
        values = {"CRATE_SHA": "a" * 40}
        self.assertEqual(len(rust_module.problems_of(values, None, None, None)), 3)
        kinds = {kind: {"inputs": 3, "accepted": 0} for kind in rust_module.KINDS}
        answers = {"recorded": {"repeats": False, "swift": {"kinds": kinds}, "rust": {"release": {"different": 1}}}}
        self.assertEqual(len(rust_module.problems_of(values, {"crates": {"a": {"problems": [], "steps": [{"name": "x", "passed": False}]}}}, answers, {"rows": []})), 6)


if __name__ == "__main__":
    unittest.main()
