import Foundation

/// numbers: width, height, 1 for BT.709, 1 for the full range, 1 for blue first. Bytes: the planes of the frame.
enum Driver: Module {
    enum Prepared {
        case frame(PlatformVideoFrame, blueFirst: Bool)
        case refused
    }

    static func input(_ name: String, _ width: Int, _ height: Int, _ look: Int, blueFirst: Bool, _ random: inout Random) -> Input {
        Input("PlatformVideoFrame.pixels: \(name)", [width, height, look & 1, look >> 1, blueFirst ? 1 : 0], random.bytes(PlatformVideoFrame.bytes(width: width, height: height)))
    }

    static func fixed(_ put: (Kind, Input) -> Void) {
        var random = Random(5)
        for look in 0 ..< 4 {
            for blueFirst in [false, true] {
                for (width, height) in [(1, 1), (1, 7), (6, 1), (2, 2), (5, 4), (33, 35), (64, 48), (640, 480)] {
                    put(.ordinary, input("small", width, height, look, blueFirst: blueFirst, &random))
                }
                for value in [0, 15, 16, 128, 235, 240, 255] as [UInt8] {
                    put(.extreme, Input("PlatformVideoFrame.pixels: one value", [18, 6, look & 1, look >> 1, blueFirst ? 1 : 0], [UInt8](repeating: value, count: PlatformVideoFrame.bytes(width: 18, height: 6))))
                }
            }
            var planes = [UInt8]()
            for place in 0 ..< 512 * 512 { planes.append([0, 16, 235, 255][place % 2 + place / 512 % 2 * 2]) }
            for pair in 0 ..< 65_536 { planes.append(UInt8(pair & 255)) }
            for pair in 0 ..< 65_536 { planes.append(UInt8(pair >> 8)) }
            put(.extreme, Input("PlatformVideoFrame.pixels: every pair of colours", [512, 512, look & 1, look >> 1, look & 1], planes))
        }
        for (width, height) in [(1280, 720), (1921, 1081), (4096, 65), (65, 4096), (4096, 1), (1, 4096)] {
            put(.extreme, input("large", width, height, width & 3, blueFirst: height > width, &random))
        }
        for (width, height) in [(0, 0), (-1, 4), (4, -1), (4097, 1), (1, 4097)] {
            put(.extreme, input("no such size", width, height, 1, blueFirst: false, &random))
        }
    }

    static func random(_ random: inout Random) -> Input {
        input("random", 1 + random.below(48), 1 + random.below(24), random.below(4), blueFirst: random.below(2) == 0, &random)
    }

    static func large(_ put: (Input) -> Void) {
        var random = Random(6)
        for (name, width, height) in [("360p", 640, 360), ("720p", 1280, 720), ("1080p", 1920, 1080), ("4K", 3840, 2160)] {
            for blueFirst in [false, true] { put(input("\(name), \(blueFirst ? "BGRA" : "RGBA")", width, height, 1, blueFirst: blueFirst, &random)) }
        }
    }

    static func prepare(_ input: Input) -> Prepared {
        let numbers = input.numbers, look = PlatformVideoFrame.Look(matrix: numbers[2] == 1 ? .bt709 : .bt601, isFullRange: numbers[3] == 1)
        guard let frame = PlatformVideoFrame(width: numbers[0], height: numbers[1], look: look, planes: [UInt8](input.bytes)) else { return .refused }
        return .frame(frame, blueFirst: numbers[4] == 1)
    }

    static func run(_ prepared: Prepared) -> [UInt8]? {
        guard case let .frame(frame, blueFirst) = prepared else { return nil }
        return frame.pixels(blueFirst: blueFirst)
    }

    static func digest(_ output: [UInt8], _ digest: inout Digest) { digest.add(output) }
}
