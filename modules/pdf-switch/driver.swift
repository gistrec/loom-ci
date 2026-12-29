import BoundedInflate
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

/// A file of any objects, the first is the catalog. A stream follows its dictionary, which is written without the end.
private func file(_ objects: [(String, [UInt8]?)], trailer: String = "") -> [UInt8] {
    var file = Array("%PDF-1.7\n".utf8), places: [Int] = []
    for (text, stream) in objects {
        places.append(file.count)
        file += Array("\(places.count) 0 obj\n".utf8)
        if let stream { file += Array("\(text)/Length \(stream.count)>>stream\n".utf8) + stream + Array("\nendstream".utf8) } else { file += Array(text.utf8) }
        file += Array("\nendobj\n".utf8)
    }
    let start = file.count
    let table = places.map { String(repeating: "0", count: 10 - String($0).count) + "\($0) 00000 n \n" }.joined()
    return file + Array("xref\n0 \(places.count + 1)\n0000000000 65535 f \n\(table)trailer\n<</Size \(places.count + 1)/Root 1 0 R\(trailer)>>\nstartxref\n\(start)\n%%EOF\n".utf8)
}

private let head: [(String, [UInt8]?)] = [("<</Type/Catalog/Pages 2 0 R>>", nil), ("<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 200 200]>>", nil)]

/// Zlib without compression.
private func stored(_ bytes: [UInt8]) -> [UInt8] {
    var output: [UInt8] = [0x78, 0x01], first = 1, second = 0
    for start in stride(from: 0, to: bytes.count, by: 65535) {
        let part = bytes[start ..< min(bytes.count, start + 65535)], count = part.count
        output += [start + 65535 >= bytes.count ? 1 : 0, UInt8(count & 255), UInt8(count >> 8), UInt8(~count & 255), UInt8(~count >> 8 & 255)] + part
    }
    for byte in bytes { (first, second) = ((first + Int(byte)) % 65521, (second + first + Int(byte)) % 65521) }
    return output + [UInt8(second >> 8), UInt8(second & 255), UInt8(first >> 8), UInt8(first & 255)]
}

/// Rows with the filter "up", as nearly every program writes its table of objects.
private func up(_ bytes: [UInt8], _ width: Int) -> [UInt8] {
    let bytes = bytes + [UInt8](repeating: 32, count: (width - bytes.count % width) % width)
    return bytes.indices.reduce(into: []) { output, index in
        if index % width == 0 { output.append(2) }
        output.append(index < width ? bytes[index] : bytes[index] &- bytes[index - width])
    }
}

private let predicted: [(String, [UInt8])] = {
    var random = Random(11)
    let words = Array("1 0 0 rg 20 20 90 60 re f 0 0 1 RG 5 w 10 10 m 150 190 l S BT /F 20 Tf 20 120 Td (Predictor) Tj ET".utf8)
    let settings = "/Filter/FlateDecode/DecodeParms<</Predictor 12/Columns 7>>"
    let page = "<</Type/Page/Parent 2 0 R/Contents 4 0 R/Resources<<\(fonts)>>>>"
    var files = [("content", file(head + [(page, nil), ("<<\(settings)", stored(up(words, 7)))]))]
    for (name, kind, bits, colors, space) in [("rows of a PNG", 15, 8, 3, "RGB"), ("rows of a grey PNG", 11, 4, 1, "Gray"), ("rows of a CMYK PNG", 14, 16, 4, "CMYK"), ("rows of a TIFF", 2, 8, 3, "RGB"), ("rows of a TIFF, 16 bits", 2, 16, 3, "RGB"), ("rows of a TIFF, 2 bits", 2, 2, 1, "Gray")] {
        let line = (24 * bits * colors + 7) / 8
        let rows = (0 ..< 24).flatMap { row in (kind == 2 ? [] : [UInt8(row % 6)]) + random.bytes(line) }
        let picture = "<</Subtype/Image/Width 24/Height 24/BitsPerComponent \(bits)/ColorSpace/Device\(space)/Filter/FlateDecode/DecodeParms<</Predictor \(kind)/Columns 24/Colors \(colors)/BitsPerComponent \(bits)>>"
        files.append((name, file(head + [("<</Type/Page/Parent 2 0 R/Contents 4 0 R/Resources<</XObject<</I 5 0 R>>>>>>", nil), ("<<", Array("180 0 0 180 10 10 cm /I Do".utf8)), (picture, stored(rows))])))
    }
    // Objects packed in a stream and found through a table that has a predictor itself.
    let objects = [(1, head[0].0), (2, head[1].0), (3, page)]
    var numbers = "", packed = ""
    for (number, text) in objects { (numbers, packed) = (numbers + "\(number) \(packed.utf8.count) ", packed + text + " ") }
    var body = Array("%PDF-1.5\n".utf8), places: [Int] = []
    func add(_ number: Int, _ text: String, _ stream: [UInt8]) {
        places.append(body.count)
        body += Array("\(number) 0 obj\(text)/Length \(stream.count)>>stream\n".utf8) + stream + Array("\nendstream endobj\n".utf8)
    }
    add(4, "<<\(settings)", stored(up(words, 7)))
    add(5, "<</Type/ObjStm/N 3/First \(numbers.utf8.count)/Filter/FlateDecode", stored(Array((numbers + packed).utf8)))
    func row(_ kind: Int, _ place: Int, _ index: Int) -> [UInt8] { [UInt8(kind), UInt8(place >> 8), UInt8(place & 255), UInt8(index)] }
    let start = body.count, table = [row(0, 0, 0), row(2, 5, 0), row(2, 5, 1), row(2, 5, 2), row(1, places[0], 0), row(1, places[1], 0), row(1, start, 0)].flatMap { $0 }
    add(6, "<</Type/XRef/W[1 2 1]/Size 7/Root 1 0 R/Filter/FlateDecode/DecodeParms<</Predictor 12/Columns 4>>", stored(up(table, 4)))
    files.append(("packed objects", body + Array("startxref\n\(start)\n%%EOF".utf8)))
    return files
}()

/// Pictures of 16 bits whose colors differ only in the lower 8, and ASCII85 in all its forms: two faults that the old Swift had until #7922 and #7908.
private func picture(_ space: String, _ width: Int, _ more: String, _ bytes: [UInt8]) -> [UInt8] {
    file(head + [("<</Type/Page/Parent 2 0 R/Contents 4 0 R/Resources<</XObject<</I 5 0 R>>>>>>", nil), ("<<", Array("180 0 0 180 10 10 cm /I Do".utf8)), ("<</Subtype/Image/Width \(width)/Height 1/ColorSpace/Device\(space)\(more)", bytes)])
}

private func low(_ random: inout Random) -> [UInt8] {
    let (space, count) = random.of([("RGB", 3), ("CMYK", 4), ("Gray", 1)]), width = 1 + random.below(12), top = random.below(256)
    let decode = random.below(2) == 0 ? "" : "/Decode[\(String(repeating: "0 257 ", count: count))]"
    let bytes: [UInt8] = (0 ..< width * count).flatMap { _ -> [UInt8] in [UInt8(decode.isEmpty ? top : 0), random.of([0, 255, UInt8(random.below(256))])] }
    return picture(space, width, "/BitsPerComponent 16\(decode)", bytes)
}

private func written(_ random: inout Random) -> [UInt8] {
    let text = (0 ..< random.below(40)).map { _ in random.below(6) == 0 ? "z" : String(UnicodeScalar(UInt8(33 + random.below(85)))) }.joined()
    return picture("Gray", 1 + random.below(24), "/BitsPerComponent 8/Filter/ASCII85Decode", Array((text + random.of(["~>", ""])).utf8))
}

private let repaired: [(String, [UInt8])] = {
    let far = "/BitsPerComponent 16/Decode[0 257 0 257 0 257]", black = [UInt8](repeating: 0, count: 6), white: [UInt8] = [0, 255, 0, 255, 0, 255]
    let inks: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 0, 255, 0, 255, 0, 255], near: [UInt8] = [16, 0, 16, 0, 16, 0, 16, 255, 16, 255, 16, 255]
    var files: [(String, [UInt8])] = []
    files.append(("16 bits, low bits", picture("RGB", 2, far, black + white)))
    files.append(("16 bits, one color again", picture("RGB", 3, far, black + white + black)))
    files.append(("16 bits, neighbours", picture("RGB", 2, "/BitsPerComponent 16", near)))
    files.append(("16 bits, inks", picture("CMYK", 2, "/BitsPerComponent 16/Decode[0 257 0 257 0 257 0 257]", inks)))
    files.append(("16 bits, all inks", picture("CMYK", 1, "/BitsPerComponent 16", [UInt8](repeating: 255, count: 8))))
    for text in ["z", "!!!!!", "!!", "z!!!!", "z!!", "9jqo^", "9jqo^~>z", ""] { files.append(("ASCII85 \(text)", picture("Gray", 4, "/BitsPerComponent 8/Filter/ASCII85Decode", Array(text.utf8)))) }
    return files
}()

private func asian(_ encoding: String, _ codes: [Int]) -> [UInt8] {
    let font = "/Font<</F<</Type/Font/Subtype/Type0/BaseFont/Song/Encoding/\(encoding)/DescendantFonts[<</Type/Font/Subtype/CIDFontType0/BaseFont/Song/CIDSystemInfo<<>>/DW 1000>>]>>>>"
    var text = "BT /F 12 Tf 14 TL 20 800 Td "
    for start in stride(from: 0, to: codes.count, by: 40) {
        text += "<" + codes[start ..< min(codes.count, start + 40)].map { ($0 < 256 ? "0" : "") + String($0 < 16 ? "0" : "") + String($0, radix: 16) }.map { $0.count % 2 == 0 ? $0 : String($0.dropFirst()) }.joined() + "> Tj T*\n"
    }
    return plain(text + "ET", resources: font)
}

private let encodings = ["90ms-RKSJ-H", "EUC-H", "GBK-EUC-H", "GB-EUC-V", "ETen-B5-H", "KSCms-UHC-H", "KSC-EUC-H"]

private let chinese: [UInt8] = {
    var random = Random(3)
    return asian("GBK-EUC-H", (0 ..< 1600).map { _ in (0xB0 + random.below(39)) << 8 | (0xA1 + random.below(94)) })
}()

// These drive the reader to its limits and take the old side up to nine seconds each, half of the time of all random inputs. They are drawn an eighth as often, so that 200,000 inputs fit into the hour that the tool gives a side.
private let slow: Set = [452, 453, 455, 458, 459, 461]
private let samples: [[UInt8]] = CrateSamples.packed.split(separator: "\n").map { line in
    let bytes = decoded(String(line))
    return BoundedInflate.decompress(bytes, in: 0 ..< bytes.count, format: .zlib, maximumOutputSize: 1 << 26)!
}

private let locked = CrateSamples.locked.map(decoded)

/// numbers: page, width, height. Without a size it is the text of the page. A last number above 0 stops the work when it is asked for the so-manieth time. Every call opens the document, as the helper does for one request.
enum Driver: Module {
    struct Page { let count: Int, size: CGSize?, pixels: Data?, text: String?, looks: Int }

    static func page(_ name: String, _ file: [UInt8], _ page: Int = 0, _ width: Int, _ height: Int, stop: Int = 0) -> Input { Input("PDFDocument.pixels: \(name)", [page, width, height, stop], file) }
    static func text(_ name: String, _ file: [UInt8], _ page: Int = 0, stop: Int = 0) -> Input { Input("PDFDocument.text: \(name)", [page, stop], file) }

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
        for (index, file) in samples.enumerated() {
            for (width, height) in [(40, 20), (130, 97)] { put(.ordinary, page("sample \(index) of the crate", file, 0, width, height)) }
            put(.ordinary, text("sample \(index) of the crate", file))
        }
        for (name, file) in predicted + repaired + [("RC4", locked[0]), ("AES", locked[1])] {
            put(.ordinary, page(name, file, 0, 200, 200))
            put(.ordinary, text(name, file))
        }
        for encoding in encodings {
            put(.ordinary, text("\(encoding), one byte", asian(encoding, Array(1 ... 255))))
            for lead in stride(from: 0x80, to: 0x100, by: 4) {
                let codes = (lead ..< lead + 4).flatMap { lead in (0x30 ... 0xFF).map { lead << 8 | $0 } }
                put(.ordinary, text("\(encoding), from \(lead)", asian(encoding, codes)))
            }
            put(.ordinary, page("\(encoding), drawn", asian(encoding, (0xB0 ..< 0xC0).flatMap { lead in (0xA1 ... 0xFE).map { lead << 8 | $0 } }), 0, 300, 420))
        }
        put(.ordinary, page("Chinese in the fonts of the system", chinese, 0, 595, 842))
        put(.ordinary, text("Chinese in the fonts of the system", chinese))
        for (name, file, _) in files {
            for stop in 1 ... 5 {
                put(.extreme, page("\(name), stopped at \(stop)", file, 0, 595, 842, stop: stop))
                put(.extreme, text("\(name), stopped at \(stop)", file, stop: stop))
            }
        }
        for size in [40, 400, invoice.count / 2, invoice.count - 20] { put(.damaged, page("cut off", Array(invoice[..<size]), 0, 226, 320)) }
    }

    static func random(_ random: inout Random) -> Input {
        var file: [UInt8], count = 1
        let kind = random.below(7)
        if kind == 0 {
            var index = random.below(samples.count)
            while slow.contains(index), random.below(8) > 0 { index = random.below(samples.count) }
            file = samples[index]
        } else if kind == 1 {
            file = random.of(predicted.map(\.1) + locked)
        } else if kind == 2 {
            file = asian(random.of(encodings), (0 ..< random.below(60)).map { _ in random.below(3) == 0 ? 1 + random.below(255) : 0x8100 + random.below(0x7E00) })
        } else if kind == 6 {
            file = random.below(3) == 0 ? written(&random) : low(&random)
        } else if kind == 3 {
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
        for _ in 0 ..< random.below(3) * random.below(4) where !file.isEmpty { file[random.below(file.count)] = random.of([0, 32, 40, 47, 57, 60, 62, 91, 255, UInt8(random.below(256))]) }
        let index = random.below(count), stop = random.below(5) == 0 ? 1 + random.below(6) : 0
        return random.below(3) == 0 ? text("random", file, index, stop: stop) : page("random", file, index, 1 + random.below(300), 1 + random.below(300), stop: stop)
    }

    static func large(_ put: (Input) -> Void) {
        for (name, file, index) in [("one page of text", letter, 0), ("40 pages of text, the first", report, 0), ("40 pages of text, page 30", report, 29), ("text in a compact font", compact, 0), ("text in fonts of the system", invoice, 0),
                                    ("Chinese in the fonts of the system", chinese, 0), ("lines and curves", drawing, 0), ("scanned page", scan, 0), ("text and a photo", photo, 0)] {
            for (width, height) in [(226, 320), (1190, 1684)] { put(page("\(name), \(width) x \(height)", file, index, width, height)) }
        }
        for (name, file, index) in [("one page of text", letter, 0), ("40 pages of text, page 30", report, 29), ("text in a compact font", compact, 0), ("text in fonts of the system", invoice, 0), ("Chinese in the fonts of the system", chinese, 0), ("scanned page", scan, 0)] { put(text(name, file, index)) }
    }

    static func prepare(_ input: Input) -> Input {
        PortableFonts.prepare()
        return input
    }

    static func run(_ input: Input) -> Page? {
        let numbers = input.numbers, stop = numbers[numbers.count - 1], isText = numbers.count < 4
        var looks = 0
        func isStopped() -> Bool {
            looks += 1
            return looks == stop
        }
        return withoutActuallyEscaping(isStopped) { isStopped in
            guard let document = PDFDocument(input.bytes, isCancelled: isStopped, fonts: systemFonts) else { return nil }
            let size = document.size(ofPage: numbers[0]), pixels = isText ? nil : document.picture(ofPage: numbers[0], width: numbers[1], height: numbers[2]), text = isText ? document.text(ofPage: numbers[0]) : nil
            return Page(count: document.pageCount, size: size, pixels: pixels, text: text, looks: looks)
        }
    }

    static func digest(_ page: Page, _ digest: inout Digest) {
        digest.add(page.count)
        digest.add(page.looks)
        for value in [page.size?.width, page.size?.height] { digest.add(value.map { Double($0).bitPattern } ?? 1) }
        if let pixels = page.pixels { digest.add(pixels) } else { digest.add(-1) }
        if let text = page.text { digest.add(text) } else { digest.add(-1) }
    }
}
