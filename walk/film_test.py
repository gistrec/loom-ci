#!/usr/bin/env python3
"""Tries film of steps.sh with a small moving picture on a screen of its own, and what result.py makes of the recording. Runs before every walk."""
import hashlib, json, os, subprocess, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
faults = []


def expect(title, good, told=""):
    print("ok    " if good else "WRONG ", title, told, flush=True)
    if not good:
        faults.append(title)


def film(folder, command, before=""):
    script = f"""SIDE=test; . "$HERE/lib.sh"; eval "$(grep -v '^fixtures; display' "$HERE/steps.sh")"; {before}
{command}
echo "code $? step $STEP_OK" """
    done = subprocess.run(["bash", "-c", script], env={**os.environ, "OUT": str(folder), "HERE": str(HERE)}, capture_output=True, text=True, timeout=120)
    return done.stdout + done.stderr


def probe(path):
    told = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "stream=codec_name,pix_fmt,width,height", "-of", "json", path], capture_output=True, text=True).stdout
    return json.loads(told or "{}").get("streams") or [{}]


def pictures(path, size):
    """How many pictures there are, and how many differ from the one before by more than the encoder alone changes in a picture that stands still."""
    grey = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-fps_mode", "passthrough", "-pix_fmt", "gray", "-f", "rawvideo", "-"], capture_output=True).stdout
    shown = [grey[at:at + size] for at in range(0, len(grey), size)]
    return len(shown), sum(any(abs(a - b) > 40 for a, b in zip(one, other)) for one, other in zip(shown, shown[1:]))


def refused(title, command, says, before=""):
    with tempfile.TemporaryDirectory() as folder:
        told = film(folder, command, before)
        left = sorted(one.name for one in Path(folder).iterdir() if one.name.startswith("films") or one.suffix == ".mp4")
        expect(title, "code 1 step false" in told and says in told and not left, f"{told!r} {left}")


screen = subprocess.Popen(["Xvfb", ":99", "-screen", "0", "640x400x24"], stderr=subprocess.DEVNULL)
time.sleep(1.5)
player = subprocess.Popen(["ffplay", "-loglevel", "error", "-noborder", "-left", "0", "-top", "0", "-f", "lavfi", "-i", "testsrc2=s=320x240:r=30"],
                          env={**os.environ, "DISPLAY": ":99", "SDL_VIDEODRIVER": "x11", "SDL_AUDIODRIVER": "dummy"}, stdin=subprocess.DEVNULL)
time.sleep(3)
try:
    expect("the moving picture is there", player.poll() is None)
    with tempfile.TemporaryDirectory() as folder:
        place = Path(folder)
        raw = place / "raw/head"
        raw.mkdir(parents=True)
        told = film(raw, "film moving 20 20 161 121 2 true")
        kept = raw / "moving.mp4"
        expect("the step goes on", "code 0 step true" in told, repr(told))
        expect("the recording is kept", kept.is_file() and kept.stat().st_size > 0)
        if kept.is_file():
            found = probe(kept)
            expect("H.264 in 4:2:0 with even sides", found == [{"codec_name": "h264", "width": 160, "height": 120, "pix_fmt": "yuv420p"}], found)
            shown, moved = pictures(kept, 160 * 120)
            expect("30 pictures a second", 54 <= shown <= 66, shown)
            expect("it moves, and more often than ten times a second", moved > 30, moved)
            data = kept.read_bytes()
            expect("the index stands before the pictures", 0 < data.find(b"moov") < data.find(b"mdat"))
        # Twenty pictures of 360x270, five in a row, four points between them.
        sheet = probe(raw / "moving.jpg")[0]
        expect("the sheet has ten pictures a second", (sheet.get("width"), sheet.get("height")) == (1816, 1092), sheet)
        env = {**os.environ, **{name: "0" for name in ("BASE", "HEAD", "ID", "GITHUB_RUN_ID", "CI_SHA", "REPO", "SYSTEM", "BUILD_RUN")}, "STEPS": str(HERE / "steps.sh")}
        joined = lambda: subprocess.run([sys.executable, HERE / "result.py"], cwd=place, env=env, capture_output=True, text=True) and json.loads((place / "result/result.json").read_text())
        sides = joined()["sides"]
        beside, films = place / "result/after-moving.mp4", sides["head"]["films"]
        expect("result.json names the recording", beside.is_file() and [(one["name"], one["sha256"]) for one in films] == [("after-moving.mp4", hashlib.sha256(beside.read_bytes()).hexdigest())] and 1.8 <= films[0]["seconds"] <= 2.2, films)
        expect("a side without a recording has an empty list", sides["base"]["films"] == [])
        manifest = raw / "films.jsonl"
        if manifest.is_file():
            manifest.write_text(manifest.read_text() * 2)
        after = joined()
        expect("two recordings of one name are an error", len(after["sides"]["head"]["films"]) == 1 and "the head has two recordings moving" in after["errors"])
        for title, change in (("another file in its place", lambda: kept.write_bytes(b"another")), ("a recording cut to nothing", lambda: kept.write_bytes(b"")), ("a recording that is gone", kept.unlink)):
            change()
            after = joined()
            expect(f"{title} is an error", after["sides"]["head"]["films"] == [] and "the head has no recording moving as the step made it" in after["errors"])
    with tempfile.TemporaryDirectory() as folder:
        told = film(folder, "film twice 20 20 160 120 1 true; first=$(md5sum < $OUT/twice.mp4); film twice 200 20 80 60 1 true; code=$?; [ \"$first\" = \"$(md5sum < $OUT/twice.mp4)\" ] && echo untouched; (exit $code)")
        expect("a name can be used once, and the first recording stays", all(part in told for part in ("recording twice: 30 pictures", "NO SECOND RECORDING twice", "untouched", "code 1 step false")) and len(Path(folder, "films.jsonl").read_text().splitlines()) == 1, repr(told))
    with tempfile.TemporaryDirectory() as folder:
        told = film(folder, "film outer 20 20 160 120 3 film inner 200 20 80 60 1 true")
        sizes = [(one.get("width"), one.get("height")) for name in ("outer", "inner") for one in probe(Path(folder, f"{name}.mp4"))]
        expect("a film inside another one", "code 0 step true" in told and sizes == [(160, 120), (80, 60)], f"{told!r} {sizes}")
    refused("an area outside the screen", "film outside 600 20 160 120 1 true", "NO RECORDING outside: ffmpeg could not record the area")
    refused("a recording that is too large", "film large 20 20 160 120 1 true", "NO RECORDING large: it has 10000001 bytes", "bytes() { echo 10000001; }")
    refused("a recording with too few pictures", "film slow 20 20 160 120 1 true", "it should have 30 pictures a second", 'ffmpeg() { local all=("$@") i; for i in "${!all[@]}"; do [ "${all[$i]}" = -framerate ] && all[$((i + 1))]=10; done; command ffmpeg "${all[@]}"; }')
    refused("ffmpeg ends with an error after it has written something", "film broken 20 20 160 120 1 true", "NO RECORDING broken: ffmpeg could not keep the recording", 'ffmpeg() { command ffmpeg "$@"; [[ "$*" != *faststart* ]]; }')
finally:
    player.kill()
    screen.kill()
sys.exit(bool(faults))
