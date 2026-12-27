#if canImport(CoreGraphics)
@_exported import CoreGraphics
#endif
import Foundation

protocol SpriteProgram: AnyObject {}
protocol SpriteMask { var rect: CGRect { get } }
typealias SpriteUniforms = (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)

/// LoomColorSpace and LoomPixelImage are the real ones of Loom. LoomBitmap needs half of LoomUI, so its two functions that are called stand here, with the same checks and results.
enum LoomRasterSpace { static let sRGB = LoomColorSpace(name: LoomColorSpace.sRGB)! }

enum LoomBitmap {
    static func image(_ pixels: [UInt8], width: Int, height: Int, bytesPerRow: Int, space: LoomColorSpace) -> LoomPixelImage? {
        guard width > 0, height > 0, bytesPerRow / 4 >= width, pixels.count / bytesPerRow >= height else { return nil }
        return LoomPixelImage(width: width, height: height, bytesPerRow: bytesPerRow, pixels: pixels)
    }

    static func packedRows(_ image: LoomPixelImage) -> [UInt8]? {
        let row = image.width * 4
        guard let (bytesPerRow, pixels) = image.bgraPixels(space: LoomRasterSpace.sRGB) else { return nil }
        return bytesPerRow == row && pixels.count == row * image.height ? pixels : (0 ..< image.height).flatMap { pixels[$0 * bytesPerRow ..< $0 * bytesPerRow + row] }
    }
}

private func decoded(_ text: String) -> [UInt8] { [UInt8](Data(base64Encoded: text)!) }

private func texture(_ side: Int, _ channels: [Int: [UInt8]]) -> [UInt8] {
    var pixels = [UInt8](repeating: 255, count: side * side * 4)
    for (channel, values) in channels { for index in values.indices { pixels[index * 4 + channel] = values[index] } }
    return pixels
}

private func unfolded(_ runs: [UInt8]) -> [UInt8] {
    stride(from: 0, to: runs.count, by: 2).flatMap { [UInt8](repeating: runs[$0 + 1], count: Int(runs[$0])) }
}

/// The two pictures of the app.
private let real = texture(512, [1: unfolded(decoded(Textures.symbols))]) + texture(256, [1: decoded(Textures.down), 2: decoded(Textures.across)])

private func little(_ values: [Float]) -> [UInt8] { values.flatMap { value in (0 ..< 4).map { UInt8(truncatingIfNeeded: value.bitPattern >> (8 * $0)) } } }

private func floats(_ bytes: ArraySlice<UInt8>) -> [Float] {
    stride(from: bytes.startIndex, to: bytes.endIndex, by: 4).map { place in
        Float(bitPattern: (0 ..< 4).reduce(UInt32(0)) { $0 | UInt32(bytes[place + $1]) << (8 * UInt32($1)) })
    }
}

/// Damaged numbers are brought back to what the app can have, on both sides in the same way.
private func bounded(_ value: Float, _ low: Float, _ high: Float) -> Float { value.isFinite && value >= low && value <= high ? value : 0 }

/// numbers for the rain: 0 a new one or 1 a later frame, sides of the pictures, width, height, first frame, frames.
/// numbers for the button: 2 track, 3 grains, 4 both, then scale x 4, width, height, sides of the caption, background and phase in percent.
/// The last number is 0, or picks something that only a caller can get wrong. Rain: 1 to 7 a time of `times`, 8 another width in every frame.
/// Button: 1 to 4 a scale of `scales`, 5 one state too few, 6 a grain that is cut off. Bytes: states, caption, grains.
private let functions = ["LockdownPainter.track", "LockdownPainter.grains", "LockdownPainter, both"]
private let times: [Float] = [.nan, .infinity, -.infinity, 1e9, -1e9, 999_999_936, -0.0]
private let scales: [Float] = [.nan, .infinity, 0, -1]

enum Driver: Module {
    enum Prepared {
        case rain([Int], symbols: LoomPixelImage, noise: LoomPixelImage, used: MatrixRain?, turn: Counter)
        case button(Int, states: [SIMD4<Float>], caption: LockdownPainter.Caption?, grains: [Float], track: SpriteUniforms, dust: SpriteUniforms)
        case refused
    }

    final class Counter { var value = 0 }

    static func rain(_ name: String, _ width: Int, _ height: Int, later: Bool = false, at frame: Int, frames: Int = 1, odd: Int = 0) -> Input {
        Input("MatrixRain.image: \(name)", [later ? 1 : 0, 512, 256, width, height, frame, frames, odd], real)
    }

    static func button(_ name: String, _ part: Int, scale: Int, progress: CGFloat, released: Int = 0, reduced: Bool = false, written: Bool = true, odd: Int = 0) -> Input {
        let simulation = ConfirmationParticles(), size = CGSize(width: 330, height: 46)
        var frame = simulation.advance(size: size, progress: 0, steps: 1, reduced: reduced)
        for step in 1 ... 60 { frame = simulation.advance(size: size, progress: progress * CGFloat(step) / 60, steps: 1, reduced: reduced) }
        for step in 0 ..< released { frame = simulation.advance(size: size, progress: max(0, progress * (1 - CGFloat(step + 1) / 22)), steps: 1, reduced: reduced, emitting: false) }
        let columns = written ? 160 * scale / 4 : 0, rows = written ? 17 * scale / 4 : 0
        let caption = (0 ..< columns * rows).flatMap { index -> [UInt8] in
            let level = UInt8([0, 0, 90, 255, 200, 60, 0, 30][(index % columns * 4 / scale + index / columns * 4 / scale * 3) % 8])
            return [level, level, level, level]
        }
        return Input("\(functions[part - 2]): \(name)", [part, scale, 330, 46, columns, rows, 95, 37, odd], little(frame.values.flatMap { [$0.x, $0.y, $0.z, $0.w] }) + caption + little(frame.spriteBuffer))
    }

    static func fixed(_ put: (Kind, Input) -> Void) {
        for (width, height) in [(24, 16), (25, 16), (380, 356)] { for frame in [0, 777] { put(.ordinary, rain("rain", width, height, at: frame, frames: 4)) } }
        for scale in [4, 5, 6, 8] {
            for progress in [0, 0.3, 0.95, 1] as [CGFloat] {
                for released in [0, 1, 20] { put(.ordinary, button("button", 4, scale: scale, progress: progress, released: released, written: released != 1)) }
            }
            put(.ordinary, button("reduced motion", 4, scale: scale, progress: 0.5, reduced: true))
        }
        for (width, height) in [(0, 16), (16, 0), (4097, 16), (16, 4097), (1, 1), (4096, 2), (2, 4096)] { put(.extreme, rain("size", width, height, at: 5)) }
        for frame in [39_999_999_000, -39_999_999_000, 40_000_000_000, -1] { put(.extreme, rain("time", 60, 40, at: frame)) }
        for (symbols, noise) in [(1, 1), (2, 64), (12, 16), (16, 12)] {
            put(.extreme, Input("MatrixRain.image: textures of \(symbols) and \(noise)", [0, symbols, noise, 50, 40, 9, 3, 0], [UInt8](repeating: 99, count: (symbols * symbols + noise * noise) * 4)))
        }
        let states = little([Float](repeating: 0, count: 242 * 4))
        for (width, height) in [(1, 1), (0, 9), (2048, 1), (2049, 1), (9, 2001)] { put(.extreme, Input("LockdownPainter.track: canvas", [2, 16, width, height, 0, 0, 50, 0, 0], states)) }
        for (width, height) in [(-1, 16), (16, -1), (0, 0)] { put(.extreme, rain("size", width, height, at: 5)) }
        for odd in 1 ... times.count { put(.extreme, rain("odd time", 24, 16, at: 3, odd: odd)) }
        for later in [false, true] { put(.extreme, rain("other sizes one after another", 60, 40, later: later, at: 3, frames: 7, odd: 8)) }
        for odd in 1 ... 6 { for part in [2, 3] { put(.extreme, button("odd call", part, scale: 4, progress: 0.5, odd: odd)) } }
    }

    static func random(_ random: inout Random) -> Input {
        if random.below(3) == 0 {
            let symbols = 8 << random.below(3), noise = 8 << random.below(2)
            return Input("MatrixRain.image: random", [0, symbols, noise, 1 + random.below(48), 1 + random.below(48), random.below(100_000), 1 + random.below(3), random.below(6) == 0 ? 8 : 0], random.bytes((symbols * symbols + noise * noise) * 4))
        }
        func part(_ from: Float, _ to: Float) -> Float { from + (to - from) * Float(random.below(1 << 20)) / Float(1 << 20) }
        let width = 12 + random.below(52), height = 6 + random.below(26), time = part(0, 100)
        var states = [Float](repeating: 0, count: 242 * 4)
        states[0] = part(0, Float(width))
        states[1] = time
        states[2] = random.of([0, 0.01, 0.02, 0.5, 1])
        states[3] = random.below(6) == 0 ? 1 : 0
        let growing = random.below(3) * 60
        for index in 122 ..< 242 where random.below(120) < growing { (states[index * 4], states[index * 4 + 1]) = (time - part(0, 0.6), 1) }
        let columns = random.below(3) * random.below(30), rows = random.below(3) * random.below(8)
        let caption = (0 ..< columns * rows).flatMap { _ -> [UInt8] in
            let level = random.below(2) == 0 ? 0 : UInt8(random.below(256))
            return [level, level, level, level]
        }
        let grains = (0 ..< random.below(40)).flatMap { _ -> [Float] in [part(-10, Float(width) + 10), part(-10, Float(height) + 60), part(-0.1, random.below(9) == 0 ? 20 : 2), part(-0.3, 1), part(0, 1), 0, 0, 0] }
        let piece = 2 + random.below(3)
        return Input("\(functions[piece - 2]): random", [piece, [4, 5, 6, 8][random.below(4)], width, height, columns, rows, random.below(101), random.below(400), 0], little(states) + caption + little(grains))
    }

    static func large(_ put: (Input) -> Void) {
        for (scale, width, height) in [(1, 380, 356), (2, 760, 712)] {
            put(rain("page of 380 x 356 points at scale \(scale), opened and first frame", width, height, at: 100))
            put(rain("page of 380 x 356 points at scale \(scale), every later frame", width, height, later: true, at: 100))
        }
        put(rain("page of 1,520 x 1,424 pixels, every later frame", 1520, 1424, later: true, at: 100))
        for scale in [1, 2] {
            put(button("scale \(scale), at rest", 4, scale: scale * 4, progress: 0))
            put(button("scale \(scale), dragged to the middle", 2, scale: scale * 4, progress: 0.5))
            put(button("scale \(scale), dragged to the middle", 3, scale: scale * 4, progress: 0.5))
            put(button("scale \(scale), dragged to the middle", 4, scale: scale * 4, progress: 0.5))
            put(button("scale \(scale), let go", 4, scale: scale * 4, progress: 0.9, released: 14))
        }
    }

    static func prepare(_ input: Input) -> Prepared {
        let numbers = input.numbers, bytes = [UInt8](input.bytes)
        if numbers[0] < 2 {
            let split = numbers[1] * numbers[1] * 4
            guard bytes.count == split + numbers[2] * numbers[2] * 4,
                  let symbols = LoomPixelImage(width: numbers[1], height: numbers[1], bytesPerRow: numbers[1] * 4, pixels: Array(bytes[..<split])),
                  let noise = LoomPixelImage(width: numbers[2], height: numbers[2], bytesPerRow: numbers[2] * 4, pixels: Array(bytes[split...])) else { return .refused }
            let used = numbers[0] == 1 ? MatrixRain(symbols: symbols, noise: noise) : nil
            _ = used?.image(width: numbers[3], height: numbers[4], time: 0)
            return .rain(numbers, symbols: symbols, noise: noise, used: used, turn: Counter())
        }
        let (columns, rows) = (numbers[4], numbers[5]), start = 242 * 16, end = start + columns * rows * 4
        guard bytes.count >= end, (bytes.count - end) % 32 == 0 else { return .refused }
        let numbersOfStates = floats(bytes[..<start]).map { bounded($0, -10_000, 10_000) }
        let odd = numbers[8], states = (0 ..< (odd == 5 ? 241 : 242)).map { SIMD4(numbersOfStates[$0 * 4], numbersOfStates[$0 * 4 + 1], numbersOfStates[$0 * 4 + 2], bounded(numbersOfStates[$0 * 4 + 3], 0, 1)) }
        let limits: [(Float, Float)] = [(-10_000, 10_000), (-10_000, 10_000), (-1, 50), (-1, 1), (0, 1), (0, 0), (0, 0), (0, 0)]
        let grains = floats(bytes[end...]).enumerated().map { bounded($1, limits[$0 % 8].0, limits[$0 % 8].1) } + (odd == 6 ? [1] : [])
        let picture = LoomPixelImage(width: columns, height: rows, bytesPerRow: max(4, columns * 4), pixels: Array(bytes[start ..< end]))
        let caption = picture.flatMap { LockdownPainter.Caption(picture: $0, rect: .zero) }
        let width = Float(numbers[2]), height = Float(numbers[3]), scale = 1 ... scales.count ~= odd ? scales[odd - 1] : Float(numbers[1]) / 4, level = Float(numbers[6]) / 100
        let color = SIMD4(level, level * 0.9, level * 0.8, 1), place = SIMD4(width / 4, height / 3, width / 2, height / 2)
        return .button(numbers[0], states: states, caption: caption, grains: grains,
                       track: (color, SIMD4(width, height + 48, scale, Float(numbers[7]) / 100), place, SIMD4(0, 24, width, height)),
                       dust: (color, SIMD4(width + 40, height + 90, scale, 0), place, SIMD4(20, 20, width, height)))
    }

    static func run(_ prepared: Prepared) -> [(LoomPixelImage, CGRect)]? {
        switch prepared {
        case .refused: return nil
        case let .rain(numbers, symbols, noise, used, turn):
            guard let rain = used ?? MatrixRain(symbols: symbols, noise: noise) else { return nil }
            var images: [(LoomPixelImage, CGRect)] = []
            for frame in 0 ..< numbers[6] {
                let odd = numbers[7], time = 1 ... times.count ~= odd ? times[odd - 1] : Float(numbers[5] + turn.value) * 0.025
                guard let image = rain.image(width: numbers[3] + (odd == 8 ? frame % 3 * 7 : 0), height: numbers[4], time: time) else { return nil }
                images.append((image, .zero))
                turn.value += 1
            }
            if used == nil { turn.value = 0 }
            return images
        case let .button(part, states, caption, grains, uniforms, dust):
            var images: [(LoomPixelImage, CGRect)] = []
            if part != 3 {
                guard let track = LockdownPainter.track(states, caption: caption, uniforms: uniforms) else { return nil }
                images.append((track, .zero))
            }
            if part != 2, let grains = LockdownPainter.grains(grains, uniforms: dust) {
                let scale = CGFloat(dust.1.z)
                images.append((grains.image, CGRect(x: grains.frame.minX * scale, y: grains.frame.minY * scale, width: 0, height: 0)))
            }
            return images.isEmpty ? nil : images
        }
    }

    static func digest(_ output: [(LoomPixelImage, CGRect)], _ digest: inout Digest) {
        digest.add(output.count)
        for (image, frame) in output {
            for value in [Int(frame.minX.rounded()), Int(frame.minY.rounded()), image.width, image.height] { digest.add(value) }
            digest.add(image.pixels)
        }
    }
}
