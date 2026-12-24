"""Live heap bytes of a driver by place of allocation: malloc's own numbers from a plain run, and DHAT for the places."""
import concurrent.futures
import gzip
import json
import os
import re
import subprocess

import count

SCENARIOS = {"memory": ["settings", "four", "decoded", "mossling"], "models": ["character", "models", "models-cleared"]}[os.environ["DRIVER"]]


def main():
    values = count.inputs()
    binary = count.WORK / values["BASE_SHA"] / ".build/release" / count.TARGET
    environment = {"PATH": os.environ["PATH"], "SWIFT_DETERMINISTIC_HASHING": "1", "LC_ALL": "C.UTF-8"}
    count.OUT.mkdir(exist_ok=True)

    def start(name, tool=()):
        done = subprocess.run([*tool, str(binary), "run", name, "1"], cwd=count.WORK / "data", env=environment, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if done.returncode:
            raise SystemExit(f"count: {name} exited {done.returncode}\n{done.stderr[-4000:]}")
        used = re.findall(r"live\t(.*?)\n(?:(?!live\t).*\n)*?Total \(incl\. mmap\):\n.*\nin use bytes\s*=\s*(\d+)", done.stderr)
        return "".join(f"{label}\t{int(size):,}\n" for label, size in used)

    start("write")
    for name in SCENARIOS:
        first, second = start(name), start(name)
        print(f"== {name}, the same in two runs: {first == second}\n{first}", flush=True)
        (count.OUT / f"{name}.txt").write_text(first + "\n" + second)

    def dhat(name):
        file = count.WORK / f"dhat.{name}.json"
        start(name, ["valgrind", "--quiet", "--tool=dhat", "--num-callers=60", "--demangle=no", f"--aspace-minaddr={count.HEAP_START:#x}", f"--dhat-out-file={file}"])
        data = json.loads(file.read_text())
        pattern = re.compile(r"^0x[0-9A-F]+: (.*?)(?: \((?:in )?[^()]*\))?$")
        names = [(found[1] if (found := pattern.match(frame)) else frame) for frame in data["ftbl"]]
        unique = list(dict.fromkeys(names))
        plain = dict(zip(unique, count.demangled(unique), strict=True))
        data["names"] = [plain[item] for item in names]
        with gzip.open(count.OUT / f"{name}.json.gz", "wt") as output:
            json.dump(data, output)
        return name, sum(point["gb"] for point in data["pps"]), sum(point["eb"] for point in data["pps"])

    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        for name, peak, end in pool.map(dhat, SCENARIOS):
            print(f"{name}: peak {peak:,} bytes, live at the end {end:,} bytes")


if __name__ == "__main__":
    main()
