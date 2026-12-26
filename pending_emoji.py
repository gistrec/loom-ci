"""Measures in Release what it costs on Linux to draw the emoji that stands in for a reaction while its picture loads."""
import json
import os
import pathlib
import re
import statistics
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
WORK, OUT = HERE / "work", HERE / "out"
APP, LOOM = WORK / "app", WORK / "loom"
DESKTOP = LOOM / "Devkit/desktop"
BUBBLE = "packages/ChatCompactRows/Sources/ChatCompactRows/Drawn/ChatLoomTextBubble.swift"
PRODUCT = "PendingEmoji"
CASES = [(16, 1), (16, 2), (20, 1), (20, 2)]
DRAWN = [
    "LoomCoreTextBackend.Label(text, font: LoomFont.systemFont(ofSize: max(1, min(size.width, size.height) - 1)), color: .black)",
    "label.picture(size: size, at: CGPoint(x: (size.width - label.size.width) / 2, y: (size.height - label.size.height) / 2), scale: ",
]


def run(*command, cwd=HERE, **options):
    return subprocess.run([str(part) for part in command], cwd=cwd, check=True, **options)


def read(*command, cwd=HERE):
    return run(*command, cwd=cwd, capture_output=True, text=True).stdout.strip()


def commits():
    values = os.environ["BASE_SHA"], os.environ["HEAD_SHA"]
    if not all(re.fullmatch(r"[0-9a-f]{40}", value) for value in values):
        sys.exit("base and head have to be full hashes")
    return values


def fetch():
    base, head = commits()
    for folder in (APP, LOOM):
        folder.mkdir(parents=True)
        run("git", "init", "--quiet", cwd=folder)
    run("git", "remote", "add", "origin", "https://github.com/gistrec/telegram-macos", cwd=APP)
    run("git", "fetch", "--quiet", "--depth", 2, "--filter=blob:none", "origin", head, cwd=APP)
    if read("git", "rev-parse", f"{head}^", cwd=APP) != base:
        sys.exit("base is not the parent of head")
    text = read("git", "show", f"{head}:{BUBBLE}", cwd=APP)
    driver = (HERE / "emoji/main.swift").read_text()
    for line in DRAWN:
        if line not in text or line not in driver:
            sys.exit(f"the driver and the head draw differently, this is missing: {line}")
    if DRAWN[0] in read("git", "show", f"{base}:{BUBBLE}", cwd=APP):
        sys.exit("the base already draws the emoji")
    pins = {commit: read("git", "rev-parse", f"{commit}:packages/Loom", cwd=APP) for commit in (base, head)}
    if pins[base] != pins[head]:
        sys.exit("base and head use different Loom commits")
    run("git", "fetch", "--quiet", "--depth", 1, "https://github.com/TelegramMessenger/Loom", pins[head], cwd=LOOM)
    run("git", "checkout", "--quiet", "--detach", pins[head], cwd=LOOM)


def build():
    run("cargo", "rustc", "--locked", "--release", "--lib", "--crate-type", "cdylib", "--features", "capture", cwd=LOOM / "Devkit/gpui")
    source = DESKTOP / "Sources" / PRODUCT
    source.mkdir()
    (source / "main.swift").write_text((HERE / "emoji/main.swift").read_text())
    with open(DESKTOP / "Package.swift", "a") as manifest:
        manifest.write(f'\npackage.targets.append(.executableTarget(name: "{PRODUCT}", dependencies: ["LoomDesktop", documentHost, .product(name: "LoomCore", package: "Loom")], swiftSettings: portable, linkerSettings: hostLink))\n')
    run("swift", "build", "-c", "release", "--static-swift-stdlib", "--product", PRODUCT, cwd=DESKTOP)


def machine():
    fields = dict(line.split(":", 1) for line in read("lscpu").splitlines() if ":" in line)
    system = re.search(r'PRETTY_NAME="(.*)"', pathlib.Path("/etc/os-release").read_text())[1]
    return f'{fields["Model name"].strip()}, {os.cpu_count()} threads, {system}, kernel {os.uname().release}, {read("swift", "--version").splitlines()[0]}'


def measure():
    rounds, (base, head) = int(os.environ["ROUNDS"]), commits()
    if rounds < 20:
        sys.exit("at least 20 rounds")
    OUT.mkdir(exist_ok=True)
    program = pathlib.Path(read("swift", "build", "-c", "release", "--static-swift-stdlib", "--show-bin-path", cwd=DESKTOP)) / PRODUCT
    environment = os.environ | {"LD_LIBRARY_PATH": str(LOOM / "Devkit/gpui/target/release")}
    samples = []
    for number in range(rounds):
        for points, scale in CASES if number % 2 == 0 else CASES[::-1]:
            result = json.loads(read_program(program, points, scale, environment))
            if result["wrong_size"] or result["coloured"] < result["count"] * 0.9 or result["distinct"] < result["count"] * 0.9 or result["same_again"] != 1:
                sys.exit(f"the pictures are not the expected emoji: {result}")
            samples.append(result | {"round": number})
    (OUT / "samples.json").write_text(json.dumps(samples, indent=1))
    lines = [f"Base: {base}", f"Head: {head}", f"Loom: {read('git', 'rev-parse', 'HEAD', cwd=LOOM)}", f"Machine: {machine()}", "",
             f"Release, {rounds} rounds, each in a new process, {samples[0]['count']} drawings per round and case, microseconds per emoji.",
             "One drawing is Label, its size and Label.picture, as PendingSticker makes them. The base draws nothing here on Linux.",
             "The text backend is that of LoomDesktop without a window (LoomHostPictures).", "",
             "First: 200 different emoji, each for the first time in the process. Again: one of them 200 times more.",
             "Cold: the very first emoji of the process, which also opens the fonts. One drawing per round.", "",
             "| Size | Scale | Drawing | Median | Middle half | Lowest to highest |", "|---|---|---|---|---|---|"]
    for points, scale in CASES:
        own = [sample for sample in samples if (sample["points"], sample["scale"]) == (points, scale)]
        for name in ("first", "again", "cold"):
            values = sorted(sample[name] / 1000 / (1 if name == "cold" else sample["count"]) for sample in own)
            low, _, high = statistics.quantiles(values, n=4)
            lines.append(f"| {points}x{points} | {scale} | {name} | {statistics.median(values):.1f} | {low:.1f} to {high:.1f} | {values[0]:.1f} to {values[-1]:.1f} |")
    (OUT / "report.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))


def read_program(program, points, scale, environment):
    result = subprocess.run([program, str(points), str(scale)], env=environment, capture_output=True, text=True, timeout=300)
    if result.returncode:
        sys.exit(f"{PRODUCT} {points} {scale} ended with {result.returncode}\n{result.stdout[-2000:]}\n{result.stderr[-4000:]}")
    return result.stdout.strip().splitlines()[-1]


if __name__ == "__main__":
    {"fetch": fetch, "build": build, "measure": measure}[sys.argv[1]]()
