import Foundation

enum Driver: Inputs {
    static let header = Array("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n".utf8)

    /// One row in runs and pieces, or as plain pixels.
    static func row(_ width: Int, isPacked: Bool, _ random: inout Random) -> [UInt8] {
        guard isPacked else { return (0 ..< width).flatMap { _ in [UInt8(2 + random.below(200)), UInt8(3 + random.below(200)), UInt8(random.below(256)), UInt8(118 + random.below(20))] } }
        var bytes: [UInt8] = [2, 2, UInt8(width >> 8), UInt8(width & 255)]
        for plane in 0 ..< 4 {
            var left = width
            while left > 0 {
                let count = min(left, 1 + random.below(random.of([4, 40, 127])))
                func value() -> UInt8 { plane == 3 ? UInt8(118 + random.below(20)) : UInt8(random.below(256)) }
                if random.below(2) == 0 {
                    bytes += [UInt8(128 + count), value()]
                } else {
                    bytes.append(UInt8(count))
                    for _ in 0 ..< count { bytes.append(value()) }
                }
                left -= count
            }
        }
        return bytes
    }

    static func radiance(_ width: Int, _ height: Int, isPacked: Bool, signs: (String, String) = ("-Y", "+X"), _ random: inout Random) -> [UInt8] {
        var bytes = header + Array("\(signs.0) \(height) \(signs.1) \(width)\n".utf8)
        for _ in 0 ..< height { bytes += row(width, isPacked: isPacked, &random) }
        return bytes
    }

    static func netpbm(_ width: Int, _ height: Int, _ random: inout Random) -> [UInt8] {
        Array("P6\n\(width) \(height)\n255\n".utf8) + random.bytes(width * height * 3)
    }

    static func fixed(_ put: (Kind, Input) -> Void) {
        var random = Random(4925)
        for signs in [("-Y", "+X"), ("+Y", "+X"), ("-Y", "-X"), ("+Y", "-X")] {
            for isPacked in [false, true] {
                for (width, height) in [(8, 5), (300, 40), (1024, 1023), (1024, 1024), (1031, 1100)] {
                    let bytes = radiance(width, height, isPacked: isPacked, signs: signs, &random)
                    put(.ordinary, Input("radiance", [width, height], bytes))
                    put(.ordinary, Input("smaller", [max(1, width / 3), max(1, height / 3)], bytes))
                }
            }
        }
        put(.ordinary, Input("netpbm", [300, 40], netpbm(300, 40, &random)))
        for (width, height) in [(1, 1), (7, 3), (8, 1), (32767, 33), (32768, 33), (1, 9000), (9000, 1)] {
            for isPacked in [false, true] where !isPacked || 8 ... 32767 ~= width {
                put(.extreme, Input("side", [min(width, 8192), min(height, 8192)], radiance(width, height, isPacked: isPacked, &random)))
            }
        }
        // Packed at the start and plain behind it, and large pictures that end too early or hold a wrong count.
        let packed = radiance(1100, 1000, isPacked: true, &random)
        let plain = radiance(1100, 200, isPacked: false, &random)
        put(.extreme, Input("mixed", [1100, 1200], header + Array("-Y 1200 +X 1100\n".utf8) + packed.dropFirst(header.count + 16) + plain.dropFirst(header.count + 15)))
        for part in 1 ..< 40 { put(.damaged, Input("cut", [1100, 1000], Array(packed.prefix(packed.count * part / 40)))) }
        for _ in 0 ..< 60 {
            var bytes = packed
            bytes[random.below(bytes.count)] = random.of([0, 1, 2, 128, 129, 255])
            put(.damaged, Input("change", [1100, 1000], bytes))
        }
    }

    static func random(_ random: inout Random) -> Input {
        let width = 1 + random.below(90), height = 1 + random.below(12)
        let target = random.below(2) == 0 ? [width, height] : [1 + random.below(width), 1 + random.below(height)]
        if random.below(6) == 0 { return Input("netpbm", target, netpbm(width, height, &random)) }
        let signs = random.of([("-Y", "+X"), ("+Y", "+X"), ("-Y", "-X"), ("+Y", "-X")])
        return Input("radiance", target, radiance(width, height, isPacked: width >= 8 && random.below(3) > 0, signs: signs, &random))
    }

    static func large(_ put: (Input) -> Void) {
        var random = Random(1)
        let packed = radiance(4096, 3072, isPacked: true, &random)
        put(Input("Radiance, packed, 4096 x 3072", [4096, 3072], packed))
        put(Input("the same, to 1024 x 768", [1024, 768], packed))
        put(Input("Radiance, plain, 4096 x 3072", [4096, 3072], radiance(4096, 3072, isPacked: false, &random)))
        put(Input("Radiance, packed, 640 x 480", [640, 480], radiance(640, 480, isPacked: true, &random)))
        put(Input("Netpbm, 4096 x 3072", [4096, 3072], netpbm(4096, 3072, &random)))
    }
}
