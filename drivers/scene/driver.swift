import Foundation
import Loom3D
import LoomCompiler
import LoomCore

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
    let width: Int, height: Int

    init(_ source: String, live: Bool, width: Int, height: Int) throws {
        self.width = width
        self.height = height
        let document = try LoomCompiler.compile(source)
        runtime = LoomRuntime(document: document, trust: .app)
        let handlers = live ? Set(document.handlers.map(\.name)) : []
        driver = SceneDriver3D(trust: .app, handlers: handlers) { [unowned runtime] name, args in _ = runtime.handle(name, args) }
        runtime.libraries = SceneDriver3D.installingPhysics(in: .standard, for: document, scenes: { [unowned self] in [self.driver] }, redraw: {})
        sync()
        driver.finishTerrain(within: 60)
        guard container != nil else { fatalError("no scene") }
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
}

func file(_ name: String) throws -> String { try String(contentsOf: URL(fileURLWithPath: name), encoding: .utf8) }

extension Workload {
    init(_ name: String, iterations: Int, live: Bool = false, draw: Bool = false, width: Int = 392, height: Int = 640, page source: @escaping () throws -> String) {
        self.init(name, iterations: iterations) {
            let stage = try Stage(try source(), live: live, width: width, height: height)
            return { _ in
                stage.driver.advance(1.0 / 60)
                if live { stage.sync() }
                if draw { _ = stage.driver.draw(width: width, height: height) }
                return stage
            }
        } digest: { stage, digest in
            if !draw { _ = stage.driver.draw(width: width / 4, height: height / 4) }
            for byte in stage.driver.pixels { digest.add(byte) }
        }
    }
}

func scene(_ nodes: String) -> String {
    "Scene3D(camera: .perspective(fov: 50, position: [0, 16, 20], target: [0, 1, 0])) { \(nodes) }.frame(height: 400)"
}

try count([
    Workload("mossling-step", iterations: 60, page: { try file("mossling.loom") }),
    Workload("mossling-live", iterations: 60, live: true, page: { try file("mossling.loom") }),
    Workload("mossling-frame", iterations: 4, live: true, draw: true, page: { try file("mossling.loom") }),
    Workload("farm-step", iterations: 60, page: { try file("ascii-farm.loom") }),
    Workload("farm-live", iterations: 60, live: true, page: { try file("ascii-farm.loom") }),
    Workload("farm-frame", iterations: 3, live: true, draw: true, page: { try file("ascii-farm.loom") }),
    Workload("bodies-step", iterations: 20, page: { try file("stress.loom") }),
    Workload("all-spin-step", iterations: 20, page: {
        scene("for i in range(3000) key i { Mesh(.box).size(0.3).position([(i % 70) * 0.5 - 17, 0.4, floor(i / 70) * 0.5 - 10]).spin([0, 40 + i % 90, 30]) }")
    }),
    Workload("all-slide-step", iterations: 20, page: {
        scene("for i in range(3000) key i { Mesh(.box).size(0.3).position([(i % 70) * 0.5 - 17, 0.4, floor(i / 70) * 0.5 - 10]).move([1 + i % 3, 0, 0], wrap: [-17, 17]) }")
    }),
    Workload("all-carried-step", iterations: 20, page: {
        scene("for g in range(300) key g { Group { for i in range(9) key i { Mesh(.box).size(0.3).position([i * 0.4, 0.4, 0]) } }.position([(g % 20) * 1.5 - 17, 0, floor(g / 20) - 7]).move([1, 0, 0], wrap: [-17, 17]) }")
    }),
    Workload("all-still-step", iterations: 20, page: {
        scene("for i in range(3000) key i { Mesh(.box).size(0.3).position([(i % 70) * 0.5 - 17, 0.4, floor(i / 70) * 0.5 - 10]) }")
    }),
    Workload("blink-live", iterations: 20, live: true, page: {
        "state on = true\non tick(dt) { on = !on }\n" + scene("Mesh(.sphere).visible(on); for i in range(3000) key i { Mesh(.box).size(0.3).position([(i % 70) * 0.5 - 17, 0.4, floor(i / 70) * 0.5 - 10]) }")
    }),
    Workload("all-written-live", iterations: 10, live: true, page: {
        "state x = 0.0\non tick(dt) { x += 0.1 }\n" + scene("for i in range(1000) key i { Mesh(.box).size(0.3).position([(i % 70) * 0.5 - 17 + x, 0.4, floor(i / 70) * 0.5 - 10]) }")
    }),
    Workload("ten-spin-step", iterations: 60, page: {
        scene("for i in range(10) key i { Mesh(.box).position([i, 0, 0]).spin([0, 40, 0]) }")
    })
])
