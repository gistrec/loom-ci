"""Hold a switch against the commit before it: the app calls a Rust crate where it had Swift code.

Both sides are the same driver around the Swift files of one commit, linked with the Rust library that the commit builds for the app.
So a call is measured as the app makes it, with everything that Swift hands to Rust and gets back.

Steps: fetch, build, check, compare, measure, report. Each writes out/<step>.json, and only `report` fails on what the others found.
"""
import collections
import hashlib
import json
import os
import pathlib
import re
import shutil
import statistics
import sys

# The checks of the crates are the ones of rust-module with the crate at the base as the reference.
os.environ.update(CRATE_SHA=os.environ.get("HEAD_SHA", ""), REFERENCE="crate", MUTANT_SHA="")

import rust_module as common
from rust_module import OUT, WORK, SHOWN, run, save, saved

SIDES = {"old": WORK / "base", "new": WORK / "crate"}
BRIDGE = "packages/TelegramRust"
LOOM = "packages/Loom/"


def of_side(module, side):
    """The module with the files of one side, and with one value where a file has one for each side."""
    for target in module["targets"]:
        for file in target["files"]:
            if isinstance(file, dict) and file.get("only", side) not in SIDES:
                raise SystemExit(f"rust-switch: {file['path']} can only be on the old or the new side")
    chosen = lambda value: value[side] if isinstance(value, dict) and set(value) == {"old", "new"} else value
    targets = [{**target, "files": [file if isinstance(file, str) else {key: chosen(value) for key, value in file.items() if key != "only"} for file in target["files"] if isinstance(file, str) or file.get("only", side) == side]} for target in module["targets"]]
    return {**module, "targets": targets}


def written_twice(module):
    """What module.json puts around or takes out of a file in another way for each side. Everything else is the same text in both programs."""
    return [{"path": file["path"], "rule": key, **value} for target in module["targets"] for file in target["files"] if isinstance(file, dict)
            for key, value in file.items() if isinstance(value, dict) and value["old"] != value["new"]]


def on_one_side(module):
    return {side: [file["path"] for target in module["targets"] for file in target["files"] if isinstance(file, dict) and file.get("only") == side] for side in SIDES}


def missing(tree, paths):
    """Files that module.json names for a side and that its commit doesn't have. A link counts as missing without its target."""
    return [path for path in paths if not (tree / path).is_file()]


def function_of(name):
    """An input is called `kind/function: what is special`."""
    return name.split("/", 1)[1].split(": ")[0]


def program_of(side):
    return WORK / side / ".build" / "release" / "Measure"


def digest_of(path):
    with open(path, "rb") as file:
        return hashlib.sha256(file.read()).hexdigest()


def write_side(folder, module, side):
    tree, package = SIDES[side], WORK / side
    common.write_package(folder, of_side(module, side), tree, package)
    with open(package / "Package.swift", "a") as manifest:
        manifest.write(
            f'package.dependencies.append(.package(name: "TelegramRust", path: {json.dumps(str(tree / BRIDGE))}))\n'
            'for target in package.targets { target.dependencies.append(.product(name: "TelegramRust", package: "TelegramRust")) }\n'
            + ("" if common.LINUX else f'for target in package.targets {{ target.linkerSettings = [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", {json.dumps(str(tree / "rust/app/build"))}])] }}\n'))


def fetch():
    values = common.inputs()
    folder, module = common.module_of(values)
    paths = {side: common.paths_of(of_side(module, side)) for side in SIDES}
    commits = {"old": values["BASE_SHA"], "new": values["CRATE_SHA"]}
    for side, tree in SIDES.items():
        # The script that builds the library calls one in core-xprojects.
        common.fetch_tree(commits[side], tree, ["rust", BRIDGE, "core-xprojects/keep-c-functions.sh", *[path for path in paths[side] if not path.startswith(LOOM)]])
        common.fetch_loom(tree, [path.removeprefix(LOOM) for path in paths[side] if path.startswith(LOOM)])
        common.fetch_read_files(tree)
        if gone := missing(tree, paths[side]):
            raise SystemExit(f"rust-switch: the {side} commit doesn't have {', '.join(gone)}")
        write_side(folder, module, side)
    files = {side: {path: digest_of(tree / path) for path in paths[side]} for side, tree in SIDES.items()}
    if files["old"] == files["new"]:
        raise SystemExit("rust-switch: the Swift files of the module are the same in both commits")
    for side, tree in SIDES.items():
        files[side].update({path.relative_to(tree).as_posix(): digest_of(path) for path in sorted((tree / BRIDGE).rglob("*")) if path.is_file()})
    shutil.copytree(folder, OUT / "module", dirs_exist_ok=True)
    save("inputs", {"base": values["BASE_SHA"], "head": values["CRATE_SHA"], "module": values["MODULE"], "random": int(values["RANDOM_INPUTS"]), "seed": int(values["SEED"]),
                    "pairs": int(values["PAIRS"]), "run": os.environ.get("GITHUB_RUN_ID", ""), "loom_ci": os.environ.get("GITHUB_SHA", ""), "files": files})
    manifest = SIDES["new"] / "rust" / module["crate"] / "Cargo.toml"
    name = re.search(r'^name = "([\w-]+)"', manifest.read_text(), re.M).group(1)
    save("fetch", {"package": name, "changed": [path for path in common.changed_paths(SIDES["new"], values["BASE_SHA"]) if path.startswith("rust/")]})


def calls_of(side):
    """The functions of the Rust library that the compiled Swift files ask for."""
    # Where they lie depends on the build system of Swift. TelegramRust is a package of its own that both sides have.
    found = sorted({path.resolve() for path in (WORK / side / ".build").rglob("*.o")})
    objects = [path for path in found if not re.search(r"TelegramRust|\.product/", str(path.relative_to(WORK / side)))]
    print(f"{side}: {len(objects)} of {len(found)} object files\n" + "\n".join(map(str, found[:SHOWN])), flush=True)
    if not objects:
        raise SystemExit(f"rust-switch: no object files of the {side} side")
    return set(re.findall(r"(?:\bU |^_)(telegram_\w+)", run(["nm", "-u", *objects]), re.M))


def build():
    module, sides, calls = common.module_of(common.inputs())[1], {}, {}
    for side, tree in SIDES.items():
        app = tree / "rust" / "app"
        compiler = run(["rustc", "--version"], cwd=app).splitlines()[-1]
        run(["bash", "build.sh"], cwd=app, shown=True)
        library = app / "build" / ("libloom_bridge.a" if common.LINUX else "libloom_bridge.dylib")
        print(run(["swift", "build", "-c", "release", "--product", "Measure"], cwd=WORK / side)[-3000:], flush=True)
        calls[side] = calls_of(side)
        sides[side] = {"rust": compiler, "library": {"bytes": library.stat().st_size, "sha256": digest_of(library)}, "program": program_of(side).stat().st_size, "calls": sorted(calls[side])}
    save("build", {"sides": sides, "new_calls": sorted(calls["new"] - calls["old"]), "different": written_twice(module), "only": on_one_side(module)})
    print((OUT / "build.json").read_text())


def check():
    common.check()


# Answers


def cases_of(names, rows):
    cases = {}
    for name, row in zip(names, rows):
        case = cases.setdefault(function_of(name), {"inputs": 0, "answered": 0})
        case["inputs"] += 1
        case["answered"] += row[1] == "+"
    return cases


def compare():
    values = common.inputs()
    folder = WORK / "inputs"
    folder.mkdir()
    result = {}
    sets = {"recorded": (common.RECORDED_RANDOM, common.RECORDED_SEED, "fixed"), "random": (values["RANDOM_INPUTS"], values["SEED"], "only")}
    for name, (count, seed, fixed) in sets.items():
        # Each side makes them with its own Swift files, so that they can't hide a difference.
        paths = {side: folder / f"{name}-{side}.bin" for side in SIDES}
        for side, path in paths.items():
            run([program_of(side), "make", path, count, seed, fixed])
        same = digest_of(paths["old"]) == digest_of(paths["new"])
        paths["new"].unlink()
        path = paths["old"]
        names = common.names_of(path)
        rows, crashes = {}, {}
        for side in SIDES:
            rows[side], crashes[side] = common.answers_of(program_of(side), path, len(names))
        different = [index for index, (old, new) in enumerate(zip(rows["old"], rows["new"])) if old[:2] != new[:2]]
        result[name] = {
            "seed": int(seed), "inputs": len(names), "same_inputs": same, "different": len(different),
            "first": [{"index": index, "name": names[index], **{side: rows[side][index][:2] for side in SIDES}} for index in different[:SHOWN]],
            "crashes": {side: len(found) for side, found in crashes.items()}, "crash_messages": crashes,
            "cases": cases_of(names, rows["old"]), "outcomes": {side: collections.Counter(row[1] for row in rows[side]) for side in SIDES},
            "slowest": {side: {"name": names[place], "index": place, "microseconds": rows[side][place][2]} for side in SIDES
                        for place in [max(range(len(names)), key=lambda index: rows[side][index][2])]} if names else {},
        }
        save_different(name, path, different[:SHOWN])
        save("compare", result)
        print(json.dumps(result[name], indent=1), flush=True)
        path.unlink()


def save_different(name, path, wanted):
    for index, (title, numbers, data) in enumerate(common.corpus(path) if wanted else ()):
        if index in wanted and len(data) < common.SMALL_INPUTS:
            folder = OUT / "different"
            folder.mkdir(exist_ok=True)
            (folder / f"{name}-{index}.bin").write_bytes(data)
            (folder / f"{name}-{index}.txt").write_text(f"{title} {numbers}\n")


# Times


def measure():
    values = common.inputs()
    folder = WORK / "large"
    folder.mkdir()
    run([program_of("old"), "large", folder])
    pairs, rows = int(values["PAIRS"]), []
    for path in sorted(folder.iterdir()):
        row = {"name": common.names_of(path)[0].split("/", 1)[1], "bytes": path.stat().st_size, "answers": {}}
        samples = {side: {"cpu": [], "wall": []} for side in SIDES}
        for pair in range(pairs):
            for side in sorted(SIDES, reverse=pair % 2 == 0):
                answer, cpu, wall = common.timed(program_of(side), path, None)
                if row["answers"].setdefault(side, answer) != answer:
                    raise SystemExit(f"rust-switch: the {side} side gave two answers for {row['name']}")
                samples[side]["cpu"].append(cpu)
                samples[side]["wall"].append(wall)
        for clock in ("cpu", "wall"):
            row[clock] = common.times_faster(samples["old"][clock], samples["new"][clock])
        row["milliseconds"] = {side: {clock: common.spread(sum(runs, [])) for clock, runs in clocks.items()} for side, clocks in samples.items()}
        row["samples"] = samples
        peaks = {side: {calls: statistics.median(common.peak_of(program_of(side), path, calls) for _ in range(3)) for calls in (0, 1)} for side in SIDES}
        row["peak"] = {side: peaks[side][1] for side in SIDES}
        row["peak_before_the_call"] = {side: peaks[side][0] for side in SIDES}
        rows.append(row)
        print(json.dumps({key: value for key, value in row.items() if key != "samples"}), flush=True)
        save("measure", {"machine": common.machine(SIDES["new"] / "rust"), "pairs": pairs, "samples": common.SAMPLES, "rows": rows})


# Report


def problems_of(built, checked, answers, measured):
    problems = []
    if built is None:
        problems.append("the two sides were not built")
    elif not built["new_calls"]:
        problems.append("the new Swift files call no function of Rust that the old ones don't call, so nothing was switched")
    if checked is None:
        problems.append("the crates were not checked")
    else:
        for name, crate in checked["crates"].items():
            problems += [f"{name}: {problem}" for problem in crate["problems"]] + [f"{name}: failed: {step['name']}" for step in crate["steps"] if not step["passed"] and not step.get("fails_at_base")]
    functions = {function for entry in (answers or {}).values() for function in entry["cases"]}
    for name in ("recorded", "random"):
        entry = (answers or {}).get(name)
        if entry is None:
            problems.append(f"{name}: not compared")
            continue
        if not entry["same_inputs"]:
            problems.append(f"{name}: the two sides make different inputs")
        if entry["different"]:
            problems.append(f"{name}: {entry['different']:,} answers differ")
        problems += [f"{name}: the {side} side died {count} times" for side, count in entry["crashes"].items() if count]
        problems += [f"{name}: no answer of {function}" for function in sorted(functions) if not entry["cases"].get(function, {}).get("answered")]
    if measured is None or not measured["rows"]:
        problems.append("nothing was measured")
    else:
        problems += [f"other answers for {row['name']}" for row in measured["rows"] if row["answers"]["old"] != row["answers"]["new"]]
        problems += [f"no answer for {row['name']}, so its time says nothing" for row in measured["rows"] if row["answers"]["old"][1] != "+"]
    return problems


def table(rows):
    head = ["Call", "Old, processor time", "New", "Faster", "Old, start to finish", "New", "Faster", "Peak memory, old", "New"]
    lines = [head, ["---"] * len(head)]
    for row in rows:
        line, times = [row["name"]], row["milliseconds"]
        for clock in ("cpu", "wall"):
            faster = "{median:.2f}x ({least:.2f}–{worst:.2f})".format(**row[clock])
            line += [common.duration(times["old"][clock]), common.duration(times["new"][clock]), f"**{faster}**" if row[clock]["median"] < 1 else faster]
        line += [f"{row['peak'][side]:.1f} MiB (+{max(0, row['peak'][side] - row['peak_before_the_call'][side]):.1f})" for side in SIDES]
        lines.append(line)
    return "\n".join(f"| {' | '.join(line)} |" for line in lines)


def report():
    values = common.inputs()
    built, checked, answers, measured = saved("build"), saved("check"), saved("compare"), saved("measure")
    problems = problems_of(built, checked, answers, measured)
    text = [f"# {values['MODULE']}: {'FAILED' if problems else 'passed'}", "", f"Old: `{values['BASE_SHA']}`. New: `{values['CRATE_SHA']}`.", "", *[f"- {problem}" for problem in problems[:100]]]
    if measured:
        slower = [row["name"] for row in measured["rows"] if min(row["cpu"]["median"], row["wall"]["median"]) < 1]
        text += ["", "## Speed and memory", "", table(measured["rows"]), "",
                 f"{measured['machine']}. {measured['pairs']} pairs of new processes in turns, {measured['samples']} samples each. A time is the median with the least and the worst of one call from Swift, "
                 "\"Faster\" is old divided by new with its range over the pairs. Memory is the peak of the process, in brackets what one call adds.",
                 "", f"Slower than before: {'; '.join(slower) or 'none'}."]
    if answers:
        text += ["", "## Answers", "", "| Set | Function | Inputs | Answered |", "|---|---|---|---|"]
        text += [f"| {name}, seed {entry['seed']} | {function} | {case['inputs']:,} | {case['answered']:,} |" for name, entry in answers.items() for function, case in entry["cases"].items()]
        text += ["", *[f"- {name}: {entry['different']:,} of {entry['inputs']:,} differ, the old side died {entry['crashes']['old']} times, the new one {entry['crashes']['new']}." for name, entry in answers.items()]]
    if built:
        text += ["", "## Hand-over", "", f"New calls into Rust: {', '.join(f'`{name}`' for name in built['new_calls']) or 'none'}.",
                 "", *[f"- {side}: {built['sides'][side]['rust']}, library of {built['sides'][side]['library']['bytes']:,} bytes" for side in SIDES],
                 *[f"- Not the same text in both programs, `{rule['rule']}` of `{rule['path']}`: `{json.dumps(rule['old'])}` and `{json.dumps(rule['new'])}`" for rule in built["different"]],
                 *[f"- Only in the {side} program: {', '.join(f'`{path}`' for path in paths)}" for side, paths in built["only"].items() if paths]]
    if checked:
        text += ["", "## Crates", ""]
        for name, crate in checked["crates"].items():
            text += [f"### {name}{'' if crate['changed'] else ', only depends on a changed one'}", "", *[f"- NO: {problem}" for problem in crate["problems"]]]
            if crate.get("problems_at_base"):
                text.append(f"- As at the base: {'; '.join(crate['problems_at_base'][:5])}")
            text += [f"- {'yes' if step['passed'] else 'no, and the base fails in the same way' if step.get('fails_at_base') else 'NO'}: {step['name']}" + (f" ({step['text']})" if "text" in step else "") for step in crate["steps"]] + [""]
    text = "\n".join(text) + "\n"
    OUT.mkdir(exist_ok=True)
    (OUT / "report.md").write_text(text)
    if summary := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(summary, "a") as file:
            file.write(text)
    print(text)
    if problems:
        raise SystemExit("rust-switch: failed")


if __name__ == "__main__":
    {step.__name__: step for step in (fetch, build, check, compare, measure, report)}[sys.argv[1]]()
