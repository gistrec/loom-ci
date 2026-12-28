"""PNG pictures of rust/png-writer at the base and at the commit: the same bytes, and the time in pairs."""
import hashlib
import json
import random
import statistics

import rust_module as module

WORK, OUT, PAIRS = module.WORK, module.OUT, 15


def pictures():
    noise = random.Random(1)
    flat = lambda width, height: bytes(value for y in range(height) for x in range(width) for value in ((x // 90 * 40) % 256, (y // 50 * 30) % 256, 200, 255))
    ramp = lambda width, height: bytes(value for y in range(height) for x in range(width) for value in ((x + y) % 256, (x * 3 // 5 + noise.randrange(4)) % 256, (y * 2) % 256, 255))
    clear = lambda width, height: bytes(value for y in range(height) for x in range(width) for alpha in [(x // 7 + y) % 256] for value in (alpha // 2, alpha // 3, alpha, alpha))
    yield "icon, 64 x 64", 64, 64, clear(64, 64)
    yield "narrow, 1 x 60000", 1, 60000, ramp(1, 60000)
    yield "window, 1200 x 800", 1200, 800, flat(1200, 800)
    yield "photo, 1200 x 800", 1200, 800, ramp(1200, 800)
    yield "with alpha, 1200 x 800", 1200, 800, clear(1200, 800)


def main():
    OUT.mkdir(exist_ok=True)
    programs = {}
    for side in ("base", "crate"):
        folder = WORK / side / "rust" / "png-writer"
        module.run(["cargo", "build", "--release", "--offline", "--locked", "--example", "measure"], cwd=folder, shown=True)
        programs[side] = WORK / side / "rust" / "target" / "release" / "examples" / "measure"
    rows, wrong = [f"{module.machine()}", "", "| Picture | Threads | Base | Commit | Commit against base |", "|---|---|---:|---:|---:|"], []
    for number, (name, width, height, pixels) in enumerate(pictures()):
        data = WORK / f"{number}.rgba"
        data.write_bytes(pixels)
        for compressed in (1, 0):
            about = WORK / f"{number}-{compressed}.txt"
            about.write_text(f"{width} {height} {compressed}")
            for workers in (1, 4):
                files = {}
                for side, program in programs.items():
                    module.run([program, about, data, WORK / side / "picture.png", workers])
                    files[side] = hashlib.sha256((WORK / side / "picture.png").read_bytes()).hexdigest()
                if files["base"] != files["crate"]:
                    wrong.append(name)
                times = {side: [] for side in programs}
                for pair in range(PAIRS):
                    for side in sorted(programs, reverse=pair % 2 == 0):
                        times[side].append(int(module.run([programs[side], about, data, "time", workers]).split()[0]) / 1e6)
                middle = {side: statistics.median(found) for side, found in times.items()}
                rows.append(f"| {name}{'' if compressed else ', stored'} | {workers} | {middle['base']:.3f} ms | {middle['crate']:.3f} ms | {middle['crate'] / middle['base'] * 100 - 100:+.1f} % |")
                print(rows[-1], flush=True)
    (OUT / "pictures.md").write_text("\n".join(rows) + "\n")
    if wrong:
        raise SystemExit(f"pictures: other bytes in {wrong}")


if __name__ == "__main__":
    main()
