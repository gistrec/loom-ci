import Foundation
import LoomCompiler
import LoomCore
import LoomGame
import LoomSIMD
import LoomUI
@testable import Loom2D

final class Measurer: TextMeasurer {
    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: 8 * CGFloat(element.style.text.count), height: 16) }
    func imageSize(_ element: Element) -> CGSize { .zero }
}

final class Host: LoomRuntimeDelegate, LoomPhysicsHost {
    let session: LoomLayoutSession
    let trust = LoomTrust.app
    let effectBudget: LoomEffectBudget? = nil
    let handles: Bool
    private(set) lazy var physicsSimulation: LoomPhysicsSimulation? = LoomPhysicsSimulation(host: self, document: runtime.document, pointerTime: { 0 })
    var runtime: LoomRuntime { session.runtime }
    var physics: LoomPhysicsSimulation { physicsSimulation! }

    init(_ source: String, handles: Bool) throws {
        Loom2D.registerFunctions()
        self.handles = handles
        session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: Measurer(), libraries: .standard, trust: .app)
        runtime.delegate = self
        physics.uptimeNanoseconds = { 0 }
        runtime.activateSources()
        update()
        guard physics.container != nil else { fatalError("no physics") }
    }

    func update() {
        _ = session.layout(in: CGSize(width: 800, height: 600))
        physics.sync()
    }

    func element(withId id: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    func handlePhysics(_ name: String, _ arguments: [Value]) { if handles { _ = runtime.handle(name, arguments) } }
    func physicsPoint(_ point: CGPoint, in container: Element) -> CGPoint? { point }
    func interactiveElement(at point: CGPoint) -> Element? { nil }
    func updateNow() { update() }
    func loomFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void {
        {}
    }
    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {}
    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}
}

func add(_ v: Float, _ digest: inout Digest) { digest.add(UInt64(v.bitPattern)) }
func add(_ v: V2, _ digest: inout Digest) { add(v.x, &digest); add(v.y, &digest) }

func add(_ world: P2World, _ digest: inout Digest) {
    for body in 0..<Int32(world.sims.count) where world.isValid(body) {
        add(world.position(body), &digest)
        add(world.linearVelocity(body), &digest)
        add(world.angle(body), &digest)
        digest.add(world.isAwake(body))
    }
}

func add(_ state: LoomPlatformerState, _ digest: inout Digest) {
    add(state.position, &digest)
    add(state.velocity, &digest)
    add(state.groundNormal, &digest)
    digest.add(Int(state.groundBody))
    digest.add(state.grounded)
    add(state.wall, &digest)
    digest.add(state.mode.name)
}

func file(_ name: String) throws -> String { try String(contentsOf: URL(fileURLWithPath: name), encoding: .utf8) }

func game(_ name: String, iterations: Int, live: Bool, warm: Int = 60, _ source: @escaping () throws -> String, drive: @escaping (LoomPhysicsSimulation, Int) -> Void) -> Workload {
    Workload(name, iterations: iterations) {
        let host = try Host(try source(), handles: live)
        var frame = 0
        func step() {
            drive(host.physics, frame)
            host.physics.tick(1.0 / 60)
            if live { host.update() }
            frame += 1
        }
        for _ in 0..<warm { step() }
        return { _ in
            step()
            return host
        }
    } digest: { host, digest in
        add(host.physics.world, &digest)
        for c in host.physics.game.controllers { add(c.state, &digest) }
        for s in host.physics.game.sprites { digest.add(Int(s.animator.frame(in: s.sheet))) }
        digest.add(Double(host.physics.game.cameraShown.x))
        digest.add(Double(host.physics.game.cameraShown.y))
    }
}

func hero(_ physics: LoomPhysicsSimulation, _ frame: Int) {
    if frame % 15 == 0 { physics.perform("p2d.input", [.string("hero"), .double(frame % 480 < 240 ? 1 : -1), .bool(frame % 90 == 0), .bool(false)]) }
}

func crowd(_ physics: LoomPhysicsSimulation, _ frame: Int) {
    guard frame % 30 == 0 else { return }
    for i in 0..<24 {
        let turn = (frame / 30 + i * 7) % 16
        physics.perform("p2d.input", [.string("m\(i)"), .double(turn < 8 ? 1 : -1), .bool(turn % 5 == 0), .bool(turn == 3)])
    }
}

struct Random: RandomNumberGenerator {
    var state: UInt64 = 1
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return (state ^ (state >> 33)) &* 0xff51_afd7_ed55_8ccd
    }
}

func level(_ width: Int, _ height: Int) -> (P2World, P2TileLayout) {
    var random = Random()
    var gids = [UInt32](repeating: 0, count: width * height)
    for x in 0..<width {
        let floor = height - 4 - Int.random(in: 0..<3, using: &random)
        for y in floor..<height { gids[y * width + x] = 1 }
        if x % 9 < 4 { gids[(height - 9) * width + x] = 2 }
        if x % 23 < 5 { gids[(height - 14) * width + x] = 1 }
        if x % 31 == 7 { gids[(floor - 1) * width + x] = 3 }
    }
    let tiles: [UInt32: LoomTileInfo] = [0: LoomTileInfo(collision: .solid), 1: LoomTileInfo(collision: .oneWay), 2: LoomTileInfo(collision: .slopeRight)]
    let map = LoomTilemap(width: width, height: height, tileWidth: 16, tileHeight: 16,
                          tilesets: [LoomTileset(image: "t", tileWidth: 16, tileHeight: 16, columns: 8, tileCount: 8, tiles: tiles)],
                          layers: [LoomTileLayer(name: "ground", width: width, height: height, gids: gids)])
    let world = P2World(P2WorldDef(gravity: V2(0, 22)))
    let layout = P2TileLayout(map, origin: .zero, scale: 1)
    for cy in 0..<layout.rows {
        for cx in 0..<layout.columns {
            let c = map.colliders(region: LoomTileRect(x: cx * 16, y: cy * 16, width: 16, height: 16))
            _ = world.createTileBody(c, layout: layout, scale: 50, shape: P2ShapeDef()) { _ in 0 }
        }
    }
    return (world, layout)
}

final class Crowd {
    let world: P2World
    var bodies: [Int32] = []
    var states: [LoomPlatformerState] = []
    let half = V2(0.15, 0.15)

    init(_ count: Int, crates: Int) {
        (world, _) = level(256, 32)
        var random = Random(state: 5)
        for _ in 0..<count {
            let at = V2(Float.random(in: 2..<78, using: &random), Float.random(in: 2..<5, using: &random))
            let body = world.createBody(P2BodyDef(type: .kinematic, position: at))
            var def = P2ShapeDef()
            def.categoryBits = 2
            def.maskBits = 1
            world.addShape(body, .box(halfWidth: 0.155, halfHeight: 0.155, center: .zero, angle: 0, radius: 0), def)
            bodies.append(body)
            states.append(LoomPlatformerState(position: at))
        }
        for _ in 0..<crates {
            let body = world.createBody(P2BodyDef(type: .dynamic, position: V2(Float.random(in: 2..<78, using: &random), Float.random(in: 0..<4, using: &random))))
            world.addShape(body, .box(0.4, 0.4))
        }
    }

    func step(_ frame: Int) {
        var tuning = LoomPlatformerTuning()
        for i in bodies.indices {
            let turn = (frame / 30 + i * 7) % 16
            tuning.speed = 2 + Float(i % 5)
            let start = world.position(bodies[i])
            states[i].position = start
            LoomPlatformer.step(&states[i], input: LoomPlatformerInput(move: turn < 8 ? 1 : -1, jump: turn % 5 == 0 && frame % 30 < 12, down: turn == 3), tuning: tuning, gravity: 22, halfSize: half, dt: 1.0 / 120,
                                world: P2PlatformerWorld(world: world, body: bodies[i], category: 2, mask: 1))
            world.setLinearVelocity(bodies[i], (states[i].position - start) * 120)
        }
        world.step(1.0 / 120)
    }
}

func platformers(_ name: String, _ count: Int, crates: Int) -> Workload {
    Workload(name, iterations: 60) {
        let crowd = Crowd(count, crates: crates)
        for frame in 0..<120 { crowd.step(frame) }
        return { index in
            crowd.step(120 + index)
            return crowd
        }
    } digest: { crowd, digest in
        add(crowd.world, &digest)
        for state in crowd.states { add(state, &digest) }
    }
}

func casts(_ name: String, _ cast: @escaping (P2World, V2, V2) -> (Int32, Float)?) -> Workload {
    Workload(name, iterations: 10) {
        let crowd = Crowd(0, crates: 200)
        for frame in 0..<120 { crowd.step(frame) }
        var random = Random(state: 9)
        let lines = (0..<200).map { _ in (V2(Float.random(in: 0..<80, using: &random), Float.random(in: 1..<8, using: &random)), V2(Float.random(in: -6..<6, using: &random), Float.random(in: -4..<4, using: &random))) }
        return { _ in lines.map { cast(crowd.world, $0.0, $0.1) } }
    } digest: { hits, digest in
        for hit in hits {
            digest.add(Int(hit?.0 ?? -1))
            add(hit?.1 ?? -1, &digest)
        }
    }
}

func randomGeometry(_ random: inout Random) -> P2Geometry {
    func side() -> Float { Float.random(in: 0.05..<2, using: &random) }
    let round: Float = Bool.random(using: &random) ? 0 : 0.1
    switch Int.random(in: 0..<5, using: &random) {
    case 0: return .circle(center: V2(side() - 1, side() - 1), radius: side())
    case 1: return .capsule(V2(-side(), side()), V2(side(), -side()), radius: 0.2)
    case 2: return .segment(V2(-side(), 0), V2(side(), 0))
    case 3: return .box(halfWidth: side(), halfHeight: side(), center: .zero, angle: 0, radius: round)
    default: return .polygon((0..<Int.random(in: 3..<12, using: &random)).map { _ in V2(side() - 1, side() - 1) }, radius: round)
    }
}

func randomQueries(_ seed: Int, _ casts: Int, _ digest: inout Digest) {
    var random = Random(state: UInt64(seed + 11))
    func at() -> V2 {
        let grid = Bool.random(using: &random)
        let p = V2(Float.random(in: -12..<12, using: &random), Float.random(in: -12..<12, using: &random))
        return grid ? V2((p.x * 2).rounded() / 2, (p.y * 2).rounded() / 2) : p
    }
    let world = P2World()
    for i in 0..<60 {
        let turned = Bool.random(using: &random)
        let body = world.createBody(P2BodyDef(type: i % 3 == 0 ? .dynamic : i % 7 == 0 ? .kinematic : .static, position: at(), angle: turned ? Float.random(in: -3..<3, using: &random) : 0))
        var def = P2ShapeDef()
        def.sensor = i % 11 == 0
        def.oneWay = i % 5 == 0
        def.categoryBits = 1 << UInt32(i % 3)
        def.maskBits = i % 13 == 0 ? 1 : .max
        world.addShape(body, randomGeometry(&random), def)
        if i % 4 == 0 { world.addShape(body, randomGeometry(&random), def) }
    }
    world.step(1.0 / 60)
    for i in 0..<casts {
        let from = at()
        var by = at() * (i % 3 == 0 ? 0.01 : 1)
        if i % 4 == 0 { by.x = 0 } else if i % 4 == 1 { by.y = 0 }
        let mask: UInt32 = i % 6 == 0 ? 3 : .max
        let half = i % 17 == 0 ? V2(0.4, 0) : i % 19 == 0 ? .zero : V2(Float.random(in: 0.01..<1, using: &random), 0.5)
        let hit = world.castBox(halfSize: half, radius: i % 5 == 0 ? 0.1 : 0, from: from, translation: by, ignore: Int32(i % 70), category: 1, mask: mask, oneWay: i % 2 == 0, ignoringSeparatingInitialHits: i % 7 < 3)
        digest.add(Int(hit?.body ?? -1))
        if let hit {
            add(hit.fraction, &digest)
            add(hit.normal, &digest)
            add(hit.velocity, &digest)
            digest.add(hit.oneWay)
        }
        let shape = world.shapeCast(randomGeometry(&random), from: P2Transform(p: from, q: rotation(Float(i % 9))), translation: by, mask: mask)
        digest.add(Int(shape?.body ?? -1))
        add(shape?.fraction ?? -1, &digest)
        digest.add(Int(world.queryPoint(from, mask: mask) ?? -1))
        for body in world.region(from, from + by) { digest.add(Int(body)) }
    }
}

try count([
    Workload("random-queries", iterations: 40) {
        { index in
            var digest = Digest()
            randomQueries(index, 1_500, &digest)
            return digest.state
        }
    } digest: { $1.add($0) },
    game("gallery-tick", iterations: 120, live: false, { try file("art.loom") + file("platformer.loom") }, drive: hero),
    game("gallery-frame", iterations: 60, live: true, { try file("art.loom") + file("platformer.loom") }, drive: hero),
    game("crowd-tick", iterations: 60, live: false, { try file("art.loom") + file("crowd.loom") }, drive: crowd),
    game("crowd-frame", iterations: 30, live: true, { try file("art.loom") + file("crowd.loom") }, drive: crowd),
    platformers("world-40-characters", 40, crates: 0),
    platformers("world-20-characters-60-crates", 20, crates: 60),
    platformers("world-200-crates", 0, crates: 200),
    casts("box-casts") { world, from, by in
        world.castBox(halfSize: V2(0.3, 0.3), from: from, translation: by, ignore: -1, category: .max, mask: .max, oneWay: true).map { ($0.body, $0.fraction) }
    },
    casts("circle-casts") { world, from, by in
        world.shapeCast(.circle(0.3), from: P2Transform(p: from), translation: by).map { ($0.body, $0.fraction) }
    },
])
