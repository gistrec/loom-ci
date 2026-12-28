import DocumentPDF
import Foundation

private func decoded(_ text: String) -> [UInt8] { [UInt8](Data(base64Encoded: text)!) }

/// A file without compression, with the fonts of the system: what small programs write.
private func plain(_ content: String, resources: String = "", page: String = "", width: Int = 595, height: Int = 842) -> [UInt8] {
    var file = "%PDF-1.7\n", places: [Int] = []
    for text in ["<</Type/Catalog/Pages 2 0 R>>", "<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 \(width) \(height)]>>",
                 "<</Type/Page/Parent 2 0 R/Contents 4 0 R/Resources<<\(resources)>>\(page)>>", "<</Length \(content.utf8.count)>>stream\n\(content)\nendstream"] {
        places.append(file.utf8.count)
        file += "\(places.count) 0 obj\n\(text)\nendobj\n"
    }
    let start = file.utf8.count
    file += "xref\n0 5\n0000000000 65535 f \n" + places.map { String(repeating: "0", count: 10 - String($0).count) + "\($0) 00000 n \n" }.joined()
    return Array((file + "trailer\n<</Size 5/Root 1 0 R>>\nstartxref\n\(start)\n%%EOF\n").utf8)
}

private let words = ["invoice", "total", "Street", "delivery", "page", "number", "of", "the", "and", "account", "2026", "14.80", "date", "Amount"]
private let fonts = "/Font<</F<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>/B<</Type/Font/Subtype/Type1/BaseFont/Helvetica-Bold>>/T<</Type/Font/Subtype/Type1/BaseFont/Times-Roman/Encoding/WinAnsiEncoding>>/C<</Type/Font/Subtype/Type1/BaseFont/Courier-Oblique>>>>"

private func lines(_ count: Int, _ random: inout Random, fonts names: [String] = ["F", "F", "F", "B", "T"]) -> String {
    var text = "BT 14 TL 50 790 Td "
    for _ in 0 ..< count { text += "/\(random.of(names)) \(9 + random.below(3)) Tf (\((0 ..< 13).map { _ in random.of(words) }.joined(separator: " "))) Tj T*\n" }
    return text + "ET"
}

private let invoice: [UInt8] = {
    var random = Random(5)
    return plain(lines(52, &random), resources: fonts)
}()

private let letter = decoded(Samples.letter), report = decoded(Samples.report), compact = decoded(Samples.compact), drawing = decoded(Samples.drawing), scan = decoded(Samples.scan), photo = decoded(Samples.photo)

/// numbers: page, width, height. Without a size it is the text of the page. Every call opens the document, as the helper does for one request.
enum Driver: Module {
    struct Page { let count: Int, size: CGSize?, pixels: [UInt8]?, text: String? }

    static func page(_ name: String, _ file: [UInt8], _ page: Int = 0, _ width: Int, _ height: Int) -> Input { Input("PDFDocument.pixels: \(name)", [page, width, height], file) }
    static func text(_ name: String, _ file: [UInt8], _ page: Int = 0) -> Input { Input("PDFDocument.text: \(name)", [page], file) }

    static let files = [("letter", letter, 1), ("report", report, 40), ("compact font", compact, 2), ("drawing", drawing, 1), ("scan", scan, 1), ("photo", photo, 1), ("fonts of the system", invoice, 1)]

    static func fixed(_ put: (Kind, Input) -> Void) {
        for (name, file, count) in files {
            for index in Set([0, count / 2, count - 1]).sorted() {
                for (width, height) in [(226, 320), (595, 842)] { put(.ordinary, page(name, file, index, width, height)) }
                put(.ordinary, text(name, file, index))
            }
            put(.extreme, page(name, file, count, 40, 40))
            put(.extreme, page(name, file, 0, 1, 1))
            put(.extreme, page(name, file, 0, 300, 7))
            put(.extreme, text(name, file, count))
        }
        for (width, height) in [(0, 9), (9, 0), (-1, 9), (1 << 13, (1 << 11) + 1), (1 << 40, 1 << 40)] { put(.extreme, page("size", invoice, 0, width, height)) }
        put(.extreme, page("page", invoice, -1, 9, 9))
        put(.extreme, text("page", invoice, -1))
        put(.extreme, text("empty", []))
        for size in [40, 400, invoice.count / 2, invoice.count - 20] { put(.damaged, page("cut off", Array(invoice[..<size]), 0, 226, 320)) }
    }

    static func random(_ random: inout Random) -> Input {
        var file: [UInt8], count = 1
        if random.below(3) == 0 {
            let found = random.of(files)
            (file, count) = (found.1, found.2)
        } else {
            var content = lines(1 + random.below(20), &random, fonts: ["F", "B", "T", "C"])
            for _ in 0 ..< random.below(30) {
                func place() -> String { "\(random.below(595)) \(random.below(842))" }
                content += "\nq 0.\(random.below(10)) 0.\(random.below(10)) 0.5 \(random.of(["rg", "RG"])) \(random.below(9)) w \(place()) m \(place()) l \(place()) \(place()) \(place()) c \(random.of(["f", "S", "b*", "W n 0 0 300 400 re f", "h B"])) Q"
            }
            file = plain(content, resources: fonts, page: random.of(["", "/Rotate 90", "/Rotate 180", "/Group<<>>", "/UserUnit 2", "/CropBox[20 30 400 500]"]))
        }
        // Most damage has to hit the inside of the file, the harness mostly hits its head.
        for _ in 0 ..< random.below(3) * random.below(4) { file[random.below(file.count)] = random.of([0, 32, 40, 47, 57, 60, 62, 91, 255, UInt8(random.below(256))]) }
        let index = random.below(count)
        return random.below(3) == 0 ? text("random", file, index) : page("random", file, index, 1 + random.below(300), 1 + random.below(300))
    }

    static func large(_ put: (Input) -> Void) {
        for (name, file, index) in [("one page of text", letter, 0), ("40 pages of text, the first", report, 0), ("40 pages of text, page 30", report, 29), ("text in a compact font", compact, 0), ("text in fonts of the system", invoice, 0),
                                    ("lines and curves", drawing, 0), ("scanned page", scan, 0), ("text and a photo", photo, 0)] {
            for (width, height) in [(226, 320), (1190, 1684)] { put(page("\(name), \(width) x \(height)", file, index, width, height)) }
        }
        for (name, file, index) in [("one page of text", letter, 0), ("40 pages of text, page 30", report, 29), ("text in a compact font", compact, 0), ("text in fonts of the system", invoice, 0), ("scanned page", scan, 0)] { put(text(name, file, index)) }
    }

    static func prepare(_ input: Input) -> Input {
        PortableFonts.prepare()
        return input
    }

    static func run(_ input: Input) -> Page? {
        let numbers = input.numbers
        guard let document = PDFDocument(input.bytes, fonts: PortableFonts.ofPDF) else { return nil }
        let isText = numbers.count < 3
        return Page(count: document.pageCount, size: document.size(ofPage: numbers[0]), pixels: isText ? nil : document.pixels(ofPage: numbers[0], width: numbers[1], height: numbers[2]), text: isText ? document.text(ofPage: numbers[0]) : nil)
    }

    static func digest(_ page: Page, _ digest: inout Digest) {
        digest.add(page.count)
        for value in [page.size?.width, page.size?.height] { digest.add(value.map { Double($0).bitPattern } ?? 1) }
        if let pixels = page.pixels { digest.add(pixels) } else { digest.add(-1) }
        if let text = page.text { digest.add(text) } else { digest.add(-1) }
    }
}
