import Foundation
#if canImport(Glibc)
import Glibc
#endif
import LoomCompiler
@testable import LoomCore

let functions = """
let radii = [1.7, 2.3, 1.9, 3.8, 2.1, 1.8, 2.6, 3.4, 2.0, 2.4, 1.6, 3.0]
func glyphNamed(i, g) = radii[(i * 7 + g * 5) % 12]
func hwGlyphR(i, g) = [1.7, 2.3, 1.9, 3.8, 2.1, 1.8, 2.6, 3.4, 2.0, 2.4, 1.6, 3.0][(i * 7 + g * 5) % 12]
func hwGlyphGap(i, g) = g > 1 && (i * 5 + g * 7) % 8 == 0
func hwHandCmd(i, k) = k == 0 || hwGlyphGap(i, floor(k / 12)) || hwGlyphGap(i, floor((k - 1) / 12)) && k % 12 == 0 ? "M" : "L"
func hwFixed(x) {
    let tenths = round(x * 10)
    return str(floor(tenths / 10)) + "." + str(tenths % 10)
}
func hwPoint(i, k) {
    let r = hwGlyphR(i, floor(k / 12))
    let bend = r * (1 - cos(k * 0.5236))
    return hwHandCmd(i, k) + hwFixed(k * 0.6 + r * sin(k * 0.5236) + 2 + bend * 0.32) + " " + hwFixed(10 - bend * 0.95)
}
func namedPoint(i, k) {
    let r = glyphNamed(i, floor(k / 12))
    let bend = r * (1 - cos(k * 0.5236))
    return hwHandCmd(i, k) + hwFixed(k * 0.6 + r * sin(k * 0.5236) + 2 + bend * 0.32) + " " + hwFixed(10 - bend * 0.95)
}
func numbers(i, k) {
    let r = hwGlyphR(i, floor(k / 12))
    let bend = r * (1 - cos(k * 0.5236))
    return k * 0.6 + r * sin(k * 0.5236) + 2 + bend * 0.32 + 10 - bend * 0.95
}
func plain(i, k) {
    let r = i + 1.7
    let bend = r * (1 - cos(k * 0.5236))
    return k * 0.6 + r * sin(k * 0.5236) + 2 + bend * 0.32 + 10 - bend * 0.95
}
"""

let expressions: [(String, String)] = [
    ("whole", "join(map(range(300), k => hwPoint(i, k)), \" \")"),
    ("whole-named-list", "join(map(range(300), k => namedPoint(i, k)), \" \")"),
    ("constant-text", "join(map(range(300), k => \"L12.3 4.5\"), \" \") + str(i)"),
    ("numbers", "str(sum(map(range(300), k => numbers(i, k))))"),
    ("numbers-without-list", "str(sum(map(range(300), k => plain(i, k))))"),
    ("list-literal", "str(sum(map(range(300), k => hwGlyphR(i, floor(k / 12)))))"),
    ("list-named", "str(sum(map(range(300), k => glyphNamed(i, floor(k / 12)))))"),
    ("command", "join(map(range(300), k => hwHandCmd(i, k)), \"\")"),
    ("fixed-by-hand", "join(map(range(300), k => hwFixed(k * 0.6 + i)), \" \")"),
    ("fixed-builtin", "join(map(range(300), k => fixed(k * 0.6 + i, 1)), \" \")"),
    ("text-of-number", "join(map(range(300), k => str(k + i)), \" \")"),
    ("concat", "join(map(range(300), k => str(k + i) + \" \" + str(k)), \" \")"),
]

final class Flat: TextMeasurer {
    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: 10, height: 10) }
    func imageSize(_ element: Element) -> CGSize { CGSize(width: 10, height: 10) }
}

let hashing = CommandLine.arguments.count > 1 && CommandLine.arguments[1] == "hash"

func listing(_ name: String, _ document: Document) {
    var text = ""
    for index in document.exprs.indices {
        guard let kernel = Kernel.build(index, document.exprs) else { continue }
        guard kernel.code.contains(where: { $0.op == .loopNext }) else { continue }
        text += "expression \(index): \(kernel.code.count) steps, \(kernel.values) values, \(kernel.sInit.count) numbers, constants \(kernel.consts)\n"
        for (at, step) in kernel.code.enumerated() { text += "\(at)\t\(step.op)\td\(step.d) a\(step.a) b\(step.b) c\(step.c) e\(step.e)\n" }
        text += "operands \(kernel.operands)\n"
    }
    try? text.write(toFile: "../../out/kernel-\(name).txt", atomically: true, encoding: .utf8)
}

try count(expressions.map { name, expression in
    Workload(name, iterations: 12) {
        let document = try LoomCompiler.compile("state i = 0\n\(functions)\nText(\(expression))\n")
        if hashing { listing(name, document) }
        let session = LoomLayoutSession(document: document, measurer: Flat(), trust: .app)
        func run(_ index: Int) -> String {
            session.runtime.set("i", .int(index % 6))
            let root = session.layout(in: CGSize(width: 300, height: 300))
            return root.style.text + root.children.map(\.style.text).joined()
        }
        for index in 0..<60 { _ = run(index) }
        guard run(1) != run(2), run(1).count > 3 else { fatalError("\(name) does not change") }
        return run
    } digest: { $1.add($0) }
})
