import Foundation
import PathRaster
import TelegramRust

private struct Words {
    var bytes: [UInt8] = []

    mutating func add(_ value: UInt64) { withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) } }
    mutating func add(_ value: Int) { add(UInt64(bitPattern: Int64(value))) }
    mutating func add(_ value: CGFloat) { add(Double(value).bitPattern) }
    mutating func add(_ text: [UInt8]) {
        add(text.count)
        bytes += text
    }
}

private func words(_ bytes: [UInt8]) -> [UInt64] {
    stride(from: 0, to: bytes.count / 8 * 8, by: 8).map { place in bytes.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: place, as: UInt64.self)) } }
}

/// What the app does around the crate once it is switched: it reads the styles, finds and opens the fonts, looks at their names and asks Foundation to compose the letters.
struct RustPDF {
    private let fonts: PlatformFonts
    private let files: PlatformRegularFiles
    private var requested: [PlatformPDFFont: Int] = [:]
    private var plain: [(font: PlatformPDFFont, named: Int?, file: Int??)] = []
    private var opened: [PlatformFontFile: Int?] = [:]
    private var open: [(object: UInt64, face: Int, isSlanted: Bool)] = []
    private var fallbacks: [(character: UInt64, font: Int, file: Int?)] = []

    static func document(of text: NSAttributedString, layout: PlatformPDFLayout, fonts: PlatformFonts, files: PlatformRegularFiles, stores: Bool = false) -> Data? {
        var writer = Self(fonts: fonts, files: files)
        defer { writer.open.forEach { _ = loom_bridge_free($0.object) } }
        return writer.write(text, layout: layout, stores: stores)
    }

    private init(fonts: PlatformFonts, files: PlatformRegularFiles) { (self.fonts, self.files) = (fonts, files) }

    private mutating func file(_ file: PlatformFontFile?) -> Int? {
        guard let file else { return nil }
        if let known = opened[file] { return known }
        let faces = InstalledFonts.faces(file.path, files: files)
        var index: Int?
        if faces.indices.contains(file.face), let bytes = files.whole(file.path), let object = telegram_pdf_font_open(0, bytes, bytes.count).object {
            let isSlanted = faces[file.face].names.style.contains { $0.contains("Italic") || $0.contains("Oblique") }
            index = open.count
            open.append((object, file.face, isSlanted))
        }
        opened[file] = .some(index)
        return index
    }

    private func unsized(_ font: PlatformPDFFont) -> PlatformPDFFont {
        PlatformPDFFont(name: font.name, size: 1, isBold: font.isBold, isItalic: font.isItalic, isMonospaced: font.isMonospaced)
    }

    private mutating func font(_ font: PlatformPDFFont) -> Int {
        let key = unsized(font)
        if let known = requested[key] { return known }
        let named = file(fonts.fontFile(for: key))
        // A font that isn't there is replaced by the plain one, so its file is found right away. A font that is there but can't be used comes back as a question.
        plain.append((key, named, named == nil ? .some(plainFile(key)) : nil))
        requested[key] = plain.count - 1
        return plain.count - 1
    }

    private mutating func plainFile(_ font: PlatformPDFFont) -> Int? {
        file(fonts.fontFile(for: PlatformPDFFont(size: 1, isMonospaced: font.isMonospaced)))
    }

    private mutating func write(_ text: NSAttributedString, layout: PlatformPDFLayout, stores: Bool) -> Data? {
        let letters = Array(text.string.utf8)
        var start = Words(), end = Words(), runs = Words(), count = 0, index = 0
        [layout.page.width, layout.page.height, layout.margin].forEach { start.add($0) }
        [layout.maximumPages, layout.maximumBytes, stores ? 1 : 0].forEach { start.add($0) }
        while index < text.length {
            var range = NSRange(location: 0, length: 0)
            let style = PortablePDFStyle(text.attributes(at: index, effectiveRange: &range))
            index = NSMaxRange(range)
            count += 1
            runs.add(index)
            runs.add(font(style.font))
            runs.add(style.font.size)
            var flags = style.alignment == .leading ? 0 : style.alignment == .center ? 16 : 32
            if style.font.isItalic { flags |= 1 }
            if style.background != nil { flags |= 2 }
            if style.isUnderlined { flags |= 4 }
            if style.isStruck { flags |= 8 }
            runs.add(flags)
            style.color.forEach { runs.add($0) }
            (style.background ?? [0, 0, 0]).forEach { runs.add($0) }
            runs.add(style.rise)
            runs.add(style.kern)
        }
        start.add(count)
        start.bytes += runs.bytes

        var forms = Words(), different = 0, at = 0
        guard let found = telegram_pdf_letters(0, letters, letters.count).bytes else { return nil }
        while at < found.count {
            let size = found.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: at, as: UInt64.self)) }
            let letter = found[at + 8 ..< at + 8 + size]
            let form = Array(String(decoding: letter, as: UTF8.self).precomposedStringWithCanonicalMapping.utf8)
            if !form.elementsEqual(letter) {
                forms.add(Array(letter))
                forms.add(form)
                different += 1
            }
            at += 8 + size
        }
        end.add(different)
        end.bytes += forms.bytes
        end.add(letters)

        while true {
            var middle = Words()
            middle.add(open.count)
            for file in open {
                middle.add(file.object)
                middle.add(file.face)
                middle.add(file.isSlanted ? 1 : 0)
            }
            middle.add(plain.count)
            for font in plain {
                middle.add(font.named.map { $0 + 1 } ?? 0)
                middle.add(font.file.map { $0.map { $0 + 1 } ?? 0 } ?? -1)
            }
            middle.add(fallbacks.count)
            for fallback in fallbacks {
                middle.add(fallback.character)
                middle.add(fallback.font)
                middle.add(fallback.file.map { $0 + 1 } ?? 0)
            }
            let input = start.bytes + middle.bytes + end.bytes
            guard var answer = telegram_pdf_write(0, input, input.count).bytes else { return nil }
            if answer.removeLast() == 1 { return Data(answer) }
            let questions = words(answer)
            for place in stride(from: 0, to: questions.count, by: 3) {
                let index = Int(questions[place + 1]), font = plain[index].font
                if questions[place] == 0 {
                    // Every font of the same file needs the same answer, so one more pass is enough for all of them.
                    for other in plain.indices where plain[other].named == plain[index].named && plain[other].file == nil {
                        let found = plainFile(plain[other].font)
                        plain[other].file = .some(found)
                    }
                } else if let scalar = Unicode.Scalar(UInt32(questions[place + 2])) {
                    fallbacks.append((questions[place + 2], index, file(fonts.fontFile(containing: scalar, for: font))))
                }
            }
        }
    }
}

