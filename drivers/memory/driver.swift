import Foundation
import Glibc
import LoomCompiler
import LoomCore

typealias Fields = [String: Any]

func file(_ path: String) -> URL { URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/")).absoluteURL }
func text(_ path: String) throws -> String { try String(contentsOf: file(path), encoding: .utf8) }
func json(_ path: String) throws -> Any { try JSONSerialization.jsonObject(with: Data(contentsOf: file(path))) }
func sources(_ folder: String) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: file(folder).path).filter { $0.hasSuffix(".loom") }.sorted() }

func forwarding() throws -> String {
    let links = (try json("contracts.json") as! Fields)["contracts"] as! [String: Fields]
    func component(_ name: String) -> String { links[name]?["component"] as? String ?? name }
    return links.sorted { $0.key < $1.key }.compactMap { name, link -> String? in
        guard let base = link["base"] as? String, let parameters = link["parameters"] as? [String] else { return nil }
        let map = link["map"] as? [String: String]
        var arguments = parameters.map { parameter -> String in
            let key = String(parameter.prefix { !" =:".contains($0) })
            return "\(map?[key] ?? key): \(key)"
        }
        if let variant = link["variant"] as? String { arguments.append("variant: .\(variant)") }
        let call = "\(component(base))(\(arguments.joined(separator: ", ")))" + (link["content"] as? Bool == true ? " { content }" : "")
        return "component \(component(name))(\(parameters.joined(separator: ", "))) { \(call) }\n"
    }.joined()
}

func preludeText() throws -> String {
    for name in try sources("modules") { LoomHostModules.register("telegram:" + name.dropLast(5), text: try text("modules/" + name)) }
    let families = try sources("families").map { LoomPreludeBundle.Family(name: String($0.dropLast(5)), text: try text("families/" + $0)) }
    let core = try text("prelude.loom")
    let whole = LoomPreludeBundle(core) != nil ? core : LoomPreludeBundle(core: core + "\n" + (try forwarding()), families: families).text
    let alphas = [0.6] + (0...32).map { step -> Double in
        let t = Double(step) / 32
        return 0.6 * (1 - t * t * t * (t * (t * 6 - 15) + 10))
    }
    let colors = "[" + alphas.map { "color(.background, opacity: \($0))" }.joined(separator: ", ") + "]"
    let stops = "[0.0, " + (0...32).map { String(0.4 + 0.6 * Double($0) / 32) }.joined(separator: ", ") + "]"
    return whole.replacing("{{barFadeColors}}", with: colors).replacing("{{barFadeStops}}", with: stops)
}

func libraries() throws -> LoomLibraries {
    let kinds: [String: LoomFunction.Kind] = ["action": .action, "async": .async, "pure": .pure, "source": .source]
    let declared = LoomLibraries()
    for library in LoomLibraries.standard.libraries.values { declared.declare(library) }
    for entry in try json("TelegramLibraries.json") as! [Fields] where entry["scope"] as? String != "host" {
        let library = entry["name"] as! String
        let functions = (entry["functions"] as! [Fields]).map { function -> LoomFunction in
            let name = function["name"] as! String
            return LoomFunction(name.hasPrefix(library + ".") ? name : library + "." + name, function["parameters"] as? [String] ?? [],
                                parameterTypes: function["parameterTypes"] as? [String] ?? [], optional: function["optional"] as? Int ?? 0,
                                kind: kinds[function["kind"] as! String]!, access: LoomAccess.allCases.first { $0.name == function["access"] as! String }!,
                                returnType: function["returnType"] as? String, summary: function["summary"] as! String)
        }
        declared.declare(LoomLibrary(name: library, summary: entry["summary"] as! String, functions: functions))
    }
    return LoomLibraries.standard.merged(with: declared)
}


final class Ruler: TextMeasurer {
    private func advance(_ text: Substring, _ size: CGFloat) -> CGFloat {
        var units = 0
        for byte in text.utf8 where byte & 0xC0 != 0x80 { units += byte == 32 || byte == 105 || byte == 108 ? 4 : byte < 97 ? 9 : 8 }
        return CGFloat(units) * size / 16
    }

    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
        let style = element.style
        let text = style.text
        let size = style.font.size ?? 14
        let line = (size * 1.25).rounded(.up)
        guard maxWidth.isFinite, maxWidth > 0 else { return CGSize(width: advance(text[...], size).rounded(.up), height: line) }
        var lines = 0
        var width: CGFloat = 0
        for part in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let whole = advance(part, size)
            lines += max(1, Int((whole / maxWidth).rounded(.up)))
            width = max(width, min(whole, maxWidth))
        }
        if style.lineLimit > 0 { lines = min(lines, style.lineLimit) }
        return CGSize(width: width.rounded(.up), height: line * CGFloat(max(1, lines)))
    }

    func imageSize(_ element: Element) -> CGSize { CGSize(width: 20, height: 20) }
}

func scan(_ element: Element, _ digest: inout Digest) {
    digest.add(Int(element.node))
    digest.add(Double(element.frame.minX)); digest.add(Double(element.frame.minY))
    digest.add(Double(element.frame.width)); digest.add(Double(element.frame.height))
    let style = element.style
    digest.add(style.text)
    digest.add(Double(style.opacity)); digest.add(Double(style.offsetY))
    digest.add(String(describing: style.background)); digest.add(String(describing: style.foreground))
    digest.add(element.children.count)
    for child in element.children { scan(child, &digest) }
}

func parsed(_ path: String) throws -> [String: Value] {
    guard case let .record(record)? = LoomJSON.decodeUTF8(try Data(contentsOf: file(path)), maxBytes: 1_000_000, maxNodes: 100_000) else { fatalError(path) }
    return Dictionary(uniqueKeysWithValues: zip(record.keys, record.values))
}

func fields(_ value: Value?) -> [String: Value] {
    guard case let .record(record)? = value else { return [:] }
    return Dictionary(uniqueKeysWithValues: zip(record.keys, record.values))
}

struct Opened {
    let document: Document
    let session: LoomLayoutSession
}

struct Page {
    let source: String
    let path: String
    let base: URL
    let state: [String: Value]
    let size: CGSize
    let libraries: LoomLibraries
    let ruler = Ruler()

    init(_ path: String, mock: String?, scenario: String? = nil, telegram: Bool) throws {
        source = try text(path)
        let url = file(path).standardizedFileURL.resolvingSymlinksInPath()
        self.path = url.path
        base = url.deletingLastPathComponent()
        let registry = try telegram ? CountDriver.libraries() : LoomLibraries().merged(with: .standard)
        let mocked = try mock.map(parsed) ?? [:]
        var state = fields(mocked["state"])
        if let scenario { for (key, value) in fields(fields(fields(mocked["scenarios"])[scenario])["state"]) { state[key] = value } }
        self.state = state
        size = CGSize(width: mocked["width"]?.asDouble ?? 420, height: mocked["height"]?.asDouble ?? 720)
        for (name, answer) in fields(mocked["libraries"]) {
            let table = fields(fields(answer)["byArgument"])
            if !table.isEmpty, registry.function(name, kind: .pure) != nil { registry.implement(name) { table[$0.first?.text ?? ""] ?? .null } }
        }
        libraries = registry
    }

    func compile(_ prelude: LoomCompiler.PreparedPrelude) throws -> Document {
        try LoomCompiler.compile(source, prelude: prelude, libraries: libraries, resources: LoomSVG.fileResolver(base: base),
                                 modules: LoomScreenBuild.moduleFiles(root: base), sourceID: path)
    }

    func compile() throws -> Document {
        try LoomCompiler.compile(source, libraries: libraries, resources: LoomSVG.fileResolver(base: base),
                                 modules: LoomScreenBuild.moduleFiles(root: base), sourceID: path)
    }

    func show(_ document: Document) -> Opened {
        let session = LoomLayoutSession(document: document, state: state, measurer: ruler, libraries: libraries, trust: .app, visibleRowsOnly: true)
        _ = session.layout(in: size)
        return Opened(document: document, session: session)
    }
}

var kept: [Any] = []

func live(_ label: String) {
    let heap = mallinfo2()
    FileHandle.standardError.write(Data("live\t\(label)\t\(heap.uordblks + heap.hblkhd)\n".utf8))
}

func scenario(_ name: String, _ steps: @escaping () throws -> Void) -> Workload {
    Workload(name, iterations: 1) {
        live("start")
        return { _ in try steps() }
    } digest: { _, digest in digest.add(1) }
}

let settings = { try Page("fixtures/settings.root.loom", mock: "fixtures/settings.root.mock.json", telegram: true) }
let chats = { try Page("fixtures/chatlist.list.loom", mock: "fixtures/chatlist.list.desktop.mock.json", telegram: true) }
let history = { try Page("fixtures/chat.history.list.drawn.loom", mock: "fixtures/chat.history.list.drawn.mock.json", telegram: true) }
let peer = { try Page("fixtures/peer.info.page.loom", mock: "fixtures/peer.info.page.mock.json", scenario: "user", telegram: true) }

let everything = [("settings", settings), ("chatlist", chats), ("history", history), ("peer", peer)]

func open(_ pages: [(String, () throws -> Page)], keepsPrelude: Bool) throws {
    let made = try pages.map { ($0.0, try $0.1()) }
    live("inputs")
    let text = try preludeText()
    live("text")
    let prepared = try LoomCompiler.PreparedPrelude(text)
    live("prepared")
    if keepsPrelude { kept.append(prepared) }
    for (name, page) in made {
        let document = try page.compile(prepared)
        kept.append(document)
        live(name + " document")
        let opened = page.show(document)
        kept.append((page, opened))
        live(name + " shown")
    }
}

func decoded(_ pages: [(String, () throws -> Page)]) throws {
    let made = try pages.map { ($0.0, try $0.1()) }
    let folder = file("compiled").path
    for (name, page) in made {
        let data = try Data(contentsOf: URL(fileURLWithPath: "\(folder)/\(name)"))
        live(name + " \(data.count) bytes")
        let document = try Document(data: data, limits: .bundled)
        kept.append(document)
        live(name + " document")
        kept.append((page, page.show(document)))
        live(name + " shown")
    }
}

func write(_ pages: [(String, () throws -> Page)]) throws {
    try FileManager.default.createDirectory(at: file("compiled"), withIntermediateDirectories: true)
    let prepared = try LoomCompiler.PreparedPrelude(try preludeText())
    for (name, page) in pages { try page().compile(prepared).encoded().write(to: URL(fileURLWithPath: "\(file("compiled").path)/\(name)")) }
}

try count([
    scenario("write") { try write(everything) },
    scenario("settings") { try open([("settings", settings)], keepsPrelude: true) },
    scenario("four") { try open(everything, keepsPrelude: true) },
    scenario("decoded") { try decoded(everything) },
    scenario("mossling") {
        let page = try Page("demos/games/mossling.loom", mock: nil, telegram: false)
        kept.append((page, page.show(try page.compile())))
        live("shown")
    },
])
