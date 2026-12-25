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
    return "%.6g" % value


def listed(values):
    return "[" + ", ".join(number(v) for v in values) + "]"


def views(gift, position):
    p, half = gift["parameters"], gift["side"] / 2
    stars = gift["stars"] + [0] * (128 - len(gift["stars"]))
    arguments = ", ".join([listed(p[0:3] + [len(gift["stars"]) // 8]), listed(p[4:8]), listed(p[8:12]), listed(p[12:16]), number(p[16])])
    textures = f'textures: [["values": {listed(stars)}, "width": 8, "height": 16], ["asset": "symbol", "filter": "trilinear"]]'

    def view(name):
        return f'MetalView("{name}", {arguments}, {textures}).frame(width: {gift["side"]}, height: {gift["side"]}).offset(x: {number(position[0] - half)}, y: {number(position[1] - half)}).pixelSnap(false)'
    r = p[2] * 0.42
    sticker = f'Rect().fill("#FFFFFF").cornerRadius({number(r * 0.6)}).frame(width: {number(r * 2)}, height: {number(r * 2)}).offset(x: {number(position[0] - r)}, y: {number(position[1] - r)}).opacity(0.9)'
    return "\n".join([view("giftDropBody"), sticker, view("giftDropFront")])


def profile(scale, night, time):
    places = [(62, 70), (338, 62), (52, 190), (350, 184), (120, 250), (282, 252)]
    gifts = []
    for i, (place, tint) in enumerate(zip(places, TINTS)):
        glow = 0.25 if night else 0.0
        radius = (30, 30, 30, 26, 26, 26)[i] * 0.8 * (1.12 if i % 2 else 0.95)
        gifts.append((drop(f"profile-{i}", 7 + i * 977, radius, scale, time + i, tint, glow=glow, z=60 if i % 2 else -60, pulled=(6, -4) if i == 1 else (0, 0)), place))
    return gifts


def scene(night, time=12.3):
    center, avatar = (200, 130), 60
    gifts = profile(2, night, time)
    ground = 'Rect().gradient(colors: ["#2B3A67", "#17212B"], angle: 90)' if night else 'Rect().fill("#FFFFFF")'
    lights = [listed(light(center, avatar, place, g["parameters"][2], g["parameters"][12:15], 0.55 if i % 2 == 0 else 1)) for i, (g, place) in enumerate(gifts)]
    side = avatar * 2 + 14
    out = ["ZStack(alignment: .topLeading) {", f"{ground}.fillWidth().fillHeight()", f'Circle().gradient(colors: ["#6FB1E8", "#3A6FA8"], angle: 90).frame(width: {avatar * 2}, height: {avatar * 2}).offset(x: {center[0] - avatar}, y: {center[1] - avatar})',
           f'MetalView("giftRim", {", ".join(lights)}).frame(width: {side}, height: {side}).offset(x: {center[0] - side / 2}, y: {center[1] - side / 2}).blend("plusL")']
    out += [views(g, place) for g, place in gifts]
    return "\n".join(out + ["}.fillWidth().fillHeight()"])


def main(folder):
    folder.mkdir(parents=True, exist_ok=True)
    alphas = symbol()
    png(folder / "symbol.png", 64, 64, bytes(b for a in alphas for b in ((255, 255, 255, a))))
    (folder / "media.json").write_text(json.dumps({"symbol": str((folder / "symbol.png").resolve())}))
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
    frames = {str(s): [g for g, _ in profile(s, True, 12.3)] for s in (1, 2)}
    (folder / "cases.json").write_text(json.dumps(dict(alphas=alphas, drops=cases, rims=rims, frames=frames)))
    lines = [f"symbol {' '.join(map(str, alphas))}"]
    for c in cases:
        lines.append(" ".join(["drop", c["name"], str(c["side"]), str(c["scale"]), *map(repr, map(float, c["parameters"])), str(len(c["stars"])), *map(repr, c["stars"])]))
    for r in rims:
        lines.append(" ".join(["rim", r["name"], str(r["side"]), str(r["scale"]), *map(repr, map(float, [*r["center"], r["half"], r["half"], r["scale"], 1, r["half"], 0])), str(len(r["lights"])), *map(repr, map(float, r["lights"]))]))
    (folder / "cases.txt").write_text("\n".join(lines) + "\n")
    shaders = pathlib.Path(__file__).with_name("shaders.loom").read_text()
    for night in (False, True):
        (folder / f"{'night' if night else 'day'}.loom").write_text(shaders + "\n" + scene(night) + "\n")


main(pathlib.Path(sys.argv[1]))
