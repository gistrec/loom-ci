"""Looks for the crash of run 52247670118: input 134237 of the random set, on Linux, with the first adapter. Many new processes, and the whole report of each that ends."""
import collections
import concurrent.futures
import os
import shutil
import subprocess

import end_to_end as pair
import rust_module as module

WORK, OUT = module.WORK, module.OUT
INDEX, ONE, WHOLE = 134237, 600, 6
os.environ["SWIFT_BACKTRACE"] = "enable=yes,color=no,images=none,limit=100,sanitize=no"


def single(program, path):
    """The answer to one input. The process is stopped after it, because it would go on with the rest."""
    with subprocess.Popen([program, "answer", path, str(INDEX)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as process:
        line = process.stdout.readline()
        if line:
            process.kill()
            process.communicate()
            return "answer " + " ".join(line.split()[:2]), ""
        _, report = process.communicate()
        return f"exit {process.returncode}", report


def whole(program, path):
    done = subprocess.run([program, "answer", path, "0"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=3600)
    return f"exit {done.returncode} after {len(done.stdout.splitlines()):,} answers", done.stderr if done.returncode else ""


def main():
    values = module.inputs()
    OUT.mkdir(exist_ok=True)
    left, right = pair.package("left", WORK / "base", "PortablePDF"), pair.package("right", WORK / "crate", "RustPDF")
    shutil.copytree(WORK / "right", WORK / "first", ignore=shutil.ignore_patterns(".build"))
    adapter = WORK / "first" / "Sources" / "Measure" / "Adapter.swift"
    now, before = ((pair.PARTS / name).read_text() for name in ("Adapter.swift", "Adapter-first.swift"))
    adapter.write_text(pair.replaced(adapter.read_text(), now, before))
    module.run(["swift", "build", "-c", "release", "--product", "Measure"], cwd=WORK / "first", shown=True)
    first = WORK / "first" / ".build" / "release" / "Measure"
    path = WORK / "random.bin"
    module.run([left, "make", path, values["RANDOM_INPUTS"], values["SEED"], "only"])
    lines = [module.machine()]
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        for work, count in ((single, ONE), (whole, WHOLE)):
            for name, program in (("first adapter", first), ("adapter", right), ("Swift of loom", left)):
                answers = list(pool.map(lambda _: work(program, path), range(count)))
                lines.append(f"{work.__name__}, {name}: {dict(collections.Counter(outcome for outcome, _ in answers))}")
                print(lines[-1], flush=True)
                for number, (outcome, report) in enumerate([answer for answer in answers if answer[1]][:3]):
                    (OUT / f"{work.__name__}-{name.replace(' ', '-')}-{number}.txt").write_text(f"{outcome}\n{report}")
                    print(outcome, report[:8000], sep="\n", flush=True)
    (OUT / "crash.txt").write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
