import Foundation
@testable import Loom3D
import LoomCompiler
@testable import LoomCore
import LoomSIMD

let width = 760, height = 480

func craft(box: Bool, cube: Bool) -> String {
    let normals = ["[0, 0, 0.45]", "[0, 0, -0.45]", "[0.45, 0, 0]", "[-0.45, 0, 0]", "[0, 0.45, 0]", "[0, -0.45, 0]"]
    let lifted = normals.map { $0.replacingOccurrences(of: "0.45", with: "0.55") }
    let turns = ["[0, 0, 0]", "[0, 180, 0]", "[0, 90, 0]", "[0, -90, 0]", "[-90, 0, 0]", "[90, 0, 0]"]
    var faces = ""
    for f in 0..<6 {
        faces += "Panel3D(.texture, width: 0.9, bevel: 0.225, shade: 1) { Rect() }.position(\(normals[f])).rotation(\(turns[f])).material(.pbr(\"#FFFFFF\", roughness: 0.22, metalness: 0.05))\n"
        faces += "Panel3D(.texture, width: 0.846) { Rect() }.position(\(lifted[f])).rotation(\(turns[f])).material(.unlit)\n"
    }
    let inner = box ? "Mesh(.box).size(0.64).material(.pbr(\"#8090a0\", roughness: 0.3, metalness: 0.25))\n" : ""
    let slots = ["[-1.06, 0.44, 0]", "[1.06, 0.44, 0]", "[-1.06, -0.44, 0]", "[1.06, -0.44, 0]"].map {
        "Group { Mesh(.box).size([0.62, 0.62, 0.09]).material(.pbr(\"#8090a0\", roughness: 0.3, metalness: 0.25))\nPanel3D(.texture, width: 0.66) { Rect() }.position([0, 0, 0.0462])\nPanel3D(.texture, width: 0.65) { Rect() }.position([0, 0, 0.12]).material(.unlit) }.position(\($0))"
    }.joined(separator: "\n")
    return """
    state rx = 0.0
    state ry = 0.0
    Scene3D(camera: .perspective(fov: 61.95, position: [0, 0, 4], target: [0, 0, 0]), shadows: false) {
        Light(.ambient, intensity: 0.7)
        Light(.directional, intensity: 0.55, direction: [-0.35, -0.6, -0.7], shadow: false)
        Light(.directional, intensity: 0.3, direction: [0.7, 0.3, -0.4], shadow: false)
        Light(.point, color: "#ffffff", intensity: 0, range: 6).position([0, 0.3, 1.8])
        Light(.point, color: "#FF4A2E", intensity: 0, range: 5).position([0, -0.3, 1.6])
        \(cube ? "Group { \(inner)\(faces) }.rotation([rx, ry, 0])" : "")
        \(slots)
    }.frame(width: \(width), height: \(height))
    """
}

func pond(_ material: String, lamps: Bool) -> String {
    """
    state rx = 0.0
    state ry = 0.0
    Scene3D(camera: .perspective(fov: 35, position: [6, 7, 9], target: [0, 0.5, 0]), background: "#05070b", fog: [8, 30], vignette: 0.45) {
        Light(.ambient, intensity: 0.25)
        Light(.directional, intensity: 0.9, direction: [-0.5, -1, -0.3])
        \(lamps ? "Light(.point, color: \"#ffcc88\", intensity: 2, range: 8).position([1, 1.5, 1])\nLight(.point, color: \"#88ccff\", intensity: 2, range: 8).position([-1, 1.5, 0])" : "")
        Mesh(.plane).size([30, 1, 30]).material(.glyphs("#3a3428", alphabet: "soil", scale: 1.4))
        Mesh(.box).size([3, 2, 1]).position([0, 1, -3]).material(.glyphs("#8c8070", alphabet: "stone"))
        Mesh(.cylinder).size([6, 0.02, 4]).position([0, 0.03, 1]).material(\(material))
        Mesh(.box).size([0.4, 1, 0.4]).position([1.5 + rx / 500, 0.5, 2]).material(.glyphs("#c0b0a0", alphabet: "cloth")).id("hero")
        GlyphGrass(area: [24, 24], density: 10, colors: ["#4a8a5f", "#6fa36a"], holes: [[0, 0, 3]], paths: [[-12, 4, 12, 6, 1.6]])
    }.frame(width: \(width), height: \(height))
    """
}

func picture(round: Bool) -> PanelPicture3D {
    let side = 180
    let texels = (0..<side * side).map { i -> SIMD4<UInt8> in
        let x = i % side, y = i / side, dx = x - 90, dy = y - 90
        if round && dx * dx + dy * dy > 60 * 60 { return .zero }
        return SIMD4(UInt8(x), UInt8(y), round ? 200 : 90, 255)
    }
    return PanelPicture3D(width: side, height: side, extent: CGSize(width: side, height: side), texels: texels)!
}

final class Stage {
    let runtime: LoomRuntime
    let driver = SceneDriver3D(trust: .app)
    let scene: Element
    let limit: Float?
    let opaque = picture(round: false), round = picture(round: true)
    var hidden = 0, turned = 0

    init(_ source: String, hiding limit: Float? = nil) throws {
        self.limit = limit
        runtime = LoomRuntime(document: try LoomCompiler.compile(source), trust: .app)
        _ = runtime.flush()
        var found = runtime.root.kind == .scene3D ? runtime.root : nil
        runtime.root.forEachDescendant { if $0.kind == .scene3D { found = $0 } }
        guard let found else { fatalError("no scene") }
        scene = found
        driver.holdsPanels = true
        driver.glyphProvider = { _, w, h, _ in (0..<w * h).map { ($0 % w + $0 / w) % 3 == 0 ? 255 : 0 } }
    }

    func step(_ index: Int) {
        runtime.set("rx", .double(20 + Double(index) * 7))
        runtime.set("ry", .double(30 + Double(index) * 11))
        _ = runtime.flush()
        scene.frame = CGRect(x: 0, y: 0, width: width, height: height)
        scene.forEachDescendant { if $0.style.panel3d != .null { $0.frame = CGRect(x: 0, y: 0, width: 180, height: 180) } }
        driver.advance(1.0 / 60)
        driver.sync(scene)
        for view in driver.panelViews(backing: 1) {
            guard let node = driver.scene.panelNodes[ObjectIdentifier(view.element)] else { fatalError("no node") }
            let c = node.world.columns, at = F3(c.3.x, c.3.y, c.3.z)
            let facing = (simd_normalize(F3(c.2.x, c.2.y, c.2.z)) * simd_normalize(F3(0, 0, 4) - at)).sum()
            if node.panelWidth > 0.88 {
                turned += facing < 0 ? 1 : 0
                let hides = limit.map { facing < $0 } ?? false
                hidden += hides ? 1 : 0
                driver.show(hides ? nil : opaque, for: view.element)
            } else if node.panelWidth > 0.8 {
                driver.show(facing > 0.18 ? round : nil, for: view.element)
            } else {
                driver.show(node.panelWidth > 0.655 ? opaque : round, for: view.element)
            }
        }
        guard driver.draw(width: width, height: height) else { fatalError("no picture") }
    }
}

let frames = 24

func info() throws -> String {
    let full = try Stage(craft(box: true, cube: true)), bare = try Stage(craft(box: false, cube: true)), none = try Stage(craft(box: true, cube: false))
    let limits: [Float] = [0, -0.2, -0.4, -0.7]
    let cut = try limits.map { try Stage(craft(box: true, cube: true), hiding: $0) }
    var different = [Int](repeating: 0, count: cut.count), inner = 0, area = 0
    func compare(_ a: Stage, _ b: Stage) -> Int {
        let one = a.driver.pixels, two = b.driver.pixels
        var count = 0
        for i in stride(from: 0, to: one.count, by: 4) where one[i..<i + 4] != two[i..<i + 4] { count += 1 }
        return count
    }
    for index in 0..<frames {
        for stage in [full, bare, none] + cut { stage.step(index) }
        for i in cut.indices { different[i] += compare(full, cut[i]) }
        inner += compare(full, bare)
        area += compare(full, none)
    }
    return "info-turned\(full.turned)-" + cut.indices.map { "limit\(limits[$0])hid\(cut[$0].hidden)diff\(different[$0])" }.joined(separator: "-") + "-nobox\(inner)-cubepixels\(area)"
}

func frame(_ name: String, _ source: String, hiding limit: Float? = nil) -> Workload {
    Workload(name, iterations: frames - 1) {
        let stage = try Stage(source, hiding: limit)
        return { index in
            stage.step(index)
            return stage
        }
    } digest: { stage, digest in for byte in stage.driver.pixels { digest.add(byte) } }
}

let arguments = CommandLine.arguments
let told = arguments.count > 2 && arguments[2].hasPrefix("info") ? arguments[2] : arguments.count == 2 ? try info() : "info"
let water = ".water(\"#06121c\", ripples: [\"hero\"])"
try count([
    Workload(told, iterations: 1) { { $0 } } digest: { $1.add($0) },
    frame("craft-full", craft(box: true, cube: true)),
    frame("craft-hide0", craft(box: true, cube: true), hiding: 0),
    frame("craft-hide04", craft(box: true, cube: true), hiding: -0.4),
    frame("craft-nobox", craft(box: false, cube: true)),
    frame("craft-nocube", craft(box: true, cube: false)),
    frame("craft-unlit", craft(box: true, cube: true).replacingOccurrences(of: "metalness: 0.05))", with: "metalness: 0.05)).material(.unlit)")),
    frame("water-docs", pond(water, lamps: false)),
    frame("water-lamps", pond(water, lamps: true)),
    frame("water-dry", pond(".lambert(\"#06121c\")", lamps: false))
])
