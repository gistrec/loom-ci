import Foundation

/// numbers: 0 planes to pixels or 1 pixels to planes, width, height, 1 for BT.709, 1 for the full range, 1 for blue first.
/// Bytes: the planes of the frame, or its pixels.
enum Driver: Module {
    enum Prepared {
        case shown(PlatformVideoFrame, blueFirst: Bool)
        case read([UInt8], width: Int, height: Int, look: PlatformVideoFrame.Look, blueFirst: Bool)
        case refused
    }

    enum Output { case pixels([UInt8]), frame(PlatformVideoFrame) }

    private static let functions = ["PlatformVideoFrame.pixels", "PlatformVideoFrame.init(pixels:)"]

    static func count(_ way: Int, _ width: Int, _ height: Int) -> Int {
        way == 0 ? PlatformVideoFrame.bytes(width: width, height: height) : max(0, width) * max(0, height) * 4
    }

    static func input(_ name: String, _ way: Int, _ width: Int, _ height: Int, _ look: Int, blueFirst: Bool, _ random: inout Random) -> Input {
        Input("\(functions[way]): \(name)", [way, width, height, look & 1, look >> 1, blueFirst ? 1 : 0], random.bytes(count(way, width, height)))
    }

    static func fixed(_ put: (Kind, Input) -> Void) {
        var random = Random(5)
        for way in 0 ... 1 {
            for look in 0 ..< 4 {
                for blueFirst in [false, true] {
                    for (width, height) in [(1, 1), (1, 7), (6, 1), (2, 2), (5, 4), (33, 35), (64, 48), (640, 480)] {
                        put(.ordinary, input("small", way, width, height, look, blueFirst: blueFirst, &random))
                    }
                    for value in [0, 15, 16, 128, 235, 240, 255] as [UInt8] {
                        put(.extreme, Input("\(functions[way]): one value", [way, 18, 6, look & 1, look >> 1, blueFirst ? 1 : 0], [UInt8](repeating: value, count: count(way, 18, 6))))
                    }
                }
            }
            for (width, height) in [(1280, 720), (1921, 1081), (4096, 65), (65, 4096), (4096, 1), (1, 4096)] {
                put(.extreme, input("large", way, width, height, width & 3, blueFirst: height > width, &random))
            }
            for (width, height) in [(0, 0), (-1, 4), (4, -1), (4097, 1), (1, 4097)] {
                put(.extreme, input("no such size", way, width, height, 1, blueFirst: false, &random))
            }
        }
        for look in 0 ..< 4 {
            var planes = [UInt8](), side = 512
            for place in 0 ..< side * side { planes.append([0, 16, 235, 255][place % 2 + place / side % 2 * 2]) }
            for pair in 0 ..< 65_536 { planes.append(UInt8(pair & 255)) }
            for pair in 0 ..< 65_536 { planes.append(UInt8(pair >> 8)) }
            put(.extreme, Input("\(functions[0]): every pair of colours", [0, side, side, look & 1, look >> 1, look & 1], planes))
            side = 256
            put(.extreme, input("noise", 1, side, side, look, blueFirst: look > 1, &random))
        }
    }

    static func random(_ random: inout Random) -> Input {
        input("random", random.below(2), 1 + random.below(48), 1 + random.below(24), random.below(4), blueFirst: random.below(2) == 0, &random)
    }

    static func large(_ put: (Input) -> Void) {
        var random = Random(6)
        for (name, width, height) in [("360p", 640, 360), ("720p", 1280, 720), ("1080p", 1920, 1080), ("4K", 3840, 2160)] {
            for way in 0 ... 1 {
                for blueFirst in [false, true] { put(input("\(name), \(blueFirst ? "BGRA" : "RGBA")", way, width, height, 1, blueFirst: blueFirst, &random)) }
            }
        }
    }

    static func prepare(_ input: Input) -> Prepared {
        let numbers = input.numbers, bytes = [UInt8](input.bytes)
        let look = PlatformVideoFrame.Look(matrix: numbers[3] == 1 ? .bt709 : .bt601, isFullRange: numbers[4] == 1)
        if numbers[0] == 1 { return .read(bytes, width: numbers[1], height: numbers[2], look: look, blueFirst: numbers[5] == 1) }
        guard let frame = PlatformVideoFrame(width: numbers[1], height: numbers[2], look: look, planes: bytes) else { return .refused }
        return .shown(frame, blueFirst: numbers[5] == 1)
    }

    static func run(_ prepared: Prepared) -> Output? {
        switch prepared {
        case let .shown(frame, blueFirst): .pixels(frame.pixels(blueFirst: blueFirst))
        case let .read(bytes, width, height, look, blueFirst): PlatformVideoFrame(width: width, height: height, look: look, pixels: bytes, blueFirst: blueFirst).map { .frame($0) }
        case .refused: nil
        }
    }

    static func digest(_ output: Output, _ digest: inout Digest) {
        switch output {
        case let .pixels(bytes): digest.add(bytes)
        case let .frame(frame):
            digest.add(frame.width)
            digest.add(frame.height)
            digest.add(frame.planes)
        }
    }
}
