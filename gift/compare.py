"""Compare the pictures of LoomDesktop with the formulas of the Metal file, in levels of 255."""
import array
import pathlib
import sys

folder = pathlib.Path(sys.argv[1])
print(f"{'picture':22}{'largest':>8}{'over 3':>9}{'mean':>8}{'lit pixels':>12}")
for path in sorted(folder.glob("*.ref")):
    reference = array.array("f", path.read_bytes())
    shown = path.with_suffix(".bgra").read_bytes()
    assert len(shown) == len(reference), (path, len(shown), len(reference))
    worst, over, total, lit = 0, 0, 0, 0
    for i in range(0, len(shown), 4):
        wanted = [min(max(reference[i + k], 0), 1) * 255 for k in (2, 1, 0, 3)]
        far = max(abs(a - b) for a, b in zip(wanted, shown[i:i + 4]))
        if max(wanted) >= 0.5 or any(shown[i:i + 4]):
            lit, total = lit + 1, total + far
            worst, over = max(worst, far), over + (far > 3)
    print(f"{path.stem:22}{worst:8.1f}{over / max(lit, 1):9.2%}{total / max(lit, 1):8.3f}{lit:12}")
