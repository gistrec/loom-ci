@testable import LoomRenderer
import CLoomHost
import Foundation
import LoomCompiler
import LoomCore
import XCTest

final class GiftGlassTests: XCTestCase {
    private struct Drop: Decodable {
        let name: String, side: Int, scale: Int, parameters: [Float], stars: [Float]

        var arguments: [SIMD4<Float>] {
            let p = parameters
            func four(_ i: Int) -> SIMD4<Float> { SIMD4(p[i], p[i + 1], p[i + 2], p[i + 3]) }
            return [SIMD4(p[0], p[1], p[2], Float(stars.count / 8)), four(4), four(8), four(12), SIMD4(p[16], 0, 0, 0), .zero, .zero, .zero]
        }
    }

    private struct Rim: Decodable { let name: String, side: Int, scale: Int, arguments: [[Float]] }
    private struct Cases: Decodable { let alphas: [Int], drops: [Drop], rims: [Rim], frames: [String: [Drop]] }

    private func texture(_ stars: [Float]) -> UInt32 {
        let whole = stars + Array(repeating: 0, count: 128 - stars.count)
        return loom_texture_load(8, 16, [], 0, whole, whole.count, false)
    }

    func testGiftGlass() throws {
        let folder = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["GIFT_CASES"]))
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: folder.appendingPathComponent("cases.json")))
        let source = try String(contentsOf: folder.appendingPathComponent("shaders.loom"), encoding: .utf8)
        let shaders = DocumentShaders(try LoomCompiler.compile(source + "\nSpacer()", trust: .app))
        let pixels = cases.alphas.flatMap { Array(repeating: UInt8($0), count: 4) }
        let atlas = loom_texture_load(64, 64, pixels, pixels.count, [], 0, true)
        func inputs(_ stars: UInt32) -> [BoundInput] { [BoundInput(texture: stars, wrap: 0, linear: false), BoundInput(texture: atlas, wrap: 0, linear: true)] }
        let body = try XCTUnwrap(shaders["giftDropBody"]), front = try XCTUnwrap(shaders["giftDropFront"]), rim = try XCTUnwrap(shaders["giftRim"])
        var report: [String] = ["cost per pixel: body \(body.cost), front \(front.cost), rim \(rim.cost)"]
        for drop in cases.drops {
            let stars = texture(drop.stars), n = drop.side * drop.scale, size = CGSize(width: drop.side, height: drop.side)
            for (name, shader) in [("body", body), ("front", front)] {
                let made = try XCTUnwrap(shader.picture(width: n, height: n, size: size, arguments: drop.arguments, time: 0, inputs: inputs(stars)), drop.name + " " + name)
                try Data(made.bgra).write(to: folder.appendingPathComponent("\(drop.name)-\(name).bgra"))
                report.append("\(drop.name) \(name) \(n) px, units \(shader.cost * Double(n * n)), done \(shader.workDone)")
            }
            loom_texture_close(stars)
        }
        for one in cases.rims {
            let n = one.side * one.scale, arguments = one.arguments.map { SIMD4($0[0], $0[1], $0[2], $0[3]) } + Array(repeating: .zero, count: 8 - one.arguments.count)
            let made = try XCTUnwrap(rim.picture(width: n, height: n, size: CGSize(width: one.side, height: one.side), arguments: arguments, time: 0))
            try Data(made.bgra).write(to: folder.appendingPathComponent("\(one.name).bgra"))
        }
        for (scale, drops) in cases.frames.sorted(by: { $0.key < $1.key }) {
            var spent = [0.0, 0, 0, 0]
            let rounds = 60
            func timed(_ slot: Int, _ work: () throws -> Void) rethrows {
                let start = ProcessInfo.processInfo.systemUptime
                try work()
                spent[slot] += ProcessInfo.processInfo.systemUptime - start
            }
            for round in 0..<rounds {
                for drop in drops {
                    var arguments = drop.arguments
                    arguments[1].x += Float(round) / 60
                    arguments[1].y += Float(round) / 60 * 0.9
                    let n = drop.side * drop.scale, size = CGSize(width: drop.side, height: drop.side)
                    var stars: UInt32 = 0
                    timed(3) { stars = texture(drop.stars) }
                    try timed(0) { _ = try XCTUnwrap(body.picture(width: n, height: n, size: size, arguments: arguments, time: 0, inputs: inputs(stars))) }
                    try timed(1) { _ = try XCTUnwrap(front.picture(width: n, height: n, size: size, arguments: arguments, time: 0, inputs: inputs(stars))) }
                    loom_texture_close(stars)
                }
                let one = try XCTUnwrap(cases.rims.first), n = 134 * (Int(scale) ?? 1)
                let lights = (0..<6).map { SIMD4(one.arguments[$0 % 3][0], one.arguments[$0 % 3][1], one.arguments[$0 % 3][2], one.arguments[$0 % 3][3]) } + [.zero, .zero]
                try timed(2) { _ = try XCTUnwrap(rim.picture(width: n, height: n, size: CGSize(width: 134, height: 134), arguments: lights, time: 0)) }
            }
            let ms = spent.map { String(format: "%.2f", $0 * 1000 / Double(rounds)) }
            report.append("scale \(scale), six drops, ms per frame: bodies \(ms[0]), fronts \(ms[1]), rim \(ms[2]), star textures \(ms[3])")
        }
        report.append("processors \(ProcessInfo.processInfo.activeProcessorCount)")
        try report.joined(separator: "\n").write(to: folder.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        print(report.joined(separator: "\n"))
    }
}
