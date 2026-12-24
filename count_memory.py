"""Live and peak heap bytes of LoomDesktop bench scenes, by place of allocation, with Valgrind's DHAT."""
import concurrent.futures
import gzip
import json
import os
import re
import subprocess
import time

import count
import count_desktop

LIMIT = 60 * 60


def play(task):
    number, sha, scene, frames = task
    name = f"{scene}-{sha[:8]}"
    folder = count.WORK / "memory" / name
    for part in ("tmp", "home", "run"):
        (folder / part).mkdir(parents=True)
    (folder / "run").chmod(0o700)
    package = count_desktop.package(sha)
    environment = {"PATH": os.environ["PATH"], "HOME": str(folder / "home"), "TMPDIR": str(folder / "tmp"), "XDG_RUNTIME_DIR": str(folder / "run"), "LC_ALL": "C.UTF-8",
                   "SWIFT_DETERMINISTIC_HASHING": "1", "MESA_SHADER_CACHE_DISABLE": "true"}
    command = ["xvfb-run", "-n", str(100 + number), "-e", str(folder / "xvfb.log"), "-s", "-screen 0 1920x1440x24",
               "env", f"LD_PRELOAD={count.WORK / 'desktop_frames.so'}", f"LOOM_COUNT_FILE={folder / 'frames'}", f"LOOM_COUNT_FRAMES={frames}", f"LOOM_COUNT_WARM_UP={(package / 'warm-up').read_text()}",
               "valgrind", "--tool=dhat", "--num-callers=80", "--demangle=no", f"--aspace-minaddr={count.HEAP_START:#x}", f"--dhat-out-file={folder / 'dhat.json'}",
               "./LoomDesktop", "--bench", scene, "--frames", str(frames), "--json", str(folder / "report.json")]
    began = time.monotonic()
    log = count.OUT / f"{name}.log"
    with open(log, "w") as output:
        try:
            code = subprocess.run(command, cwd=package, env=environment, stdout=output, stderr=subprocess.STDOUT, timeout=LIMIT).returncode
        except subprocess.TimeoutExpired:
            code = "none, it ran out of time"
    print(f"{name}: exit {code} after {time.monotonic() - began:.0f} s\n{log.read_text(errors='replace')[-900:]}", flush=True)
    if code or not (folder / "dhat.json").exists():
        return None
    data = json.loads((folder / "dhat.json").read_text())
    pattern = re.compile(r"^0x[0-9A-F]+: (.*?)(?: \((?:in )?[^()]*\))?$")
    names = [(found[1] if (found := pattern.match(frame)) else frame) for frame in data["ftbl"]]
    plain = count_desktop.plain_names(dict.fromkeys(names))
    data["names"] = [plain[item] for item in names]
    with gzip.open(count.OUT / f"{name}.json.gz", "wt") as output:
        json.dump(data, output)
    return name, sum(point["gb"] for point in data["pps"]), sum(point["eb"] for point in data["pps"])


def main():
    shas, scenes, frames = count_desktop.inputs()
    count.OUT.mkdir(exist_ok=True)
    count.run(["clang", "-O2", "-Wall", "-Werror", "-shared", "-fPIC", "-o", str(count.WORK / "desktop_frames.so"), str(count.HERE / "desktop_frames.c")])
    tasks = [(number, sha, scene, frames) for number, (scene, sha) in enumerate((scene, sha) for scene in scenes for sha in dict.fromkeys(shas.values()))]
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        played = list(pool.map(play, tasks))
    for name, peak, end in filter(None, played):
        print(f"{name}: peak {peak:,} bytes, live after the last frame {end:,} bytes")
    if not all(played):
        raise SystemExit("count: a scene failed")


if __name__ == "__main__":
    main()
