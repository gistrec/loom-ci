#!/usr/bin/env python3
"""Compare the machine code that two commits of a telegram-macos package give the Mac for some of its files, and where the linker puts it.

`python3 compare_code.py values|native|mac`. Reads BASE_SHA, HEAD_SHA, PACKAGE, CLASSES and SYSTEM like check_unsteady.py, and IMAGE, the version of the runner image that both commits have to be built on.

It exists for one question: the measurement 52447647958 of telegram-macos#6433 says that testRepeatsMissedByABusyQueueComeAsOne fails more often with a change that does not touch PlatformTimer or its tests.
Every build is made by check_unsteady.py itself, with the same flags, libraries and folders as there. The folder of a side is a part of its paths, so each commit is built in both folders, and the base twice in the same one:

    base      the base in side-base, as measured        repeat    the same once more
    head      the head in side-head, as measured
    base-far  the base in side-head                     head-far  the head in side-base

What the outcomes mean was written down before the first run:
1. `repeat` differs from `base` in a watched file or in its place: the build is not reproducible, and no difference between the commits says anything.
2. In the same folder the watched code differs between the commits: the change reaches it. Then somebody has to read the difference. It is a possible cause, not a proven one.
3. In the same folder the code is the same and only its place in the program or what is linked around it differs: the change can act on this test only through the layout, or through other code that runs in the process. Whether it does is open.
4. In the same folder code, place and surroundings are all the same: nothing in the files explains a difference. The measurement stays as it is, and its cause stays unknown.
5. The folder alone changes code or place: every measurement so far also compared two folders. That is a weakness of the method and has to be repaired for later ones. It takes back no verdict.
None of these outcomes changes the verdict `worse` or pays the debt.

This script judges nothing. It writes the facts and is red when it did not get to its end.
"""
import collections
import contextlib
import gzip
import hashlib
import json
import os
import pathlib
import platform
import re
import shutil
import struct
import subprocess
import sys
from unittest import mock

import check
import check_package as cp
import check_unsteady as cu
import native

# (name, folder of the side, commit)
BUILDS = (("base", "base", "base"), ("head", "head", "head"), ("repeat", "base", "base"), ("base-far", "head", "base"), ("head-far", "base", "head"))
PAIRS = (("base", "repeat"), ("base", "head-far"), ("base-far", "head"), ("base", "base-far"), ("head-far", "head"), ("base", "head"))
# The files whose code the test runs: the timer, its clock, the test, and the box in which it counts.
WATCHED = ("PlatformServices.build/PlatformTimer.swift.o", "PlatformServices.build/PlatformValues.swift.o", "PlatformServicesTests.build/PlatformTimerTests.swift.o", "PlatformTestSupport.build/Locked.swift.o")
# The two folders have names of one length, so a path never moves what follows it.
FOLDER = re.compile(rb"\b(side|build|rust)-(?:base|head)\b")
STABS, OBJECT, EXTERNAL_RELOCATION = 0xE0, 0x66, 1
# Text of the compiler or the linker about the file itself, which nobody runs.
# The telegram-ios with which the measurement built, on all its Macs.
MEASURED_IOS = "9dc6a9106a16162e6935e90f8ee39864e4bfd2b1"
# dyld names every image that it maps, one per line, with its UUID.
MAPPED = re.compile(r"^dyld\[\d+\]: (?:<[\w-]+> )?(/.+)$", re.M)
ABOUT = re.compile(r"__DWARF,|__LLVM,|,__swift_ast$|,__swift_modhash$")


def digest(data):
    return hashlib.sha256(FOLDER.sub(rb"\1-side", data)).hexdigest()[:16]


def plain(path):
    """A path without the name of its side."""
    return FOLDER.sub(rb"\1-side", str(path).encode()).decode()


class Image:
    """What a Mach-O file for arm64 holds: its sections, relocations, symbols, the objects it was linked from in their order, and the libraries it loads."""

    def __init__(self, data):
        self.data = data
        if data[:4] != b"\xcf\xfa\xed\xfe":
            raise ValueError("not a thin Mach-O file with 64 bits")
        count, place, self.sections, self.libraries, table = struct.unpack_from("<I", data, 16)[0], 32, [], [], None
        for _ in range(count):
            command, size = struct.unpack_from("<II", data, place)
            if command == 0x19:
                for number in range(struct.unpack_from("<I", data, place + 64)[0]):
                    row = struct.unpack_from("<16s16sQQIIIIIIII", data, place + 72 + 80 * number)
                    name = f"{row[1].rstrip(bytes(1)).decode()},{row[0].rstrip(bytes(1)).decode()}"
                    # The low byte of the flags is the kind. These kinds take no room in the file.
                    self.sections.append({"name": name, "address": row[2], "size": row[3], "offset": row[4], "align": 1 << row[5], "relocations": (row[6], row[7]), "empty": row[8] & 0xFF in (1, 12, 18)})
            elif command & 0x7FFFFFFF in (0xC, 0x18, 0x1F, 0x23):
                start = place + struct.unpack_from("<I", data, place + 8)[0]
                self.libraries.append(data[start:data.index(b"\0", start)].decode())
            elif command == 0x2:
                table = struct.unpack_from("<IIII", data, place + 8)
            place += size
        self.symbols, self.objects = [], []
        if table:
            first, number, strings, length = table
            for index in range(number):
                name, kind, section, _, value = struct.unpack_from("<IBBHQ", data, first + 16 * index)
                start = strings + name
                text = data[start:data.index(b"\0", start, strings + length)].decode(errors="replace")
                if kind == OBJECT:
                    self.objects.append(FOLDER.sub(rb"\1-side", text.encode()).decode())
                self.symbols.append((text, kind, section, value))

    def content(self, section):
        return b"" if section["empty"] else self.data[section["offset"]:section["offset"] + section["size"]]

    def relocations(self, section):
        """The relocations by the name of what they point to: the number of a symbol says only where it stands in the table."""
        place, count = section["relocations"]
        found = []
        for index in range(count):
            address, word = struct.unpack_from("<II", self.data, place + 8 * index)
            number, rest = word & 0xFFFFFF, word >> 24
            external = rest >> 3 & 1
            kind = rest >> 4
            # The addend of ARM64_RELOC_ADDEND stands where others have a symbol.
            target = f"{number}" if kind == 10 else self.symbols[number][0] if external else self.sections[number - 1]["name"] if number else "absolute"
            found.append(f"{address} {kind} {rest & 7} {external} {target}")
        return "\n".join(found).encode()

    def defined(self):
        """{name: (section, address)} of what this file defines, without the notes for the debugger and the labels of the compiler."""
        return {name: (self.sections[section - 1]["name"], value) for name, kind, section, value in self.symbols if not kind & STABS and kind & 0xE == 0xE and name and not re.match(r"[lL]", name)}


def object_facts(path):
    """What an object file holds, by section, with the names of the folders taken out. Two files with the same facts have the same code."""
    image, found = Image(path.read_bytes()), {}
    for section in image.sections:
        found.setdefault(section["name"], []).append([section["size"], section["align"], digest(image.content(section)), digest(image.relocations(section))])
    # The same bytes are other code when a name stands for another place in them.
    names = sorted(f"{name} {section} {address}" for name, (section, address) in image.defined().items())
    found["names"] = [[len(names), 1, digest("\n".join(names).encode()), ""]]
    return {"run": {name: rows for name, rows in found.items() if not ABOUT.search(name)}, "about": {name: rows for name, rows in found.items() if ABOUT.search(name)}}, image


def program_facts(path, watched):
    """The linked program: its sections, the order of its objects, and where each function of the watched files lies. `watched` has the names that those files define."""
    image = Image(path.read_bytes())
    symbols = sorted((address, section, name) for name, (section, address) in image.defined().items())
    starts = sorted({address for address, _, _ in symbols} | {section["address"] + section["size"] for section in image.sections})
    after = dict(zip(starts, starts[1:]))
    by_name = {section["name"]: section for section in image.sections}
    functions = {}
    for position, (address, section, name) in enumerate(symbols):
        if name in watched and section == "__TEXT,__text":
            home = by_name[section]
            offset = home["offset"] + address - home["address"]
            functions[name] = {"address": address, "size": after[address] - address, "line": address % 128, "page": address % 16384, "bytes": digest(image.data[offset:offset + after[address] - address]),
                               "before": symbols[position - 1][2] if position else "", "after": symbols[position + 1][2] if position + 1 < len(symbols) else ""}
    return {"sections": {section["name"]: [section["address"], section["size"], digest(image.content(section))] for section in image.sections}, "libraries": image.libraries, "objects": image.objects, "functions": functions}, symbols


def listing(path):
    """The code of an object as text, for a person to read. Addresses inside a function are kept, names of folders are not."""
    text = subprocess.run(["xcrun", "objdump", "--disassemble", "--reloc", "--no-show-raw-insn", str(path)], check=True, capture_output=True).stdout
    return FOLDER.sub(rb"\1-side", text)


def mapped(command, environment, folder):
    """The images that dyld maps for this bundle, in its order, with a class that does not exist, so no test runs. None when the program of the bundle is not among them or xctest did not get to its end: such a list would only look complete."""
    selection = command.index("-XCTest") + 1
    command = [*command[:selection], "PlatformServicesTests.NoSuchClass", *command[selection + 1:]]
    done = subprocess.run(command, cwd=folder, env={**environment, "DYLD_PRINT_LIBRARIES": "1"}, capture_output=True, text=True, timeout=600)
    text = done.stdout + done.stderr
    if "PlatformTimerTests" in text:
        raise SystemExit("check: a test ran, and this comparison may not run any")
    images, bundle = [os.path.realpath(path) for path in MAPPED.findall(text)], os.path.realpath(command[-1])
    whole = done.returncode == 0 or "Executed 0 tests" in text
    if not whole or not any(path.startswith(f"{bundle}/Contents/MacOS/") for path in images):
        print(f"check: no list of images, xctest exited {done.returncode}: {text.strip()[-300:]}", flush=True)
        return None
    return images


def collect(name, bundle, scratch, out, images=None):
    """The facts of one build, and its lists beside them. `images` are what dyld mapped."""
    folder = out / name
    folder.mkdir()
    debug = bundle.parent
    objects, watched = {}, set()
    for path in sorted(debug.rglob("*.o")):
        key = path.relative_to(debug).as_posix()
        objects[key], image = object_facts(path)
        if key in WATCHED:
            watched |= image.defined().keys()
            (folder / f"{path.stem}.asm.txt.gz").write_bytes(gzip.compress(listing(path), mtime=0))
    missing = sorted(set(WATCHED) - objects.keys())
    if missing:
        raise SystemExit(f"check: the build has no {', '.join(missing)}")
    main = bundle / "Contents/MacOS" / bundle.stem
    # The first run found a second entry beside the program (52476560767), and nothing may lie there unseen.
    beside = {path.relative_to(bundle).as_posix(): [path.stat().st_size, hashlib.sha256(path.read_bytes()).hexdigest()] for path in sorted(bundle.rglob("*")) if path.is_file() and path != main}
    print(f"check: {bundle.name} has {main.name} and {beside}", flush=True)
    if not main.is_file():
        raise SystemExit(f"check: no program {main.name} in {bundle.name}")
    program, symbols = program_facts(main, watched)
    if not program["functions"] or not program["objects"]:
        raise SystemExit("check: the program names no function of the watched files or none of its objects")
    (folder / "symbols.txt.gz").write_bytes(gzip.compress("".join(f"{address:x} {section} {symbol}\n" for address, section, symbol in symbols).encode(), mtime=0))
    libraries = {}
    for path in sorted({*debug.rglob("*.dylib"), *(scratch.parent / "source/rust/app/build").glob("*.dylib")}):
        if path.is_file() and not path.is_symlink():
            facts, _ = object_facts(path)
            libraries[plain(path.relative_to(scratch.parent))] = {"mapped": None if images is None else os.path.realpath(path) in images, "sha256": hashlib.sha256(path.read_bytes()).hexdigest(), **facts}
    return {"objects": objects, "program": program, "beside": beside, "mapped": None if images is None else [plain(image) for image in images], "available": libraries}


def first_apart(one, other):
    """How far two orders are the same, and what only one of them has."""
    here, there = collections.Counter(one), collections.Counter(other)
    same = next((place for place, (a, b) in enumerate(zip(one, other)) if a != b), min(len(one), len(other)))
    return {"equal": one == other, "same_until": same, "of": [len(one), len(other)], "only_first": sorted((here - there).elements())[:200], "only_second": sorted((there - here).elements())[:200]}


def compare(one, other):
    """The differences between two builds. No difference is judged."""
    sections = lambda facts: sorted(name for name in {*facts[0], *facts[1]} if facts[0].get(name) != facts[1].get(name))
    objects = {key: [sections([side["objects"].get(key, {}).get(part, {}) for side in (one, other)]) for part in ("run", "about")] for key in sorted({*one["objects"], *other["objects"]})}
    first, second = one["program"], other["program"]
    functions = {}
    for name in sorted({*first["functions"], *second["functions"]}):
        a, b = first["functions"].get(name), second["functions"].get(name)
        functions[name] = "only in one" if not a or not b else sorted(key for key in a if a[key] != b[key])
    return {"watched_code_equal": all(not objects[key][0] for key in WATCHED), "watched": {key: {"run": objects[key][0], "about": objects[key][1]} for key in WATCHED},
            "objects_with_other_code": {key: rows[0] for key, rows in objects.items() if rows[0]}, "objects_only_about": [key for key, rows in objects.items() if rows[1] and not rows[0]],
            "functions": functions, "functions_moved": sum("address" in found for found in functions.values()), "moved_by": sorted({second["functions"][name]["address"] - first["functions"][name]["address"] for name in functions if name in first["functions"] and name in second["functions"]}),
            "program_sections": sections([first["sections"], second["sections"]]), "order_of_objects": first_apart(first["objects"], second["objects"]), "libraries_named": first_apart(first["libraries"], second["libraries"]),
            "beside_the_program": {name: [side["beside"].get(name) for side in (one, other)] for name in sorted({*one["beside"], *other["beside"]}) if one["beside"].get(name) != other["beside"].get(name)},
            "mapped": "no whole list from dyld" if one["mapped"] is None or other["mapped"] is None else first_apart(one["mapped"], other["mapped"]),
            # These lie in the folders of the build. Only `mapped` tells whether the test has one of them in its process.
            "available": {name: "only in one" if name not in one["available"] or name not in other["available"] else {"mapped": [side["available"][name]["mapped"] for side in (one, other)], "same_file": one["available"][name]["sha256"] == other["available"][name]["sha256"], "run": sections([side["available"][name]["run"] for side in (one, other)])} for name in sorted({*one["available"], *other["available"]})}}


@contextlib.contextmanager
def side_of(commit):
    """Let check_unsteady.py build this commit whatever folder it uses. It checks out the base for the libraries first, as always, and then the side."""
    seen = []

    def checkout(tree, label):
        seen.append(label)
        tree.git("checkout", "--quiet", "--force", "--detach", tree.values["base" if len(seen) == 1 else commit])

    with mock.patch.object(cp.Tree, "checkout", checkout):
        yield
    if len(seen) != 2 or seen[0] != "base":
        raise SystemExit(f"check: the build checked out {seen}, and this script knows only the base and then its side")


def machine():
    """What this Mac is and what else it does. The measurement recorded only the version of the system."""
    said = lambda *command: subprocess.run(command, capture_output=True, text=True).stdout.strip()
    return {"platform": platform.platform(), "image": os.environ.get("ImageVersion", ""), "model": said("sysctl", "-n", "hw.model"), "processor": said("sysctl", "-n", "machdep.cpu.brand_string"), "cores": said("sysctl", "-n", "hw.ncpu"),
            "memory": said("sysctl", "-n", "hw.memsize"), "virtual": said("sysctl", "-n", "kern.hv_vmm_present"), "load": said("sysctl", "-n", "vm.loadavg"), "vm_stat": said("vm_stat").splitlines(),
            "busiest": said("ps", "-Aceo", "pcpu,rss,comm", "-r").splitlines()[:25], "swift": said("swift", "--version").splitlines()[:1], "linker": said("xcrun", "ld", "-version_details")}


def mac(part, values, out):
    part.data.update(built={}, machine=machine(), pairs={})
    wanted = os.environ.get("IMAGE", "")
    if not wanted or part.data["machine"]["image"] != wanted:
        raise SystemExit(f"check: this is image {part.data['machine']['image'] or 'without a version'}, and the measurement ran on {wanted or 'none that was named'}")
    part.write()
    facts = {}
    for name, label, commit in BUILDS:
        folder = pathlib.Path(f"side-{label}")
        shutil.rmtree(folder, ignore_errors=True)
        said = type("Said", (), {"data": {"built": {}}})()
        with side_of(commit):
            calls = cu.built_side(said, values, label, out)
        there = check.run(["git", "rev-parse", "HEAD"], cwd=folder / "source").stdout.strip()
        if there != values[commit]:
            raise SystemExit(f"check: {name} was built from {there}")
        ios = check.run(["git", "rev-parse", "HEAD"], cwd=folder / "source" / native.IOS).stdout.strip()
        if ios != MEASURED_IOS:
            raise SystemExit(f"check: {name} was built with telegram-ios {ios}, and the measurement with {MEASURED_IOS}")
        (command, environment, root, _), = calls.values()
        facts[name] = collect(name, pathlib.Path(command[-1]), (folder / f"build-{label}").resolve(), out, mapped(command, environment, root))
        for log in out.glob(f"{label}-*.log"):
            shutil.move(str(log), str(out / name / log.name))
        part.data["built"][name] = {"folder": folder.name, "commit": there, "telegram_ios": ios, "rust_library": said.data["built"][label]["rust_library"], "program": facts[name]["program"]["sections"]}
        (out / name / "facts.json.gz").write_bytes(gzip.compress(json.dumps(facts[name], sort_keys=True).encode(), mtime=0))
        part.write()
        shutil.rmtree(folder)
    part.data["pairs"] = {f"{one} {other}": compare(facts[one], facts[other]) for one, other in PAIRS}


def main(command):
    values = cu.read_values(os.environ)
    if values["system"] != "mac" or values["package"] != "PlatformServices" or values["classes"] != "PlatformServicesTests.PlatformTimerTests" or values["base"] == values["head"]:
        raise SystemExit("check: this comparison knows only the timer tests of PlatformServices on the Mac, for two commits")
    out = pathlib.Path("out").resolve()
    out.mkdir(exist_ok=True)
    if command == "values":
        return
    part = cp.Part(command, {**values, "id": os.environ["ID"], "run": os.environ["GITHUB_RUN_ID"], "ci_sha": os.environ["GITHUB_SHA"]}, out)
    values = {**values, "breakage": ""}
    with part.running():
        if command == "native":
            cp.native_libraries(part, cp.Tree(values, out))
            if part.data["libraries"]["telegram_ios"] != MEASURED_IOS:
                raise SystemExit(f"check: the libraries come from telegram-ios {part.data['libraries']['telegram_ios']}, and those of the measurement from {MEASURED_IOS}")
        elif command == "mac":
            mac(part, values, out)
        else:
            raise SystemExit("check: values, native or mac")
    part.exit()


if __name__ == "__main__":
    main(sys.argv[1])
