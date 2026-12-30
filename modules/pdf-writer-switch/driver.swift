import Foundation
import PathRaster

extension FontBytes {
    func text(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }
}

struct PlatformRegularFiles {
    var fonts: [[UInt8]], areSlanted: [Bool]
    func whole(_ path: String) -> [UInt8]? { Int(path).flatMap { fonts.indices.contains($0) ? fonts[$0] : nil } }
}

enum InstalledFonts {
    static func faces(_ path: String, files: PlatformRegularFiles) -> [OpenTypeFace] {
        guard let index = Int(path), files.fonts.indices.contains(index) else { return [] }
        let font = files.fonts[index]
        let faces = OpenTypeFace.faces { offset, count in offset >= 0 && count >= 0 && offset <= font.count - count ? Array(font[offset ..< offset + count]) : nil }
        return faces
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
    static let fields = 9
    var units = 0, font = 0, size = 1200, flags = 0, color = -1, background = -1, rise = 0, kern = 0, alignment = 0

    init(units: Int) { self.units = units }

    init(_ values: ArraySlice<Int>) {
        let values = Array(values)
        (units, font, size, flags, color, background, rise, kern, alignment) = (values[0], values[1], values[2], values[3], values[4], values[5], values[6], values[7], values[8])
    }

    var values: [Int] { [units, font, size, flags, color, background, rise, kern, alignment] }

    func attributes(_ index: Int) -> [NSAttributedString.Key: Any] {
        func key(_ name: String) -> NSAttributedString.Key { NSAttributedString.Key(name) }
        func color(_ value: Int) -> PlatformColor {
            PlatformColor(red: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255)
        }
        let isMonospaced = flags & 16 != 0
        var result: [NSAttributedString.Key: Any] = [
            key("NSFont"): PlatformPDFFont(name: String(font), size: CGFloat(size) / 100, isBold: flags & 8 != 0, isItalic: flags & 1 != 0, isMonospaced: isMonospaced),
        ]
        if flags & 2 != 0 { result[key("NSUnderline")] = 1 }
        if flags & 4 != 0 { result[key("NSStrikethrough")] = 1 }
        if self.color >= 0 { result[key("NSColor")] = color(self.color) }
        if background >= 0 { result[key("NSBackgroundColor")] = color(background) }
        if rise != 0 { result[key("NSBaselineOffset")] = Double(rise) / 100 }
        if kern != 0 { result[key("NSKern")] = Double(kern) / 100 }
        if alignment != 0 { result[key("LoomAlignment")] = alignment == 1 ? PlatformPDFAlignment.center : .trailing }
        // Neighbours have an even and an odd number of attributes, so Foundation never compares them one by one. On Linux it now and then ends the process there
        // (CFBasicHashesAreEqual), also with the Swift writer alone. No writer reads this one.
        if result.count % 2 != index % 2 { result[key("Turn")] = true }
        return result
    }
}

struct Document {
    var stores = true
    var width = 61200, height = 79200, margin = 3600
    var pages = 1024, bytes = 32 << 20
    var others = 0
    var fonts: [[UInt8]] = []
    var areSlanted: [Bool] = []
    var runs: [Run] = []
    var text = ""
    var asksFoundation = false
    var composed: [String: String] = [:]

    private var pairs: [[UInt8]] {
        var known = Set<[UInt8]>(), pairs: [[UInt8]] = []
        for character in text where !character.isASCII {
            let letter = String(character)
            guard known.insert(Array(letter.utf8)).inserted else { continue }
            let form = Array((composed[letter] ?? Substring(letter).precomposedStringWithCanonicalMapping).utf8)
            if form != Array(letter.utf8) { pairs += [Array(letter.utf8), form] }
        }
        return pairs
    }

    // The inputs are the ones that the crate was compared with in its own request, numbers included. The slant of a font and the composed letters
    // were handed to both sides there. Here each side finds them itself, so nobody reads these numbers.
    func input(_ name: String) -> Input {
        let pairs = self.pairs
        var numbers = [stores ? 1 : 0, width, height, margin, pages, bytes, others, fonts.count, asksFoundation ? 1 : 0, pairs.count]
        numbers += fonts.map(\.count)
        for index in fonts.indices { numbers.append(areSlanted.indices.contains(index) && areSlanted[index] ? 1 : 0) }
        numbers += pairs.map(\.count)
        numbers += runs.isEmpty ? Run(units: text.utf16.count).values : runs.flatMap(\.values)
        return Input("document: " + name, numbers, (fonts + pairs).flatMap { $0 } + Array(text.utf8))
    }
}

struct TestFont {
    let characters: String
    var advance = 500
    var embedding = 0
    var composite: [Int]?
    var angle = 0
    var descent = -200
    var name = "Test"
    var style: String?
    var isStyleBytes = false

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
        let family = words(name.utf16.map { Int($0) })
        var names = words([0, style == nil ? 2 : 3, style == nil ? 30 : 42]) + words([3, 1, 0x409, 1, family.count, 0]) + words([3, 1, 0x409, 6, family.count, 0])
        if let style {
            let text = isStyleBytes ? Array(style.utf8) : words(style.utf16.map { Int($0) })
            names += words(isStyleBytes ? [1, 0, 0] : [3, 1, 0x409]) + words([2, text.count, family.count]) + family + text
        } else { names += family }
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

let neighbours = ["", " ", "-", "a", "7", "\n", "\r", "\r\n", "\t", "\u{0}", "\u{200B}", "\u{FEFF}", "\u{200C}", "\u{200D}", "\u{301}", "\u{327}", "\u{FE0F}", "\u{20E3}", "\u{1F3FD}", "\u{E0061}", "\u{903}", "\u{E33}",
                  "\u{600}", "\u{605}", "\u{6DD}", "\u{70F}", "\u{8E2}", "\u{D4E}", "\u{110BD}", "\u{111C2}", "\u{600}\u{301}", "\u{301}\u{600}", "\u{600}\r", "ש", "ע\u{5B0}", "क", "क\u{94D}", "漢", "\u{1100}", "\u{1161}", "\u{11A8}", "한",
                  "🇩", "🇩🇪", "👨", "👨\u{200D}", "\u{FFFD}"]
let styleWords = ["Italic", "Italic", "Oblique", "Bold Italic", "italic", "Ital\u{301}ic", "Itali", "ObliqueItalic", "Regular"]
let fontNames = ["Test", "Test", "", "A\u{301}b-c", "\u{600}Bold", "漢é", "a\r\n\u{200D}9_\u{FF21}"]

func neighbour(_ random: inout Random) -> String {
    guard random.below(2) == 0 else { return random.of(neighbours) }
    return Unicode.Scalar(UInt32(random.below(random.of([0x800, 0x3400, 0x1_2000, 0x1_2000, 0x2_0000, 0xE_0200])))).map { String(Character($0)) } ?? "x"
}

func composite(_ random: inout Random) -> String {
    let first = random.below(3) == 0 ? Unicode.Scalar(UInt32(random.of([0xC0, 0x370, 0x1E00, 0xAC00, 0xAC00]) + random.below(200)))! : random.of(["가", "가", "\u{AC1C}", "\u{1100}", "a", "o", "я", "\u{3B1}", "\u{1E61}", "\u{304B}", "\u{F900}"] as [Unicode.Scalar])
    var text = String.UnicodeScalarView([first])
    for _ in 0 ... random.below(3) {
        let mark: Int
        switch random.below(5) {
        case 0: mark = random.of([0x11A7, 0x11A8, 0x11A9, 0x11AA, 0x11AB, 0x11C2, 0x11C3])
        case 1: mark = random.of([0x1161, 0x1162, 0x1163, 0x1175, 0x1176])
        case 2: mark = random.of([0x345, 0x3099, 0x309A, 0x20D0, 0x1AB0, 0x1DC0, 0x200D, 0xFE0F])
        default: mark = 0x300 + random.below(0x70)
        }
        text.append(Unicode.Scalar(UInt32(mark))!)
    }
    return String(text)
}

func styleName(_ random: inout Random) -> String {
    var name = neighbour(&random) + random.of(styleWords) + neighbour(&random)
    if random.below(4) == 0 { name += random.of(styleWords) + neighbour(&random) }
    return name
}

func distinct(_ text: String) -> String {
    var known = Set<Unicode.Scalar>()
    return String(String.UnicodeScalarView(text.unicodeScalars.filter { known.insert($0).inserted }))
}

func installed(_ names: [String]) -> [UInt8]? {
    names.lazy.compactMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }.first.map { [UInt8]($0) }
}

func prose(_ count: Int, _ random: inout Random, _ alphabets: [[Character]]) -> String {
    var text = "", length = 0, words = 0
    while length < count {
        let alphabet = alphabets[random.below(alphabets.count)], size = min(count - length, 1 + random.below(5) + random.below(6))
        for _ in 0 ..< size { text.append(alphabet[min(random.below(alphabet.count), random.below(alphabet.count))]) }
        length += size
        words += 1
        if length < count {
            text.append(words % 90 == 0 ? "\n" : words % 11 == 0 ? "." : " ")
            length += 1
        }
    }
    return text
}

enum Driver: Module {
    struct Prepared {
        let text: NSAttributedString, layout: PlatformPDFLayout, fonts: Fonts, files: PlatformRegularFiles, stores: Bool
        let compositions: [[UInt8]: String]?
    }

    static func prepare(_ input: Input) -> Prepared {
        let numbers = input.numbers, count = numbers[7], bytes = [UInt8](input.bytes)
        var at = 0, place = 10
        func parts(_ count: Int) -> [[UInt8]] {
            defer { place += count }
            return numbers[place ..< place + count].map { size in
                defer { at = min(bytes.count, at + size) }
                return Array(bytes[at ..< min(bytes.count, at + size)])
            }
        }
        let fonts = parts(count), areSlanted = numbers[place ..< place + count].map { $0 == 1 }
        place += count
        let pairs = parts(numbers[9]).map { String(decoding: $0, as: UTF8.self) }
        var compositions: [[UInt8]: String] = [:]
        for index in stride(from: 0, to: pairs.count, by: 2) where compositions[Array(pairs[index].utf8)] == nil { compositions[Array(pairs[index].utf8)] = pairs[index + 1] }
        let text = String(decoding: bytes[at...], as: UTF8.self), length = text.utf16.count
        let result = NSMutableAttributedString(string: text)
        var start = 0, index = 0
        while start < length {
            let run = Run(numbers[place ..< place + Run.fields]), isLast = place + Run.fields * 2 > numbers.count
            let units = isLast ? length - start : min(run.units, length - start)
            if units > 0 {
                result.setAttributes(run.attributes(index), range: NSRange(location: start, length: units))
                (start, index) = (start + units, index + 1)
            }
            if !isLast { place += Run.fields }
        }
        func hundredths(_ index: Int) -> CGFloat { CGFloat(numbers[index]) / 100 }
        let layout = PlatformPDFLayout(page: CGSize(width: hundredths(1), height: hundredths(2)), margin: hundredths(3), maximumPages: numbers[4], maximumBytes: numbers[5])
        return Prepared(text: result, layout: layout, fonts: Fonts(others: numbers[6]), files: PlatformRegularFiles(fonts: fonts, areSlanted: areSlanted), stores: numbers[0] == 1, compositions: numbers[8] == 1 ? nil : compositions)
    }

    static func run(_ value: Prepared) throws -> Data? {
        return PortablePDF.document(of: value.text, layout: value.layout, fonts: value.fonts, files: value.files, stores: value.stores)
    }

    static func digest(_ output: Data, _ digest: inout Digest) { digest.add(output) }

    static func random(_ random: inout Random) -> Input {
        var document = Document()
        let more = (0 ..< 20).map { _ in composite(&random) }, all = more.joined()
        let forms = Array((all + all.precomposedStringWithCanonicalMapping + "각갂갃간객갞갟갠").unicodeScalars)
        for _ in 0 ... random.below(3) {
            let characters = Array(distinct(letters)).filter { _ in random.below(5) > 0 }
            let kept = String(String.UnicodeScalarView(forms.filter { _ in random.below(5) > 0 }))
            var font = TestFont(characters: distinct(" a" + String(characters) + kept))
            if random.below(3) == 0 { font.composite = [1, 2] }
            if random.below(4) == 0 { font.angle = random.of([-786432, 65536, 1]) }
            font.advance = random.of([500, 500, 333, 1000, 7, 65000])
            font.descent = random.of([-200, 200, 0, -5000])
            font.embedding = random.of([0, 0, 0, 0, 4, 8, 2])
            font.name = random.of(fontNames)
            if random.below(3) > 0 { font.style = styleName(&random) }
            font.isStyleBytes = random.below(4) == 0
            document.fonts.append(font.bytes())
            document.areSlanted.append(random.below(4) == 0)
        }
        document.others = random.below(4)
        if random.below(2) == 0 { (document.width, document.height) = (7300 + random.below(50000), 9000 + random.below(70000)) }
        document.pages = random.of([1, 3, 1000, 1000])
        document.bytes = random.of([1 << 24, 1 << 24, 1 << 24, 5000])
        document.text = (0 ..< random.of([3, 40, 200])).map { _ in random.below(3) == 0 ? random.of(more) : random.of(pieces) }.joined()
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
        return document.input("random")
    }

    static func fixed(_ put: (Kind, Input) -> Void) {
        func document(_ text: String, _ characters: String) -> Document {
            var document = Document()
            (document.text, document.fonts) = (text, [TestFont(characters: characters).bytes()])
            return document
        }
        for (name, text, characters) in [("copy", "Ab я", "Abя "), ("lines", "aab\nb a", "ab "), ("empty", "", "a"), ("normal form", "\u{212B}e\u{301}", "\u{C5}\u{E9}"), ("missing", "a漢", "a"), ("hidden", "a\u{200B}", "a"),
                                         ("tabs", "a\tb\t\tc", "abc"), ("ideographs", String(repeating: "漢字", count: 90), "漢字"), ("breaks", "a\r\nb\u{2028}c\u{2029}d\u{85}e\u{B}f\u{C}g", "abcdefg")] {
            put(.ordinary, document(text, characters).input(name))
        }
        for text in ["a שלום", "مرحبا", "नमस्ते", "สวัสดี", "ab\u{202E}cd", "ab\u{202B}cd", "ab\u{2067}cd", "\u{10900}", "\u{58F}", "\u{590}", "\u{8FF}", "\u{1100}", "\u{FB1C}", "\u{FE70}", "\u{FEFF}", "\u{12000}"] { put(.extreme, document(text, "a").input("shaping")) }
        let long = String(repeating: "word ", count: 600)
        for (width, height, pages, bytes) in [(20000, 30000, 100, 1 << 24), (20000, 30000, 12, 1 << 24), (20000, 30000, 3, 1 << 24), (61200, 79200, 100, 500), (61200, 8000, 100, 1 << 24), (61200, 79200, 100, Int.max),
                                               (7200, 79200, 9, 1 << 24), (7201, 79200, 9, 1 << 24), (61200, 79200, 0, 1 << 24), (61200, 79200, 9, 0)] {
            var value = document(long, "word ")
            (value.width, value.height, value.pages, value.bytes) = (width, height, pages, bytes)
            put(.extreme, value.input("limits"))
        }
        var wide = document(String(repeating: "a", count: 100), "a")
        wide.width = 17200
        put(.extreme, wide.input("wide word"))
        for type in [0, 2, 4, 8, 0x100, 0x200] {
            var value = document("a", "a")
            value.fonts = [TestFont(characters: "a", embedding: type).bytes()]
            put(.extreme, value.input("embedding"))
        }
        var composite = TestFont(characters: "abcd")
        composite.composite = [1, 2]
        var parts = document("d", "a")
        parts.fonts = [composite.bytes()]
        put(.ordinary, parts.input("parts"))
        parts.text = "abcd"
        let whole = parts.fonts[0]
        for count in 0 ..< whole.count {
            parts.fonts = [Array(whole[..<count])]
            put(.damaged, parts.input("cut"))
        }
        for place in whole.indices {
            for value in [0, 255, whole[place] ^ 1, whole[place] ^ 128] {
                var bytes = whole
                bytes[place] = value
                parts.fonts = [bytes]
                put(.damaged, parts.input("byte"))
            }
        }
        // Foundation of Linux and of the Mac disagree on some of these names, so nobody may read them here: only the word of the caller counts.
        func style(_ style: String, name: String = "Test", isBytes: Bool = false) {
            for isSlanted in [false, true] {
                var value = document("a", "a"), run = Run(units: 1), font = TestFont(characters: "a")
                (font.name, font.style, font.isStyleBytes, run.flags) = (name, style, isBytes, 1)
                (value.fonts, value.runs, value.areSlanted) = ([font.bytes()], [run], [isSlanted])
                put(.extreme, value.input(isSlanted ? "style name, slanted" : "style name, not slanted"))
            }
        }
        for near in neighbours {
            for word in ["Italic", "Oblique", "Bold Italic"] {
                style(near + word)
                style(word + near)
            }
            style(near + "Italic", isBytes: true)
        }
        for name in fontNames { style("Regular", name: name) }
        for word in styleWords { style(word) }
        // The letters that Foundation composes in its own way on every system, and the new ones that it composes only on some.
        for (kind, text, form) in [
            ("a syllable and a last letter", "\u{AC00}\u{11A8}", "\u{AC00}\u{11A8}"), ("a closed syllable and a last letter", "\u{AC01}\u{11A8}", "\u{AC01}\u{11A8}"),
            ("a syllable and U+11A7", "\u{AC00}\u{11A7}", "\u{AC00}\u{11A7}"), ("two letters and U+11A7", "\u{1100}\u{1161}\u{11A7}", "\u{AC00}"),
            ("two letters and U+11A7 twice", "\u{1100}\u{1161}\u{11A7}\u{11A7}", "\u{AC00}\u{11A7}"), ("two letters, U+11A7 and a last letter", "\u{1100}\u{1161}\u{11A7}\u{11A8}", "\u{AC00}\u{11A8}"),
            ("two letters, U+11A7 and marks", "\u{1100}\u{1161}\u{11A7}\u{301}\u{327}", "\u{AC00}\u{327}\u{301}"), ("one letter and U+11A7", "\u{1100}\u{11A7}", "\u{1100}\u{11A7}"),
            ("another letter and U+11A7", "a\u{11A7}", "a\u{11A7}"), ("U+1176", "\u{1100}\u{1176}", "\u{AE4C}"), ("U+11C3", "\u{1100}\u{1161}\u{11C3}", "\u{AC1C}"),
            ("U+1113", "\u{1113}\u{1161}", "\u{D7A4}"), ("marks out of order", "\u{AC00}\u{11A8}\u{367}\u{32B}", "\u{AC00}\u{11A8}\u{32B}\u{367}"),
            ("U+105C9 apart", "\u{105D2}\u{307}", "\u{105D2}\u{307}"), ("U+105C9 joined", "\u{105D2}\u{307}", "\u{105C9}"),
            ("U+105E4 apart", "\u{105DA}\u{307}", "\u{105DA}\u{307}"), ("U+105E4 joined", "\u{105DA}\u{307}", "\u{105E4}"),
            ("U+16D68 apart", "\u{16D67}\u{16D67}", "\u{16D67}\u{16D67}"), ("U+16D68 joined", "\u{16D67}\u{16D67}", "\u{16D68}"),
            ("U+16121 apart", "\u{1611E}\u{1611E}", "\u{1611E}\u{1611E}"), ("U+16121 joined", "\u{1611E}\u{1611E}", "\u{16121}"),
        ] {
            for characters in [distinct(text + form), distinct("a" + text), distinct("a" + form)] {
                var value = document(text + "\n" + text, characters)
                value.composed[text] = form
                put(.extreme, value.input("composed: " + kind))
            }
        }
        for size in [1, 100, 99_999, 100_000, 100_001] {
            var value = document("ab\nba", "ab"), run = Run(units: 5)
            (run.size, run.flags) = (size, 7)
            value.runs = [run]
            put(.extreme, value.input("size"))
        }
    }

    static func large(_ put: (Input) -> Void) {
        let folder = "/usr/share/fonts/truetype/dejavu/", mac = "/System/Library/Fonts/Supplemental/"
        let latin = Array("etaoinshrdlucmfwypvbgkjqxzETAOINSH"), cyrillic = Array("оеаинтсрвлкмдпуяыьгзбчйхжшюцщэфъёОЕАИНТ"), marks = ["e\u{301}", "a\u{308}", "o\u{302}", "n\u{303}", "é", "ü", "ñ"].map { Character($0) }
        let fonts = [["DejaVuSans.ttf", "Arial.ttf"], ["DejaVuSansMono.ttf", "Courier New.ttf"], ["DejaVuSans-Bold.ttf", "Arial Bold.ttf"]].map { installed([folder + $0[0], mac + $0[1]])! }
        for count in [1_000, 20_000, 100_000, 400_000] {
            var random = Random(4493)
            var plain = Document()
            plain.asksFoundation = true
            (plain.fonts, plain.others) = ([fonts[0]], 1)
            plain.text = prose(count, &random, [latin, latin, latin, cyrillic])
            var styled = plain
            (styled.fonts, styled.others) = (fonts, 3)
            var left = plain.text.utf16.count, index = 0
            while left > 0 {
                var run = Run(units: min(left, 5 + random.below(80)))
                switch index % 6 {
                case 1: (run.font, run.flags) = (2, 8)
                case 2: run.flags = 1
                case 3: (run.font, run.flags) = (1, 16)
                case 4: (run.color, run.flags) = (0x2AABEE, 2)
                case 5: (run.background, run.size) = (0xFFF2B0, 1400)
                default: break
                }
                left -= run.units
                index += 1
                styled.runs.append(run)
            }
            for stores in [false, true] {
                (plain.stores, styled.stores) = (stores, stores)
                let shown = "\(count / 1000),000 letters" + (stores ? ", not compressed" : "")
                put(plain.input("\(shown), plain"))
                put(styled.input("\(shown), \(styled.runs.count) runs in 3 fonts"))
            }
        }
        var random = Random(7), marked = Document()
        (marked.fonts, marked.others, marked.stores, marked.asksFoundation) = ([fonts[0]], 1, false, true)
        marked.text = prose(100_000, &random, [latin, marks + latin])
        put(marked.input("100,000 letters, plain, some with marks"))
        var missing = Document()
        (missing.fonts, missing.others, missing.stores, missing.asksFoundation) = ([fonts[0]], 1, false, true)
        missing.text = prose(20_000, &random, [latin, latin, latin, cyrillic])
        missing.runs = (0 ..< missing.text.utf16.count).map { index in
            var run = Run(units: 1)
            run.font = 1000 + index
            return run
        }
        put(missing.input("20,000 letters, each in a missing font of its own"))
        // Every font takes its letters out of a file of its own, so what a writer keeps for each font adds up. The fonts are copies: only their number counts.
        let blocks: [ClosedRange<UInt32>] = [0x21 ... 0x7E, 0xA1 ... 0xAC, 0xAE ... 0x24F, 0x370 ... 0x373, 0x388 ... 0x38A, 0x38E ... 0x3A1, 0x3A3 ... 0x482, 0x48A ... 0x513, 0x1E00 ... 0x1EFF, 0x2190 ... 0x22FF, 0x2500 ... 0x25FF]
        let each = String(String.UnicodeScalarView(blocks.joined().compactMap(Unicode.Scalar.init)))
        for count in [3, 32, 128] {
            var many = Document()
            (many.fonts, many.stores, many.asksFoundation) = (Array(repeating: fonts[0], count: count), false, true)
            many.text = String(repeating: each, count: count)
            many.runs = (0 ..< count).map { index in
                var run = Run(units: each.utf16.count)
                run.font = index
                return run
            }
            put(many.input("\(each.utf16.count) different letters in each of \(count) fonts"))
        }
        // The rules of these fonts forbid to embed them, so the writer has to find that out for each one and take the plain font.
        let forbidden = TestFont(characters: distinct(String(latin) + " .,\n"), embedding: 2).bytes()
        for count in [1, 64, 1000, 4000] {
            var replaced = Document()
            (replaced.fonts, replaced.stores, replaced.asksFoundation) = ([fonts[0]] + Array(repeating: forbidden, count: count), false, true)
            replaced.text = prose(100_000, &random, [latin])
            let units = (100_000 + count - 1) / count
            replaced.runs = (0 ..< count).map { index in
                var run = Run(units: units)
                run.font = index + 1
                return run
            }
            put(replaced.input("100,000 letters in \(count) fonts that may not be embedded"))
        }
        // Too long for its limit: a writer that first collects the styles of the whole text does all that for nothing.
        var refused = Document()
        (refused.fonts, refused.stores, refused.asksFoundation, refused.pages) = ([fonts[0]], false, true, 1)
        refused.text = prose(200_000, &random, [latin])
        refused.runs = Array(repeating: Run(units: 1), count: 200_000)
        put(refused.input("200,000 letters, each with a style of its own, refused after 1 page"))
        var han = Document(), codes = Random(11)
        (han.fonts, han.others, han.stores) = ([fonts[0]], 1, false)
        han.text = String(String.UnicodeScalarView((0 ..< 20_000).map { _ in Unicode.Scalar(UInt32(0x4E00 + codes.below(5000) * 4))! }))
        put(han.input("20,000 letters, 5,000 different ones that no font has"))
        for path in ["/usr/share/fonts/truetype/wqy/wqy-microhei.ttc", "/System/Library/Fonts/Supplemental/Arial Unicode.ttf"] {
            guard let font = FileManager.default.contents(atPath: path) else { continue }
            (han.fonts, han.others) = ([[UInt8](font)], 0)
            put(han.input("20,000 letters, 5,000 different ones of a font with \(font.count >> 20) MB"))
            han.text = String(han.text.prefix(1000))
            put(han.input("1,000 letters of a font with \(font.count >> 20) MB"))
        }
    }
}
