import Foundation
import Glibc
import Loom2D
import Loom3D
import Loom3DPhysics
import LoomCompiler
import LoomCore

typealias Retain = @convention(c) (UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer?

struct Seen {
    var object: UInt
    var kind: UInt
    var retains: Int
}

/// Counts retains by object and thread. Nothing here may retain anything itself while the hook is on.
enum Refs {
    static let size = 1 << 16
    static let tables = UnsafeMutablePointer<UnsafeMutablePointer<Seen>?>.allocate(capacity: 64)
    static let used = UnsafeMutablePointer<Int>.allocate(capacity: 1)
    static let on = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
    static let original = UnsafeMutablePointer<Retain>.allocate(capacity: 1)
    static let key = UnsafeMutablePointer<pthread_key_t>.allocate(capacity: 1)
    static let mutex = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)

    static func install() -> Bool {
        tables.initialize(repeating: nil, count: 64)
        used.initialize(to: 0)
        on.initialize(to: false)
        pthread_key_create(key, nil)
        pthread_mutex_init(mutex, nil)
        let library = dlopen("libswiftCore.so", RTLD_NOW)
        guard let slot = dlsym(library, "_swift_retain"),
              let flag = dlsym(library, "_swift_enableSwizzlingOfAllocationAndRefCountingFunctions_forInstrumentsOnly") else { return false }
        let place = slot.assumingMemoryBound(to: Retain.self)
        original.initialize(to: place.pointee)
        place.pointee = { object in
            if Refs.on.pointee, let object { Refs.note(object) }
            return Refs.original.pointee(object)
        }
        flag.assumingMemoryBound(to: Bool.self).pointee = true
        return true
    }

    @inline(never)
    static func note(_ object: UnsafeMutableRawPointer) {
        let table: UnsafeMutablePointer<Seen>
        if let known = pthread_getspecific(key.pointee) {
            table = known.assumingMemoryBound(to: Seen.self)
        } else {
            guard let memory = calloc(size, MemoryLayout<Seen>.stride) else { return }
            table = memory.assumingMemoryBound(to: Seen.self)
            pthread_setspecific(key.pointee, memory)
            pthread_mutex_lock(mutex)
            if used.pointee < 64 {
                tables[used.pointee] = table
                used.pointee += 1
            }
            pthread_mutex_unlock(mutex)
        }
        let address = UInt(bitPattern: object)
        var at = Int(truncatingIfNeeded: (address >> 4) &* 0x9E37_79B9) & (size - 1)
        for _ in 0..<64 {
            if table[at].object == address || table[at].object == 0 {
                table[at].object = address
                table[at].kind = object.load(as: UInt.self)
                table[at].retains &+= 1
                return
            }
            at = (at + 1) & (size - 1)
        }
    }

    static func clear() {
        for i in 0..<used.pointee { if let table = tables[i] { memset(table, 0, size * MemoryLayout<Seen>.stride) } }
    }

    static func name(_ kind: UInt) -> String {
        guard let pointer = UnsafeRawPointer(bitPattern: kind) else { return "?" }
        guard pointer.load(as: UInt.self) == 0 else { return "closure or box" }
        return String(reflecting: unsafeBitCast(pointer, to: Any.Type.self))
    }

    static func shared(_ work: () -> Void) -> String {
        clear()
        on.pointee = true
        work()
        on.pointee = false
        var all: [UInt: (kind: UInt, by: [Int])] = [:], total = 0
        for i in 0..<used.pointee {
            guard let table = tables[i] else { continue }
            for k in 0..<size where table[k].object != 0 {
                all[table[k].object, default: (table[k].kind, [])].by.append(table[k].retains)
                total += table[k].retains
            }
        }
        let shared = all.values.filter { $0.by.count > 1 }.sorted { $0.by.reduce(0, +) > $1.by.reduce(0, +) }
        let sum = shared.reduce(0) { $0 + $1.by.reduce(0, +) }
        var text = "    retains \(total), of objects that several threads retain \(sum)\n"
        for entry in shared.prefix(8) where entry.by.reduce(0, +) > 50 {
            text += "      \(entry.by.reduce(0, +)) \(entry.by.sorted(by: >)) \(name(entry.kind).prefix(150))\n"
        }
        return text
    }
}

func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }

func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    return sorted.isEmpty ? .nan : sorted[sorted.count / 2]
}

func shown(_ values: [Double]) -> String {
    let sorted = values.sorted()
    return String(format: "%.3f [%.3f %.3f]", median(values), sorted[sorted.count / 10], sorted[sorted.count * 9 / 10])
}

enum Processors {
    static let shown = { let place = UnsafeMutablePointer<Int>.allocate(capacity: 1); place.initialize(to: 0); return place }()
    static let real = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -1), "sysconf"), to: (@convention(c) (Int32) -> Int).self)
}

/// Foundation asks `sysconf` for the number of processors, and the renderer takes its lanes from it.
@_cdecl("sysconf")
public func shownProcessors(_ name: Int32) -> Int {
    if name == Int32(_SC_NPROCESSORS_ONLN), Processors.shown.pointee > 0 { return Processors.shown.pointee }
    return Processors.real(name)
}

func useProcessors(_ count: Int) {
    Processors.shown.pointee = count
    guard ProcessInfo.processInfo.activeProcessorCount == count else { fatalError("could not show \(count) processors") }
}

final class Counter { var value = 0 }

@inline(never)
@_optimize(none)
func hold(_ object: Counter) {}

func control(_ report: inout String) {
    func spin(_ seed: Int) -> Double {
        var x = Double(seed) + 1
        for _ in 0..<4_000_000 { x = (x * 1.0000001).squareRoot() + 0.5 }
        return x
    }
    func retains(_ object: Counter) {
        for _ in 0..<1_000_000 {
            _ = Unmanaged.passRetained(object)
            Unmanaged.passUnretained(object).release()
        }
    }
    for lanes in [1, 2, 4] {
        var plain: [Double] = [], own: [Double] = [], same: [Double] = []
        let one = Counter(), many = (0..<lanes).map { _ in (Counter(), [UInt8](repeating: 0, count: 512)) }
        for _ in 0..<15 {
            var start = now()
            DispatchQueue.concurrentPerform(iterations: lanes) { if spin($0) == 0 { print("") } }
            plain.append(now() - start)
            start = now()
            DispatchQueue.concurrentPerform(iterations: lanes) { retains(many[$0].0) }
            own.append(now() - start)
            start = now()
            DispatchQueue.concurrentPerform(iterations: lanes) { _ in retains(one) }
            same.append(now() - start)
        }
        report += "control \(lanes) lanes, same work in each: arithmetic \(shown(plain)) ms, retains of an own object \(shown(own)) ms, of one shared object \(shown(same)) ms\n"
    }
}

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
    private var turn = 0

    init(_ source: String) throws {
        let document = try LoomCompiler.compile(source)
        runtime = LoomRuntime(document: document, trust: .app)
        driver = SceneDriver3D(trust: .app, handlers: []) { _, _ in }
        runtime.libraries = SceneDriver3D.installingPhysics(in: .standard, for: document, scenes: { [unowned self] in [self.driver] }, redraw: {})
        _ = runtime.flush()
        if runtime.root.kind == .scene3D { container = runtime.root }
        runtime.root.forEachDescendant { if self.container == nil, $0.kind == .scene3D { self.container = $0 } }
        layout.layout(runtime.root, in: CGSize(width: 800, height: 800))
        guard let container else { fatalError("no scene") }
        driver.sync(container)
        driver.finishTerrain(within: 60)
    }

    func draw() {
        turn += 1
        guard driver.draw(width: 1200 - (turn & 1), height: 900) else { fatalError("nothing drawn") }
    }
}

func scene(_ options: String = "", _ nodes: String) -> String {
    "Scene3D(camera: .perspective(fov: 50, position: [0, 9, 14], target: [0, 1, 0])\(options)) { \(nodes) }.frame(height: 400)"
}

let floorAndSpheres = """
    Mesh(.plane).size([40, 1, 40]).color("#8090a0")
    for i in range(36) key i { Mesh(.sphere).size(1.4).position([(i % 6) * 2 - 5, 0.8, floor(i / 6) * 2 - 5]).color("#c08040") }
"""
let sun = "Light(.ambient, intensity: 0.4) Light(.directional, intensity: 0.8, direction: [-0.4, -1, -0.5])"
let lamps = "for i in range(4) key i { Light(.point, color: \"#ffcc88\", intensity: 2, range: 12).position([i * 4 - 6, 3, 1]) }"

func drawing(_ name: String, _ source: String, _ report: inout String) throws {
    let stage = try Stage(source)
    var one: [Double] = [], all: [Double] = []
    for _ in 0..<3 { stage.draw() }
    let processors = ProcessInfo.processInfo.activeProcessorCount
    for round in 0..<24 {
        for lanes in round % 2 == 0 ? [1, processors] : [processors, 1] {
            useProcessors(lanes)
            let start = now()
            stage.draw()
            if lanes == 1 { one.append(now() - start) } else { all.append(now() - start) }
        }
    }
    useProcessors(processors)
    report += String(format: "draw %@: 1 lane %@ ms, %d lanes %@ ms, %.2f times faster\n", name, shown(one), processors, shown(all), median(one) / median(all))
    report += Refs.shared { stage.draw() }
}

func physics3(_ name: String, warm: Int, _ make: (P3World) -> Void, _ report: inout String) {
    let worlds = [1, 4].map { workers in
        let world = P3World()
        world.def.workers = workers
        world.watchdog.enabled = false
        world.profiling = true
        make(world)
        return world
    }
    var times = [[P3Profile]](repeating: [], count: 2)
    for step in 0..<warm + 120 {
        for i in step % 2 == 0 ? [0, 1] : [1, 0] {
            worlds[i].step(1 / 60, substeps: 4)
            if step >= warm { times[i].append(worlds[i].profile) }
        }
    }
    report += "physics3d \(name): \(worlds[0].bodyCount) bodies, \(worlds[1].awakeBodyCount) awake, \(worlds[1].touchingContactCount) touching\n"
    for (phase, path) in [("total", \P3Profile.total), ("pairs", \.pairs), ("collide", \.collide), ("solve", \.solve), ("finalize", \.finalize), ("continuous", \.continuous)] {
        let one = times[0].map { $0[keyPath: path] }, all = times[1].map { $0[keyPath: path] }
        report += String(format: "    %@: 1 worker %@ ms, several %@ ms, %.2f times faster\n", phase, shown(one), shown(all), median(one) / median(all))
    }
    report += Refs.shared { worlds[1].step(1 / 60, substeps: 4) }
}

func physics2(_ name: String, warm: Int, _ make: (P2World) -> Void, _ report: inout String) {
    let worlds = [1, 4].map { workers in
        var def = P2WorldDef()
        def.workers = workers
        let world = P2World(def)
        world.profiling = true
        make(world)
        return world
    }
    var times = [[P2Profile]](repeating: [], count: 2), whole = [[Double]](repeating: [], count: 2)
    for step in 0..<warm + 120 {
        for i in step % 2 == 0 ? [0, 1] : [1, 0] {
            let start = now()
            worlds[i].step(1 / 60, substeps: 4)
            if step >= warm { times[i].append(worlds[i].profile); whole[i].append(now() - start) }
        }
    }
    report += "physics2d \(name):\n"
    report += String(format: "    total: 1 worker %@ ms, several %@ ms, %.2f times faster\n", shown(whole[0]), shown(whole[1]), median(whole[0]) / median(whole[1]))
    for (phase, path) in [("pairs", \P2Profile.pairs), ("collide", \.collide)] {
        let one = times[0].map { $0[keyPath: path] }, all = times[1].map { $0[keyPath: path] }
        report += String(format: "    %@: 1 worker %@ ms, several %@ ms, %.2f times faster\n", phase, shown(one), shown(all), median(one) / median(all))
    }
    report += Refs.shared { worlds[1].step(1 / 60, substeps: 4) }
}

func measure() throws -> String {
    var report = "" {
        didSet { try? report.write(toFile: "../../out/lanes/report.txt", atomically: true, encoding: .utf8) }
    }
    report += "processors \(ProcessInfo.processInfo.activeProcessorCount)\n"
    let cpu = (try? String(contentsOfFile: "/proc/cpuinfo", encoding: .utf8)) ?? ""
    report += (cpu.split(separator: "\n").first { $0.hasPrefix("model name") } ?? "") + "\n"
    for i in 0..<ProcessInfo.processInfo.activeProcessorCount {
        report += "cpu \(i) siblings " + ((try? String(contentsOfFile: "/sys/devices/system/cpu/cpu\(i)/topology/thread_siblings_list", encoding: .utf8)) ?? "?\n")
    }
    control(&report)
    report += "hook \(Refs.install())\n"
    let object = Counter()
    report += "hook check, 4 lanes with 1,000 retains of one object each\n" + Refs.shared {
        DispatchQueue.concurrentPerform(iterations: 4) { _ in for _ in 0..<1000 { _ = Unmanaged.passRetained(object); usleep(1) } }
    }
    physics3("mixed 1000", warm: 90, { P3Scenes.ground($0, halfSize: 30); P3Scenes.walls($0, half: 13, height: 6); _ = P3Scenes.mixed($0, count: 1000) }, &report)
    physics3("mixed 300", warm: 90, { P3Scenes.ground($0, halfSize: 30); P3Scenes.walls($0, half: 13, height: 6); _ = P3Scenes.mixed($0, count: 300) }, &report)
    physics3("mixed 1000 on heightfield", warm: 90, { _ = P3Scenes.heightfieldGround($0); P3Scenes.walls($0, half: 13, height: 6); _ = P3Scenes.mixed($0, count: 1000) }, &report)
    physics3("square pyramid 10", warm: 5, { $0.def.enableSleep = false; P3Scenes.ground($0); _ = P3Scenes.squarePyramid($0, levels: 10) }, &report)
    physics2("pyramid 60", warm: 5, { world in
        world.def.enableSleep = false
        let ground = world.createBody(P2BodyDef(type: .static))
        world.addShape(ground, .box(halfWidth: 80, halfHeight: 0.5, center: V2(0, -0.5), angle: 0, radius: 0))
        for row in 0..<60 {
            for i in 0..<60 - row {
                let body = world.createBody(P2BodyDef(type: .dynamic, position: V2(Float(i) - Float(59 - row) / 2, 0.5 + Float(row))))
                world.addShape(body, .box(halfWidth: 0.5, halfHeight: 0.5, center: .zero, angle: 0, radius: 0))
            }
        }
    }, &report)
    try drawing("dark spheres", scene("", floorAndSpheres), &report)
    try drawing("sun with shadow", scene("", sun + "\n" + floorAndSpheres), &report)
    try drawing("four lamps", scene("", "Light(.ambient, intensity: 0.4)\n" + lamps + "\n" + floorAndSpheres), &report)
    for page in ["mossling", "ascii-farm", "stress"] {
        try drawing(page, try String(contentsOf: URL(fileURLWithPath: page + ".loom"), encoding: .utf8), &report)
    }
    return report
}

try count([
    Workload("lanes", iterations: 1) {
        return { _ in
            guard CommandLine.arguments[1] == "hash", mkdir("../../out/lanes", 0o755) == 0 else { return 1 }
            _ = try measure()
            return 1
        }
    } digest: { (output: Int, digest: inout Digest) in digest.add(output) }
])
