"""Draw the drops with LoomDesktop, compare them with the Metal formulas and time a profile with six gifts."""
import os
import pathlib
import shutil
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import check_desktop as desktop

cases = desktop.OUT / "gift"
base, _, _ = desktop.inputs()
desktop.git("checkout", "--quiet", "--force", "--detach", base)
desktop.use(base)
shutil.copyfile(HERE / "GiftGlassTests.swift", desktop.DESKTOP / "Tests/LoomDesktopTests/GiftGlassTests.swift")
environment = {**os.environ, "LOOM_HOST_LIBRARY": str(desktop.LIBRARY), "LD_LIBRARY_PATH": str(desktop.LIBRARY), "GIFT_CASES": str(cases), "LC_ALL": "C.UTF-8"}
RELEASE = ["-c", "release", "-Xswiftc", "-enable-testing", *desktop.LINKER]
failed = 0
code, text = desktop.logged(["swift", "build", *RELEASE, "--product", "LoomDesktop"], "app-build.log", cwd=desktop.DESKTOP, env=environment)
if code:
    raise SystemExit("\n".join(line for line in text.splitlines() if "error:" in line)[:6000] or text[-6000:])
SIZES = {"day": ("400x320", 2), "night": ("400x320", 2), **{f"{ground}-{scale}": ("640x900", scale) for ground in ("black", "white") for scale in (1, 2)}}
for name, (size, scale) in SIZES.items():
    code, text = desktop.logged(["xvfb-run", "-a", str(desktop.DESKTOP / ".build/release/LoomDesktop"), str(cases / f"{name}.loom"), "--size", size, "--scale", str(scale), "--media", str(cases / "media.json"), "--shot", str(cases / f"{name}.png")],
                                f"{name}.log", cwd=desktop.DESKTOP, env=environment)
    print(text[-1500:])
    failed |= code
if not failed:
    failed |= subprocess.run([sys.executable, str(HERE / "compare.py"), str(cases)]).returncode
sys.stdout.flush()
code, text = desktop.logged(["swift", "build", "--build-tests", *RELEASE], "test-build.log", cwd=desktop.DESKTOP, env=environment)
if code:
    raise SystemExit("\n".join(line for line in text.splitlines() if "error:" in line)[:6000] or text[-6000:])
code, text = desktop.logged(["xvfb-run", "-a", str(desktop.DESKTOP / ".build/release/LoomDesktopPackageTests.xctest"), "LoomDesktopTests.GiftGlassTests"], "gift-test.log", cwd=desktop.DESKTOP, env=environment)
print(text[-5000:])
sys.exit(1 if failed | code else 0)
