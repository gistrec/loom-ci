"""Compile every module for Linux even when a module below it fails, and list the errors of each one.

tools/lint-linux stops at the first module that fails. Here a failed module still leaves an interface behind
(-experimental-allow-module-with-compiler-errors) and Mac-only modules are left out, so the errors show what a
screen lacks by itself. A result of this file is a survey, not a proof that something compiles."""
import importlib.machinery
import importlib.util
import json
import os
import re
import subprocess
import sys

root, engine, target = (os.path.realpath(path) for path in sys.argv[1:4])
loader = importlib.machinery.SourceFileLoader("lint_linux", os.path.join(root, "tools/lint-linux"))
spec = importlib.util.spec_from_loader("lint_linux", loader)
lint = importlib.util.module_from_spec(spec)
loader.exec_module(lint)

plain = lint.dump


def dump(folder, linux, cache, *, macos=False):
    if linux:
        return plain(folder, True, cache)
    try:
        return plain(folder, False, cache, macos=True)
    except RuntimeError as error:
        print("native manifest:", folder, str(error)[-200:], flush=True)
        return plain(folder, False, cache)


lint.dump = dump


def strip(module, files, output, places):
    """Copies of the sources without the imports that Linux doesn't have, with the same line numbers."""
    names = "|".join(re.escape(name) for name in sorted(module.stripped, key=len, reverse=True))
    pattern = re.compile(rf"(?:@\w+(?:\([\w ]+\))?[ \t]+)*(?:(?:public|internal|package|private|fileprivate)[ \t]+)?import[ \t]+(?:(?:class|struct|enum|protocol|func|typealias|let|var)[ \t]+)?(?:{names})\b(?:\.\w+)*;?")
    folder = os.path.join(output, "stripped")
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(output, "arguments"), encoding="utf-8") as handle:
        arguments = [json.loads(line) for line in handle]
    changed = {}
    for index, path in enumerate(files):
        with open(path, encoding="utf-8") as handle:
            source = handle.read()
        fewer = pattern.sub("", source)
        if fewer != source:
            copy = os.path.join(folder, f"{index:04}", os.path.basename(path))
            os.makedirs(os.path.dirname(copy), exist_ok=True)
            with open(copy, "w", encoding="utf-8") as handle:
                handle.write(fewer)
            changed[path], places[copy] = copy, path
    target = os.path.join(output, "arguments.stripped")
    with open(target, "w", encoding="utf-8") as handle:
        handle.write("\n".join(json.dumps(changed.get(argument, argument)) for argument in arguments))
    return target


class Probe(lint.Checker):
    def compile_swift(self, module, files, includes, output):
        real = subprocess.run
        seen = {}
        places = {}

        def run(command, **options):
            if command and str(command[0]).endswith("swiftc") and len(command) == 2:
                command = [command[0], "-Xfrontend", "-experimental-allow-module-with-compiler-errors", command[1]]
                for _ in range(20):
                    done = real(command, **options)
                    missing = set(re.findall(r"error: no such module '([\w.]+)'", (done.stderr or "") + (done.stdout or "")))
                    missing -= module.stripped
                    if not missing:
                        break
                    module.stripped |= missing
                    command[-1] = "@" + strip(module, files, output, places)
                for copy, path in places.items():
                    done.stderr, done.stdout = (done.stderr or "").replace(copy, path), (done.stdout or "").replace(copy, path)
                seen["text"], seen["code"] = (done.stderr or "") + (done.stdout or ""), done.returncode
                return done
            done = real(command, **options)
            seen["text"], seen["code"] = (done.stderr or "") + (done.stdout or ""), done.returncode
            return done

        lint.subprocess.run = run
        try:
            result = super().compile_swift(module, files, includes, output)
        finally:
            lint.subprocess.run = real
        errors = [line for line in self.errors(seen.get("text", ""), module) if line != "the compiler stopped without a message"]
        if "error:" not in seen.get("text", ""):
            errors = [] if not seen.get("code") else [f"exit {seen['code']}: " + seen["text"].strip()[-300:]]
        product = os.path.join(output, module.identifier + ".swiftmodule")
        if os.path.isfile(product):
            return {"state": "passed", "flags": ["-I" + output], "own": errors}
        return {**result, "own": errors or result.get("errors", [])}

    def check(self, key):
        module = self.graph.modules[key]
        for need in list(module.needs):
            state = self.results[need]["state"]
            if state != "passed":
                module.needs.remove(need)
                module.left.append(f"{self.graph.modules[need].name} ({state})")
        result = super().check(key)
        return result


def main():
    cache = os.path.expanduser("~/.cache/telegram-lint-probe")
    mac, libraries = lint.load_allowed(root)
    graph = lint.Graph(root, cache, engine, mac, libraries)
    for module in graph.modules.values():
        module.left = [f"{name} (no Linux product)" for name in module.unknown]
        module.unknown = []
        module.stripped = set()
    checker = Probe(graph, lint.Toolchain("x86_64"), cache)
    wanted = [key for key, module in graph.modules.items() if graph.recordable(module)]
    # subprocess.run is replaced around each compile, so one module at a time
    checker.run(wanted, 1, True)
    rows = {}
    for key, module in graph.modules.items():
        if key in checker.results:
            result = checker.results[key]
            rows.setdefault(module.package, {})[module.name] = {
                "state": result["state"], "errors": result.get("own") or result.get("errors") or [], "left_out": sorted(set(module.left)), "stripped": sorted(module.stripped),
                "by": result.get("by", []), "needs": sorted(graph.modules[need].name for need in module.needs)}
    with open(target, "w", encoding="utf-8") as handle:
        json.dump(rows, handle, indent=1, sort_keys=True)
    for package, names in sorted(rows.items()):
        for name, row in sorted(names.items()):
            if row["errors"] or row["left_out"]:
                files = sorted({match.group(1) for line in row["errors"] if (match := re.match(r"(.+?\.swift):\d+: ", line))})
                print(f"{package}/{name}: {row['state']}, {len(row['errors'])} errors in {len(files)} files, left out: {', '.join(row['left_out']) or '-'}")


main()
