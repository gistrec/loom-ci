import Foundation
@testable import LoomGLTF

func next(_ seed: inout UInt64) -> UInt64 {
    seed = seed &+ 0x9E37_79B9_7F4A_7C15
    var value = seed
    value = (value ^ value >> 30) &* 0xBF58_476D_1CE4_E5B9
    value = (value ^ value >> 27) &* 0x94D0_49BB_1331_11EB
    return value ^ value >> 31
}

@inline(never)
func shrink(_ width: Int, _ height: Int, _ limit: Int, _ kind: Int, _ seed: inout UInt64) -> GLTFPNG.Image {
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    if kind > 0 {
        for index in pixels.indices {
            let value = next(&seed)
            pixels[index] = kind == 1 ? UInt8(truncatingIfNeeded: value) : kind == 2 ? (value & 1 == 0 ? 0 : 255) : kind == 3 ? 254 | UInt8(value & 1) : UInt8(value & 1)
        }
    }
    return GLTFPNG.Image.render(width: width, height: height, maxDimension: limit) { row, buffer, start in
        let count = width * 4
        buffer.replaceSubrange(start..<(start + count), with: pixels[(row * count)..<((row + 1) * count)])
    }
}

func add(_ image: GLTFPNG.Image, _ digest: inout Digest) {
    digest.add(image.width)
    digest.add(image.height)
    for byte in image.pixels { digest.add(byte) }
}

try count([
    Workload("every small size", iterations: 8) {
        { index in
            var seed = UInt64(index), images: [GLTFPNG.Image] = []
            for width in 1...24 { for height in 1...24 { for limit in 1...24 where limit < max(width, height) { images.append(shrink(width, height, limit, index % 5, &seed)) } } }
            return images
        }
    } digest: { images, digest in for image in images { add(image, &digest) } },
    Workload("random sizes", iterations: 400) {
        { index in
            var seed = UInt64(index) &+ 1_000_000
            let width = 1 + Int(next(&seed) % 300), height = 1 + Int(next(&seed) % 300), limit = 1 + Int(next(&seed) % UInt64(max(width, height)))
            return shrink(width, height, limit, index % 5, &seed)
        }
    } digest: { add($0, &$1) },
    Workload("powers of two", iterations: 400) {
        { index in
            var seed = UInt64(index) &+ 2_000_000
            let power = Int(next(&seed) % 10)
            let columns = 1 + Int(next(&seed) % UInt64(max(1, 1024 >> power))), rows = 1 + Int(next(&seed) % UInt64(max(1, 1024 >> power)))
            return shrink(columns << power, rows << power, max(columns, rows), index % 5, &seed)
        }
    } digest: { add($0, &$1) },
])
