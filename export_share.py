"""Which share of a chat export of telegram-macos goes into building the HTML. Real exporter, real database, Release, Linux."""
import json
import os
import pathlib
import statistics
import subprocess
import sys

import check
import check_package as package

HERE = pathlib.Path(__file__).resolve().parent
WRITER, MANAGER = "Sources/ChatExport/ChatExportHtmlWriter.swift", "Sources/ChatExport/ChatExportManager.swift"
EDITS = [
    (MANAGER, "guard let view = blockingFirst(loadPage(anchor: anchor, isNew: { [afterIndex] index in afterIndex.map { index > $0 } ?? true }, hasMore: { $0.laterId != nil || $0.holeLater }), timeout: 90.0) else {",
     "guard let view = Stages.of(0, { blockingFirst(loadPage(anchor: anchor, isNew: { [afterIndex] index in afterIndex.map { index > $0 } ?? true }, hasMore: { $0.laterId != nil || $0.holeLater }), timeout: 90.0) }) else {"),
    (MANAGER, "try appendMessage(entry.message)", "try Stages.of(1) { try appendMessage(entry.message) }"),
    (MANAGER, "textHtml = ChatExportHtmlWriter.renderEntities(text: message.text, entities: message.textEntitiesAttribute?.entities ?? [])",
     "textHtml = Stages.of(2) { ChatExportHtmlWriter.renderEntities(text: message.text, entities: message.textEntitiesAttribute?.entities ?? []) }"),
    (MANAGER, "try writer.appendMessage(model)", "try Stages.of(3) { try writer.appendMessage(model) }"),
    (WRITER, "try handle.writeUTF8(string)", "try Stages.of(4) { try handle.writeUTF8(string) }"),
    (WRITER, "dayFormatter.string(from: date)", "Stages.of(5) { dayFormatter.string(from: date) }"),
    (WRITER, "fullDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(message.timestamp)))", "Stages.of(5) { fullDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(message.timestamp))) }"),
    (WRITER, "timeFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(message.timestamp)))", "Stages.of(5) { timeFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(message.timestamp))) }"),
]


def tree_of(out):
    sha = os.environ["BASE_SHA"]
    if not check.SHA.fullmatch(sha):
        raise SystemExit("share: the base is a full commit hash")
    return package.Tree({"base": sha, "head": sha, "package": "ChatExportUI", "system": "linux", "breakage": ""}, out)


def edit(folder):
    for name, old, new in EDITS:
        path = folder / name
        text = path.read_text()
        if text.count(old) != 1:
            raise SystemExit(f"share: {text.count(old)} places for {old!r}")
        path.write_text(text.replace(old, new))
    (folder / "Sources/ChatExport/Stages.swift").write_text((HERE / "share/Stages.swift").read_text())
    path, anchor = folder / "Tests/ChatExportTests/ChatExportRunTests.swift", "    func testAPageHoldsTheTextsTheirFormatAndTheFiles()"
    text = path.read_text()
    if text.count(anchor) != 1:
        raise SystemExit("share: no place for the test")
    helper = ("\nprivate extension SystemRandomNumberGenerator {\n    struct Fixed {\n        var state: UInt64\n        init(_ seed: UInt64) { state = seed }\n"
              "        mutating func below(_ limit: Int) -> Int {\n            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407\n            return Int(state >> 33) % limit\n        }\n    }\n}\n")
    path.write_text(text.replace(anchor, (HERE / "share/tests.swift").read_text() + anchor) + helper)


def measure(part, tree):
    part.data.update(tree.clone())
    engine = package.unpack_engine()
    tree.checkout("base")
    part.data["absent"] = tree.submodules(without=("submodules/tgcalls",))
    part.data["telegram_ios"] = tree.ios()
    library = package.native_engine(engine)
    environment = {**os.environ, "TELEGRAM_ENGINE": str(engine), "LD_LIBRARY_PATH": str(library)}
    edit(tree.package)
    scratch = pathlib.Path("build").resolve()
    place = ["-c", "release", "--package-path", str(tree.package), "--scratch-path", str(scratch), "-Xswiftc", "-enable-testing"]
    log = tree.out / "build.log"
    code = package.timed(["swift", "build", "--build-tests", *place], log, 3 * 3600, cwd=tree.root, env=environment)
    print("share: build exited", code, flush=True)
    if code:
        print("\n".join(package.build_errors(log.read_text(errors="replace"))), log.read_text(errors="replace")[-5000:], sep="\n")
        raise SystemExit("share: the build failed")
    counter = tree.out / "count.so"
    check.run(["gcc", "-O2", "-shared", "-fPIC", "-o", str(counter), str(HERE / "share/count.c")])
    folder = pathlib.Path(check.run(["swift", "build", "--show-bin-path", *place], env=environment).stdout.strip())
    program = next(folder.glob("*.xctest"))
    rows = []
    for test in ("testShareEnglish", "testShareRussian", "testShareRich"):
        for preload in ("", str(counter)):
            done = subprocess.run([str(program), f"ChatExportTests.ChatExportRunTests/{test}"], cwd=folder, env={**environment, **({"LD_PRELOAD": preload} if preload else {})},
                                  text=True, errors="replace", stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=3600)
            found = [json.loads(line[6:]) for line in done.stdout.splitlines() if line.startswith("SHARE ")]
            print(f"share: {test} exited {done.returncode} with {len(found)} rows", flush=True)
            if done.returncode or len(found) != 15:
                print(done.stdout[-6000:])
                raise SystemExit("share: the test failed")
            rows += found
    part.data["rows"] = rows
    report(rows, tree.out / "report.md")


def report(rows, path):
    lines = [next(line for line in open("/proc/cpuinfo") if "model name" in line).strip(), "",
             "| Input | Whole export | without the clocks | JSON instead | History | Message, all | Text | Writer | of it file | of it dates | HTML without file | HTML without file and dates |", "|" + "---|" * 12]
    middle = lambda values: statistics.median(values)
    ms = lambda value: f"{value / 1e6:.1f}"
    for name in dict.fromkeys(row["input"] for row in rows):
        plain = [row for row in rows if row["input"] == name and not row["counts"]]
        html = [row for row in plain if row["format"] == "html"][1:]
        total = middle([row["total"][0] for row in html])
        stage = lambda key: middle([row["stages"][key][0] for row in html])
        built = middle([row["stages"]["text"][0] + row["stages"]["writer"][0] - row["stages"]["file"][0] for row in html])
        pure = middle([row["stages"]["text"][0] + row["stages"]["writer"][0] - row["stages"]["file"][0] - row["stages"]["dates"][0] for row in html])
        others = [ms(middle([row["total"][0] for row in plain if row["format"] == kind][1:])) for kind in ("off", "json")]
        lines.append(f"| {name} | {ms(total)} ms | {others[0]} | {others[1]} | " + " | ".join(ms(stage(key)) for key in package_stages) + f" | {ms(built)} ({built / total:.0%}) | {ms(pure)} ({pure / total:.0%}) |")
    lines += ["", "Allocations on the export's thread, for one message:", "", "| Input | Whole export | Text | Writer | of it file | of it dates | Bytes, whole | Bytes, text and writer | Page, bytes |", "|" + "---|" * 9]
    for name in dict.fromkeys(row["input"] for row in rows):
        row = [row for row in rows if row["input"] == name and row["counts"] and row["format"] == "html"][-1]
        each = lambda pair, index: f"{pair[index] / 20_000:.1f}"
        stages = row["stages"]
        lines.append(f"| {name} | {each(row['total'], 1)} | " + " | ".join(each(stages[key], 1) for key in ("text", "writer", "file", "dates")) + f" | {each(row['total'], 2)} | {(stages['text'][2] + stages['writer'][2]) / 20_000:.0f} | {sorted(row['pages'])} |")
    path.write_text("\n".join(lines) + "\n")
    print(path.read_text())


package_stages = ("history", "message", "text", "writer", "file", "dates")


if __name__ == "__main__":
    out = pathlib.Path("out").resolve()
    out.mkdir(exist_ok=True)
    tree = tree_of(out)
    job = {"engine": package.engine, "measure": measure}[sys.argv[1]]
    part = package.Part(sys.argv[1], tree.values, out)
    with part.running():
        job(part, tree)
