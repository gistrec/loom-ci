"""Write the cases of a gift's drop, its symbol and a document with six drops around a photo, by day and by night."""
import json
import math
import pathlib
import struct
import sys
import zlib

M64 = (1 << 64) - 1


def signed(seed):
    return seed & M64


class Stars:
    def __init__(self, seed, count=16):
        self.rng = signed(seed)
        self.stars = []
        for i in range(count):
            angle, r = self.random() * 2 * math.pi, 0.15 + 0.62 * math.sqrt(self.random())
            big = self.random() < 0.3
            size = 0.085 + 0.03 * self.random() if big else 0.055 + 0.025 * self.random()
            self.stars.append(dict(x=math.cos(angle) * r, y=math.sin(angle) * r, size=size, phase=self.random() * 2 * math.pi, tilt=(self.random() - 0.5) * 0.9,
                                   spin=(self.random() - 0.5) * 0.5, rate=0.5 + 0.5 * self.random(), front=i % 3 != 0, keep=i % 2 == 0))

    def random(self):
        self.rng = (self.rng * 6364136223846793005 + 1442695040888963407) & M64
        return (self.rng >> 11) / (1 << 53)

    def packed(self, radius, time, grow):
        big, out = min(max(grow, 0), 1), []
        for s in self.stars:
            presence = 1 if s["keep"] else 1 - big
            if presence < 0.02:
                continue
            twinkle = min((0.5 + 0.5 * math.sin(time * s["rate"] + s["phase"])) * presence, 1)
            size = s["size"] * radius * (0.8 + 0.2 * twinkle) * (1 + 2 * big if s["keep"] else 1)
            angle = -(s["tilt"] + s["spin"] * time)
            out += [s["x"] * radius, s["y"] * radius, size, math.cos(angle), math.sin(angle), (0.35 + 0.55 * twinkle) * presence, 0.4 * twinkle, 1 if s["front"] else 0]
        return out


def png(path, width, height, rgba):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = b"".join(b"\0" + rgba[y * width * 4:(y + 1) * width * 4] for y in range(height))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


def symbol(side=64):
    points = []
    for k in range(10):
        r = 0.48 if k % 2 == 0 else 0.21
        points.append((0.5 + r * math.sin(k * math.pi / 5), 0.5 - r * math.cos(k * math.pi / 5)))

    def covered(x, y):
        hit = False
        for (ax, ay), (bx, by) in zip(points, points[1:] + points[:1]):
            if (ay > y) != (by > y) and x < (bx - ax) * (y - ay) / (by - ay) + ax:
                hit = not hit
        return hit
    alphas = []
    for y in range(side):
        for x in range(side):
            alphas.append(round(sum(covered((x + (i + 0.5) / 4) / side, (y + (j + 0.5) / 4) / side) for i in range(4) for j in range(4)) / 16 * 255))
    return alphas


def pull(x, y, radius, orbit):
    distance = math.hypot(x, y)
    if distance <= 0.01:
        return 0.0, 0.0
    factor = radius * 0.55 * math.tanh(distance / max(1, orbit * 0.55)) / distance
    return x * factor, y * factor


def drop(name, seed, radius, scale, time, tint, glow=0.0, grow=0.0, pulled=(0, 0), squash=(0, 0), z=50, count=None):
    px, py = pull(*pulled, radius, radius)
    half = math.ceil((radius * 1.22 + 1.2 * math.hypot(px, py) + 24) / 8) * 8
    stars = Stars(seed).packed(radius, time, grow)
    parameters = [half, half, radius, scale, time % 3600, time * 0.9 % 3600, 1.05 * (1 - 0.45 * min(max(grow, 0), 1)), 0.08 * min(max(-z / 100, 0), 1),
                  px, py, *squash, *tint, 1 + min(max(grow, 0), 1.2), min(glow, 1.4), 1, 0, 0]
    return dict(name=name, side=2 * half, scale=scale, parameters=parameters, stars=stars)


TINTS = [(0.93, 0.36, 0.34), (0.30, 0.62, 0.95), (0.43, 0.76, 0.36), (0.96, 0.69, 0.22), (0.63, 0.43, 0.93), (0.25, 0.78, 0.78)]


def light(center, avatar, position, radius, tint, strength):
    x, y = position[0] - center[0], position[1] - center[1]
    far = max(math.hypot(x, y), 1)
    near = math.exp(-max(far - avatar - radius, 0) / 24) * strength
    packed = sum(round(min(max(c * near, 0), 1) * 255) * k for c, k in zip(tint, (65536, 256, 1)))
    return [x / far, y / far, math.asin(min(max(radius / far, 0), 1)) + 0.5, packed]


def number(value):
    return ("%.6f" % value).rstrip("0").rstrip(".")


def listed(values):
    return "[" + ", ".join(number(v) for v in values) + "]"


def views(gift, position, sticker=True, moving=False):
    p, half, tint = gift["parameters"], gift["side"] / 2, gift["parameters"][12:15]
    time = lambda v, rate: f"{number(v)} + t * {rate}" if moving else number(v)
    rest = ", ".join([f"[{time(p[4], 1)}, {time(p[5], 0.9)}, {number(p[6])}, {number(p[7])}]", listed(p[8:12]), listed(p[12:16]), number(p[16])])

    def view(name, front):
        radius, reach = p[2], 1.2 * math.hypot(p[8], p[9])
        half = math.ceil((radius * 1.22 + reach + (2 if front else 5 * min(max(radius * 0.12, 2), 4.5) + 1)) / 4) * 4
        half = min(half, gift["side"] / 2)
        arguments = ", ".join([listed([half, half, p[2]]), rest])
        rows = []
        for at in range(0, len(gift["stars"]), 8):
            x, y, size, cs, sn, icon, halo, layer = gift["stars"][at:at + 8]
            if layer == front:
                shift = f" + sin(t + {at})" if moving else ""
                rows.append(f'["x": {number(half + x)}{shift}, "y": {number(half + y)}, "width": {number(size * 2.6)}, "height": {number(size * 2.6)}, "rotation": {number(math.degrees(math.atan2(sn, cs)))}, "args": [{number(icon)}, {number(halo)}, {number(size)}]]')
        return (f'MetalView("giftStar", {listed(tint)}, instances: [{", ".join(rows)}], textures: [["asset": "symbol"]], passes: [["shader": "{name}", "args": [{arguments}]]])'
                f'.frame(width: {number(2 * half)}, height: {number(2 * half)}).offset(x: {number(position[0] - half)}, y: {number(position[1] - half)}).pixelSnap(false)')
    r = p[2] * 0.42
    middle = f'Rect().fill("#FFFFFF").cornerRadius({number(r * 0.6)}).frame(width: {number(r * 2)}, height: {number(r * 2)}).offset(x: {number(position[0] - r)}, y: {number(position[1] - r)}).opacity(0.9)'
    return "\n".join([view("giftDropBody", 0)] + ([middle] if sticker else []) + [view("giftDropFront", 1)])


def profile(scale, night, time):
    places = [(62, 70), (338, 62), (52, 190), (350, 184), (120, 250), (282, 252)]
    gifts = []
    for i, (place, tint) in enumerate(zip(places, TINTS)):
        glow = 0.25 if night else 0.0
        radius = (30, 30, 30, 26, 26, 26)[i] * 0.8 * (1.12 if i % 2 else 0.95)
        gifts.append((drop(f"profile-{i}", 7 + i * 977, radius, scale, time + i, tint, glow=glow, z=60 if i % 2 else -60, pulled=(6, -4) if i == 1 else (0, 0)), place))
    return gifts


def scene(night, time=12.3, moving=False, glass=True):
    center, avatar = (200, 130), 60
    gifts = profile(2, night, time) if glass else []
    ground = 'Rect().gradient(colors: ["#2B3A67", "#17212B"], angle: 90)' if night else 'Rect().fill("#FFFFFF")'
    lights = [listed(light(center, avatar, place, g["parameters"][2], g["parameters"][12:15], 0.55 if i % 2 == 0 else 1)) for i, (g, place) in enumerate(gifts)]
    side = avatar * 2 + 14
    out = ["ZStack(alignment: .topLeading) {", f"{ground}.fillWidth().fillHeight()", f'Circle().gradient(colors: ["#6FB1E8", "#3A6FA8"], angle: 90).frame(width: {avatar * 2}, height: {avatar * 2}).offset(x: {center[0] - avatar}, y: {center[1] - avatar})',
           f'MetalView("giftRim", {", ".join(lights)}).frame(width: {side}, height: {side}).offset(x: {center[0] - side / 2}, y: {center[1] - side / 2}).blend("plusL")']
    if not glass:
        out.pop()
    out += [views(g, place, moving=moving) for g, place in gifts]
    return "\n".join(out + ["}.fillWidth().fillHeight()"])


def main(folder):
    folder.mkdir(parents=True, exist_ok=True)
    alphas = symbol()
    level, atlas, left, side = alphas, bytearray(118 * 64 * 4), 0, 64
    while side >= 16:
        for y in range(side):
            for x in range(side):
                a = level[y * side + x]
                atlas[(y * 118 + left + x) * 4:(y * 118 + left + x) * 4 + 4] = bytes((255, 255, 255, a) if a else (0, 0, 0, 0))
        level = [round((level[2 * y * side + 2 * x] + level[2 * y * side + 2 * x + 1] + level[(2 * y + 1) * side + 2 * x] + level[(2 * y + 1) * side + 2 * x + 1]) / 4) for y in range(side // 2) for x in range(side // 2)]
        left, side = left + side + 2, side // 2
    png(folder / "symbol.png", 118, 64, bytes(atlas))
    (folder / "symbol.rgba").write_bytes(bytes(atlas[i - i % 4 + 3] for i in range(len(atlas))))
    (folder / "media.json").write_text(json.dumps({"symbol": "symbol.png"}))
    cases = [
        drop("rest-day", 7, 30, 2, 12.3, TINTS[1]), drop("rest-night", 7, 30, 2, 12.3, TINTS[1], glow=0.25), drop("behind", 991, 26, 2, 40.1, TINTS[0], z=-80),
        drop("pulled", 55, 30, 2, 3.7, TINTS[2], pulled=(40, -25), z=20), drop("dented", 77, 28, 2, 9.9, TINTS[3], squash=(0.18, -0.1)),
        drop("held", 7, 64, 2, 21, TINTS[4], grow=1, glow=0.6), drop("one", 7, 30, 1, 12.3, TINTS[1]), drop("small", 3, 14, 1, 5, TINTS[5]),
    ]
    rims = [dict(name="rim", center=[67, 67], half=60, side=134, scale=2, drops=[]), dict(name="rim-one", center=[67, 67], half=60, side=134, scale=1, drops=[])]
    for rim in rims:
        for i, place in enumerate([(-71, -61), (138, -68), (12, 120)]):
            rim["drops"].append(dict(position=[67 + place[0] * 0.9, 67 + place[1] * 0.9], radius=28 - i, tint=TINTS[i], strength=(1, 0.55, 0.9)[i]))
        rim["arguments"] = [light(rim["center"], rim["half"], d["position"], d["radius"], d["tint"], d["strength"]) for d in rim["drops"]]
        rim["lights"] = [v for d in rim["drops"] for v in (*d["position"], d["radius"], *d["tint"], d["strength"])]
    lines = [f"symbol {' '.join(map(str, alphas))}"]
    for c in cases:
        lines.append(" ".join(["drop", c["name"], str(c["side"]), str(c["scale"]), *map(repr, map(float, c["parameters"])), str(len(c["stars"])), *map(repr, c["stars"])]))
    for r in rims:
        lines.append(" ".join(["rim", r["name"], str(r["side"]), str(r["scale"]), *map(repr, map(float, [*r["center"], r["half"], r["half"], r["scale"], 1, r["half"], 0])), str(len(r["lights"])), *map(repr, map(float, r["lights"]))]))
    (folder / "cases.txt").write_text("\n".join(lines) + "\n")
    shaders = pathlib.Path(__file__).with_name("shaders.loom").read_text()
    for night in (False, True):
        (folder / f"{'night' if night else 'day'}.loom").write_text(shaders + "\n" + scene(night) + "\n")
    for name, glass in (("moving", True), ("plain", False)):
        (folder / f"{name}.loom").write_text(shaders + "\nstate t = 0.0\n" + scene(True, moving=True, glass=glass) + "\n")
    moving = (folder / "moving.loom").read_text()
    body = '["shader": "giftDropBody", '
    for name, scale in (("moving-body-half", 0.5), ("moving-body-third", 0.35)):
        (folder / f"{name}.loom").write_text(moving.replace(body, body + f'"scale": {scale}, '))
    places = {}
    for scale in (1, 2):
        shown = [(c["name"] + part, c["side"], c, part) for c in cases if c["scale"] == scale for part in ("-body", "-front")]
        shown += [(r["name"], r["side"], r, "") for r in rims if r["scale"] == scale]
        out, x, y, tall = [], 0, 0, 0
        for name, side, one, part in shown:
            if x + side > 640:
                x, y, tall = 0, y + tall, 0
            if part:
                both = views(one, (x + side / 2, y + side / 2), sticker=False).split("\n")
                out.append(both[part == "-front"])
            else:
                out.append(f'MetalView("giftRim", {", ".join(map(listed, one["arguments"]))}).frame(width: {side}, height: {side}).offset(x: {x}, y: {y})')
            places[name] = [scale, x, y, side]
            x, tall = x + side, max(tall, side)
        for ground, color in (("black", "#000000"), ("white", "#FFFFFF")):
            (folder / f"{ground}-{scale}.loom").write_text(shaders + '\nZStack(alignment: .topLeading) {\nRect().fill("' + color + '").fillWidth().fillHeight()\n' + "\n".join(out) + "\n}.fillWidth().fillHeight()\n")
    (folder / "places.json").write_text(json.dumps(places))


main(pathlib.Path(sys.argv[1]))
