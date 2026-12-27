import Foundation

enum PlatformPNG {
    nonisolated(unsafe) static var picture: Picture?

    static func encode(width: Int, height: Int, premultipliedRGBA: [UInt8]) -> Data? {
        picture = Picture(width: width, height: height, bytes: premultipliedRGBA)
        return Data()
    }
}

struct Picture {
    var width: Int, height: Int, bytes: [UInt8]
}

struct Bitmap {
    var header = 40, width = 5, height = 3, bits = 32, compression = 0
    var masks: [UInt32] = [0, 0, 0, 0]
    var palette = 0

    var pixelBytes: Int { (width * bits + 31) / 32 * 4 * abs(height) }

    func with(_ pixels: [UInt8]) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: max(header, 36))
        func put(_ place: Int, _ value: UInt32) {
            guard place + 4 <= bytes.count else { return }
            for index in 0 ..< 4 { bytes[place + index] = UInt8(truncatingIfNeeded: value >> (index * 8)) }
        }
        for (index, value) in [header, width, height, bits << 16 | 1, compression].enumerated() { put(index * 4, UInt32(truncatingIfNeeded: value)) }
        put(32, UInt32(truncatingIfNeeded: palette))
        bytes.removeLast(bytes.count - max(header, 4))
        if header == 40, compression != 0 {
            for mask in masks.prefix(compression == 6 ? 4 : 3) { bytes += (0 ..< 4).map { UInt8(truncatingIfNeeded: mask >> ($0 * 8)) } }
        } else {
            for (index, mask) in masks.enumerated() { put(40 + index * 4, mask) }
        }
        bytes += [UInt8](repeating: 7, count: min(max(palette, 0), 300) * 4)
        return bytes + pixels
    }
}

let rgb: [UInt32] = [0xFF_0000, 0xFF00, 0xFF, 0xFF00_0000]
let tenBits: [UInt32] = [0x3FF0_0000, 0xF_FC00, 0x3FF, 0xC000_0000]
let mostPixels = WindowsClipboardCodec.maxImagePixels

/// Flat areas, slopes and noise, four bytes for each pixel.
func drawn(_ width: Int, _ height: Int, alpha: (Int, Int) -> UInt8) -> [UInt8] {
    var random = Random(4626)
    return [UInt8](unsafeUninitializedCapacity: width * height * 4) { bytes, count in
        for y in 0 ..< height {
            for x in 0 ..< width {
                let place = (y * width + x) * 4, color: UInt32
                switch (x / 256 + y / 256) % 3 {
                case 0: color = UInt32(truncatingIfNeeded: (x / 256 + 1) * 0x35_79BD)
                case 1: color = UInt32(truncatingIfNeeded: x & 255 | (y & 255) << 8 | (x + y & 255) << 16)
                default: color = UInt32(truncatingIfNeeded: random.next() >> 40)
                }
                for index in 0 ..< 3 { bytes[place + index] = UInt8(truncatingIfNeeded: color >> (index * 8)) }
                bytes[place + 3] = alpha(x, y)
            }
        }
        count = width * height * 4
    }
}

func premultiplied(_ pixels: [UInt8]) -> [UInt8] {
    var pixels = pixels
    for place in stride(from: 0, to: pixels.count, by: 4) {
        let alpha = Int(pixels[place + 3])
        for index in place ..< place + 3 { pixels[index] = UInt8((Int(pixels[index]) * alpha + 127) / 255) }
    }
    return pixels
}

func withoutAlpha(_ pixels: [UInt8]) -> [UInt8] {
    [UInt8](unsafeUninitializedCapacity: pixels.count / 4 * 3) { bytes, count in
        for index in 0 ..< pixels.count / 4 {
            for part in 0 ..< 3 { bytes[index * 3 + part] = pixels[index * 4 + part] }
        }
        count = pixels.count / 4 * 3
    }
}

enum Driver: Module {
    enum Prepared {
        case read(Data, maximumPixels: Int)
        case write(width: Int, height: Int, Data)
    }

    static func read(_ name: String, _ bytes: [UInt8], _ maximumPixels: Int = mostPixels) -> Input { Input(name, [0, maximumPixels, 0], bytes) }
    static func write(_ name: String, _ width: Int, _ height: Int, _ bytes: [UInt8]) -> Input { Input(name, [1, width, height], bytes) }

    static func fixed(_ put: (Kind, Input) -> Void) {
        var random = Random(1)
        func noise(_ bitmap: Bitmap) -> [UInt8] { bitmap.with(random.bytes(max(0, bitmap.pixelBytes))) }
        for (bits, compression, header) in [(24, 0, 40), (32, 0, 40), (32, 3, 40), (32, 6, 40), (32, 3, 108), (32, 3, 124), (32, 0, 56)] {
            for (width, height) in [(1, 1), (5, 3), (64, -33), (301, 200)] {
                put(.ordinary, read("read", noise(Bitmap(header: header, width: width, height: height, bits: bits, compression: compression, masks: rgb))))
            }
        }
        for (width, height) in [(1, 1), (7, 5), (256, 256)] {
            put(.ordinary, write("write", width, height, random.bytes(width * height * 4)))
        }
        for header in 0 ... 130 {
            for (bits, compression) in [(24, 0), (32, 0), (32, 3), (32, 6)] {
                put(.extreme, read("header", noise(Bitmap(header: header, bits: bits, compression: compression, masks: rgb))))
            }
        }
        for bits in [0, 1, 4, 8, 16, 24, 32, 48, 64] {
            for compression in 0 ..< 8 {
                for header in [40, 124] { put(.extreme, read("depth", noise(Bitmap(header: header, bits: bits, compression: compression, masks: rgb)))) }
            }
        }
        for (width, height) in [(32768, 1), (1, 32768), (1, -32768), (32769, 1), (1, 32769), (1, -32769), (0, 1), (1, 0), (-1, 1)] {
            for bits in [24, 32] { put(.extreme, read("side", noise(Bitmap(width: width, height: height, bits: bits)))) }
        }
        for (width, height, bits) in [(4096, 4096, 24), (4096, -4097, 24), (622, -26973, 32), (674, 24892, 32)] {
            put(.extreme, read("size", noise(Bitmap(width: width, height: height, bits: bits))))
        }
        for size in [WindowsClipboardCodec.maxPayloadBytes, WindowsClipboardCodec.maxPayloadBytes + 1] {
            let bytes = noise(Bitmap())
            put(.extreme, read("size", bytes + [UInt8](repeating: 0, count: size - bytes.count)))
        }
        for palette in [0, 1, 255, 256, 257, -1] {
            for (bits, compression) in [(24, 0), (32, 0), (32, 3)] { put(.extreme, read("palette", noise(Bitmap(bits: bits, compression: compression, masks: rgb, palette: palette)))) }
        }
        for bits in 1 ... 30 {
            let masks: [UInt32] = [1 << bits - 1, 1 << bits, 2 << bits, 0]
            put(.extreme, read("mask", noise(Bitmap(header: 124, width: 64, height: 64, compression: 3, masks: masks))))
        }
        for (width, height) in [(2, 2), (3, 2), (7, 9), (64, 33), (300, 300)] {
            for divisor in [1, 2, 3, 4, 5, 16, 17, 100] {
                for bits in [24, 32] { put(.extreme, read("halved", noise(Bitmap(width: width, height: height, bits: bits)), width * height / divisor)) }
            }
        }
        for (width, height) in [(32768, 1), (1, 32768), (32769, 1), (1, 32769), (4096, 4096), (0, 1)] {
            put(.extreme, write("write", width, height, [UInt8](repeating: 200, count: width * height * 4)))
        }
        for bitmap in [Bitmap(bits: 24), Bitmap(height: -3, palette: 2), Bitmap(compression: 6, masks: rgb), Bitmap(header: 124, compression: 3, masks: tenBits)] {
            let bytes = noise(bitmap)
            for size in 0 ... bytes.count { put(.damaged, read("cut", Array(bytes[..<size]))) }
            for place in 0 ..< min(bytes.count, 160) {
                for value in [0, 1, 128, 255, bytes[place] ^ 1] {
                    var bytes = bytes
                    bytes[place] = value
                    put(.damaged, read("change", bytes))
                }
            }
        }
        for change in [-4, -1, 1, 4] { put(.damaged, write("write", 7, 5, random.bytes(140 + change))) }
    }

    static func random(_ random: inout Random) -> Input {
        let width = 1 + random.below(40), height = 1 + random.below(20)
        if random.below(8) == 0 { return write("write", width, height, random.bytes(width * height * 4)) }
        let masks = (0 ..< 4).map { _ -> UInt32 in
            let bits = 1 + random.below(12)
            return (1 << bits - 1) << random.below(33 - bits)
        }
        let bitmap = Bitmap(
            header: random.of([40, 40, 52, 56, 108, 124]), width: width, height: height * random.of([1, -1]), bits: random.of([24, 32, 32, 32]),
            compression: random.of([0, 0, 3, 3, 6]), masks: random.of([rgb, tenBits, [255, 0xFF00, 0xFF_0000, 0], masks]), palette: random.of([0, 0, 0, 1, 256])
        )
        return read("read", bitmap.with(random.bytes(bitmap.pixelBytes)), random.of([0, 1, 9, 50, 200, mostPixels, mostPixels]))
    }

    static func large(_ put: (Input) -> Void) {
        let (width, height) = (3840, 2160)
        let plain = Bitmap(width: width, height: height)
        let see = drawn(width, height) { x, y in UInt8(truncatingIfNeeded: x / 16 + y / 16) }
        let opaque = drawn(width, height) { _, _ in 255 }
        put(read("Read, 32 bit, fourth byte always 0", plain.with(drawn(width, height) { _, _ in 0 })))
        put(read("Read, 32 bit, opaque", plain.with(opaque)))
        put(read("Read, 32 bit, see-through parts", plain.with(see)))
        put(read("Read, 32 bit with masks (V5 header)", Bitmap(header: 124, width: width, height: height, compression: 3, masks: rgb).with(see)))
        put(read("Read, 32 bit, 10 bits for each colour", Bitmap(header: 124, width: width, height: height, compression: 3, masks: tenBits).with(see)))
        put(read("Read, 24 bit", Bitmap(width: width, height: height, bits: 24).with(withoutAlpha(opaque))))
        let square = Bitmap(width: 4096, height: 4096, bits: 24).with(withoutAlpha(drawn(4096, 4096) { _, _ in 255 }))
        put(read("Read, 24 bit, 4096 x 4096", square))
        put(read("the same, halved once", square, mostPixels / 4))
        put(read("the same, halved twice", square, mostPixels / 16))
        put(write("Write, opaque", width, height, opaque))
        put(write("Write, see-through parts", width, height, premultiplied(see)))
        put(read("Read, 32 bit, 16 x 16", Bitmap(width: 16, height: 16).with(drawn(16, 16) { _, _ in 255 })))
    }

    static func prepare(_ input: Input) -> Prepared {
        input.numbers[0] == 0 ? .read(input.bytes, maximumPixels: input.numbers[1]) : .write(width: input.numbers[1], height: input.numbers[2], input.bytes)
    }

    static func run(_ prepared: Prepared) -> (Picture?, Data?)? {
        switch prepared {
        case let .read(bytes, maximumPixels):
            guard WindowsClipboardCodec.decodeDIBToPNG(bytes, maximumPixels: maximumPixels) != nil else { return nil }
            defer { PlatformPNG.picture = nil }
            return (PlatformPNG.picture, nil)
        case let .write(width, height, bytes):
            return WindowsClipboardCodec.encodeDIB(width: width, height: height, premultipliedRGBA: bytes).map { (nil, $0) }
        }
    }

    static func digest(_ output: (Picture?, Data?), _ digest: inout Digest) {
        if let picture = output.0 {
            digest.add(picture.width)
            digest.add(picture.height)
            digest.add(picture.bytes)
        }
        if let bitmap = output.1 { digest.add(bitmap) }
    }
}
