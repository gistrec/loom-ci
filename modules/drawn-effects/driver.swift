import Foundation

protocol SpriteProgram: AnyObject {}
protocol SpriteMask { var rect: CGRect { get } }
typealias SpriteUniforms = (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
enum LoomRasterSpace { static let sRGB = 0 }

final class LoomPixelImage {
    let width: Int, height: Int, bytesPerRow: Int, pixels: [UInt8]

    init?(width: Int, height: Int, bytesPerRow: Int, pixels: [UInt8]) {
        guard width > 0, height > 0, bytesPerRow / 4 >= width, pixels.count / bytesPerRow >= height else { return nil }
        (self.width, self.height, self.bytesPerRow, self.pixels) = (width, height, bytesPerRow, pixels)
    }
}

enum LoomBitmap {
    static func image(_ pixels: [UInt8], width: Int, height: Int, bytesPerRow: Int, space: Int) -> LoomPixelImage? { LoomPixelImage(width: width, height: height, bytesPerRow: bytesPerRow, pixels: pixels) }
    static func packedRows(_ image: LoomPixelImage) -> [UInt8]? { image.pixels }
}

private func bytes(_ text: String) -> [UInt8] { [UInt8](Data(base64Encoded: text)!) }

private func texture(_ side: Int, _ channels: [Int: [UInt8]]) -> LoomPixelImage {
    var pixels = [UInt8](repeating: 255, count: side * side * 4)
    for (channel, values) in channels { for index in values.indices { pixels[index * 4 + channel] = values[index] } }
    return LoomPixelImage(width: side, height: side, bytesPerRow: side * 4, pixels: pixels)!
}

private func unfolded(_ runs: [UInt8]) -> [UInt8] {
    stride(from: 0, to: runs.count, by: 2).flatMap { [UInt8](repeating: runs[$0 + 1], count: Int(runs[$0])) }
}

private let symbols = texture(512, [1: unfolded(bytes(Textures.symbols))])
private let noise = texture(256, [1: bytes(Textures.down), 2: bytes(Textures.across)])

/// The button of the lockdown dialog: 330 x 46 points, 24 more above and below. The grains lie over the whole dialog, 370 x 420 points.
struct Drag {
    var frames: [ConfirmationParticleFrame] = []
    static let size = CGSize(width: 330, height: 46)

    /// One second of dragging to `progress`, then `released` frames on the way back.
    init(to progress: CGFloat, released: Int) {
        let simulation = ConfirmationParticles()
        for step in 1 ... 60 { frames.append(simulation.advance(size: Self.size, progress: progress * CGFloat(step) / 60, steps: 1)) }
        for step in 0 ..< released { frames.append(simulation.advance(size: Self.size, progress: max(0, progress * (1 - CGFloat(step + 1) / 22)), steps: 1, emitting: false)) }
    }

    static func caption(_ scale: Int) -> LockdownPainter.Caption {
        let width = 160 * scale, height = 17 * scale
        let pixels = (0 ..< width * height).flatMap { index -> [UInt8] in
            let level = UInt8([0, 0, 90, 255, 200, 60, 0, 30][(index % width / scale + index / width / scale * 3) % 8])
            return [level, level, level, level]
        }
        return LockdownPainter.Caption(picture: LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: pixels)!, rect: CGRect(x: 85, y: 14, width: 160, height: 17))!
    }

    func uniforms(_ frame: ConfirmationParticleFrame, _ scale: Int, overlay: Bool) -> SpriteUniforms {
        let color = SIMD4<Float>(0.95, 0.95, 0.96, 1), caption = CGRect(x: 85, y: 14, width: 160, height: 17)
        return overlay ? frame.uniforms(color: color, scale: CGFloat(scale), phase: 0.6, caption: caption, canvas: CGSize(width: 370, height: 420), origin: CGPoint(x: 20, y: 20))
            : frame.uniforms(color: color, scale: CGFloat(scale), phase: 0.6, caption: caption)
    }
}

enum Driver: Module {
    final class Scene {
        let numbers: [Int]
        lazy var rain = MatrixRain(symbols: symbols, noise: noise)!
        lazy var drag = Drag(to: CGFloat(numbers[3]) / 100, released: numbers[4])
        lazy var caption = Drag.caption(numbers[1])
        lazy var simulation = ConfirmationParticles()
        var turn = 0
        init(_ numbers: [Int]) { self.numbers = numbers }
    }

    static func rain(_ name: String, _ width: Int, _ height: Int, first: Bool, at frame: Int = 100) -> Input { Input(name, [first ? 0 : 1, width, height, frame], []) }
    /// part: 2 track, 3 grains, 4 both as the main thread draws them, 5 only the particles, which are another module
    static func button(_ name: String, _ part: Int, scale: Int, progress: Int, released: Int = 0) -> Input { Input(name, [part, scale, 0, progress, released], []) }

    static func fixed(_ put: (Kind, Input) -> Void) {
        for (width, height) in [(24, 16), (25, 16), (380, 356)] { for frame in [0, 1, 777] { put(.ordinary, rain("rain", width, height, first: true, at: frame)) } }
        for scale in [1, 2] { for progress in [0, 30, 95, 100] { for released in [0, 1, 20] { put(.ordinary, button("button", 4, scale: scale, progress: progress, released: released)) } } }
        put(.extreme, rain("size", 0, 16, first: true))
        put(.extreme, rain("size", 4097, 16, first: true))
    }

    static func random(_ random: inout Random) -> Input {
        random.below(2) == 0 ? rain("rain", 1 + random.below(60), 1 + random.below(60), first: true, at: random.below(10_000))
            : button("button", 4, scale: 1 + random.below(2), progress: random.below(101), released: random.below(20))
    }

    static func large(_ put: (Input) -> Void) {
        for (scale, width, height) in [(1, 380, 356), (2, 760, 712)] {
            put(rain("Rain, page of 380 x 356 points at scale \(scale), opened and first frame", width, height, first: true))
            put(rain("Rain, the same, every later frame", width, height, first: false))
        }
        for scale in [1, 2] {
            put(button("Button at scale \(scale), thumb held at the start", 4, scale: scale, progress: 0))
            put(button("Button at scale \(scale), dragged to the middle: track", 2, scale: scale, progress: 50))
            put(button("Button at scale \(scale), dragged to the middle: grains", 3, scale: scale, progress: 50))
            put(button("Button at scale \(scale), dragged to the middle: both", 4, scale: scale, progress: 50))
            put(button("Button at scale \(scale), let go: both", 4, scale: scale, progress: 90, released: 14))
        }
        put(button("Particles of the button without drawing (#4628)", 5, scale: 1, progress: 50))
    }

    static func prepare(_ input: Input) -> Scene {
        let scene = Scene(input.numbers + [Int](repeating: 0, count: max(0, 5 - input.numbers.count)))
        switch scene.numbers[0] {
        case 0: _ = (symbols, noise)
        case 1: _ = scene.rain.image(width: scene.numbers[1], height: scene.numbers[2], time: 0)
        default: _ = (scene.drag, scene.caption)
        }
        return scene
    }

    static func run(_ scene: Scene) -> [LoomPixelImage]? {
        let numbers = scene.numbers
        scene.turn += 1
        switch numbers[0] {
        case 0: return MatrixRain(symbols: symbols, noise: noise)!.image(width: numbers[1], height: numbers[2], time: Float(numbers[3]) * 0.025).map { [$0] }
        case 1: return scene.rain.image(width: numbers[1], height: numbers[2], time: Float(numbers[3] + scene.turn) * 0.025).map { [$0] }
        case 5:
            _ = scene.simulation.advance(size: Drag.size, progress: 0.5, steps: 1)
            return []
        default:
            let frame = scene.drag.frames.last!
            let track = numbers[0] == 3 ? nil : LockdownPainter.track(frame.values, caption: scene.caption, uniforms: scene.drag.uniforms(frame, numbers[1], overlay: false))
            let grains = numbers[0] == 2 ? nil : LockdownPainter.grains(frame.spriteBuffer, uniforms: scene.drag.uniforms(frame, numbers[1], overlay: true))
            return [track, grains?.image].compactMap { $0 }
        }
    }

    static func digest(_ output: [LoomPixelImage], _ digest: inout Digest) {
        for image in output {
            digest.add(image.width)
            digest.add(image.height)
            digest.add(image.pixels)
        }
    }
}
