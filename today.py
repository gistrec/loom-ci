"""The Swift writer as the app has it today, with fonts read by rust/open-type over the bridge, beside the Swift fonts from before and the crate."""
import os
import pathlib
import shutil
import statistics

import rust_module as module

WORK = module.WORK
tree = WORK / "crate"
services = "packages/PlatformServices/Sources/PlatformServices"
module.run(["git", "sparse-checkout", "add", "/packages/TelegramRust", f"/{services}/OpenTypeFont.swift"], cwd=tree)
module.run(["bash", "rust/app/build.sh"], cwd=tree, shown=True)
package = WORK / "today"
shutil.copytree(WORK / "swift" / "Sources", package / "Sources")
shutil.copytree(tree / "packages/TelegramRust/Sources", package / "Sources", dirs_exist_ok=True)
shutil.copyfile(tree / services / "OpenTypeFont.swift", package / "Sources" / "Measure" / "OpenTypeFont.swift")
library = tree / "rust/app/build"
(package / "Package.swift").write_text(f'''// swift-tools-version:6.0
import PackageDescription
let package = Package(name: "Measure", targets: [
    .systemLibrary(name: "CTelegramRust"),
    .target(name: "TelegramRust", dependencies: ["CTelegramRust"], linkerSettings: [.unsafeFlags(["-L", "{library}"]), .linkedLibrary("loom_bridge")]),
    .target(name: "PathRaster"),
    .executableTarget(name: "Measure", dependencies: ["PathRaster", "TelegramRust"]),
], swiftLanguageModes: [.v5])
''')
module.run(["swift", "build", "-c", "release", "--product", "Measure"], cwd=package, shown=True)
large = WORK / "large"
large.mkdir(exist_ok=True)
module.run([module.swift_program(), "large", large])
programs = {"Swift, fonts before": module.swift_program(), "Swift, today": package / ".build/release/Measure", "Rust": module.rust_program()}
core = {max(os.sched_getaffinity(0))}
lines = ["| Input | " + " | ".join(programs) + " | Today against Rust |", "|" + "---|" * (len(programs) + 2)]
for path in sorted(large.iterdir()):
    name = module.names_of(path)[0].split("/", 1)[1]
    times, answers = {side: [] for side in programs}, set()
    for pair in range(5):
        for side in list(programs)[::1 if pair % 2 else -1]:
            answer, cpu, _ = module.timed(programs[side], path, core)
            answers.add(tuple(answer))
            times[side] += cpu
    middle = {side: statistics.median(values) for side, values in times.items()}
    lines.append(f"| {name} | " + " | ".join(f"{value:.3g} ms" for value in middle.values()) + f" | {middle['Swift, today'] / middle['Rust']:.1f}x{'' if len(answers) == 1 else ', ANSWERS DIFFER'} |")
    print(lines[-1], flush=True)
module.OUT.mkdir(exist_ok=True)
(module.OUT / "today.md").write_text("\n".join(lines) + "\n")
with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as file:
    file.write("\n".join(lines) + "\n")
