"""PortablePDF as it is on loom against PortablePDF of the switch, which has the crate write the file.

The counted comparison gives both sides the composed letters and the slant of a font. Here nothing is given: the left side is the Swift of the base with its
own Rust library, and the right side calls Foundation. `run` needs fetch of rust_module.py before it, `systems` compares Linux and the Mac.
"""
import collections
import json
import os
import pathlib
import shutil
import statistics
import subprocess
import sys

import rust_module as module

HERE, WORK, OUT = module.HERE, module.WORK, module.OUT
SERVICES = "packages/PlatformServices/Sources/PlatformServices"
PAIRS = 7


def replaced(text, old, new):
    if text.count(old) != 1:
        raise SystemExit(f"end-to-end: {text.count(old)} places have {old[:80]!r}")
    return text.replace(old, new)


def between(text, first, last):
    start = text.index(first)
    return text[start:text.index(last, start)]


def driver(writer):
    """The driver of the counted run with the same inputs, but without the answers that it gives to both sides."""
    text = (HERE / "modules" / "pdf-writer" / "driver.swift").read_text()
    text = replaced(text, between(text, "// How Foundation composes letters is an input", "enum InstalledFonts {"), "")
    text = replaced(text, between(text, "        // Whether the style name of a font means", "    }\n}\n"), "        return faces\n")
    text = replaced(text, "        compositions = value.compositions\n        return PortablePDF.document(", f"        return {writer}.document(")
    text = replaced(text, "struct PlatformRegularFiles { var fonts: [[UInt8]], areSlanted: [Bool] }\n",
                    "struct PlatformRegularFiles {\n    var fonts: [[UInt8]], areSlanted: [Bool]\n    func whole(_ path: String) -> [UInt8]? { Int(path).flatMap { fonts.indices.contains($0) ? fonts[$0] : nil } }\n}\n")
    row = '        put(missing.input("20,000 letters, each in a missing font of its own"))\n'
    return replaced(text, row, row + '''        var han = Document(), codes = Random(11)
        (han.fonts, han.others, han.stores) = ([fonts[0]], 1, false)
        han.text = String(String.UnicodeScalarView((0 ..< 20_000).map { _ in Unicode.Scalar(UInt32(0x4E00 + codes.below(5000) * 4))! }))
        put(han.input("20,000 letters, 5,000 different ones that no font has"))
        for path in ["/usr/share/fonts/truetype/wqy/wqy-microhei.ttc", "/System/Library/Fonts/Supplemental/Arial Unicode.ttf"] {
            guard let font = FileManager.default.contents(atPath: path) else { continue }
            (han.fonts, han.others) = ([[UInt8](font)], 0)
            put(han.input("20,000 letters, 5,000 different ones of a font with \\(font.count >> 20) MB"))
            han.text = String(han.text.prefix(1000))
            put(han.input("1,000 letters of a font with \\(font.count >> 20) MB"))
        }
''')


def package(name, tree, writer):
    """A program around the untouched Swift of the base. `tree` has the Rust library that it links."""
    module.run(["git", "sparse-checkout", "add", "/packages/TelegramRust", "/core-xprojects/keep-c-functions.sh", f"/{SERVICES}/OpenTypeFont.swift", f"/{SERVICES}/PortablePDF.swift"], cwd=tree)
    if name == "right":
        switch(tree)
    module.run(["bash", "rust/app/build.sh"], cwd=tree, shown=True)
    folder = WORK / name
    shutil.copytree(WORK / "swift" / "Sources", folder / "Sources")
    shutil.copytree(tree / "packages/TelegramRust/Sources", folder / "Sources", dirs_exist_ok=True)
    measure = folder / "Sources" / "Measure"
    shutil.copyfile(WORK / "base" / SERVICES / "OpenTypeFont.swift", measure / "OpenTypeFont.swift")
    for source, copy in whole_files(folder):
        shutil.copyfile(source, copy)
    (measure / "driver.swift").write_text(driver(writer))
    if name == "right":
        for old in ("0-PortablePDF.swift", "1-PortablePDFTypeface.swift", "2-PortablePDFFile.swift"):
            (measure / old).unlink()
        for new in ("PortablePDF.swift", "OpenTypeFont.swift"):
            shutil.copyfile(tree / SERVICES / new, measure / new)
    library = tree / "rust/app/build"
    (folder / "Package.swift").write_text(f'''// swift-tools-version:6.0
import PackageDescription
let package = Package(name: "Measure", platforms: [.macOS(.v15)], targets: [
    .systemLibrary(name: "CTelegramRust"),
    .target(name: "TelegramRust", dependencies: ["CTelegramRust"], linkerSettings: [.unsafeFlags(["-L", "{library}", "-Xlinker", "-rpath", "-Xlinker", "{library}"]), .linkedLibrary("loom_bridge")]),
    .target(name: "PathRaster"),
    .executableTarget(name: "Measure", dependencies: ["PathRaster", "TelegramRust"]),
], swiftLanguageModes: [.v5])
''')
    module.run(["swift", "build", "-c", "release", "--product", "Measure"], cwd=folder, shown=True)
    return folder / ".build" / "release" / "Measure"


def whole_files(folder):
    """The files of module.json that are taken as they are, at the base and in a program. rust_module.py adds an empty line at their end, so they are copied again."""
    manifest, base = json.loads((HERE / "modules" / "pdf-writer" / "module.json").read_text()), WORK / "base"
    for target in manifest["targets"]:
        for number, file in enumerate(target["files"]):
            if isinstance(file, str):
                source = base / file
                for path in sorted(source.rglob("*.swift")) if source.is_dir() else [source]:
                    name = "-".join(path.relative_to(source).parts) if source.is_dir() else path.name
                    yield path, folder / "Sources" / target["name"] / f"{number}-{name}"


def switch(tree):
    """Until png-writer shares its compression, the port of PlatformDeflate from the measuring program stands in for it, in this checkout only."""
    port = (HERE / "modules" / "pdf-writer" / "driver.rs").read_text()
    library = tree / "rust" / "png-writer" / "src" / "lib.rs"
    text = library.read_text()
    if "fn zlib" not in text:
        library.write_text(text + "\npub fn zlib(bytes: &[u8]) -> Vec<u8> {\n    shared::zlib(bytes)\n}\n\n" + port[port.index("mod deflate {"):].replace("mod deflate {", "mod shared {", 1))


def checks():
    """The crate and the border of the switch: format, clippy and tests. All of them run, then a failure ends the job."""
    tree, failed = WORK / "crate" / "rust", []
    switch(WORK / "crate")
    steps = [(tree / "pdf-writer", ["cargo", "fmt", "--check"]), (tree / "pdf-writer", ["cargo", "clippy", "--offline", "--locked", "--no-deps", "--all-targets", "--", "-D", "warnings"]),
             (tree / "pdf-writer", ["cargo", "test", "--offline", "--locked"]), *((tree / "png-writer", command) for command in (["cargo", "fmt", "--check"], ["cargo", "clippy", "--offline", "--locked", "--no-deps", "--all-targets", "--", "-D", "warnings"],
                                                              ["cargo", "test", "--offline", "--locked"], ["cargo", "test", "--release", "--offline", "--locked"])),
             (tree / "app", ["rustfmt", "--edition", "2024", "--check", "src/pdf_writer.rs"]),
             (tree / "app", ["cargo", "check", "--offline", "--locked"])]
    for folder, command in steps:
        done = subprocess.run(command, cwd=folder, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        print(f"== {folder.name}: {' '.join(command)}: exit {done.returncode}\n{done.stdout[-12_000:]}", flush=True)
        if done.returncode:
            failed.append(" ".join(command))
    # A fault in the writing is reported at the end, so that the comparison still runs.
    (WORK / "failed.json").write_text(json.dumps(failed))
    if any("check --offline" in command or "test" in command for command in failed):
        raise SystemExit(f"checks: {failed}")


def untouched(folder):
    """The Swift files of the writer in the left program and at the base, by their git hashes. Only PlatformFonts.swift is a part of its file."""
    base, measure, rows = WORK / "base", folder / "Sources", []
    hash_of = lambda path: module.run(["git", "hash-object", "--no-filters", path], cwd=base).strip()
    at_base = lambda path: module.run(["git", "rev-parse", f"HEAD:{path}"], cwd=base).strip()
    for path, copy in whole_files(folder):
        rows.append((path.relative_to(base).as_posix(), hash_of(copy), at_base(path.relative_to(base).as_posix())))
    part = next((measure / "Measure").glob("*-PlatformFonts.swift")).read_text().removeprefix("import Foundation\n").strip()
    fonts = f"{SERVICES}/PlatformFonts.swift"
    if not part or part not in (base / fonts).read_text():
        raise SystemExit("end-to-end: the part of PlatformFonts.swift isn't in the file")
    rows.append((fonts, "a part of the file, word for word", at_base(fonts)))
    rows.append((f"{SERVICES}/OpenTypeFont.swift", hash_of(measure / "Measure" / "OpenTypeFont.swift"), at_base(f"{SERVICES}/OpenTypeFont.swift")))
    rust = "packages/TelegramRust/Sources/TelegramRust/TelegramRust.swift"
    rows.append((rust, hash_of(measure / "TelegramRust" / "TelegramRust.swift"), at_base(rust)))
    changed = module.run(["git", "status", "--porcelain", "--untracked-files=no", "--", "rust", "packages/PlatformServices", "packages/TelegramRust"], cwd=base).strip()
    wrong = [path for path, here, there in rows if here != there and " " not in here]
    if wrong or changed:
        raise SystemExit(f"end-to-end: the left side isn't the one of the base: {wrong} {changed}")
    return rows


def crash_reports(program, path, crashes):
    """The whole report of each process that ended, and five more tries from the same input: they tell if it always ends there."""
    for crash in crashes:
        index = crash.split(":")[0].removeprefix("input ")
        tries = [subprocess.run([program, "answer", path, index], text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=3600) for _ in range(5)]
        report = "\n\n".join(f"try {number}: exit {done.returncode}, {len(done.stdout.splitlines()):,} answers\n{done.stderr[-20_000:]}" for number, done in enumerate(tries, 1))
        (OUT / f"crash-{program.parents[2].name}-{path.stem}-{index}.txt").write_text(f"first: {crash}\n\n{report}\n")
        print(f"{program.parents[2].name} {path.stem} {crash}\n{report[:12_000]}", flush=True)


def compare(left, right, values):
    result, lines, are_same = {}, ["| Set | Inputs | A file from Swift | Different |", "|---|---:|---:|---:|"], True
    for title, count, seed, fixed in (("recorded", module.RECORDED_RANDOM, module.RECORDED_SEED, "fixed"), ("random", values["RANDOM_INPUTS"], values["SEED"], "only")):
        path = WORK / f"end-{title}.bin"
        module.run([left, "make", path, count, seed, fixed])
        names = module.names_of(path)
        (theirs, crashes), (ours, broken) = module.answers_of(left, path, len(names)), module.answers_of(right, path, len(names))
        crash_reports(left, path, crashes)
        crash_reports(right, path, broken)
        different = [index for index in range(len(names)) if theirs[index][:2] != ours[index][:2]]
        groups = collections.defaultdict(lambda: [0, 0, 0])
        for index, name in enumerate(names):
            groups[name][0] += 1
            groups[name][1] += theirs[index][1] == "+"
        for index in different:
            groups[names[index]][2] += 1
        lines += [f"| {title}: {name} | {found[0]:,} | {found[1]:,} | {found[2]:,} |" for name, found in groups.items()]
        lines.append(f"| **{title}, all, seed {seed}** | {len(names):,} | {sum(found[1] for found in groups.values()):,} | {len(different):,} |")
        are_same = are_same and not different and not crashes and not broken
        result[title] = {"inputs": len(names), "seed": int(seed), "different": len(different), "crashes": {"left": crashes, "right": broken}, "groups": groups,
                         "first": [{"index": index, "name": names[index], "left": theirs[index][:2], "right": ours[index][:2]} for index in different[:400]]}
        if title == "recorded":
            module.save("left-answers", [[name, *row[:2]] for name, row in zip(names, theirs)])
        wanted = set(different[:400])
        for index, (name, numbers, data) in enumerate(module.corpus(path) if wanted else ()):
            if index in wanted:
                (OUT / "different").mkdir(exist_ok=True)
                (OUT / "different" / f"{title}-{index}.bin").write_bytes(data)
                (OUT / "different" / f"{title}-{index}.txt").write_text(f"{name} {numbers}\n")
        print("\n".join(lines[-1:]), flush=True)
    module.save("end-to-end-compare", result)
    return lines, are_same


def measure(left, right):
    large = WORK / "end-large"
    large.mkdir()
    module.run([left, "large", large])
    cores = {max(os.sched_getaffinity(0))} if module.LINUX else None
    programs, rows, are_same = {"left": left, "right": right}, [], True
    lines = ["| Input | Swift on loom | The switch | Faster | One call adds, Swift | With the crate |", "|---|---:|---:|---:|---:|---:|"]
    for path in sorted(large.iterdir()):
        name = module.names_of(path)[0].split("/", 1)[1]
        samples, answers = {side: [] for side in programs}, {}
        for pair in range(PAIRS):
            for side in sorted(programs, reverse=pair % 2 == 0):
                answer, cpu, wall = module.timed(programs[side], path, cores)
                answers[side] = answer
                samples[side].append(cpu if module.LINUX else wall)
        faster = module.times_faster(samples["left"], samples["right"])
        times = {side: module.duration(module.spread(sum(runs, []))) for side, runs in samples.items()}
        peak = {side: [statistics.median(module.peak_of(program, path, calls) for _ in range(3)) for calls in (0, 1)] for side, program in programs.items()}
        added = {side: found[1] - found[0] for side, found in peak.items()}
        are_same = are_same and answers["left"] == answers["right"]
        rows.append({"name": name, "answers": answers, "samples": samples, "faster": faster, "peak": peak})
        lines.append(f"| {name} | {times['left']} | {times['right']} | {module.faster(faster)} | {added['left']:.3g} MiB | {added['right']:.3g} MiB |" + ("" if answers["left"] == answers["right"] else " ANSWERS DIFFER"))
        print(lines[-1], flush=True)
    module.save("end-to-end-measure", {"machine": module.machine(), "pairs": PAIRS, "rows": rows})
    return lines, are_same


def run():
    values = module.inputs()
    OUT.mkdir(exist_ok=True)
    left, right = package("left", WORK / "base", "PortablePDF"), package("right", WORK / "crate", "PortablePDF")
    files = untouched(WORK / "left")
    compared, same_files = compare(left, right, values)
    measured, same_large = measure(left, right)
    text = [f"# PortablePDF of loom against the adapter with the crate: {'the same bytes' if same_files and same_large else 'DIFFERENT'}", "",
            f"Base `{values['BASE_SHA']}`, crate `{values['CRATE_SHA']}`, {module.machine()}.", "",
            "## The left side is the Swift of the base", "", "| File | Hash in the program | Hash at the base |", "|---|---|---|", *(f"| {path} | {here} | {there} |" for path, here, there in files), "",
            "The Rust library that it calls for its fonts is built from the untouched base. The fonts of the documents lie in memory on both sides.", "",
            "## Answers", "", *compared, "", "## Speed and memory", "", *measured, "",
            f"{PAIRS} pairs of new processes in turns. {'Processor time on one core' if module.LINUX else 'Time from start to finish'}, the median with the least and the worst."]
    (OUT / "end-to-end.md").write_text("\n".join(text) + "\n")
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as file:
        file.write("\n".join(text) + "\n")
    if not same_files or not same_large:
        raise SystemExit("end-to-end: the files differ")
    if failed := json.loads((WORK / "failed.json").read_text()):
        raise SystemExit(f"checks: {failed}")


def systems():
    """Where the Swift of loom itself gives another file on the Mac than on Linux. That's no fault of the crate, it only has to be known."""
    linux, mac = (json.loads((HERE / "results" / f"rust-module-{name}" / "left-answers.json").read_text()) for name in ("linux", "mac"))
    if [row[0] for row in linux] != [row[0] for row in mac]:
        raise SystemExit("end-to-end: the two systems had other inputs")
    counts = collections.Counter(theirs[0] for theirs, ours in zip(linux, mac) if theirs != ours)
    text = [f"# Swift on Linux against Swift on the Mac: {sum(counts.values()):,} of {len(linux):,} recorded documents differ", "", "| Input | Documents that differ |", "|---|---:|",
            *(f"| {name} | {count:,} |" for name, count in counts.most_common())]
    print("\n".join(text))
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as file:
        file.write("\n".join(text) + "\n")


if __name__ == "__main__":
    {"checks": checks, "run": run, "systems": systems}[sys.argv[1]]()
