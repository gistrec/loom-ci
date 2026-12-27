import Foundation

private let words = "Hi, how are you <today>? Увидимся завтра & 今天天气很好 {ok} \\ 🙂\r\n"

private func text(_ bytes: Int) -> String { String(repeating: words, count: bytes / words.utf8.count + 1) }

private func paths(_ count: Int) -> [String] { (0 ..< count).map { "C:\\Users\\Someone\\Pictures\\Holidays in summer\\IMG_\($0).jpeg" } }

private func dropped(_ paths: [String]) -> [UInt8] {
    [20, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0] + (paths.joined(separator: "\0") + "\0\0").utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] }
}

/// numbers: what to do, one style for each that many letters.
enum Driver: Module {
    enum Prepared {
        case unicode(Data), ansi(Data), html(Data), files(Data), address(Data)
        case writeUnicode(String), writeHTML(String), copy(String, [(range: Range<Int>, style: RichTextCopy.Style)])
    }

    static func fixed(_ put: (Kind, Input) -> Void) {
        for size in [0, 1, 40, 2_000] {
            let plain = text(size)
            put(.ordinary, Input("unicode", [0], [UInt8](WindowsClipboardCodec.encodeUnicodeText(plain))))
            put(.ordinary, Input("ansi", [1], Array(plain.utf8)))
            put(.ordinary, Input("html", [2], [UInt8](WindowsClipboardCodec.encodeHTML(plain))))
            put(.ordinary, Input("files", [3], dropped(paths(size))))
            put(.ordinary, Input("address", [4], [UInt8](WindowsClipboardCodec.encodeUnicodeText("https://example.com/\(size)"))))
            for task in [5, 6] { put(.ordinary, Input("write", [task], Array(plain.utf8))) }
            for step in [0, 3, 40] { put(.ordinary, Input("copy", [7, step], Array(plain.utf8))) }
        }
    }

    static func random(_ random: inout Random) -> Input {
        let size = random.below(400), plain = text(size)
        switch random.below(5) {
        case 0: return Input("unicode", [0], [UInt8](WindowsClipboardCodec.encodeUnicodeText(plain)))
        case 1: return Input("html", [2], [UInt8](WindowsClipboardCodec.encodeHTML(plain)))
        case 2: return Input("files", [3], dropped(paths(random.below(6))))
        case 3: return Input("ansi", [1], Array(plain.utf8))
        default: return Input("copy", [7, random.below(30)], Array(plain.utf8))
        }
    }

    static func large(_ put: (Input) -> Void) {
        for (name, size) in [("4 KB", 4 << 10), ("1 MB", 1 << 20), ("15 MB", 15 << 20)] {
            let plain = text(size)
            put(Input("Read Unicode text, \(name)", [0], Array([UInt8](WindowsClipboardCodec.encodeUnicodeText(text(size / 2))).prefix(size / 2 * 2))))
            put(Input("Read UTF-8 text, \(name)", [1], Array(plain.utf8)))
            put(Input("Read HTML with a header, \(name)", [2], [UInt8](WindowsClipboardCodec.encodeHTML(plain))))
            put(Input("Write Unicode text, \(name)", [5], Array(plain.utf8)))
            put(Input("Write HTML with a header, \(name)", [6], Array(plain.utf8)))
        }
        for count in [10, 4_096] { put(Input("Read a list of \(count) files", [3], dropped(paths(count)))) }
        for (letters, step) in [(4_096, 0), (4_096, 40), (32_768, 40), (1 << 20, 40)] {
            put(Input("Copied message of \(letters) bytes, \(step == 0 ? "plain" : "a style for each \(step) letters"): HTML and RTF", [7, step], Array(text(letters).utf8)))
        }
    }

    static func prepare(_ input: Input) -> Prepared {
        let plain = { String(decoding: input.bytes, as: UTF8.self) }
        switch input.numbers[0] {
        case 0: return .unicode(input.bytes)
        case 1: return .ansi(input.bytes)
        case 2: return .html(input.bytes)
        case 3: return .files(input.bytes)
        case 4: return .address(input.bytes)
        case 5: return .writeUnicode(plain())
        case 6: return .writeHTML(plain())
        default:
            let text = plain(), step = input.numbers[1], count = text.utf16.count
            let styles: [RichTextCopy.Style] = [.bold, .italic, .link("https://example.com/?a=1&b=2"), .code, .quote, .underline, .pre, .strikethrough]
            let marks = step == 0 ? [] : stride(from: 0, to: count, by: step).enumerated().map { (range: $1 ..< min(count, $1 + step + step / 2), style: styles[$0 % styles.count]) }
            return .copy(text, marks)
        }
    }

    static func run(_ prepared: Prepared) -> [String]? {
        switch prepared {
        case let .unicode(data): return WindowsClipboardCodec.decodeUnicodeText(data).map { [$0] }
        case let .ansi(data): return WindowsClipboardCodec.decodeANSIText(data).map { [$0] }
        case let .html(data): return WindowsClipboardCodec.decodeHTML(data).map { [$0] }
        case let .files(data): return WindowsClipboardCodec.decodeDropFiles(data)
        case let .address(data): return WindowsClipboardCodec.decodeURL(data).map { [$0.absoluteString] }
        case let .writeUnicode(text): return WindowsClipboardCodec.encodeUnicodeText(text).isEmpty ? nil : []
        case let .writeHTML(text): return WindowsClipboardCodec.encodeHTML(text).isEmpty ? nil : []
        case let .copy(text, styles):
            let copy = RichTextCopy(text, styles: styles)
            return [copy.html, copy.rtf]
        }
    }

    static func digest(_ output: [String], _ digest: inout Digest) {
        digest.add(output.count)
        for text in output { digest.add(text) }
    }
}
