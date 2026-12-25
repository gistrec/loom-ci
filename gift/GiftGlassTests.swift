@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import Foundation
import LoomCompiler
import LoomCore
import XCTest

final class GiftGlassTests: XCTestCase {
    func testGiftGlass() throws {
        let folder = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["GIFT_CASES"]))
        var report: [String] = []
        for name in ["plain", "moving"] {
            let source = try String(contentsOf: folder.appendingPathComponent("\(name).loom"), encoding: .utf8)
            let document = try LoomCompiler.compile(source, trust: .app)
            if name == "plain" {
                let shaders = DocumentShaders(document)
                for shader in ["giftDropBody", "giftDropFront", "giftRim"] { report.append("\(shader): \(try XCTUnwrap(shaders[shader], shader).cost) units a pixel") }
            }
            let images = try Images(icons: nil, media: folder.appendingPathComponent("media.json")), type = Typesetter(palette: try Palette(file: nil, name: "Night"), images: images)
            for scale in [1.0, 2.0] {
                let session = LoomLayoutSession(document: document, measurer: type)
                let painter = Painter(type: type, images: images, document: document), size = CGSize(width: 400, height: 320)
                var canvas = Canvas()
                canvas.scale = scale
                var times: [Double] = []
                for frame in 0..<120 {
                    session.runtime.set("t", .double(Double(frame) / 60))
                    painter.time = Double(frame) / 60
                    let start = ProcessInfo.processInfo.systemUptime
                    _ = painter.paint(session.layout(in: size), size: size, background: .clear, on: canvas)
                    times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                }
                let rest = times.dropFirst(20).sorted()
                report.append(String(format: "%@ scale %.0f, ms per frame: median %.2f, 95 %% %.2f, computed %d", name, scale, rest[rest.count / 2], rest[rest.count * 95 / 100], painter.portableFills.computed))
            }
        }
        report.append("processors \(ProcessInfo.processInfo.activeProcessorCount)")
        print(report.joined(separator: "\n"))
        try report.joined(separator: "\n").write(to: folder.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
    }
}
