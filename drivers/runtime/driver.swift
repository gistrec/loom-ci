import Foundation
import LoomBenchScenes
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

func prelude() throws -> LoomCompiler.PreparedPrelude {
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
    return try LoomCompiler.PreparedPrelude(whole.replacing("{{barFadeColors}}", with: colors).replacing("{{barFadeStops}}", with: stops))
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

struct Prepared {
    let document: Document
    let state: [String: Value]
    let size: CGSize
    let libraries: LoomLibraries
    let ruler = Ruler()

    init(_ path: String, mock: String?, scenario: String? = nil, telegram: Bool, defaults: CGSize = CGSize(width: 420, height: 720)) throws {
        let source = try text(path)
        let url = file(path).standardizedFileURL.resolvingSymlinksInPath()
        let base = url.deletingLastPathComponent()
        let registry = try telegram ? CountDriver.libraries() : LoomLibraries.standard
        document = try LoomCompiler.compile(source, prelude: try telegram ? prelude() : LoomCompiler.PreparedPrelude(""), libraries: registry,
                                            resources: LoomSVG.fileResolver(base: base), modules: LoomScreenBuild.moduleFiles(root: base), sourceID: url.path)
        let mocked = try mock.map(parsed) ?? [:]
        var state = fields(mocked["state"])
        if let scenario { for (key, value) in fields(fields(fields(mocked["scenarios"])[scenario])["state"]) { state[key] = value } }
        self.state = state
        size = CGSize(width: mocked["width"]?.asDouble ?? Double(defaults.width), height: mocked["height"]?.asDouble ?? Double(defaults.height))
        let answers = fields(mocked["libraries"])
        for (name, answer) in answers {
            let table = fields(fields(answer)["byArgument"])
            if !table.isEmpty, registry.function(name, kind: .pure) != nil { registry.implement(name) { table[$0.first?.text ?? ""] ?? .null } }
        }
        libraries = registry
    }

    func open() -> LoomLayoutSession {
        let session = LoomLayoutSession(document: document, state: state, measurer: ruler, libraries: libraries, trust: .app, visibleRowsOnly: true)
        _ = session.layout(in: size)
        return session
    }
}

func opening(_ name: String, _ prepare: @escaping () throws -> Prepared) -> Workload {
    Workload("open-" + name, iterations: 10) {
        let prepared = try prepare()
        for _ in 0..<3 { _ = prepared.open() }
        return { _ -> LoomLayoutSession in prepared.open() }
    } digest: { scan($0.runtime.root, &$1) }
}

func updating(_ name: String, _ prepare: @escaping () throws -> Prepared, _ change: @escaping (LoomRuntime, Int) -> Void) -> Workload {
    Workload("update-" + name, iterations: 20) {
        let prepared = try prepare()
        let session = prepared.open()
        for step in 0..<20 { change(session.runtime, step); _ = session.layout(in: prepared.size) }
        return { step -> LoomLayoutSession in
            change(session.runtime, step + 20)
            _ = session.layout(in: prepared.size)
            return session
        }
    } digest: { scan($0.runtime.root, &$1) }
}

final class Stage: SceneStage {
    var data: SeededData
    let session: LoomLayoutSession
    var size: CGSize

    init(_ scenario: Scenario) throws {
        var seeded = SeededData(seed: scenario.seed)
        let state = scenario.state(&seeded)
        data = seeded
        size = scenario.size
        session = LoomLayoutSession(document: try scenario.document(), state: state, measurer: Ruler(), trust: .app, visibleRowsOnly: true)
        _ = session.layout(in: size)
    }

    func set(_ slot: String, _ value: Value, animation: Double) { session.runtime.set(slot, value, animation: animation) }
    func apply(_ slot: String, _ operations: [LoomListOp], animation: Double) {
        _ = session.runtime.applyListOps(slot, operations)
        if animation > 0 { session.runtime.animateNextFlush(animation) }
    }
    func count(_ slot: String) -> Int { session.runtime.value(of: slot)?.asList?.count ?? 0 }
    func wheel(_ dy: Double, dx: Double, phase: Int64, at point: CGPoint) {
        guard let scroll = scroller(session.runtime.root, horizontal: dx != 0) else { return }
        if dx != 0 { scroll.scrollOffset.x = min(max(0, scroll.scrollOffset.x - dx), max(0, scroll.contentSize.width - scroll.frame.width)) }
        else {
            scroll.scrollOffset.y = min(max(0, scroll.scrollOffset.y - dy), scroll.maxScrollOffset)
            scroll.sticksToBottom = scroll.scrollOffset.y >= scroll.maxScrollOffset - 0.5
        }
    }
    private func scroller(_ element: Element, horizontal: Bool) -> Element? {
        if element.kind == (horizontal ? .hscroll : .scroll) { return element }
        for child in element.children { if let found = scroller(child, horizontal: horizontal) { return found } }
        return nil
    }
    func hover(at point: CGPoint) {}
    func press(at point: CGPoint) {}
    func drag(to point: CGPoint) {}
    func beginResize() {}
    func resize(to size: CGSize) { self.size = size }
    func switchTheme(dark: Bool) { session.runtime.refreshEnvironment() }
    func frame(_ scenario: Scenario, _ index: Int) { scenario.step(self, index); _ = session.layout(in: size) }
}

func scene(_ scenario: Scenario) -> Workload {
    Workload("scene-" + scenario.name, iterations: 60) {
        let stage = try Stage(scenario)
        for index in 0..<30 { stage.frame(scenario, index) }
        return { index -> Stage in stage.frame(scenario, index + 30); return stage }
    } digest: { scan($0.session.runtime.root, &$1) }
}

func again(_ value: Value) -> Value {
    switch value {
    case let .list(items): return .list(items.map(again))
    case let .record(record): return .record(LoomRecord(pairs: zip(record.keys, record.values).map { ($0, again($1)) }))
    default: return value
    }
}

let settings = { try Prepared("fixtures/settings.root.loom", mock: "fixtures/settings.root.mock.json", telegram: true) }
let chats = { try Prepared("fixtures/chatlist.list.loom", mock: "fixtures/chatlist.list.desktop.mock.json", telegram: true) }
let history = { try Prepared("fixtures/chat.history.list.drawn.loom", mock: "fixtures/chat.history.list.drawn.mock.json", telegram: true) }
let peer = { try Prepared("fixtures/peer.info.page.loom", mock: "fixtures/peer.info.page.mock.json", scenario: "user", telegram: true) }
let chat = { try Prepared("recipes/chat.recipe.loom", mock: "recipes/chat.recipe.mock.json", telegram: false) }
let profile = { try Prepared("recipes/profile.recipe.loom", mock: "recipes/profile.recipe.mock.json", telegram: false) }
let media = { try Prepared("recipes/media.recipe.loom", mock: "recipes/media.recipe.mock.json", telegram: false) }

func republish(_ slot: String) -> (LoomRuntime, Int) -> Void {
    { runtime, _ in runtime.set(slot, again(runtime.value(of: slot)!)) }
}

func member(_ value: Value, _ field: String) -> Value {
    guard case let .record(record) = value else { return .null }
    return record[field] ?? .null
}

func editing(_ value: Value, _ path: [String], _ edit: ([Value]) -> [Value]) -> Value {
    guard let field = path.first else { return .list(edit(value.asList ?? [])) }
    return with(value, [field: editing(member(value, field), Array(path.dropFirst()), edit)])
}

func with(_ value: Value, _ changes: [String: Value]) -> Value {
    guard case var .record(record) = value else { fatalError("not a record") }
    for (field, value) in changes { record[field] = value }
    return .record(record)
}

func turned(_ value: Value, _ step: Int) -> Value {
    switch value {
    case let .bool(flag): return .bool(!flag)
    case let .int(number): return .int(number + 1)
    case let .double(number): return .double(number == 1 ? 0.5 : 1)
    case .string: return .string("Text number \(step)")
    default: return value
    }
}

func rowChange(_ slot: String, _ path: [String] = [], rows: Int = 1, _ change: @escaping (Value, Int) -> Value) -> (LoomRuntime, Int) -> Void {
    { runtime, step in
        runtime.set(slot, editing(again(runtime.value(of: slot)!), path) { items in
            var items = items
            let window = min(items.count, 6)
            for offset in 0..<min(rows, window) { items[(step + offset) % window] = change(items[(step + offset) % window], step) }
            return items
        })
    }
}

func snapshots(_ name: String, _ slot: String, rows: Int = 1, _ change: @escaping (Value, Int) -> Value) -> Workload {
    Workload("rows-" + name + "-\(rows)", iterations: 20) {
        let stage = try Stage(try Scenario.named(name))
        func step(_ index: Int) {
            var items = stage.session.runtime.value(of: slot)!.asList!
            let bottom = name.hasPrefix("chat-")
            for offset in 0..<rows {
                let position = (index + offset) % max(5, rows)
                let at = bottom ? items.count - 1 - position : position
                items[at] = change(again(items[at]), index)
            }
            stage.session.runtime.set(slot, .list(items))
            _ = stage.session.layout(in: stage.size)
        }
        for index in 0..<20 { step(index) }
        return { index -> Stage in step(index + 20); return stage }
    } digest: { scan($0.session.runtime.root, &$1) }
}

let documents: [Workload] = [
    updating("chatlist-badge", chats, rowChange("rows", ["rest"]) { with($0, ["badge": .string("\($1)")]) }),
    updating("chatlist-text", chats, rowChange("rows", ["rest"]) { with($0, ["text": .list([.record(["text": .string("Message \($1)")])]), "date": .string("10:\($1)")]) }),
    updating("chatlist-all-dates", chats, rowChange("rows", ["rest"], rows: 6) { with($0, ["date": .string("10:\($1)")]) }),
    updating("peer-row-height", peer, rowChange("rows") { with($0, ["height": .int(120 + $1 % 2)]) }),
    updating("recipe-reaction", chat) { runtime, step in
        var items = runtime.value(of: "messages")!.asList!
        let at = items.count - 1 - step % 4
        items[at] = with(again(items[at]), ["reactions": .list([.string("+\(step)")])])
        runtime.set("messages", .list(items))
    },
    snapshots("chatlist-live", "chats") { with($0, ["unread": .int($1 + 1)]) },
    snapshots("chatlist-live", "chats", rows: 20) { with($0, ["unread": .int($1 + 1)]) },
    snapshots("chat-fling-live", "messages") { with($0, ["reactions": .list([.record(["id": .int($1), "emoji": .string("a"), "count": .int($1)])])]) },
    snapshots("chatlist-live", "chats", rows: 12) { value, step in
        guard case let .record(record) = value else { return value }
        let names = record.keys.filter { $0 != "id" }
        return with(value, Dictionary(uniqueKeysWithValues: names.map { ($0, turned(record[$0] ?? .null, step)) }))
    },
    snapshots("chat-fling-live", "messages", rows: 8) { value, step in
        guard case let .record(record) = value else { return value }
        let names = record.keys.filter { !["id", "kind", "photos", "peaks", "quote", "link"].contains($0) }.prefix(12)
        return with(value, Dictionary(uniqueKeysWithValues: names.map { ($0, turned(record[$0] ?? .null, step)) }))
    },
    snapshots("chat-fling-live", "messages", rows: 9) { value, step in
        guard case let .record(record) = value else { return value }
        let names = record.keys.filter { !["id", "kind", "photos", "peaks", "quote", "link"].contains($0) }
        return with(value, Dictionary(uniqueKeysWithValues: names.map { ($0, turned(record[$0] ?? .null, step)) }))
    },
    opening("settings", settings), opening("chatlist", chats), opening("history", history), opening("peer", peer),
    opening("chat-recipe", chat), opening("profile-recipe", profile), opening("media-recipe", media),
    updating("settings-republish", settings, republish("data")),
    updating("chatlist-republish", chats, republish("rows")),
    updating("peer-republish", peer, republish("rows")),
    updating("history-republish", history, republish("rows")),
    updating("chatlist-select", chats) { runtime, step in runtime.set("selected", .string("chat-\(step % 5 + 1)")) },
    updating("chat-recipe-draft", chat) { runtime, step in runtime.set("draft", .string("Hello \(step)")) },
]
try count(documents + Scenario.all.map(scene))
