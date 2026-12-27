import Foundation

public enum AudioDecodeFailure: Error { case unsupported, malformed, tooLarge, tooLong }
public enum LoomAudioPayloadError: Error { case limitExceeded, bad }

public enum LoomAudioContainer {
    case wav, other
    init?(fileExtension: String) { self = fileExtension == "wav" ? .wav : .other }
    static func matches(_ data: Data, fileExtension: String) -> Bool { data.starts(with: "RIFF".utf8) }
}

public struct LoomAudioLimits {
    let maxFileBytes = 2 << 20, maxSeconds = 60, maxPayloadBytes = 24 << 20, maxSampleRate = 48_000, maxChannels = 2
    public static let plugin = LoomAudioLimits()
    func maxFrames(sampleRate: Int) -> Int { maxSeconds * sampleRate }
}

public struct LoomAudioPayload {
    static let headerSize = 16, maxAmplitude: Float = 4
    let sampleRate: Int, channels: Int, frames: Int, samples: [Float]

    func validate(limits: LoomAudioLimits) throws {
        guard frames <= limits.maxFrames(sampleRate: sampleRate) else { throw LoomAudioPayloadError.limitExceeded }
        for sample in samples where !(abs(sample) <= Self.maxAmplitude) { throw LoomAudioPayloadError.bad }
    }
}

extension PortableAudioDecoder {
    static func decodeCompressed(_: Data, limits _: LoomAudioLimits) throws -> LoomAudioPayload { throw AudioDecodeFailure.unsupported }
}

private func word(_ value: Int, _ count: Int) -> [UInt8] { (0 ..< count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }

/// numbers: what to run, width or triangles or frames, height or channels, bytes of a sample
enum Driver: Module {
    enum Scene {
        case film([[UInt8]])
        case page([UInt8])
        case solid([Float], [UInt32])
        case sound(Data)
    }

    enum Result {
        case bytes([UInt8])
        case floats([Float])
    }

    static func fixed(_ put: (Kind, Input) -> Void) {
        for (width, height) in [(2, 2), (16, 8)] { for part in 0 ... 1 { put(.ordinary, Input("picture", [part, width, height, 0], [])) } }
        put(.ordinary, Input("solid", [2, 12, 0, 0], []))
        for bytes in 1 ... 4 { put(.ordinary, Input("sound", [3, 100, 2, bytes], [])) }
        put(.extreme, Input("empty", [1, 0, 0, 0], []))
    }

    static func random(_ random: inout Random) -> Input {
        let part = random.below(4)
        return Input("random", [part, 2 + 2 * random.below(20), part == 3 ? 1 + random.below(2) : 2 + 2 * random.below(20), 1 + random.below(4)], [])
    }

    static func large(_ put: (Input) -> Void) {
        for (name, width, height) in [("1920 x 1080", 1920, 1080), ("3840 x 2160", 3840, 2160)] { put(Input("One frame of a 10 bit film, \(name)", [0, width, height, 0], [])) }
        for (name, width, height) in [("1240 x 1754", 1240, 1754), ("2480 x 3508", 2480, 3508)] { put(Input("One PDF page, \(name)", [1, width, height, 0], [])) }
        for (name, count) in [("20,000", 20_000), ("300,000", 300_000), ("1,000,000", 1_000_000)] { put(Input("Normals of a model of \(name) triangles", [2, count, 0, 0], [])) }
        put(Input("WAV of 2 MB, 16 bit stereo", [3, 520_000, 2, 2], []))
        put(Input("WAV of 2 MB, 24 bit stereo", [3, 340_000, 2, 3], []))
        put(Input("WAV of 2 MB, 16 bit mono", [3, 1_040_000, 1, 2], []))
    }

    static func prepare(_ input: Input) -> Scene {
        let width = max(0, input.numbers[1]), height = max(0, input.numbers[2]), size = max(1, input.numbers[3])
        var random = Random(7)
        switch input.numbers[0] {
        case 0: return .film([random.bytes(width * height * 2), random.bytes(width * height)])
        case 1: return .page(random.bytes(width * height * 4))
        case 2:
            let side = Int(Double(width / 2).squareRoot()) + 1
            let positions = (0 ..< (side + 1) * (side + 1)).flatMap { [Float($0 % (side + 1)), Float($0 / (side + 1)), Float(random.below(1000)) / 500] }
            let indices = (0 ..< width).flatMap { index -> [UInt32] in
                let corner = index / 2 % side + index / 2 / side * (side + 1), far = corner + side + 1
                return (index % 2 == 0 ? [corner, corner + 1, far] : [corner + 1, far + 1, far]).map(UInt32.init)
            }
            return .solid(positions, indices)
        default:
            let samples = random.bytes(width * height * size)
            let format = word(1, 2) + word(height, 2) + word(44_100, 4) + word(44_100 * height * size, 4) + word(height * size, 2) + word(size * 8, 2)
            let body = [UInt8]("WAVEfmt ".utf8) + word(16, 4) + format + [UInt8]("data".utf8) + word(samples.count, 4) + samples
            return .sound(Data([UInt8]("RIFF".utf8) + word(body.count, 4) + body))
        }
    }

    static func run(_ scene: Scene) throws -> Result? {
        switch scene {
        case let .film(planes):
            var bytes: [UInt8] = []
            for plane in planes { bytes += FilmPicture.eightBits(plane) }
            return .bytes(bytes)
        case let .page(pixels): return .bytes(PagePicture.swapRedBlue(pixels))
        case let .solid(positions, indices): return .floats(ModelPreviewGeometry.computeNormals(positions: positions, indices: indices))
        case let .sound(data): return .floats(try PortableAudioDecoder.decode(data, fileExtension: "wav").samples)
        }
    }

    static func digest(_ output: Result, _ digest: inout Digest) {
        switch output {
        case let .bytes(bytes): digest.add(bytes)
        case let .floats(values): values.withUnsafeBytes { digest.add($0) }
        }
    }
}
