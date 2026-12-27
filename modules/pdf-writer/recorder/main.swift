import Foundation
import PathRaster

extension FontBytes {
    func text(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }
}

struct PlatformRegularFiles { var fonts: [[UInt8]] }

enum InstalledFonts {
    static func faces(_ path: String, files: PlatformRegularFiles) -> [OpenTypeFace] {
        guard let index = Int(path), files.fonts.indices.contains(index) else { return [] }
        let font = files.fonts[index]
        return OpenTypeFace.faces { offset, count in offset >= 0 && count >= 0 && offset <= font.count - count ? Array(font[offset ..< offset + count]) : nil }
    }
}

struct Fonts: PlatformFonts {
    var others: Int

    func typeface(named name: String?, size: CGFloat) -> PlatformTypeface { fatalError() }

    func fontFile(for font: PlatformPDFFont) -> PlatformFontFile? {
        let index = font.name.map { Int($0)! } ?? (font.isMonospaced ? 1 : 0)
        return index < 0 ? nil : PlatformFontFile(path: String(index), face: 0)
    }

    func fontFile(containing scalar: Unicode.Scalar, for font: PlatformPDFFont) -> PlatformFontFile? {
        others <= 0 || scalar.value % 7 == 6 ? nil : PlatformFontFile(path: String(Int(scalar.value % 3) % others), face: 0)
    }
}

struct Run {
    var units = 0, font = 0, size = 1200, flags = 0, color = -1, background = -1, rise = 0, kern = 0, alignment = 0

    init(units: Int) { self.units = units }

    func attributes(_ index: Int) -> [NSAttributedString.Key: Any] {
        func key(_ name: String) -> NSAttributedString.Key { NSAttributedString.Key(name) }
        func color(_ value: Int) -> PlatformColor {
            PlatformColor(red: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255)
        }
        let isMonospaced = flags & 16 != 0
        var result: [NSAttributedString.Key: Any] = [
            key("NSFont"): PlatformPDFFont(name: String(font), size: CGFloat(size) / 100, isBold: flags & 8 != 0, isItalic: flags & 1 != 0, isMonospaced: isMonospaced),
        ]
        if index % 2 == 1 { result[key("Turn")] = true }
        if flags & 2 != 0 { result[key("NSUnderline")] = 1 }
        if flags & 4 != 0 { result[key("NSStrikethrough")] = 1 }
        if self.color >= 0 { result[key("NSColor")] = color(self.color) }
        if background >= 0 { result[key("NSBackgroundColor")] = color(background) }
        if rise != 0 { result[key("NSBaselineOffset")] = Double(rise) / 100 }
        if kern != 0 { result[key("NSKern")] = Double(kern) / 100 }
        if alignment != 0 { result[key("LoomAlignment")] = alignment == 1 ? PlatformPDFAlignment.center : .trailing }
        return result
    }
}

struct Document {
    var width = 61200, height = 79200, margin = 3600
    var pages = 1024, bytes = 32 << 20
    var others = 0
    var fonts: [[UInt8]] = []
    var runs: [Run] = []
    var text = ""

    func answer(damagedBy random: inout Random, isDamaged: Bool) -> (outcome: Character, digest: UInt64) {
        var all = fonts.flatMap { $0 } + Array(text.utf8)
        if isDamaged { damage(&all, &random) }
        var at = 0
        let parts = fonts.map { font -> [UInt8] in
            let end = min(all.count, at + font.count)
            defer { at = end }
            return Array(all[at ..< end])
        }
        let result = NSMutableAttributedString(string: String(decoding: all[at...], as: UTF8.self)), length = result.length
        let runs = runs.isEmpty ? [Run(units: text.utf16.count)] : runs
        var start = 0
        for (index, run) in runs.enumerated() where start < length {
            let units = index == runs.count - 1 ? length - start : min(run.units, length - start)
            result.setAttributes(run.attributes(index), range: NSRange(location: start, length: units))
            start += units
        }
        func points(_ value: Int) -> CGFloat { CGFloat(value) / 100 }
        let layout = PlatformPDFLayout(page: CGSize(width: points(width), height: points(height)), margin: points(margin), maximumPages: pages, maximumBytes: bytes)
        guard let file = PortablePDF.document(of: result, layout: layout, fonts: Fonts(others: others), files: PlatformRegularFiles(fonts: parts), stores: true) else { return ("-", 0) }
        var digest = Digest()
        digest.add([UInt8](file))
        return ("+", digest.state)
    }
}

struct TestFont {
    let characters: String
    var advance = 500
    var embedding = 0
    var composite: [Int]?
    var angle = 0
    var descent = -200

    private func number(_ value: Int, _ size: Int) -> [UInt8] { (0 ..< size).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
    private func words(_ values: [Int]) -> [UInt8] { values.flatMap { number($0, 2) } }

    func bytes() -> [UInt8] {
        let scalars = Array(characters.unicodeScalars), count = scalars.count + 1
        let square = words([1, 0, 0, 400, 700, 3, 0]) + [1, 1, 1, 1] + words([0, 400, 0, -400, 0, 0, 700, 0])
        var glyphs: [UInt8] = [], places = [0]
        for glyph in 0 ..< count {
            if glyph == count - 1, let parts = composite {
                glyphs += words([-1, 0, 0, 400, 700])
                for (index, part) in parts.enumerated() { glyphs += words([index + 1 < parts.count ? 0x23 : 0x3, part, 0, 0]) }
            } else { glyphs += square }
            places.append(glyphs.count)
        }
        var head = [UInt8](repeating: 0, count: 54)
        head.replaceSubrange(18 ..< 20, with: words([1000]))
        head.replaceSubrange(36 ..< 44, with: words([0, -200, 500, 800]))
        let hhea = number(0x10000, 4) + words([800, descent, 0]) + [UInt8](repeating: 0, count: 24) + words([count])
        var metrics = [UInt8](repeating: 0, count: 96)
        metrics.replaceSubrange(0 ..< 2, with: words([4]))
        metrics.replaceSubrange(8 ..< 10, with: words([embedding]))
        var sorted = scalars.enumerated().map { (Int($0.element.value), $0.offset + 1) }
        sorted.sort { $0.0 < $1.0 }
        let groups = sorted.flatMap { number($0.0, 4) + number($0.0, 4) + number($0.1, 4) }
        let map = words([0, 1, 3, 10]) + number(12, 4) + words([12, 0]) + number(16 + groups.count, 4) + number(0, 4) + number(sorted.count, 4) + groups
        let family = words("Test".utf16.map { Int($0) })
        let names = words([0, 2, 30]) + words([3, 1, 0x409, 1, family.count, 0]) + words([3, 1, 0x409, 6, family.count, 0]) + family
        var tables: [(String, [UInt8])] = [
            ("OS/2", metrics), ("cmap", map), ("glyf", glyphs), ("head", head), ("hhea", hhea),
            ("hmtx", (0 ..< count).flatMap { words([advance + $0 % 5 * 37, 0]) }), ("loca", words(places.map { $0 / 2 })),
            ("maxp", number(0x5000, 4) + words([count])), ("name", names),
        ]
        if angle != 0 { tables.append(("post", number(0x30000, 4) + number(angle, 4) + words([-75, 50]) + [UInt8](repeating: 0, count: 20))) }
        var header = number(0x10000, 4) + words([tables.count, 0, 0, 0]), body: [UInt8] = []
        for (tag, table) in tables {
            header += Array(tag.utf8) + number(0, 4) + number(12 + tables.count * 16 + body.count, 4) + number(table.count, 4)
            body += table
        }
        return header + body
    }
}

let pieces = ["a", "b", "c", " ", " ", " ", "я", "-", ".", "\n", "\r\n", "\t", "漢", "字", "\u{301}", "\u{200D}", "\u{FEFF}", "\u{0}", "\u{FFFC}", "👨‍👩‍👧", "e\u{301}", "\u{A0}", "한", "é", "\u{212B}", "\u{2028}", "\u{85}",
              "\u{1100}\u{1161}", "\u{1E9B}\u{323}", "q\u{307}\u{323}", "ﬁ", "\u{2ADC}", "\u{344}", "\u{F900}", "\u{3000}", "\u{202F}", "\u{2007}", "\u{AD}", "🇩🇪", "\u{1D15E}", "ab ", "word ", "\u{FE0F}", "x\u{200B}"]
let letters = "abcя-. éex漢字한\u{C5}\u{301}\u{307}\u{323}q\u{F900}\u{8C48}wordﬁ👨👩👧\u{1E69}\u{1E9B}"

func distinct(_ text: String) -> String {
    var known = Set<Unicode.Scalar>()
    return String(String.UnicodeScalarView(text.unicodeScalars.filter { known.insert($0).inserted }))
}

struct Random {
    var state: UInt64 = 0x9E37_79B9_7F4A_7C15

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state &* 0x2545_F491_4F6C_DD1D
    }

    mutating func below(_ limit: Int) -> Int { Int(next() >> 33) % limit }
    mutating func of<Value>(_ values: [Value]) -> Value { values[below(values.count)] }
}

struct Digest {
    var state: UInt64 = 0xCBF2_9CE4_8422_2325

    mutating func add(_ value: UInt64) {
        state = (state ^ value) &* 0x9E37_79B9_7F4A_7C15
        state ^= state >> 32
    }

    mutating func add(_ bytes: [UInt8]) {
        add(UInt64(bytes.count))
        for start in stride(from: 0, to: bytes.count, by: 8) { add(bytes[start ..< min(start + 8, bytes.count)].reversed().reduce(0) { $0 << 8 | UInt64($1) }) }
    }
}

func damage(_ bytes: inout [UInt8], _ random: inout Random) {
    for _ in 0 ... random.below(3) {
        let isHead = random.below(3) > 0
        switch random.below(6) {
        case 0: bytes.removeLast(min(bytes.count, random.below(9)))
        case 1: bytes.removeLast(random.below(bytes.count + 1))
        case 2: bytes += (0 ..< 1 + random.below(40)).map { _ in UInt8(truncatingIfNeeded: random.next() >> 40) }
        default:
            if bytes.isEmpty { continue }
            let place = random.below(isHead ? min(bytes.count, 160) : bytes.count)
            bytes[place] = random.of([0, 1, 127, 128, 255, bytes[place] ^ 1, bytes[place] ^ 128, UInt8(random.below(256))])
        }
    }
}

func randomDocument(_ random: inout Random) -> Document {
    var document = Document()
    for _ in 0 ... random.below(3) {
        let characters = Array(distinct(letters)).filter { _ in random.below(5) > 0 }
        var font = TestFont(characters: distinct(" a" + String(characters)))
        if random.below(3) == 0 { font.composite = [1, 2] }
        if random.below(4) == 0 { font.angle = random.of([-786432, 65536, 1]) }
        font.advance = random.of([500, 500, 333, 1000, 7, 65000])
        font.descent = random.of([-200, 200, 0, -5000])
        font.embedding = random.of([0, 0, 0, 0, 4, 8, 2])
        document.fonts.append(font.bytes())
    }
    document.others = random.below(4)
    if random.below(2) == 0 { (document.width, document.height) = (7300 + random.below(50000), 9000 + random.below(70000)) }
    document.pages = random.of([1, 3, 1000, 1000])
    document.bytes = random.of([1 << 24, 1 << 24, 1 << 24, 5000])
    document.text = (0 ..< random.of([3, 40, 200])).map { _ in random.of(pieces) }.joined()
    var left = document.text.utf16.count
    while left > 0 {
        var run = Run(units: min(left, 1 + random.below(random.of([1000, 30, 4]))))
        run.font = random.below(4) - 1
        run.size = random.of([1200, 1200, 1400, 750, 1333, 0, -5, 200_000, 9000])
        run.flags = random.below(3) == 0 ? random.below(32) : 0
        if random.below(3) == 0 { run.color = random.below(1 << 24) }
        if random.below(4) == 0 { run.background = random.below(1 << 24) }
        if random.below(6) == 0 { run.rise = random.below(4000) - 2000 }
        if random.below(6) == 0 { run.kern = random.below(1000) - 300 }
        run.alignment = random.below(3)
        left -= run.units
        document.runs.append(run)
    }
    return document
}

func fixedDocuments(_ put: (String, Document) -> Void) {
    func document(_ text: String, _ characters: String) -> Document {
        var document = Document()
        (document.text, document.fonts) = (text, [TestFont(characters: characters).bytes()])
        return document
    }
    for (name, text, characters) in [("copy", "Ab я", "Abя "), ("lines", "aab\nb a", "ab "), ("empty", "", "a"), ("normal form", "\u{212B}e\u{301}", "\u{C5}\u{E9}"), ("missing", "a漢", "a"), ("hidden", "a\u{200B}", "a"),
                                     ("tabs", "a\tb\t\tc", "abc"), ("ideographs", String(repeating: "漢字", count: 90), "漢字"), ("breaks", "a\r\nb\u{2028}c\u{2029}d\u{85}e\u{B}f\u{C}g", "abcdefg")] {
        put("ordinary/\(name)", document(text, characters))
    }
    for text in ["a שלום", "مرحبا", "नमस्ते", "สวัสดี", "ab\u{202E}cd", "ab\u{202B}cd", "ab\u{2067}cd", "\u{10900}", "\u{58F}", "\u{590}", "\u{8FF}", "\u{1100}", "\u{FB1C}", "\u{FE70}", "\u{FEFF}", "\u{12000}"] { put("extreme/shaping", document(text, "a")) }
    let long = String(repeating: "word ", count: 600)
    for (width, height, pages, bytes) in [(20000, 30000, 100, 1 << 24), (20000, 30000, 12, 1 << 24), (20000, 30000, 3, 1 << 24), (61200, 79200, 100, 500), (61200, 8000, 100, 1 << 24), (61200, 79200, 100, Int.max),
                                           (7200, 79200, 9, 1 << 24), (7201, 79200, 9, 1 << 24), (61200, 79200, 0, 1 << 24), (61200, 79200, 9, 0)] {
        var value = document(long, "word ")
        (value.width, value.height, value.pages, value.bytes) = (width, height, pages, bytes)
        put("extreme/limits", value)
    }
    var wide = document(String(repeating: "a", count: 100), "a")
    wide.width = 17200
    put("extreme/wide word", wide)
    for type in [0, 2, 4, 8, 0x100, 0x200] {
        var value = document("a", "a")
        value.fonts = [TestFont(characters: "a", embedding: type).bytes()]
        put("extreme/embedding", value)
    }
    var composite = TestFont(characters: "abcd")
    composite.composite = [1, 2]
    var parts = document("d", "a")
    parts.fonts = [composite.bytes()]
    put("ordinary/parts", parts)
    parts.text = "abcd"
    let whole = parts.fonts[0]
    for count in 0 ..< whole.count {
        parts.fonts = [Array(whole[..<count])]
        put("damaged/cut", parts)
    }
    for place in whole.indices {
        for value in [0, 255, whole[place] ^ 1, whole[place] ^ 128] {
            var bytes = whole
            bytes[place] = value
            parts.fonts = [bytes]
            put("damaged/byte", parts)
        }
    }
    for size in [1, 100, 99_999, 100_000, 100_001] {
        var value = document("ab\nba", "ab"), run = Run(units: 5)
        (run.size, run.flags) = (size, 7)
        value.runs = [run]
        put("extreme/size", value)
    }
}

var random = Random(), names: [String] = [], rows: [String: [(outcome: Character, digest: UInt64)]] = [:]
func add(_ name: String, _ row: (outcome: Character, digest: UInt64)) {
    if rows[name] == nil { names.append(name) }
    rows[name, default: []].append(row)
}
fixedDocuments { name, document in
    var unused = Random()
    add(name, document.answer(damagedBy: &unused, isDamaged: false))
}
for index in 0 ..< 2000 {
    let document = randomDocument(&random), isDamaged = index % 3 == 2
    add(isDamaged ? "damaged/random" : "random/random", document.answer(damagedBy: &random, isDamaged: isDamaged))
}
for name in names {
    let all = rows[name]!
    for start in stride(from: 0, to: all.count, by: 64) {
        let part = all[start ..< min(start + 64, all.count)]
        var digest = Digest()
        part.forEach { digest.add($0.digest) }
        let hex = String(digest.state, radix: 16)
        print(name, start, String(part.map(\.outcome)), String(repeating: "0", count: 16 - hex.count) + hex)
    }
}
