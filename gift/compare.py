"""Compare what LoomDesktop shows on black and on white with the formulas of the Metal file, in levels of 255."""
import array
import json
import pathlib
import struct
import sys
import zlib


def png(path):
    data, at, packed = path.read_bytes(), 8, b""
    width, height = struct.unpack(">II", data[16:24])
    while at < len(data):
        count = struct.unpack(">I", data[at:at + 4])[0]
        if data[at + 4:at + 8] == b"IDAT":
            packed += data[at + 8:at + 8 + count]
        at += count + 12
    raw, step, out, above = zlib.decompress(packed), width * 4, [], bytearray(width * 4)
    for y in range(height):
        kind, line = raw[y * (step + 1)], bytearray(raw[y * (step + 1) + 1:(y + 1) * (step + 1)])
        for x in range(step):
            left, up, corner = line[x - 4] if x > 3 else 0, above[x], above[x - 4] if x > 3 else 0
            if kind == 1:
                line[x] = (line[x] + left) & 255
            elif kind == 2:
                line[x] = (line[x] + up) & 255
            elif kind == 3:
                line[x] = (line[x] + (left + up) // 2) & 255
            elif kind == 4:
                guess = left + up - corner
                far = [abs(guess - left), abs(guess - up), abs(guess - corner)]
                line[x] = (line[x] + (left if far[0] <= far[1] and far[0] <= far[2] else up if far[1] <= far[2] else corner)) & 255
        out.append(line)
        above = line
    return out


folder = pathlib.Path(sys.argv[1])
places = json.loads((folder / "places.json").read_text())
pages = {(ground, scale): png(folder / f"{ground}-{scale}.png") for ground in ("black", "white") for scale in (1, 2)}
print(f"{'picture':22}{'ground':>8}{'largest':>9}{'over 3':>9}{'over 10':>9}{'mean':>8}{'pixels':>8}")
for name, (scale, left, top, side) in places.items():
    reference, n = array.array("f", (folder / f"{name}.ref").read_bytes()), side * scale
    for ground, base in (("black", 0), ("white", 255)):
        page, worst, over, much, total, lit = pages[ground, scale], 0, 0, 0, 0, 0
        for y in range(n):
            row = page[top * scale + y]
            for x in range(n):
                r, g, b, a = [min(max(v, 0), 1) for v in reference[(y * n + x) * 4:(y * n + x) * 4 + 4]]
                shown = row[(left * scale + x) * 4:(left * scale + x) * 4 + 3]
                far = max(abs(v * 255 + base * (1 - a) - s) for v, s in zip((r, g, b), shown))
                if a * 255 >= 0.5 or far > 0.6:
                    lit, total, worst = lit + 1, total + far, max(worst, far)
                    over, much = over + (far > 3), much + (far > 10)
        print(f"{name:22}{ground:>8}{worst:9.1f}{over / max(lit, 1):9.2%}{much / max(lit, 1):9.2%}{total / max(lit, 1):8.3f}{lit:8}")
