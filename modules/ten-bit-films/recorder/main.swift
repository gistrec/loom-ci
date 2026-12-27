struct Random {
    var state: UInt64

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return (state &* 0x2545_F491_4F6C_DD1D) >> 33
    }
}

func write(_ samples: [UInt8]) {
    let bytes = PortableMediaDecoder.eightBits(samples)
    let hash = bytes.reduce(UInt64(0xCBF2_9CE4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
    let digits = String(hash, radix: 16)
    print(bytes.count, String(repeating: "0", count: 16 - digits.count) + digits)
}

write((0 ... UInt16.max).flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] })
var random = Random(state: 5030)
for _ in 0 ..< 200 {
    let count = random.next() % 4000
    write((0 ..< count).map { _ in UInt8(truncatingIfNeeded: random.next()) })
}
