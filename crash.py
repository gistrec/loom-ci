"""The crash of runs 52247670118 and 52262265784 on Linux: does it come without any writer, from building the attributed strings alone?"""
import collections
import concurrent.futures
import os
import shutil
import subprocess

import end_to_end as pair
import rust_module as module

WORK, OUT = module.WORK, module.OUT
os.environ["SWIFT_BACKTRACE"] = "enable=yes,color=no,images=none,limit=100,sanitize=no"


def whole(program, path):
    done = subprocess.run([program, "answer", path, "0"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=3600)
    return f"exit {done.returncode} after {len(done.stdout.splitlines()):,} answers", done.stderr if done.returncode else ""


def main():
    values = module.inputs()
    OUT.mkdir(exist_ok=True)
    left = pair.package("left", WORK / "base", "PortablePDF")
    shutil.copytree(WORK / "left", WORK / "inputs", ignore=shutil.ignore_patterns(".build"))
    driver = WORK / "inputs" / "Sources" / "Measure" / "driver.swift"
    driver.write_text(pair.replaced(driver.read_text(), "        return PortablePDF.document(of: value.text, layout: value.layout, fonts: value.fonts, files: value.files, stores: value.stores)\n", "        return nil\n"))
    module.run(["swift", "build", "-c", "release", "--product", "Measure"], cwd=WORK / "inputs", shown=True)
    path = WORK / "random.bin"
    module.run([left, "make", path, values["RANDOM_INPUTS"], values["SEED"], "only"])
    lines = [module.machine()]
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        for name, program, count in (("inputs only", WORK / "inputs" / ".build" / "release" / "Measure", 80), ("Swift of loom", left, 32)):
            answers = list(pool.map(lambda _: whole(program, path), range(count)))
            lines.append(f"{name}: {dict(collections.Counter(outcome for outcome, _ in answers))}")
            print(lines[-1], flush=True)
            for number, (outcome, report) in enumerate([answer for answer in answers if answer[1]][:3]):
                (OUT / f"{name.replace(' ', '-')}-{number}.txt").write_text(f"{outcome}\n{report}")
                print(outcome, report[:4000], sep="\n", flush=True)
            (OUT / "crash.txt").write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
