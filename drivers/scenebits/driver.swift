import Foundation
@testable import Loom3D
import LoomCompiler
import LoomCore

struct Dice {
    var state: UInt64
    mutating func roll(_ sides: Int) -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int((state >> 33) % UInt64(sides))
    }
}

struct Item {
    var id: Int, kind: Int, parent: Int, place: [Int], turn: Int, size: Int, speed: Int, visible = true

    init(id: Int, _ dice: inout Dice) {
        self.id = id
        kind = dice.roll(10)
        parent = dice.roll(3)
        place = (0..<3).map { _ in dice.roll(9) - 4 }
        turn = dice.roll(3) * dice.roll(360)
        size = 1 + dice.roll(4)
        speed = dice.roll(3)
    }

    var value: Value {
        .record([
            "id": .int(id), "kind": .int(kind), "parent": .int(parent), "place": .list(place.map { .double(Double($0) / 3) }),
            "turn": .int(turn), "size": .double(Double(size) / 3), "speed": .int(speed), "visible": .bool(visible)
        ])
    }
}

let mixed = """
state items = []
state lift = 0
state linked = false
Scene3D(camera: .perspective(position: [0, 8, 12], target: [0, 0, 0])) {
    Terrain(size: [8, 8], height: .flat(0)).position([0, lift - 20, 0]).id("land")
    Mesh(.sphere).position([lift - 2, 0, 0]).id("hero")
    if linked { Mesh(.box).position([0, 1, 0]).attach(to: "hero").id("tail") }
    for g in range(3) key g {
        Group {
            for n in filter(items, n => n.parent == g) key n.id {
                if n.kind == 0 { Mesh(.box).position(n.place).rotation([0, n.turn, 0]).size(n.size).visible(n.visible) }
                if n.kind == 1 { Mesh(.box).position(n.place).rotation([n.turn, 0, 0]).scale(n.size).visible(n.visible).animation(0.1) }
                if n.kind == 2 { Mesh(.sphere).position(n.place).size(n.size).move([n.speed, 0, 0], wrap: [-3, 3]).visible(n.visible) }
                if n.kind == 3 { Mesh(.box).position(n.place).spin([0, n.speed * 90, 0]).visible(n.visible) }
                if n.kind == 4 { Mesh(.box).position(n.place).sway(wind: false, push: ["hero"], radius: 1.5).visible(n.visible) }
                if n.kind == 5 { Mesh(.box).position(n.place).size(n.size).body3d(.dynamic).visible(n.visible) }
                if n.kind == 6 { Mesh(.box).position(n.place).rotation([0, n.turn, 0]).size(n.size).body3d(.static).visible(n.visible) }
                if n.kind == 7 {
                    Group {
                        Mesh(.cylinder).position([0, n.size, 0])
                        Group { Mesh(.sphere).position([n.turn / 90, 0, 0]) }.scale(n.size)
                    }.position(n.place).visible(n.visible)
                }
                if n.kind == 8 { Model("rig.glb") { Mesh(.box).size(n.size).attach("head") }.play("walk").position(n.place).visible(n.visible) }
                if n.kind == 9 { Mesh(.box).position(n.place).size(n.size).body3d(.kinematic).visible(n.visible).animation(0.2) }
            }
        }.position([g * 3, g == 1 ? lift : 0, 0]).rotation([0, g * 30, 0]).visible(g != 2 || lift < 4)
    }
}.frame(height: 300)
"""

final class Measurer: TextMeasurer {
    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: min(maxWidth, 80), height: 16) }
    func imageSize(_ element: Element) -> CGSize { .zero }
    func mediaSize(_ element: Element, offered: CGSize) -> CGSize? { nil }
    func firstBaseline(_ element: Element) -> CGFloat? { nil }
    func fieldBaseline(_ element: Element, height: CGFloat) -> CGFloat? { nil }
}

final class Stage {
    let runtime: LoomRuntime
    private(set) var driver: SceneDriver3D!
    private var container: Element?
    private let layout = LayoutEngine(measurer: Measurer())
    var frame = 0

    init(_ source: String, live: Bool) throws {
        let document = try LoomCompiler.compile(source)
        runtime = LoomRuntime(document: document, trust: .app)
        let handlers = live ? Set(document.handlers.map(\.name)) : []
        driver = SceneDriver3D(trust: .app, handlers: handlers) { [unowned runtime] name, args in _ = runtime.handle(name, args) }
        let rig = try Model3DAsset(id: "rig.glb", payload: DemoRig3D.payload())
        driver.scene.modelResolver = { _, _ in rig }
        runtime.libraries = SceneDriver3D.installingPhysics(in: .standard, for: document, scenes: { [unowned self] in [self.driver] }, redraw: {})
        sync()
        driver.finishTerrain(within: 60)
        guard container != nil, !driver.scene.hasTerrainWork else { fatalError("no scene") }
    }

    func sync() {
        _ = runtime.flush()
        if container == nil {
            if runtime.root.kind == .scene3D { container = runtime.root }
            runtime.root.forEachDescendant { if self.container == nil, $0.kind == .scene3D { self.container = $0 } }
            layout.layout(runtime.root, in: CGSize(width: 800, height: 800))
        }
        if let container { driver.sync(container) }
    }

    func add(to digest: inout Digest) {
        let scene = driver.scene
        digest.add(scene.nodes.count)
        digest.add(scene.moving)
        digest.add(scene.tweening)
        for n in scene.nodes {
            for m in [n.world, n.instance, n.localMatrix] {
                for c in [m.columns.0, m.columns.1, m.columns.2, m.columns.3] { for i in 0..<4 { digest.add(UInt64(c[i].bitPattern)) } }
            }
            for p in [n.lo, n.hi, n.shownPos, n.shownRot, n.shownScl] { for i in 0..<3 { digest.add(UInt64(p[i].bitPattern)) } }
            digest.add(n.hasBounds)
            digest.add(n.shown)
        }
    }
}

func file(_ name: String) throws -> String { try String(contentsOf: URL(fileURLWithPath: name), encoding: .utf8) }

func demo(_ name: String, _ path: String, keys: Bool) -> Workload {
    Workload(name, iterations: 600) {
        let stage = try Stage(try file(path), live: true)
        let codes = ["up", "up", "left", "up", "right", "up", "down", "up"]
        return { _ in
            if keys, stage.frame % 20 == 0 {
                let dead = stage.runtime.value(of: "dead") == .bool(true)
                _ = stage.runtime.handle("key", [.string(dead ? "space" : codes[stage.frame / 20 % codes.count])])
                stage.sync()
            }
            stage.frame += 1
            stage.driver.advance(1.0 / 60)
            stage.sync()
            return stage
        }
    } digest: { $0.add(to: &$1) }
}

final class Play {
    let stage: Stage
    var dice: Dice, items: [Item] = [], next = 14, lift = 0, linked = false

    init(seed: Int) throws {
        stage = try Stage(mixed, live: false)
        dice = Dice(state: UInt64(seed))
        for id in 0..<next { items.append(Item(id: id, &dice)) }
        show()
    }

    func show() {
        stage.runtime.set("lift", .int(lift))
        stage.runtime.set("linked", .bool(linked))
        stage.runtime.set("items", .list(items.map(\.value)))
        stage.sync()
    }

    func change() {
        let at = dice.roll(items.count)
        var reset = false
        switch dice.roll(12) {
        case 0:
            items.append(Item(id: next, &dice))
            next += 1
        case 1 where items.count > 6: items.remove(at: at)
        case 2: items[at].parent = dice.roll(3)
        case 3: items[at].visible.toggle()
        case 4: lift = dice.roll(6)
        case 5: linked.toggle()
        case 6: reset = true
        case 7: items[at].size = 1 + dice.roll(4)
        case 8: items[at].place[dice.roll(3)] = dice.roll(9) - 4
        case 9: items[at].speed = dice.roll(3)
        case 10: items[at].turn = dice.roll(3) * dice.roll(360)
        default: items.swapAt(at, dice.roll(items.count))
        }
        show()
        if reset { stage.driver.physics?.reset(stage.driver.scene) }
    }
}

let plays = (1...12).map { seed in
    Workload("random-\(seed)", iterations: 3000) {
        let play = try Play(seed: seed * 7919)
        return { index in
            if index % 5 == 0 { play.change() }
            play.stage.driver.advance(1.0 / 30)
            return play.stage
        }
    } digest: { $0.add(to: &$1) }
}

func hiddenChild(_ name: String, returning: String) -> Workload {
    Workload(name, iterations: 200) {
        let stage = try Stage("""
        state x = 0
        state away = false
        Scene3D(camera: .perspective(position: [0, 8, 12], target: [0, 0, 0])) {
            Group { Mesh(.box).hidden(away).id("wheel") }.position([x, 0, 0]).id("cart")
            \(returning)
        }.frame(height: 300)
        """, live: false)
        return { index in
            if index % 12 == 3 { stage.runtime.set("away", .bool(true)); stage.sync() }
            if index % 12 == 6 { stage.runtime.set("x", .int(index % 7)); stage.sync() }
            if index % 12 == 9 { stage.runtime.set("away", .bool(false)); stage.sync() }
            stage.driver.advance(1.0 / 60)
            return stage
        }
    } digest: { $0.add(to: &$1) }
}

try count([
    demo("mossling-played", "mossling.loom", keys: true), demo("farm", "ascii-farm.loom", keys: false),
    hiddenChild("hidden-child", returning: ""), hiddenChild("hidden-child-with-change", returning: "if !away { Light(.ambient) }")
] + plays)
