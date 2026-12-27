import Foundation

enum PlatformPNG {
    static var size = [0, 0], pixels = [UInt8]()
    static func encode(width: Int, height: Int, premultipliedRGBA: [UInt8]) -> Data? {
        size = [width, height]
        pixels = premultipliedRGBA
        return Data()
    }
}

func mix(_ hash: UInt64, _ value: UInt32) -> UInt64 {
    let hash = (hash ^ UInt64(value)) &* 0x100_0000_01b3
    return hash ^ hash >> 29
}

func take(_ count: Int) -> Data? {
    var data = Data()
    while data.count < count {
        let more = FileHandle.standardInput.readData(ofLength: count - data.count)
        if more.isEmpty { return nil }
        data.append(more)
    }
    return data
}

var name = "", codes = "", hash: UInt64 = 0
func finish() { if !codes.isEmpty { print(name, codes, String(format: "%016llx", hash)) } }
while let head = take(40) {
    let fields = head.withUnsafeBytes { bytes in (0 ..< 5).map { Int(UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 8, as: UInt64.self))) } }
    let title = String(decoding: take(fields[0])!, as: UTF8.self), bytes = take(fields[4])!
    if title != name {
        finish()
        (name, codes, hash) = (title, "", 0)
    }
    var size = [fields[2], fields[3]], answer: [UInt8]?
    if fields[1] == 0 {
        if WindowsClipboardCodec.decodeDIBToPNG(bytes, maximumPixels: fields[2]) != nil { (size, answer) = (PlatformPNG.size, PlatformPNG.pixels) }
    } else {
        answer = WindowsClipboardCodec.encodeDIB(width: fields[2], height: fields[3], premultipliedRGBA: bytes).map { [UInt8]($0) }
    }
    codes += answer == nil ? "-" : "+"
    guard let answer = answer else { continue }
    for value in size { hash = mix(hash, UInt32(value)) }
    answer.withUnsafeBytes { bytes in
        for place in stride(from: 0, to: bytes.count, by: 4) { hash = mix(hash, UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: place, as: UInt32.self))) }
    }
}
finish()
