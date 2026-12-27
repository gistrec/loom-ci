import Foundation

/// numbers: width, height. Bytes: the light and the colours of one P010 frame, without the space between the rows.
/// Without numbers: one buffer of any length.
/// The two parts are joined as PortableMediaDecodeService.surface() joins them.
enum Driver: Module {
    static func frame(_ name: String, _ width: Int, _ height: Int, _ random: inout Random) -> Input {
        Input(name, [width, height], random.bytes(size(width, height).reduce(0, +)))
    }

    static func size(_ width: Int, _ height: Int) -> [Int] { [width * height * 2, (width + 1) / 2 * 2 * ((height + 1) / 2) * 2] }

    static func fixed(_ put: (Kind, Input) -> Void) {
        var random = Random(10)
        put(.ordinary, Input("every sample", [], (0 ... UInt16.max).flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] }))
        for (width, height) in [(1, 1), (2, 2), (3, 5), (16, 8), (33, 17), (640, 360)] { put(.ordinary, frame("frame", width, height, &random)) }
        for count in 0 ... 70 { put(.extreme, Input("length", [], random.bytes(count))) }
        for byte in [0, 127, 128, 255] as [UInt8] { put(.extreme, Input("one value", [], [UInt8](repeating: byte, count: 4096))) }
    }

    static func random(_ random: inout Random) -> Input {
        random.below(2) == 0 ? frame("frame", 1 + random.below(60), 1 + random.below(40), &random) : Input("buffer", [], random.bytes(random.below(3000)))
    }

    static func large(_ put: (Input) -> Void) {
        var random = Random(11)
        for (width, height) in [(1280, 720), (1920, 1080), (3840, 2160)] { put(frame("One frame of a 10-bit film, \(width) x \(height)", width, height, &random)) }
    }

    static func prepare(_ input: Input) -> [[UInt8]]? {
        let bytes = [UInt8](input.bytes)
        guard input.numbers.count == 2 else { return [bytes] }
        let sizes = size(input.numbers[0], input.numbers[1])
        guard bytes.count == sizes[0] + sizes[1] else { return nil }
        return [Array(bytes[..<sizes[0]]), Array(bytes[sizes[0]...])]
    }

    static func run(_ planes: [[UInt8]]?) -> [UInt8]? {
        guard let planes else { return nil }
        var bytes: [UInt8] = []
        for part in planes { bytes += PortableMediaDecoder.eightBits(part) }
        return bytes
    }

    static func digest(_ output: [UInt8], _ digest: inout Digest) { digest.add(output) }
}
