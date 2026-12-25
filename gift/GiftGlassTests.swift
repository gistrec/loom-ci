@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import Foundation
import LoomCompiler
import LoomCore
import XCTest

final class GiftGlassTests: XCTestCase {
    private func measure(_ shaders: DocumentShaders, _ report: inout [String]) throws {
        let time = SIMD4<Float>(12.3, 11.07, 1.05, 0), tint = SIMD4<Float>(0.3, 0.62, 0.95, 1), glow = SIMD4<Float>(0.25, 0, 0, 0)
        for (name, side) in [("giftDropBody", 96), ("giftDropFront", 64), ("giftRim", 134)] {
            let shader = try XCTUnwrap(shaders[name], name)
            for scale in [1, 2] {
                let n = side * scale, half = Float(side) / 2
                let center = SIMD4<Float>(half, half, 24, 0)
                let arguments = name == "giftRim" ? (0..<8).map { $0 < 6 ? SIMD4<Float>(cos(Float($0)), sin(Float($0)), 0.7, 4_000_000) : .zero } : [center, time, .zero, tint, glow, .zero, .zero, .zero]
                let blank = ShaderPicture(bgra: [UInt8](repeating: 0, count: n * n * 4), width: n)
                let start = ProcessInfo.processInfo.systemUptime
                for _ in 0..<100 { _ = try XCTUnwrap(shader.picture(width: n, height: n, size: CGSize(width: side, height: side), arguments: arguments, time: 0, over: name == "giftRim" ? nil : blank)) }
                report.append(String(format: "%@ scale %d: %.2f ms, %.0f units a pixel", name, scale, (ProcessInfo.processInfo.systemUptime - start) * 10, shader.cost))
            }
        }
    }

    private func symbol(_ folder: URL, for images: Images) throws {
        let id = loom_image_create(), rgba = [UInt8](try Data(contentsOf: folder.appendingPathComponent("symbol.rgba")))
        XCTAssertTrue(loom_image_show(id, 118, 64, rgba, rgba.count))
        images.host = { name, _ in name == "symbol" ? HostPicture(id: id) : nil }
    }

    private func save(_ folder: URL) throws {
        for (name, size, scale) in [("day", CGSize(width: 400, height: 320), 2), ("night", CGSize(width: 400, height: 320), 2)] + ["black", "white"].flatMap({ ground in [1, 2].map { ("\(ground)-\($0)", CGSize(width: 640, height: 900), $0) } }) {
            let file = folder.appendingPathComponent("\(name).loom")
            let screen = try Screen(document: LoomCompiler.compile(String(contentsOf: file, encoding: .utf8), trust: .app), title: "", size: size, state: [:])
            try symbol(folder, for: screen.images)
            XCTAssertTrue(try Desktop.run(screen, Options([file.path, "--wait", "0.5", "--shot", folder.appendingPathComponent("\(name).png").path, "--scale", "\(scale)"])))
        }
    }

    func testPictures() throws {
        try save(URL(fileURLWithPath: XCTUnwrap(ProcessInfo.processInfo.environment["GIFT_CASES"])))
    }

    func testGiftGlass() throws {
        let folder = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["GIFT_CASES"]))
        var report: [String] = []
        for name in ["plain", "moving", "moving-body-half", "moving-body-third"] {
            let source = try String(contentsOf: folder.appendingPathComponent("\(name).loom"), encoding: .utf8)
            let document = try LoomCompiler.compile(source, trust: .app)
            if name == "plain" {
                let shaders = DocumentShaders(document)
                try measure(shaders, &report)
            }
            let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Night"), images: images)
            try symbol(folder, for: images)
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
