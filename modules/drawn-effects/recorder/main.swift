#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

protocol SpriteProgram: AnyObject {}
protocol SpriteMask { var rect: CGRect { get } }
typealias SpriteUniforms = (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
enum LoomRasterSpace { static let sRGB = 0 }

final class LoomPixelImage {
    let width: Int, height: Int, pixels: [UInt8]

    init?(width: Int, height: Int, bytesPerRow: Int, pixels: [UInt8]) {
        (self.width, self.height, self.pixels) = (width, height, pixels)
    }
}

enum LoomBitmap {
    static func image(_ pixels: [UInt8], width: Int, height: Int, bytesPerRow: Int, space: Int) -> LoomPixelImage? { LoomPixelImage(width: width, height: height, bytesPerRow: bytesPerRow, pixels: pixels) }
    static func packedRows(_ image: LoomPixelImage) -> [UInt8]? { image.pixels }
}

func wave(_ turns: Double) -> Float {
    let turn = turns - (turns + 0.5).rounded(.down), arc = 8 * turn * (1 - 2 * abs(turn))
    return Float(arc * (0.775 + 0.225 * abs(arc)))
}

func sin(_ x: Float) -> Float { wave(Double(x) / (2 * Double.pi)) }
func cos(_ x: Float) -> Float { wave(Double(x) / (2 * Double.pi) + 0.25) }

struct Random {
    var state: UInt64

    mutating func next(_ limit: UInt64) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(((state &* 0x2545_F491_4F6C_DD1D) >> 33) % limit)
    }

    mutating func part(_ from: Float, _ to: Float) -> Float { from + (to - from) * (Float(next(4097)) / 4096) }
    mutating func bytes(_ count: Int) -> [UInt8] { (0 ..< count).map { _ in UInt8(next(256)) } }

    mutating func picture(_ side: Int) -> LoomPixelImage {
        LoomPixelImage(width: side, height: side, bytesPerRow: side * 4, pixels: bytes(side * side * 4))!
    }
}

struct Hash {
    var state: UInt64 = 0xCBF2_9CE4_8422_2325

    mutating func add(_ value: Int) { state = (state ^ UInt64(value)) &* 0x100_0000_01B3 }

    mutating func add(_ image: LoomPixelImage?) {
        add(image?.width ?? 0)
        add(image?.height ?? 0)
        for level in image?.pixels ?? [] { add(Int(level)) }
    }

    func write(_ kind: String) {
        let digits = String(state, radix: 16)
        print(kind, String(repeating: "0", count: 16 - digits.count) + digits)
    }
}

func rain(_ random: inout Random, _ hash: inout Hash) {
    let symbols = 16 << random.next(4), noise = 16 << random.next(3)
    let letters = random.picture(symbols), waves = random.picture(noise)
    let rain = MatrixRain(symbols: letters, noise: waves)!
    for _ in 0 ..< 3 {
        let width = 1 + random.next(90), height = 1 + random.next(90), start = random.next(40_000)
        for step in 0 ..< 3 { hash.add(rain.image(width: width, height: height, time: Float(start + step) * 0.025)) }
    }
}

func button(_ random: inout Random, _ track: inout Hash, _ grains: inout Hash) {
    let scale = [Float(1), 1.25, 1.5, 2][random.next(4)]
    let width = Float(30 + random.next(300)), height = Float(10 + random.next(50))
    let progress = [Float(0), 0.01, 0.4, 0.95, 1][random.next(5)], time = random.part(0, 40)
    let isReduced = random.next(8) == 0
    var states = [SIMD4<Float>](repeating: .zero, count: 242)
    states[0] = SIMD4(random.part(0, width), time, progress, isReduced ? 1 : 0)
    let growing = random.next(3) * 60
    for index in 122 ..< 242 where random.next(120) < growing { states[index] = SIMD4(time - random.part(0, 0.5), 1, 0, 0) }
    let red = random.part(0, 1), green = random.part(0, 1), blue = random.part(0, 1)
    let columns = 1 + random.next(80), rows = 1 + random.next(20), isWritten = random.next(4) > 0
    var letters = random.bytes(columns * rows * 4)
    for place in stride(from: 0, to: letters.count, by: 4) {
        let level = letters[place + 3] < 128 ? 0 : letters[place + 3]
        for channel in 0 ..< 4 { letters[place + channel] = level }
    }
    let left = random.part(-10, width), bottom = random.part(-4, height)
    let wide = random.part(0, width), high = random.part(0, height), phase = random.part(0, 1.6)
    let picture = LoomPixelImage(width: columns, height: rows, bytesPerRow: columns * 4, pixels: letters)!
    let color = SIMD4(red, green, blue, 1), canvas = SIMD4(width, height + 48, scale, phase), place = SIMD4(left, bottom, wide, high)
    let button = LockdownPainter.track(states, caption: isWritten ? LockdownPainter.Caption(picture: picture, rect: .zero) : nil,
                                      uniforms: (color, canvas, place, SIMD4(0, 24, width, height)))
    track.add(button)
    let x = random.part(-20, 20), y = random.part(-20, 20), count = random.next(200)
    var instances: [Float] = []
    for _ in 0 ..< count {
        let x = random.part(-10, width), y = random.part(-10, height + 48)
        let radius = random.part(-0.1, 6), alpha = random.part(-0.2, 1), shade = random.part(0, 1)
        instances += [x, y, radius, alpha, shade, 0, 0, 0]
    }
    let dust = LockdownPainter.grains(instances, uniforms: (color, canvas, place, SIMD4(x, y, width, height)))
    grains.add(dust?.image)
    grains.add(dust.map { Int(($0.frame.minX * CGFloat(scale)).rounded()) } ?? 0)
    grains.add(dust.map { Int(($0.frame.minY * CGFloat(scale)).rounded()) } ?? 0)
}

var random = Random(state: 4493)
for _ in 0 ..< 30 {
    var hash = Hash()
    for _ in 0 ..< 4 { rain(&random, &hash) }
    hash.write("rain")
}
random = Random(state: 4628)
for _ in 0 ..< 40 {
    var track = Hash(), grains = Hash()
    for _ in 0 ..< 10 { button(&random, &track, &grains) }
    track.write("track")
    grains.write("grains")
}
