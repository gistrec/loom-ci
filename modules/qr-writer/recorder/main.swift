import FoundationUtils

struct Random {
    var state: UInt64 = 4625

    mutating func next(_ limit: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int((state &* 0x2545_F491_4F6C_DD1D) >> 33) % limit
    }

    mutating func text() -> [UInt8] {
        let limit = [20, 100, 400, 1300, 3000, 7100][next(6)], length = 1 + next(limit), kind = next(6)
        var text: [UInt8] = []
        while text.count < length {
            let run = kind < 3 ? length : 1 + next(40), set = kind < 3 ? kind : next(3)
            let letters = [Array("0123456789".utf8), Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:".utf8), []][set]
            for _ in 0 ..< run { text.append(letters.isEmpty ? UInt8(next(256)) : letters[next(letters.count)]) }
        }
        return Array(text.prefix(length))
    }
}

var random = Random()
for _ in 0 ..< 200 {
    var hash: UInt64 = 0xCBF2_9CE4_8422_2325
    for index in 0 ..< 20 {
        let code = QRCodeEncoder(random.text(), correction: QRCodeEncoder.Correction.allCases[index % 4]), size = code?.size ?? 0
        hash = (hash ^ UInt64(size)) &* 0x100_0000_01B3
        for square in 0 ..< size * size { hash = (hash ^ (code![square % size, square / size] ? 1 : 0)) &* 0x100_0000_01B3 }
    }
    let digits = String(hash, radix: 16)
    print(String(repeating: "0", count: 16 - digits.count) + digits)
}
