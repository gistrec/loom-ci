import Foundation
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

func plain(_ value: Value) -> String {
    switch value {
    case let .record(record): return "{" + zip(record.keys, record.values).map { "\($0):\(plain($1))" }.joined(separator: ",") + "}"
    case let .list(items): return "[" + items.map(plain).joined(separator: ",") + "]"
    default: return "\(value)"
    }
}

let actions: [WritableKeyPath<Style, Int32?>] = [\.onAccessibilityAction, \.onAccessibilityAdjust, \.onAccessibilityPress, \.onAppear, \.onChange, \.onDisappear, \.onDoubleTap, \.onDrag, \.onDrop, \.onDropHover, \.onFlight, \.onFocus, \.onHover, \.onLink, \.onLongPress, \.onLook, \.onMagnify, \.onMenu, \.onMove, \.onPage, \.onPress, \.onRemove, \.onReveal, \.onRotate, \.onScroll, \.onScrub, \.onSwipe, \.onTap, \.onTextAction, \.onZoom, \.onZoomOut]

final class Handlers {
    private static var last: (runtime: LoomRuntime, handlers: Handlers)?
    private let document: Document
    private var known: [Int32: UInt64] = [:]

    static func of(_ runtime: LoomRuntime) -> Handlers {
        if let last, last.runtime === runtime { return last.handlers }
        let handlers = Handlers(runtime.document)
        last = (runtime, handlers)
        return handlers
    }

    init(_ document: Document) { self.document = document }

    func digest(_ action: Int32) -> UInt64 {
        if let known = known[action] { return known }
        var text = "", locals: [Int32] = [], open: [Int32] = []
        write(action, &text, &locals, &open)
        var digest = Digest()
        digest.add(text)
        known[action] = digest.state
        return digest.state
    }

    private func write(_ action: Int32, _ text: inout String, _ locals: inout [Int32], _ open: inout [Int32]) {
        guard document.actions.indices.contains(Int(action)) else { return text += "none;" }
        if let place = open.firstIndex(of: action) { return text += "again\(place);" }
        open.append(action)
        text += document.actions[Int(action)].exclusive ? "exclusive{" : "{"
        write(document.actions[Int(action)].ops, &text, &locals, &open)
        text += "}"
        open.removeLast()
    }

    private func write(_ ops: [ActionOp], _ text: inout String, _ locals: inout [Int32], _ open: inout [Int32]) {
        for op in ops {
            switch op {
            case let .set(slot, expr): text += "set\(slot)"; write(expr: expr, &text, &locals)
            case let .append(slot, expr): text += "append\(slot)"; write(expr: expr, &text, &locals)
            case let .remove(slot, index): text += "remove\(slot)"; write(expr: index, &text, &locals)
            case let .toggle(slot): text += "toggle\(slot)"
            case let .emit(name, args): text += "emit\(name)"; for expr in args { write(expr: expr, &text, &locals) }
            case let .setField(slot, index, field, expr): text += "field\(slot).\(field)"; write(expr: index, &text, &locals); write(expr: expr, &text, &locals)
            case let .animate(duration, inner): text += "animate"; write(expr: duration, &text, &locals); write(inner, &text, &locals, &open)
            case let .timer(kind, key, delay, target, inner):
                text += "timer\(kind)"
                if let key { write(expr: key, &text, &locals) }
                write(expr: delay, &text, &locals)
                if case let .local(index) = target { note(index, &text, &locals) } else { text += "\(target)" }
                write(inner, &text, &locals, &open)
            case let .cancelTimer(expr): text += "cancel"; write(expr: expr, &text, &locals)
            case let .ifElse(condition, then, otherwise):
                text += "if"
                write(expr: condition, &text, &locals)
                write(then, &text, &locals, &open)
                text += "else"
                write(otherwise, &text, &locals, &open)
                text += "end"
            case let .host(function, args): text += "host\(document.functions[Int(function)])"; for expr in args { write(expr: expr, &text, &locals) }
            case let .bind(expr): text += "bind"; write(expr: expr, &text, &locals)
            case let .setLocal(index, expr): text += "local"; note(index, &text, &locals); write(expr: expr, &text, &locals)
            case let .setIndex(slot, index, expr): text += "index\(slot)"; write(expr: index, &text, &locals); write(expr: expr, &text, &locals)
            case let .awaitHost(function, args, timeout, _, resume, _, onError):
                text += "await\(document.functions[Int(function)])"
                for expr in args + [timeout] where expr >= 0 { write(expr: expr, &text, &locals) }
                write(resume, &text, &locals, &open)
                write(onError, &text, &locals, &open)
            case let .awaitGroup(race, branches, _, _, resume, _, onError):
                text += "group\(race)\(branches.count)"
                write(resume, &text, &locals, &open)
                write(onError, &text, &locals, &open)
            case let .jump(action): text += "jump"; write(action, &text, &locals, &open)
            }
            text += ";"
        }
    }

    private func note(_ local: Int32, _ text: inout String, _ locals: inout [Int32]) {
        if let place = locals.firstIndex(of: local) { text += "l\(place)" } else { text += "l\(locals.count)"; locals.append(local) }
    }

    private func write(expr: Int32, _ text: inout String, _ locals: inout [Int32], _ depth: Int = 0) {
        guard document.exprs.indices.contains(Int(expr)), depth < 6 else { return text += "?" }
        text += "("
        for instruction in document.exprs[Int(expr)].code {
            switch instruction {
            case let .local(index) where depth == 0: note(index, &text, &locals)
            case let .localField(index, site) where depth == 0: note(index, &text, &locals); text += site.name
            case let .localIndex(index, item) where depth == 0: note(index, &text, &locals); note(item, &text, &locals)
            case let .host(function, count): text += "host\(document.functions[Int(function)])\(count)"
            case let .apply(body, count): text += "apply\(count)"; write(expr: body, &text, &locals, depth + 1)
            case let .each(op, body, count): text += "each\(op)\(count)"; write(expr: body, &text, &locals, depth + 1)
            case .frame, .store: text += "."
            case let .push(value): text += "push" + plain(value)
            case let .field(site): text += "field" + site.name
            case let .makeRecord(literal): text += "record" + literal.keys.joined(separator: "+")
            default: text += "\(instruction)"
            }
            text += ","
        }
        text += ")"
    }
}

func swapIsSeen() throws -> Bool {
    let source = "state n = 0\nVStack {\n    Text(\"a\").onTap { n = 1 }\n    Text(\"b\").onTap { n = 2 }\n}"
    func shown(_ document: Document) -> UInt64 {
        let session = LoomLayoutSession(document: document, state: [:], measurer: Ruler(), trust: .app, visibleRowsOnly: true)
        _ = session.layout(in: CGSize(width: 100, height: 100))
        var digest = Digest()
        scan(session.runtime, &digest)
        return digest.state
    }
    let document = try LoomCompiler.compile(source)
    var renumbered = document, swapped = document
    guard document.actions.count == 2 else { return false }
    swapped.actions.swapAt(0, 1)
    renumbered.actions.swapAt(0, 1)
    renumbered.nodes = document.nodes.map { node in
        var node = node
        for index in node.props.indices { if case let .action(action) = node.props[index].value { node.props[index].value = .action(1 - action) } }
        return node
    }
    return shown(swapped) != shown(document) && shown(renumbered) == shown(document)
}

func scan(_ runtime: LoomRuntime, _ digest: inout Digest) { scan(runtime.root, Handlers.of(runtime), &digest) }

func scan(_ element: Element, _ handlers: Handlers, _ digest: inout Digest) {
    if element.kind == .bind {
        for child in element.children { scan(child, handlers, &digest) }
        return
    }
    digest.add(Double(element.frame.minX)); digest.add(Double(element.frame.minY))
    digest.add(Double(element.frame.width)); digest.add(Double(element.frame.height))
    var style = element.style.snapshot
    digest.add(style.text)
    for action in actions {
        guard let number = style[keyPath: action] else { continue }
        digest.add(handlers.digest(number))
        style[keyPath: action] = 0
    }
    digest.add(style.hashValue)
    for child in element.children { scan(child, handlers, &digest) }
    digest.add(0xE0 as UInt8)
}

func add(_ value: Value, _ digest: inout Digest) {
    switch value {
    case let .list(items):
        digest.add(items.count)
        for item in items { add(item, &digest) }
    case let .record(record):
        digest.add(record.count)
        for (key, item) in zip(record.keys, record.values) { digest.add(key); add(item, &digest) }
    default: digest.add(value.text)
    }
}

func record(_ fields: [String: Value]) -> Value { .record(LoomRecord(fields)) }
func list(_ count: Int, _ make: (Int) -> Value) -> Value { .list((0..<count).map(make)) }

let latin = ["Olivia Bennett", "Marcus Reed", "Design Team", "Weekend Trips", "Anna Petrova", "Book Club", "Lisbon Friends", "Noah Fischer"]
let cyrillic = ["Мария Соколова", "Иван Петров", "Рабочий чат", "Книжный клуб", "Анна Ким", "Соседи по дому", "Олег Смирнов", "Поездка в Казань"]
func name(_ index: Int) -> String { (index % 3 == 0 ? cyrillic : latin)[index * 7 % 8] + " \(index * 37 % 1_000)" }
func id(_ index: Int) -> String { String(5_000_000_000 + index * 7_919) }

func parsed(_ path: String) throws -> [String: Value] {
    guard case let .record(record)? = LoomJSON.decodeUTF8(try Data(contentsOf: file(path)), maxBytes: 1_000_000, maxNodes: 100_000) else { fatalError(path) }
    return Dictionary(uniqueKeysWithValues: zip(record.keys, record.values))
}

func fields(_ value: Value?) -> [String: Value] {
    guard case let .record(record)? = value else { return [:] }
    return Dictionary(uniqueKeysWithValues: zip(record.keys, record.values))
}

struct Fixture {
    let compile: () throws -> Document
    let state: [String: Value]
    let size: CGSize
    let libraries: LoomLibraries
    let ruler = Ruler()

    init(_ path: String, mock: String, scenario: String? = nil) throws {
        let source = try text(path), parts = try prelude()
        let url = file(path).standardizedFileURL.resolvingSymlinksInPath()
        let base = url.deletingLastPathComponent()
        let registry = try CountDriver.libraries()
        compile = {
            try LoomCompiler.compile(source, prelude: parts, libraries: registry, resources: LoomSVG.fileResolver(base: base), modules: LoomScreenBuild.moduleFiles(root: base), sourceID: url.path)
        }
        let mocked = try parsed(mock)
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

    func open(_ document: Document) -> LoomLayoutSession {
        let session = LoomLayoutSession(document: document, state: state, measurer: ruler, libraries: libraries, trust: .app, visibleRowsOnly: true)
        _ = session.layout(in: size)
        return session
    }
}

func compiling(_ name: String, _ make: @escaping () throws -> Fixture) -> Workload {
    Workload("compile-" + name, iterations: 2) {
        let fixture = try make()
        return { _ in (fixture, try fixture.compile()) }
    } digest: { scan($0.0.open($0.1).runtime, &$1) }
}

func opening(_ name: String, _ make: @escaping () throws -> Fixture) -> Workload {
    Workload("open-" + name, iterations: 10) {
        let fixture = try make(), document = try fixture.compile()
        for _ in 0..<3 { _ = fixture.open(document) }
        return { _ -> LoomLayoutSession in fixture.open(document) }
    } digest: { scan($0.runtime, &$1) }
}

func updating(_ name: String, _ make: @escaping () throws -> Fixture, _ change: @escaping (LoomRuntime, Int) -> Void) -> Workload {
    Workload("update-" + name, iterations: 20) {
        let fixture = try make(), session = fixture.open(try fixture.compile())
        for step in 0..<20 { change(session.runtime, step); _ = session.layout(in: fixture.size) }
        return { step -> LoomLayoutSession in
            change(session.runtime, step + 20)
            _ = session.layout(in: fixture.size)
            return session
        }
    } digest: { scan($0.runtime, &$1) }
}

func again(_ value: Value) -> Value {
    switch value {
    case let .list(items): return .list(items.map(again))
    case let .record(record): return .record(LoomRecord(pairs: zip(record.keys, record.values).map { ($0, again($1)) }))
    default: return value
    }
}

func republish(_ slot: String) -> (LoomRuntime, Int) -> Void {
    { runtime, _ in runtime.set(slot, again(runtime.value(of: slot)!)) }
}

func with(_ value: Value, _ changes: [String: Value]) -> Value {
    guard case var .record(record) = value else { fatalError("not a record") }
    for (field, value) in changes { record[field] = value }
    return .record(record)
}

func rowChange(_ rows: Int, _ change: @escaping (Value, Int) -> Value) -> (LoomRuntime, Int) -> Void {
    { runtime, step in
        let value = again(runtime.value(of: "rows")!)
        var items = fields(value)["rest"]!.asList!
        let window = min(items.count, 6)
        for offset in 0..<min(rows, window) { items[(step + offset) % window] = change(items[(step + offset) % window], step) }
        runtime.set("rows", with(value, ["rest": .list(items)]))
    }
}

let settings = { try Fixture("fixtures/settings.root.loom", mock: "fixtures/settings.root.mock.json") }
let chats = { try Fixture("fixtures/chatlist.list.loom", mock: "fixtures/chatlist.list.desktop.mock.json") }
let history = { try Fixture("fixtures/chat.history.list.drawn.loom", mock: "fixtures/chat.history.list.drawn.mock.json") }
let peer = { try Fixture("fixtures/peer.info.page.loom", mock: "fixtures/peer.info.page.mock.json", scenario: "user") }

let typed = ["s", "sh", "shi", "ship", "ship ", "ship i", "ship it", "ship i", "ship"]

func searching(_ step: Int) -> Value {
    func person(_ index: Int) -> Value {
        record(["id": .string(id(index)), "title": .string(name(index)), "username": .string("user\(index)"), "status": .string("last seen recently"), "isVerified": .bool(index % 7 == 0)])
    }
    let messages = list(20) { record(["id": .string("message.10.0.\($0 + step)"), "peerId": .string("10"), "version": .int($0 + step)]) }
    return record(["mode": .string("active"), "target": .string("common"), "query": .string(typed[step % typed.count]), "listType": .string(""), "publicPosts": .bool(false), "myMessages": .bool(false),
                   "messagesSource": .string("allChats"), "accountPeerId": .string("1"), "localPeers": list(12) { person($0 + step % 3) }, "remoteLocalPeers": list(3) { person($0 + 40) },
                   "remoteGlobalPeers": list(10) { person($0 + 60) }, "adPeers": .list([]), "messages": messages, "loading": .bool(false),
                   "visibility": record(["isPrivate": .bool(false), "hiddenIds": .list([])])])
}

func bare(_ source: String) throws -> LoomLayoutSession {
    let session = LoomLayoutSession(document: try LoomCompiler.compile(source), state: [:], measurer: Ruler(), trust: .app, visibleRowsOnly: true)
    _ = session.layout(in: CGSize(width: 420, height: 720))
    return session
}

func made(_ name: String, _ body: String, row: Bool = false) -> Workload {
    Workload("made-" + name, iterations: 20) {
        let header = """
        state n = 0
        state data = ["a": 1, "b": 2, "c": 3, "d": 4]
        func load(k) = k <= 0 ? 0 : 1 + load(k - 1)
        func label(k) {
            let half = floor(k / 2)
            return str(half) + ":" + str(k - half)
        }
        func parts(d) {
            let sum = d.a + d.b
            return [...d, "sum": sum, "text": str(sum), "inner": [sum, d.c]]
        }

        """
        let session = try bare(header + body)
        func change(_ step: Int) {
            session.runtime.set("n", .int(step))
            session.runtime.set("data", record(["a": .int(step), "b": 2, "c": 3, "d": 4]))
            _ = session.layout(in: CGSize(width: 420, height: 720))
        }
        for step in 0..<20 { change(step) }
        return { step -> LoomLayoutSession in change(step + 20); return session }
    } digest: { scan($0.runtime, &$1) }
}

func madeOpen(_ name: String, _ body: String) -> Workload {
    Workload("made-open-" + name, iterations: 10) {
        let document = try LoomCompiler.compile("state n = 0\nstate data = [\"a\": 1, \"b\": 2]\nfunc label(k) {\n    let half = floor(k / 2)\n    return str(half) + \":\" + str(k - half)\n}\n" + body)
        return { _ -> LoomLayoutSession in
            let session = LoomLayoutSession(document: document, state: [:], measurer: Ruler(), trust: .app, visibleRowsOnly: true)
            _ = session.layout(in: CGSize(width: 420, height: 720))
            return session
        }
    } digest: { scan($0.runtime, &$1) }
}

func madeCompile(_ name: String, _ source: String) -> Workload {
    Workload("compile-made-" + name, iterations: 2) { { _ in try LoomCompiler.compile(source) } } digest: { document, digest in
        let session = LoomLayoutSession(document: document, state: [:], measurer: Ruler(), trust: .app, visibleRowsOnly: true)
        _ = session.layout(in: CGSize(width: 420, height: 720))
        scan(session.runtime, &digest)
    }
}

func nudged(_ value: Value, _ step: Int) -> Value {
    switch value {
    case .null: return .int(1)
    case let .bool(flag): return .bool(!flag)
    case let .int(number): return .int(number + 1)
    case let .double(number): return .double(number + 0.5)
    case let .string(text): return .string(step % 2 == 0 ? text + "x" : "")
    case let .list(items):
        guard let first = items.first else { return .list([.int(1)]) }
        return .list(step % 2 == 0 ? [nudged(first, step)] + items.dropFirst() : Array(items.dropLast()))
    case let .record(record):
        let pairs = Array(zip(record.keys, record.values))
        guard !pairs.isEmpty else { return .record(["id": .int(1)]) }
        return .record(LoomRecord(pairs: pairs.enumerated().map { ($1.0, $0 == step % pairs.count ? nudged($1.1, step / pairs.count) : $1.1) }))
    default: return value
    }
}

struct Survey {
    static func shown(_ document: Document, _ state: [String: Value], _ size: CGSize, _ registry: LoomLibraries) -> String {
        let session = LoomLayoutSession(document: document, state: state, measurer: Ruler(), libraries: registry, trust: .app, visibleRowsOnly: true)
        var digest = Digest()
        func note() {
            _ = session.layout(in: size)
            scan(session.runtime, &digest)
        }
        note()
        for slot in document.state.prefix(48) where !slot.name.hasPrefix("$") {
            guard let old = session.runtime.value(of: slot.name) else { continue }
            for step in 0..<4 {
                session.runtime.set(slot.name, nudged(old, step))
                note()
            }
            session.runtime.set(slot.name, .null)
            note()
            session.runtime.set(slot.name, old)
            note()
        }
        for index in 0..<8 {
            var taps: [(Element, Int32)] = []
            session.runtime.root.forEachDescendant { if let tap = $0.style.onTap { taps.append(($0, tap)) } }
            guard taps.indices.contains(index) else { break }
            session.runtime.perform(action: taps[index].1, on: taps[index].0)
            note()
        }
        return String(digest.state, radix: 16)
    }

    static func row(_ path: String, _ parts: LoomCompiler.PreparedPrelude, _ registry: LoomLibraries) -> String {
        let url = file(path).standardizedFileURL.resolvingSymlinksInPath()
        let base = url.deletingLastPathComponent()
        do {
            let source = try text(path)
            func compile() throws -> Document {
                try LoomCompiler.compile(source, prelude: parts, libraries: registry, resources: LoomSVG.fileResolver(base: base), modules: LoomScreenBuild.moduleFiles(root: base), sourceID: url.path)
            }
            let document = try compile()
            let binds = document.nodes.reduce(0) { $1.kind == .bind ? $0 + 1 : $0 }
            let instructions = document.exprs.reduce(0) { $0 + $1.code.count }
            let encoded = document.encoded()
            let kernels = document.exprs.indices.reduce(0) { document.exprs[$1].compiles && VM.kernelListing(program: document.exprs, index: $1, speculate: false) != nil ? $0 + 1 : $0 }
            var digests: [String] = []
            let name = String(path.dropLast(5)) + ".mock.json"
            let mocked = FileManager.default.fileExists(atPath: file(name).path) ? (try? parsed(name)) ?? [:] : [:]
            let size = CGSize(width: mocked["width"]?.asDouble ?? 420, height: mocked["height"]?.asDouble ?? 720)
            let state = fields(mocked["state"])
            let reloaded = try Document(data: encoded, limits: .bundled)
            digests.append(shown(reloaded, state, size, registry))
            for (_, scenario) in fields(mocked["scenarios"]).sorted(by: { $0.key < $1.key }).prefix(5) {
                digests.append(shown(reloaded, state.merging(fields(fields(scenario)["state"])) { $1 }, size, registry))
            }
            return ([document.nodes.count, binds, document.exprs.count, instructions, kernels, encoded.count, document.exprs.filter(\.compiles).count].map(String.init) + digests).joined(separator: ",")
        } catch {
            return "!" + "\(error)".unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "-" }.joined().prefix(90)
        }
    }

    static func names() throws -> [String] {
        let paths = try sources(".").filter { $0 != "prelude.loom" }
        let running = try (0..<4).map { job -> (Process, URL) in
            let output = FileManager.default.temporaryDirectory.appendingPathComponent("survey-\(ProcessInfo.processInfo.processIdentifier)-\(job)")
            _ = FileManager.default.createFile(atPath: output.path, contents: nil)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            process.arguments = ["part", String(job), "4"]
            process.standardOutput = try FileHandle(forWritingTo: output)
            process.standardError = FileHandle.nullDevice
            try process.run()
            return (process, output)
        }
        var rows: [String] = []
        for (process, output) in running {
            process.waitUntilExit()
            let lines = try String(contentsOf: output, encoding: .utf8).split(separator: "\n").map(String.init)
            rows += lines.filter { !$0.hasPrefix("start-") }
            if process.terminationStatus != 0 { rows.append("CRASH-" + (lines.last ?? "")) }
        }
        var result = ["survey"]
        for row in rows.sorted() {
            if result[result.count - 1].utf8.count + row.utf8.count > 60_000 { result.append("survey") }
            result[result.count - 1] += ";" + row
        }
        guard !paths.isEmpty else { fatalError("no documents") }
        return result
    }

    static func part(_ job: Int, _ jobs: Int) throws {
        let parts = try prelude(), registry = try libraries()
        for (index, path) in try sources(".").filter({ $0 != "prelude.loom" }).enumerated() where index % jobs == job {
            print("start-" + path)
            fflush(nil)
            print(path.dropLast(5) + "," + row(path, parts, registry))
            fflush(nil)
        }
    }
}

func own(_ name: String, _ scenario: String? = nil) -> () throws -> Fixture { { try Fixture(name + ".loom", mock: name + ".mock.json", scenario: scenario) } }

let two = "component Two(d) { HStack { Text(str(d)) Text(str(d)) } }\n"
let deep = (1...8).reduce("component Deep0(d) { HStack { Text(d.text) Text(str(d.sum)) } }\n") { $0 + "component Deep\($1)(d) { VStack { Text(d.text) Deep\($1 - 1)(d: [...d, \"sum\": label(d.sum)]) } }\n" }
let wide = "component Wide(" + (0..<40).map { "p\($0)" }.joined(separator: ", ") + ") { VStack {\n" + (0..<40).map { "Text(str(p\($0)))\nText(p\($0) == nil ? \"\" : str(p\($0)))" }.joined(separator: "\n") + "\n} }\n"
let branches = "component Leaf(d) { VStack { if d { Text(str(d)) } else { Text(\"none\") } } }\n" + (1...12).map { "component Level\($0)(d) { VStack { if n > \($0) { \($0 == 1 ? "Leaf" : "Level\($0 - 1)")(d: d) } else { \($0 == 1 ? "Leaf" : "Level\($0 - 1)")(d: label(n + \($0))) } } }\n" }.joined()

guard try swapIsSeen() else { fatalError("a swapped handler is not seen") }

let arguments = CommandLine.arguments
if arguments.count == 4, arguments[1] == "part" {
    try Survey.part(Int(arguments[2])!, Int(arguments[3])!)
} else if FileManager.default.fileExists(atPath: file("survey.txt").path) {
    try count([Workload("survey", iterations: 1) {
        if arguments.count > 1, arguments[1] == "hash" { print(try Survey.names().joined()) }
        return { (index: Int) -> Int in index }
    } digest: { $1.add($0) }])
} else {
    try count([
        compiling("settings", settings), compiling("chatlist", chats), compiling("history", history), compiling("peer", peer),
        opening("settings", settings), opening("chatlist", chats), opening("history", history), opening("peer", peer),
        updating("settings-republish", settings, republish("data")), updating("chatlist-republish", chats, republish("rows")),
        updating("history-republish", history, republish("rows")), updating("peer-republish", peer, republish("rows")),
        updating("chatlist-badge", chats, rowChange(1) { with($0, ["badge": .string("\($1)")]) }),
        updating("chatlist-all-dates", chats, rowChange(6) { with($0, ["date": .string("10:\($1)")]) }),
        updating("chatlist-select", chats) { runtime, step in runtime.set("selected", .string("chat-\(step % 5 + 1)")) },
        updating("search-typing", own("chatlist.search")) { $0.handle("applyRaw", [searching($1)]) },
        opening("search", own("chatlist.search")), opening("chatlist-header", own("chatlist.header")), opening("chatlist-folders", own("chatlist.folders")), opening("chat-header", own("chat.header.title")),
        opening("emoji", own("entertainment.emojies", "emoji")), updating("emoji-republish", own("entertainment.emojies", "emoji"), republish("data")),
        made("light", two + "VStack {\n" + String(repeating: "Two(d: label(n))\n", count: 60) + "}"),
        made("still", two + "VStack {\nText(str(n))\n" + String(repeating: "Two(d: label(3 + data.b))\n", count: 60) + "}"),
        made("record", "component Row(d) { HStack { Text(d.text) Text(str(d.sum)) Text(str(d.c)) } }\nVStack {\n" + String(repeating: "Row(d: parts(data))\n", count: 60) + "}"),
        made("one-field", "component Row(d) { HStack { Text(str(d.c)) Text(str(d.d)) } }\nVStack {\n" + String(repeating: "Row(d: parts(data))\n", count: 60) + "}"),
        made("rows", two + "VStack { for i in range(100) { Two(d: label(n + i)) } }"),
        made("deep", deep + "VStack {\n" + String(repeating: "Deep8(d: parts(data))\n", count: 6) + "}"),
        madeOpen("light", two + "VStack {\n" + String(repeating: "Two(d: label(n))\n", count: 60) + "}"),
        madeOpen("rows", two + "VStack { for i in range(100) { Two(d: label(n + i)) } }"),
        madeCompile("deep", "state data = [\"text\": \"a\", \"sum\": 2]\nstate n = 1\nfunc label(k) {\n    let t = str(k)\n    return t + t\n}\nfunc parts(d) {\n    let t = d.sum\n    return [...d, \"sum\": t]\n}\n" + deep + "VStack {\n" + String(repeating: "Deep8(d: parts(data))\n", count: 20) + "}"),
        madeCompile("wide", "state n = 1\nfunc label(k) {\n    let t = str(k)\n    return t + t\n}\n" + wide + "VStack {\n" + (0..<8).map { group in "Wide(" + (0..<40).map { "p\($0): label(n + \(group * 40 + $0))" }.joined(separator: ", ") + ")\n" }.joined() + "}"),
        madeCompile("branches", "state n = 1\nfunc label(k) {\n    let t = str(k)\n    return t + t\n}\n" + branches + "Level8(d: label(n))"),
        madeCompile("error-free", "state n = 1\n" + two + "VStack {\n" + String(repeating: "Two(d: n)\n", count: 400) + "}"),
        madeCompile("locals-limit", "state n = 1\nfunc label(k) {\n    let t = str(k)\n    return t + t\n}\ncomponent Row(d) { VStack { Text(str(d)) Text(str(d))\n" + (0..<255).map { "let v\($0) = n + \($0)" }.joined(separator: "\n") + "\nText(str(v254)) } }\nRow(d: label(n))"),
    ])
}
