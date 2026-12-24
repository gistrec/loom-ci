import Foundation
import Loom3D
import LoomCompiler
import LoomCore
import LoomGLTF
import protocol LoomUI.LoomModelAssetSource

func file(_ path: String) -> URL { URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/")).absoluteURL }

@_silgen_name("malloc_stats") func printHeap()

func live(_ label: String) {
    FileHandle.standardError.write(Data("live\t\(label)\n".utf8))
    printHeap()
}

/// Reads a payload each time it is asked for, as a host does that keeps its models in files. So nothing of a model is held outside of Loom.
final class Models: LoomModelAssetSource {
    let modelAssetScope = "count"

    func modelPayloadData(named name: String) -> Data? { try? Data(contentsOf: file("payloads/" + name)) }
}

final class Ruler: TextMeasurer {
    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: min(maxWidth, 80), height: 16) }
    func imageSize(_ element: Element) -> CGSize { CGSize(width: 20, height: 20) }
}

var pictures: [String: [UInt8]] = [:]

func show(_ name: String, _ source: String, frames: Int = 3) throws {
    let document = try LoomCompiler.compile(source)
    let session = LoomLayoutSession(document: document, state: [:], measurer: Ruler(), trust: .app, visibleRowsOnly: true)
    _ = session.layout(in: CGSize(width: 480, height: 360))
    var element: Element?
    session.runtime.root.forEachDescendant { if element == nil, $0.kind == .scene3D { element = $0 } }
    if session.runtime.root.kind == .scene3D { element = session.runtime.root }
    guard let element else { fatalError("\(name) has no scene") }
    let driver = SceneDriver3D(trust: .app, models: Models())
    driver.sync(element)
    for _ in 0..<frames {
        driver.advance(1.0 / 60)
        _ = driver.draw(width: 480, height: 360)
    }
    guard Set(driver.pixels.prefix(480 * 360 * 4)).count > 8 else { fatalError("\(name) drew nothing") }
    if let before = pictures[name] { precondition(before == driver.pixels, "\(name) looks different the second time") } else { pictures[name] = driver.pixels }
    live(name + " open")
    driver.release()
}

func page(_ name: String) -> String {
    "Scene3D(camera: .perspective(fov: 40, position: [0, 2, 6], target: [0, 1, 0]), background: \"#203040\") { Light(.ambient, intensity: 1) Model(\"\(name)\") }.frame(width: 480, height: 360)"
}

let models = ["CesiumMan.glb", "BrainStem.glb", "DamagedHelmet.glb", "Fox.glb"]

func scenario(_ name: String, _ steps: @escaping () throws -> Void) -> Workload {
    Workload(name, iterations: 1) { { _ in try steps() } } digest: { _, digest in digest.add(1) }
}

func run(_ pages: [(String, String)], clears: Bool) throws {
    try show("warm up", "Scene3D(camera: .perspective(fov: 40, position: [0, 2, 6], target: [0, 1, 0]), background: \"#203040\") { Light(.ambient, intensity: 1) Mesh(.box) }.frame(width: 480, height: 360)")
    live("before")
    for (name, source) in pages {
        try show(name, source)
        live(name + " closed")
        if clears { ModelLibrary.clearCache(); live(name + " closed, library cleared") }
    }
}

try count([
    scenario("write") {
        try FileManager.default.createDirectory(at: file("payloads"), withIntermediateDirectories: true)
        for name in models {
            let payload = try GLTFImporter.encodedPayload(from: try Data(contentsOf: file(name)))
            try payload.write(to: file("payloads/" + name))
            print(name, payload.count)
        }
        try DemoCharacter3D.payload().encoded().write(to: file("payloads/hero.usdz"))
    },
    scenario("character") { try run([("character", try String(contentsOf: file("character.loom"), encoding: .utf8))], clears: true) },
    scenario("models") { try run(models.map { ($0, page($0)) }, clears: false) },
    scenario("models-cleared") { try run(models.map { ($0, page($0)) } + models.map { ($0, page($0)) }, clears: true) },
])
