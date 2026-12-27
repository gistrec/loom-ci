"""Where the instructions of one call go, for the inputs of modules/<module>/profiled.txt."""
import os
import pathlib
import subprocess

HERE = pathlib.Path(__file__).resolve().parent
names = HERE / "modules" / os.environ["MODULE"] / "profiled.txt"
out = HERE / "out"
out.mkdir(exist_ok=True)
programs = {"swift": HERE / "work/swift/.build/release/Measure", "rust": HERE / "work/rust/target/release/measure"}
for index in names.read_text().split() if names.is_file() else ():
    for side, program in programs.items():
        path = HERE / "work" / "large" / f"{index}.bin"
        if not program.is_file() or not path.is_file():
            continue
        subprocess.run([program, "answer", path, "0"])
        for calls in ("0", "1"):
            data = HERE / "work" / f"callgrind-{side}-{index}-{calls}"
            done = subprocess.run(["valgrind", "--tool=callgrind", f"--callgrind-out-file={data}", program, "answer", path, str(1 - int(calls))], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            for name, options in (("self", []), ("inclusive", ["--inclusive=yes"])):
                text = subprocess.run(["callgrind_annotate", "--auto=no", "--threshold=99", *options, data], text=True, errors="replace", stdout=subprocess.PIPE, stderr=subprocess.STDOUT).stdout
                text = subprocess.run(["swift", "demangle", "--simplified"], input=text, text=True, stdout=subprocess.PIPE).stdout
                (out / f"profile-{side}-{index}-{calls}-{name}.txt").write_text("".join(line[:400] + chr(10) for line in text.splitlines()[:260]))
            print(side, index, calls, done.stdout[-400:], flush=True)
