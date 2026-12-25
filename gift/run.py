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
code, text = desktop.build("gift")
if code:
    raise SystemExit("\n".join(line for line in text.splitlines() if "error:" in line)[:6000] or text[-6000:])
code, text = desktop.logged(["xvfb-run", "-a", str(desktop.DESKTOP / ".build/debug/LoomDesktopPackageTests.xctest"), "LoomDesktopTests.GiftGlassTests"], "gift-test.log", cwd=desktop.DESKTOP, env=environment)
print(text[-5000:])
failed = code
failed |= subprocess.run([sys.executable, str(HERE / "compare.py"), str(cases)]).returncode
for name in ("day", "night"):
    code, text = desktop.logged(["xvfb-run", "-a", "swift", "run", "--skip-build", *desktop.LINKER, "LoomDesktop", str(cases / f"{name}.loom"), "--size", "400x320", "--scale", "2", "--media", str(cases / "media.json"), "--shot", str(cases / f"{name}.png")],
                                f"{name}.log", cwd=desktop.DESKTOP, env=environment)
    print(text[-1500:])
    failed |= code
sys.exit(1 if failed else 0)
