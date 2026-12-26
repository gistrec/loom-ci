import Foundation
import LoomCore
import LoomDesktop
import LoomUI

let count = 200
let arguments = CommandLine.arguments.compactMap(Double.init)
guard arguments.count == 2 else { fatalError("usage: PendingEmoji <points> <scale>") }
let size = CGSize(width: arguments[0], height: arguments[0]), scale = CGFloat(arguments[1])

let host = try LoomHostPictures(size: CGSize(width: 40, height: 20), title: "Pending emoji")

@inline(never)
func draw(_ text: String) -> LoomPixelImage? {
    let label = LoomCoreTextBackend.Label(text, font: LoomFont.systemFont(ofSize: max(1, min(size.width, size.height) - 1)), color: .black)
    return label.picture(size: size, at: CGPoint(x: (size.width - label.size.width) / 2, y: (size.height - label.size.height) / 2), scale: scale)
}

func time(_ texts: [String]) -> (nanoseconds: UInt64, pictures: [LoomPixelImage?]) {
    var pictures: [LoomPixelImage?] = []
    pictures.reserveCapacity(texts.count)
    let start = DispatchTime.now().uptimeNanoseconds
    for text in texts { pictures.append(draw(text)) }
    return (DispatchTime.now().uptimeNanoseconds - start, pictures)
}

func isPlainEmoji(_ scalar: Unicode.Scalar) -> Bool {
    let properties = scalar.properties
    guard properties.isEmojiPresentation, !properties.isEmojiModifier, let age = properties.age else { return false }
    return age.major < 13
}

func isColoured(_ bytes: [UInt8]) -> Bool {
    var start = 0
    while start + 3 < bytes.count {
        let red: UInt8 = bytes[start], green: UInt8 = bytes[start + 1], blue: UInt8 = bytes[start + 2]
        if bytes[start + 3] > 200, red != green || green != blue { return true }
        start += 4
    }
    return false
}

let known = (UInt32(0x1F300) ... 0x1F9FF).compactMap { Unicode.Scalar($0) }.filter(isPlainEmoji).map { String($0) }
guard known.count > count * 2 else { fatalError("only \(known.count) emoji") }
let emoji = (0 ..< count).map { known[$0 * known.count / count] }
let opening = known.first { !emoji.contains($0) }!

let cold = time([opening])
let first = time(emoji)
let again = time(Array(repeating: emoji[0], count: count))

let pictures = cold.pictures + first.pictures + again.pictures
let pixels: [[UInt8]] = pictures.map { $0?.pixels ?? [] }
let side = Int((size.width * scale).rounded())
let report: [String: Any] = [
    "points": Int(size.width), "scale": Int(scale), "count": count,
    "cold": cold.nanoseconds, "first": first.nanoseconds, "again": again.nanoseconds,
    "wrong_size": pictures.filter { $0?.width != side || $0?.height != side }.count,
    "coloured": pixels[1 ... count].filter(isColoured).count,
    "distinct": Set(pixels[1 ... count]).count,
    "same_again": Set(pixels[(count + 1)...] + [pixels[1]]).count,
]
print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: .sortedKeys), as: UTF8.self))
withExtendedLifetime(host) {}
