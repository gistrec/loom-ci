import Foundation
import FoundationUtils

let link = Array("https://t.me/telegram?start=abcdefghij_klmnopqrstuvwxyz&text=".utf8)
let digits = Array("0123456789".utf8)
let signs = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:".utf8)

func repeated(_ part: [UInt8], _ count: Int) -> [UInt8] { (0 ..< count).map { part[$0 % part.count] } }

enum Driver: Module {
    static func text(_ name: String, _ level: Int, _ bytes: [UInt8]) -> Input { Input(name, [level], bytes) }

    static func fixed(_ put: (Kind, Input) -> Void) {
        var random = Random(4625)
        for level in 0 ..< 4 {
            for part in [link, digits, signs] {
                for count in [1, 20, 200, 1000] { put(.ordinary, text("text", level, repeated(part, count))) }
            }
            // The longest text of each kind at level L, and the first that is refused.
            for (part, most) in [(link, 2953), (digits, 7089), (signs, 4296)] {
                for count in most - 1 ... most + 1 { put(.extreme, text("longest", level, repeated(part, count))) }
            }
            put(.extreme, text("empty", level, []))
            for count in 1 ... 300 { put(.extreme, text("length", level, random.bytes(count))) }
            for place in 0 ..< 40 {
                for value in [0, 47, 58, 91, 128, 255] as [UInt8] {
                    var bytes = repeated(place % 2 == 0 ? digits : signs, 40)
                    bytes[place] = value
                    put(.damaged, text("change", level, bytes))
                }
            }
        }
    }

    static func random(_ random: inout Random) -> Input {
        let count = 1 + random.below(random.of([20, 100, 400, 1300, 3000, 7100]))
        var bytes: [UInt8] = []
        let isMixed = random.below(2) == 0
        var part = random.below(3)
        while bytes.count < count {
            if isMixed { part = random.below(3) }
            for _ in 0 ..< (isMixed ? 1 + random.below(40) : count) { bytes.append(part == 2 ? UInt8(random.below(256)) : random.of(part == 0 ? digits : signs)) }
        }
        return text("text", random.below(4), Array(bytes.prefix(count)))
    }

    static func large(_ put: (Input) -> Void) {
        put(text("20 B link, L", 0, repeated(link, 20)))
        put(text("200 B link, M", 1, repeated(link, 200)))
        put(text("2000 B link, M", 1, repeated(link, 2000)))
        put(text("2000 B link, H, refused", 3, repeated(link, 2000)))
        put(text("7089 B digits, L", 0, repeated(digits, 7089)))
    }

    static func prepare(_ input: Input) -> ([UInt8], QRCodeEncoder.Correction) { ([UInt8](input.bytes), QRCodeEncoder.Correction.allCases[input.numbers[0]]) }

    static func run(_ prepared: ([UInt8], QRCodeEncoder.Correction)) -> QRCodeEncoder? { QRCodeEncoder(prepared.0, correction: prepared.1) }

    static func digest(_ code: QRCodeEncoder, _ digest: inout Digest) {
        digest.add(code.size)
        digest.add((0 ..< code.size * code.size).map { code[$0 % code.size, $0 / code.size] ? 1 : 0 } as [UInt8])
    }
}
