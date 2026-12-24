"""Play scenes of LoomLayoutBench on two Loom commits and compare the screen after every frame, with both renderers.

The base plays twice. A frame that differs between its two runs says nothing about the change, so it is counted apart.
"""
import json
import os
import shutil
import struct
import subprocess
import sys
import time

import numpy

import count
import count_desktop

FRAMES = count.WORK / "frames"
LIMIT = 15 * 60


def play(name, sha, scene, frames, renderer):
    folder = FRAMES / name
    for part in ("tmp", "home", "run", "kept", "screen"):
        (folder / part).mkdir(parents=True)
    (folder / "run").chmod(0o700)
    environment = {"PATH": os.environ["PATH"], "HOME": str(folder / "home"), "TMPDIR": str(folder / "tmp"), "XDG_RUNTIME_DIR": str(folder / "run"), "LC_ALL": "C.UTF-8", "SWIFT_DETERMINISTIC_HASHING": "1"}
    package = count_desktop.package(sha)
    command = ["xvfb-run", "-a", "-e", str(folder / "xvfb.log"), "-s", f"-screen 0 2560x1440x24 -fbdir {folder / 'screen'}",
               "env", f"LD_PRELOAD={count.WORK / 'keep_frames.so'}", f"KEEP_FRAMES={folder / 'kept'}", f"KEEP_SCREEN={folder / 'screen/Xvfb_screen0'}", f"GPUI_RENDERER={renderer}",
               f"LOOM_COUNT_FRAMES={frames}", f"LOOM_COUNT_WARM_UP={(package / 'warm-up').read_text()}",
               "./LoomDesktop", "--bench", scene, "--frames", str(frames), "--json", str(folder / "report.json")]
    with open(count.OUT / f"{name}.log", "w") as log:
        try:
            code = subprocess.run(command, cwd=package, env=environment, stdout=log, stderr=subprocess.STDOUT, timeout=LIMIT).returncode
        except subprocess.TimeoutExpired:
            code = "none, it ran out of time"
    kept = sorted(path.name for path in (folder / "kept").iterdir())
    if code or not kept:
        raise RuntimeError(f"{name}: exit {code}, {len(kept)} frames\n{(count.OUT / f'{name}.log').read_text(errors='replace')[-1500:]}")
    return folder / "kept", kept


def screen(path):
    data = path.read_bytes()
    header = struct.unpack(">25I", data[:100])
    start, width, height, line, colors = header[0], header[4], header[5], header[12], header[19]
    return numpy.frombuffer(data, numpy.uint8, offset=start + colors * 12, count=line * height).reshape(height, line // 4, 4)[:, :width, :3]


def difference(a, b):
    gap = numpy.abs(a.astype(numpy.int16) - b.astype(numpy.int16)).max(axis=2)
    return int(gap.max()), int((gap > 0).sum())


def compare(scene, renderer, shas, frames):
    began = time.monotonic()
    sides = {side: play(f"{scene}-{renderer}-{side}", shas[side.split("-")[0]], scene, frames, renderer) for side in ("base", "base-again", "head")}
    names = [set(kept) for _, kept in sides.values()]
    print(f"{scene} {renderer}: three plays took {time.monotonic() - began:.0f} s", flush=True)
    result = {"frames": len(set.intersection(*names)), "missing": len(set.union(*names) - set.intersection(*names)), "changed": 0, "unsteady": 0, "largest": 0, "pixels": 0, "at": None, "unsteady_largest": 0, "colors": 0}
    for name in sorted(set.intersection(*names)):
        base, again, head = (screen(folder / name) for folder, _ in sides.values())
        result["colors"] = max(result["colors"], len(numpy.unique(base[::8, ::8].reshape(-1, 3), axis=0)))
        gap, pixels = difference(base, head)
        noise, _ = difference(base, again)
        if noise:
            result["unsteady"] += 1
            result["unsteady_largest"] = max(result["unsteady_largest"], noise)
        if gap and not (noise and not difference(again, head)[0]):
            result["changed"] += 1
            if gap > result["largest"]:
                result.update(largest=gap, pixels=pixels, at=name)
    shutil.rmtree(FRAMES)
    return result


def main():
    shas, scenes, frames = count_desktop.inputs()
    count.OUT.mkdir(exist_ok=True)
    count.run(["clang", "-O2", "-Wall", "-Werror", "-shared", "-fPIC", "-o", str(count.WORK / "keep_frames.so"), str(count.HERE / "keep_frames.c")])
    result, bad = {}, []
    lines = [f"Screens after {frames} frames, base {shas['base'][:8]}, head {shas['head'][:8]}", "", "Unsteady frames differ between two runs of the base.", "",
             "| Scene | Renderer | Frames | Changed | Largest channel difference | Pixels | Unsteady | Its largest | Colors seen |", "|---|---|---:|---:|---:|---:|---:|---:|---:|"]
    for renderer in os.environ.get("RENDERERS", "cpu,wgpu").split(","):
        for scene in scenes:
            try:
                entry = compare(scene, renderer, shas, frames)
            except RuntimeError as error:
                shutil.rmtree(FRAMES, ignore_errors=True)
                print(error, flush=True)
                bad.append(f"{scene} {renderer}")
                lines.append(f"| {scene} | {renderer} | did not play | | | | | | |")
                continue
            result[f"{scene} {renderer}"] = entry
            lines.append(f"| {scene} | {renderer} | {entry['frames']} | {entry['changed']} | {entry['largest']} | {entry['pixels']} | {entry['unsteady']} | {entry['unsteady_largest']} | {entry['colors']} |")
            print(lines[-1], flush=True)
            if not entry["frames"] or entry["colors"] < 5:
                bad.append(f"{scene} {renderer}")
    (count.OUT / "pixels.json").write_text(json.dumps(result, indent=1) + "\n")
    text = "\n".join(lines) + "\n"
    (count.OUT / "pixels.md").write_text(text)
    with open(os.environ.get("GITHUB_STEP_SUMMARY", os.devnull), "a") as summary:
        summary.write(text)
    if bad:
        raise SystemExit(f"pixels: did not play or stayed blank: {', '.join(bad)}")


if __name__ == "__main__":
    sys.exit(main())
