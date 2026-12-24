import Foundation
@testable import PlatformServices

struct Formula: Decodable {
    struct Mark: Decodable {
        var glyphs: [UInt16]?
        var offsets: [[Double]]?
        var text: String?
        var size: Double?
        var stretch: Double?
        var at: [Double]?
        var origin: [Double]?
        var from: [Double]?
        var to: [Double]?
        var thickness: Double?
        var round: Bool?

        var mark: PlatformFormulaMark {
            if let glyphs {
                return .glyphs(glyphs, offsets: offsets!.map(point), size: CGFloat(size!), stretch: CGFloat(stretch!), at: point(at!))
            }
            if let text { return .text(text, size: CGFloat(size!), at: point(at!), origin: point(origin!)) }
            return .line(from: point(from!), to: point(to!), thickness: CGFloat(thickness!), round: round!)
        }
    }

    var width: Double
    var height: Double
    var marks: [Mark]
}

func point(_ pair: [Double]) -> CGPoint { CGPoint(x: pair[0], y: pair[1]) }

let black = PlatformColor(red: 0, green: 0, blue: 0)
let fontBytes = [UInt8](try! Data(contentsOf: URL(fileURLWithPath: "latinmodern-math.otf")))
let font = OpenTypeFormulaFont(fontBytes)!
let formulas = try! JSONDecoder().decode([String: [Formula]].self, from: Data(contentsOf: URL(fileURLWithPath: "formulas.json")))

func add(_ image: PlatformImage?, _ digest: inout Digest) {
    guard let image, let pixels = image.pixels else { return digest.add("nil") }
    digest.add(image.width)
    digest.add(image.height)
    digest.add(Double(image.scale))
    digest.add(String(reflecting: pixels.colorSpace))
    for byte in pixels.premultipliedRGBA { digest.add(byte) }
}

func page(_ name: String, _ drawings: @escaping () -> [PlatformFormulaDrawing]) -> Workload {
    Workload(name, iterations: 5) {
        let drawings = drawings()
        return { _ in drawings.map { $0.raster(scale: 2, color: black)! } }
    } digest: { images, digest in
        for image in images { add(image, &digest) }
    }
}

func page(_ name: String) -> Workload {
    page(name) {
        formulas[name]!.map { PlatformFormulaDrawing(font: font, size: CGSize(width: $0.width, height: $0.height), marks: $0.marks.map(\.mark)) }
    }
}

enum Damaged {
    static let fonts: [OpenTypeFormulaFont] = {
        var random = Seeded(state: 5), fonts: [OpenTypeFormulaFont] = []
        let entry = fontBytes.indices.first { fontBytes[$0..<$0 + 4].elementsEqual("CFF ".utf8) }! + 8
        func number(_ at: Int) -> Int { fontBytes[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
        let start = number(entry), length = number(entry + 4)
        while fonts.count < 12 {
            var bytes = fontBytes
            for _ in 0..<12 { bytes[Int.random(in: start + length / 4..<start + length, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            if let font = OpenTypeFormulaFont(bytes) { fonts.append(font) }
        }
        return fonts
    }()
}

struct RandomDrawing {
    var face: Int
    var size: CGSize
    var scale: CGFloat
    var color: [CGFloat]
    var marks: [PlatformFormulaMark]
}

func draw(_ input: RandomDrawing) -> PlatformImage? {
    let face = input.face == 0 ? font : Damaged.fonts[input.face - 1]
    let drawing = PlatformFormulaDrawing(font: face, size: input.size, marks: input.marks)
    return drawing.raster(scale: input.scale, color: PlatformColor(space: .sRGB, components: input.color))
}

func number(_ range: ClosedRange<CGFloat>, _ random: inout Seeded) -> CGFloat {
    let value = CGFloat.random(in: range, using: &random)
    switch Int.random(in: 0..<4, using: &random) {
    case 0: return value.rounded()
    case 1: return (value * 8).rounded() / 8
    default: return value
    }
}

func randomPoint(_ size: CGSize, _ random: inout Seeded) -> CGPoint {
    CGPoint(x: number(-10...(size.width + 10), &random), y: number(-10...(size.height + 10), &random))
}

func randomMark(_ size: CGSize, _ random: inout Seeded) -> PlatformFormulaMark {
    let em = Int.random(in: 0..<40, using: &random) == 0 ? number(60...3000, &random) : number(1...60, &random)
    switch Int.random(in: 0..<10, using: &random) {
    case 0..<5:
        var glyphs = (0..<Int.random(in: 1...4, using: &random)).map { _ in UInt16.random(in: 0..<3515, using: &random) }
        if Bool.random(using: &random) { glyphs += glyphs }
        let offsets = glyphs.map { _ in randomPoint(size, &random) }
        let stretch = Bool.random(using: &random) ? CGFloat(1) : number(0.1...3, &random) + 0.05
        return .glyphs(glyphs, offsets: offsets, size: em, stretch: stretch, at: CGPoint(x: 0, y: number(-5...5, &random)))
    case 5..<7:
        let letters = Array("abcxyz0123456789+-=()AΣπё ")
        let text = String((0..<Int.random(in: 0...8, using: &random)).map { _ in letters.randomElement(using: &random)! })
        return .text(text, size: em, at: randomPoint(size, &random), origin: CGPoint(x: number(-5...5, &random), y: 0))
    default:
        let from = randomPoint(size, &random), to = Int.random(in: 0..<6, using: &random) == 0 ? from : randomPoint(size, &random)
        return .line(from: from, to: to, thickness: number(0...8, &random), round: Bool.random(using: &random))
    }
}

func damagedMark(_ size: CGSize, _ random: inout Seeded) -> PlatformFormulaMark {
    let bad = [CGFloat.nan, .infinity, -.infinity, 1e300].randomElement(using: &random)!, good = randomPoint(size, &random)
    switch Int.random(in: 0..<6, using: &random) {
    case 0: return .line(from: good, to: CGPoint(x: bad, y: 1), thickness: 1, round: false)
    case 1: return .line(from: good, to: good, thickness: -1, round: true)
    case 2: return .glyphs([.random(in: 3515 ... .max, using: &random)], offsets: [good], size: 16, stretch: 1, at: good)
    case 3: return .glyphs([1, 2], offsets: [good], size: 16, stretch: 1, at: good)
    case 4: return .text("x", size: bad, at: good, origin: good)
    default: return .glyphs([72], offsets: [good], size: 16, stretch: [bad, 0, -1].randomElement(using: &random)!, at: good)
    }
}

func add(_ point: CGPoint, _ digest: inout Digest) {
    digest.add(Double(point.x))
    digest.add(Double(point.y))
}

func add(_ mark: PlatformFormulaMark, _ digest: inout Digest) {
    switch mark {
    case let .glyphs(glyphs, offsets, size, stretch, at):
        digest.add("glyphs")
        digest.add(glyphs.count)
        for glyph in glyphs { digest.add(Int(glyph)) }
        digest.add(offsets.count)
        for offset in offsets { add(offset, &digest) }
        digest.add(Double(size))
        digest.add(Double(stretch))
        add(at, &digest)
    case let .text(text, size, at, origin):
        digest.add("text")
        digest.add(text)
        digest.add(Double(size))
        add(at, &digest)
        add(origin, &digest)
    case let .line(from, to, thickness, round):
        digest.add("line")
        add(from, &digest)
        add(to, &digest)
        digest.add(Double(thickness))
        digest.add(round)
    }
}

try compare([
    page("inline"),
    page("block"),
    page("matrix"),
    page("wide"),
    page("tiny"),
    page("rules") {
        [40, 200, 700].map { (width: CGFloat) in
            let marks = (1...3).map { PlatformFormulaMark.line(from: CGPoint(x: 0, y: CGFloat($0) * 12), to: CGPoint(x: width, y: CGFloat($0) * 12), thickness: 0.8, round: false) }
            return PlatformFormulaDrawing(font: font, size: CGSize(width: width, height: 48), marks: marks)
        }
    },
    page("empty") { [PlatformFormulaDrawing(font: font, size: CGSize(width: 1, height: 1), marks: [])] },
], random: RandomInputs { random in
    let size = CGSize(width: number(1...120, &random), height: number(1...60, &random))
    let damage = Int.random(in: 0..<8, using: &random)
    var marks = (0..<Int.random(in: 1...6, using: &random)).map { _ in randomMark(size, &random) }
    if damage == 0 { marks.insert(damagedMark(size, &random), at: Int.random(in: 0...marks.count, using: &random)) }
    let face = damage == 1 ? Int.random(in: 1...12, using: &random) : 0
    let scales: [CGFloat] = [1, 2, 2, 3, 0.7]
    let color = (0..<4).map { _ in CGFloat.random(in: 0...1, using: &random) }
    let drawing = RandomDrawing(face: face, size: size, scale: scales.randomElement(using: &random)!, color: color, marks: marks)
    return (drawing, damage < 2)
} describe: { input, digest in
    digest.add(input.face)
    digest.add(Double(input.size.width))
    digest.add(Double(input.size.height))
    digest.add(Double(input.scale))
    for part in input.color { digest.add(Double(part)) }
    digest.add(input.marks.count)
    for mark in input.marks { add(mark, &digest) }
} run: { draw($0) } digest: { add($0, &$1) })
