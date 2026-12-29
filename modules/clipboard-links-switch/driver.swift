import Foundation

/// numbers: what is done (0 a list from the clipboard, 1 a list for the clipboard, 2 one file address), and for 0 the format, for 2 whether it is a folder.
/// Bytes: the list as the other app wrote it, the paths and after a zero the links that are copied, or the address.
enum Driver: Module {
    enum Prepared {
        case read(Data, format: String)
        case write(DesktopClipboardLinks)
        case file(String, isDirectory: Bool)
    }

    enum Output {
        case links(DesktopClipboardLinks)
        case contents([DesktopClipboardContent])
        case file(URL)
    }

    static let formats = ["text/uri-list", "x-special/gnome-copied-files", "text/x-moz-url", "TEXT/X-MOZ-URL", " text/x-moz-url ", "text/uri-list;charset=utf-8"]

    static func read(_ name: String, _ format: Int, _ text: String) -> Input {
        let bytes = format == 2 || format == 3 || format == 4 ? text.utf16.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] } : Array(text.utf8)
        return Input("DesktopClipboardLinks.init: \(name)", [0, format], bytes)
    }

    static func write(_ name: String, _ paths: [String], _ links: [String]) -> Input {
        Input("DesktopClipboardLinks.contents: \(name)", [1, 0], Array((paths.joined(separator: "\n") + "\0" + links.joined(separator: "\n")).utf8))
    }

    static func file(_ name: String, _ uri: String, isDirectory: Bool) -> Input {
        Input("DesktopFileURI.fileURL: \(name)", [2, isDirectory ? 1 : 0], Array(uri.utf8))
    }

    static let starts = ["file://", "file:///", "file:/", "FILE:///", "File://localhost/", "file://LOCALHOST/", "file://host/", "file:", "http://", "https://", "HTTP://", "ftp://", "http:", "https:/", "//", "", "copy", "mailto:", "tg://"]
    static let hosts = ["", "example.org", "a", "localhost", "[::1]", "user@h.io", "h.io:80", "h.io:", "h.io:x", "[]", "[%25]", "[%25a]", "[%a]", "[%41]", "[fe80::1%25en0]", "[a", "a]", "пример.рф", "a b", "%41.com", "a%zz", "xn--e1afmkfd.xn--p1ai", "1.2.3.4", ".", "a..b", "é.com", "u:p@h.io:81"]
    static let paths = ["", "/", "//", "/a", "/a/", "/a b", "/%20", "/%2F", "/%2f", "/%00", "/%ff", "/%C3%A9", "/é", "/e\u{301}", "/a?b", "/a#b", "/?", "/a;b", "/[x]", "/{}|", "/\\", "/<>\"^`", "/~user/.hidden", "/..", "/./x", "/a%", "/%25", "/😀.jpg", "/a:b@c", "/a&b=c+d,e", "/%A9", "/%E2%82%A9", "/日本語/写真 1.jpg", "/a\tb", "/-", "/\u{200D}", "/a\u{FE0F}"]
    static let marks = [" ", "\u{200C}", "\u{20E1}", "\u{FE0F}", "\t", "\0", "\u{301}", "\u{200D}", "\u{200B}", "\u{FEFF}", "\u{A0}", "\u{3000}", "\u{2028}", "\u{85}", "\u{B}", "\u{C}", "\u{600}", "\u{37E}", "\u{FF1F}", "\u{FF0F}", "%", "?", "#", "/", ":", "\"", "é", "Я", "K", "\u{212A}", "\u{7F}", "\u{1}"]
    static let ends = ["\r\n", "\n", "\n", "\r", "\r\n\r\n", "\0", ""]

    static func odd(_ text: String, _ random: inout Random) -> String {
        var letters = Array(text.unicodeScalars)
        while random.below(8) == 0 { letters.insert(contentsOf: random.of(marks).unicodeScalars, at: random.below(letters.count + 1)) }
        var text = String.UnicodeScalarView()
        text.append(contentsOf: letters)
        return String(text)
    }

    static func uri(_ random: inout Random) -> String {
        let start = random.of(starts), isFile = start.lowercased().hasPrefix("file")
        let host = isFile && random.below(10) < 7 ? "" : random.of(hosts)
        return odd(start + host + random.of(paths) + (random.below(5) == 0 ? random.of(paths) : ""), &random)
    }

    static func fixed(_ put: (Kind, Input) -> Void) {
        for path in paths {
            for start in ["file://", "file://localhost", "http://h.io"] { put(.ordinary, read("one line", 0, start + path + "\r\n")) }
            put(.ordinary, write("a file", ["/home" + path], []))
            put(.ordinary, write("a link", [], ["https://h.io" + path]))
            put(.ordinary, write("a file and a link", ["/home" + path], ["https://h.io" + path, "tg://resolve" + path]))
            for isDirectory in [false, true] { put(.ordinary, file("a path", "file://" + path, isDirectory: isDirectory)) }
        }
        for start in starts {
            put(.extreme, read("a start", 0, start + "h.io/x\n"))
            put(.extreme, write("a link", [], [start + "h.io/x", "https://h.io"]))
            put(.extreme, write("a file and a link", ["/a"], [start + "h.io/x", "https://h.io"]))
        }
        for host in hosts {
            put(.extreme, read("a host", 0, "http://" + host + "/p\n"))
            put(.extreme, read("a host", 2, "http://" + host + "/p\nTitle"))
            put(.extreme, write("a link", [], ["http://" + host + "/p"]))
        }
        for text in ["http://a.io\nTitle", "\u{FEFF}http://a.io\r\nT\r\nhttps://b.io\nT", "http://a.io\rhttp://b.io", "http://a.io\0http://b.io", "file:///a\nT", ""] {
            for format in 2 ... 4 { put(.extreme, read("a page", format, text)) }
        }
        for mark in marks {
            put(.extreme, read("a mark", 0, "file:///a" + mark + "\n" + mark + "file:///b" + mark + "c\n"))
            put(.extreme, file("a mark", "file:///a" + mark + "b", isDirectory: false))
        }
        put(.extreme, read("a list of GNOME", 1, "copy\nfile:///a\nfile:///d/\nhttps://a.io/q?x=1#f"))
        put(.extreme, read("no text", 0, ""))
        put(.extreme, write("nothing", [], []))
        put(.damaged, Input("DesktopClipboardLinks.init: half a letter", [0, 2], [104]))
        put(.damaged, Input("DesktopClipboardLinks.init: half a pair", [0, 2], [0, 0xD8]))
        put(.damaged, Input("DesktopClipboardLinks.init: a line that is no text", [0, 0], Array("\u{FEFF}file:///a\n".utf8) + [255, 10] + Array("file:///b".utf8)))
    }

    static func random(_ random: inout Random) -> Input {
        let count = random.of([0, 1, 1, 2, 3, 5])
        switch random.below(5) {
        case 0, 1:
            let text = (0 ..< count).map { _ in uri(&random) + random.of(ends) }.joined()
            return read("random", random.below(formats.count), (random.below(12) == 0 ? "\u{FEFF}" : "") + text)
        case 2, 3:
            let files = random.below(3) == 0 ? 0 : count
            return write("random", (0 ..< files).map { _ in odd("/home" + random.of(paths) + random.of(paths), &random) }, (0 ..< random.below(3)).map { _ in uri(&random) })
        default:
            return file("random", uri(&random), isDirectory: random.below(2) == 0)
        }
    }

    static func large(_ put: (Input) -> Void) {
        for count in [1, 3, 20, 1000] {
            let names = (0 ..< count).map { "photo_\($0).jpg" }
            put(read("\(count) files", 0, names.map { "file:///home/user/Pictures/holiday%202026/\($0)\r\n" }.joined()))
            put(write("\(count) files", names.map { "/home/user/Pictures/holiday 2026/\($0)" }, []))
        }
        for count in [1, 20] {
            let links = (0 ..< count).map { "https://example.org/page/\($0)?q=a&x=1#part" }
            put(read("\(count) links", 0, links.map { $0 + "\r\n" }.joined()))
        }
        put(write("1 link", [], ["https://example.org/page/0?q=a&x=1#part"]))
        put(file("1 address", "file:///home/user/Pictures/holiday%202026/photo_0.jpg", isDirectory: false))
    }

    static func prepare(_ input: Input) -> Prepared {
        switch input.numbers[0] {
        case 0: return .read(input.bytes, format: formats[input.numbers[1]])
        case 1:
            let parts = input.bytes.split(separator: 0, maxSplits: 1, omittingEmptySubsequences: false).map { $0.split(separator: 10).map { String(decoding: $0, as: UTF8.self) } }
            return .write(DesktopClipboardLinks(files: parts[0].map { URL(fileURLWithPath: $0, isDirectory: $0.hasSuffix("/")) }, web: parts.dropFirst().joined().compactMap { URL(string: $0) }))
        default: return .file(String(decoding: input.bytes, as: UTF8.self), isDirectory: input.numbers[1] == 1)
        }
    }

    static func run(_ prepared: Prepared) -> Output? {
        switch prepared {
        case let .read(data, format): .links(DesktopClipboardLinks(data, format: format))
        case let .write(links): .contents(links.contents)
        case let .file(uri, isDirectory): DesktopFileURI.fileURL(uri, isDirectory: isDirectory).map { .file($0) }
        }
    }

    static func add(_ url: URL, _ digest: inout Digest) {
        digest.add(url.absoluteString)
        digest.add(url.path)
        digest.add(url.lastPathComponent)
        digest.add((url.isFileURL ? 1 : 0) + (url.hasDirectoryPath ? 2 : 0) + (url.baseURL == nil ? 4 : 0))
        if url.isFileURL { digest.add(url == URL(fileURLWithPath: url.path, isDirectory: url.hasDirectoryPath) ? 1 : 0) }
    }

    static func digest(_ output: Output, _ digest: inout Digest) {
        switch output {
        case let .links(links):
            digest.add(links.files.count)
            links.files.forEach { add($0, &digest) }
            digest.add(links.web.count)
            links.web.forEach { add($0, &digest) }
        case let .contents(contents):
            digest.add(contents.count)
            for content in contents {
                digest.add(content.format)
                digest.add(content.data)
            }
        case let .file(url): add(url, &digest)
        }
    }
}
