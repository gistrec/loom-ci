import Foundation
@testable import PlatformServices

func bytes(_ count: Int, _ random: inout Seeded) -> Data {
    Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &random) })
}

func add(_ color: PlatformColor?, _ digest: inout Digest) {
    digest.add(color.map { String(reflecting: $0) } ?? "nil")
}

func average(_ name: String, side: Int) -> Workload {
    Workload(name, iterations: 3) {
        var random = Seeded(state: 7)
        let pixels = PlatformPixels(premultipliedRGBA: bytes(side * side * 4, &random), colorSpace: .displayP3)
        return { _ in pixels.averageColor(in: .sRGB) }
    } digest: { add($0, &$1) }
}

try compare([average("avatar", side: 40), average("thumbnail", side: 90), average("wallpaper", side: 200)], random: RandomInputs { random in
    let pixels = Int.random(in: 0...12, using: &random), damaged = Int.random(in: 0..<4, using: &random) == 0
    let data = bytes(pixels * 4 + (damaged ? Int.random(in: 1...3, using: &random) : 0), &random)
    return ((data: data, wide: Bool.random(using: &random)), damaged)
} describe: { input, digest in
    digest.add(input.wide)
    digest.add(input.data.count)
    for byte in input.data { digest.add(byte) }
} run: { input in
    PlatformPixels(premultipliedRGBA: input.data, colorSpace: input.wide ? .displayP3 : .sRGB).averageColor(in: .sRGB)
} digest: { add($0, &$1) })
