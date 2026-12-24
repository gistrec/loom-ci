import Foundation
#if canImport(Glibc)
import Glibc
#endif
@testable import LoomCompiler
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
    if element.kind == .bind || element.kind == .group {
        for child in element.children { scan(child, &digest) }
        return
    }
    digest.add(Double(element.frame.minX)); digest.add(Double(element.frame.minY))
    digest.add(Double(element.frame.width)); digest.add(Double(element.frame.height))
    let style = element.style
    digest.add(style.text); digest.add(style.id); digest.add(style.image)
    digest.add(Double(style.opacity)); digest.add(Double(style.offsetY)); digest.add(Double(style.offsetX)); digest.add(Double(style.scale))
    digest.add(Double(style.cornerRadius)); digest.add(style.value); digest.add(style.hidden); digest.add(style.disabled)
    digest.add(String(describing: style.background)); digest.add(String(describing: style.foreground))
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



struct Strings: Sendable {
    static func load() -> [String: String] {
        let source = (try? text("Localizable.strings")) ?? ""
        var result: [String: String] = [:]
        for line in source.split(separator: "\n") where line.first == "\"" {
            guard let middle = line.range(of: "\" = \""), let end = line.range(of: "\";", options: .backwards), middle.upperBound <= end.lowerBound else { continue }
            func plain(_ part: Substring) -> String { String(part).replacing("\\n", with: "\n").replacing("\\\"", with: "\"") }
            result[plain(line[line.index(after: line.startIndex)..<middle.lowerBound])] = plain(line[middle.upperBound..<end.lowerBound])
        }
        return result
    }
}

final class World: LoomEnvironment {
    let loomLocale = Locale(identifier: "en_US")
    let loomTimeZone = TimeZone(identifier: "Europe/Moscow")!
    let strings = Strings.load()
    func localized(_ key: String) -> String { strings[key] ?? key }
}

func list(_ count: Int, _ make: (Int) -> Value) -> Value { .list((0..<count).map(make)) }


/// Repeats the records of a mock until the list has `count` of them. Ids and titles differ.
func grown(_ value: Value, _ path: ArraySlice<String>, _ count: Int) -> Value {
    if let key = path.first {
        guard case let .record(record) = value else { return value }
        return .record(LoomRecord(pairs: zip(record.keys, record.values).map { ($0, $0 == key ? grown($1, path.dropFirst(), count) : $1) }))
    }
    guard case let .list(items) = value, let last = items.last else { return value }
    return list(count) { index in
        if index < items.count - 1 { return items[index] }
        guard case let .record(record) = last else { return .string("\(last.text)\(index)") }
        return .record(LoomRecord(pairs: zip(record.keys, record.values).map { key, old in
            switch (key, old) {
            case ("id", .string), ("peerId", .string), ("code", .string), ("tokenId", .string): (key, .string("\(old.text)\(1_000 + index)"))
            case ("id", .int), ("peerId", .int), ("tokenId", .int): (key, .int(1_000 + index))
            case ("title", .string), ("name", .string), ("host", .string), ("shortTitle", .string): (key, .string("\(Shared.names[index * 7 % 10]) \(index)"))
            case ("current", _), ("selected", _): (key, .bool(false))
            default: (key, old)
            }
        }))
    }
}

/// The same value with one small change, as an update from the account brings it.
func nudged(_ value: Value, _ step: Int) -> Value? {
    switch value {
    case let .bool(flag): return .bool(flag != (step % 2 == 0))
    case let .int(number): return .int(number + 1 + step % 2)
    case let .double(number): return .double(number + 1 + Double(step % 2))
    case let .list(items):
        let middle = items.count / 2
        guard items.indices.contains(middle), let changed = nudged(items[middle], step) else { return nil }
        var next = items
        next[middle] = changed
        return .list(next)
    case let .record(record):
        let pairs = Array(zip(record.keys, record.values))
        func size(_ value: Value) -> Int { if case let .list(items) = value { items.count } else { 0 } }
        let largest = pairs.indices.max { size(pairs[$0].1) < size(pairs[$1].1) }
        let order = (largest.map { size(pairs[$0].1) > 0 ? [$0] : [] } ?? [])
            + pairs.indices.filter { ["title", "bytes", "activityDate", "seconds", "unread", "percent", "total", "localized"].contains(pairs[$0].0) }
            + pairs.indices.filter { if case .int = pairs[$0].1 { true } else if case .double = pairs[$0].1 { true } else { false } }
            + pairs.indices.filter { if case .bool = pairs[$0].1 { pairs[$0].0 != "ready" && pairs[$0].0 != "loaded" && pairs[$0].0 != "loading" } else { false } }
        for index in order {
            let changed: Value? = if case let .string(text) = pairs[index].1 { .string(text + (step % 2 == 0 ? " a" : " b")) } else { nudged(pairs[index].1, step) }
            guard let changed else { continue }
            var next = pairs
            next[index].1 = changed
            return .record(LoomRecord(pairs: next))
        }
        return nil
    default: return nil
    }
}

final class Feeds { var emit: [String: (Value) -> Void] = [:] }

struct Doc {
    let id: String
    let folder: String
    let file: String
    var scenario = ""
    var size: CGSize?
    var grow: [(String, Int)] = []
    var state: [String: Value] = [:]
    var answers: [String: Value] = [:]
    var queries = ["a", "an", "ann", "an", "a", ""]
    var prepare: (LoomRuntime) -> Void = { _ in }
}

struct Page {
    let doc: Doc
    let document: Document
    let session: LoomLayoutSession
    let size: CGSize
    let feeds: Feeds

    func layout() { _ = session.layout(in: size) }

    func all(_ visit: (Element) -> Void) { session.runtime.root.forEachDescendant(visit) }

    func first(_ match: (Element) -> Bool, in root: Element? = nil) -> Element? {
        let element: Element = root ?? session.runtime.root!
        if match(element) { return element }
        for child in element.children { if let found = first(match, in: child) { return found } }
        return nil
    }

    func tapTarget(_ id: String) -> Element? {
        guard let named = first({ $0.style.id == id }) else { return nil }
        if let inner = first({ $0.style.onTap != nil && !$0.style.disabled }, in: named) { return inner }
        var node = named.parent
        while let current = node { if current.style.onTap != nil { return current }; node = current.parent }
        return nil
    }

    func field(_ id: String) -> Element? {
        first { ($0.kind == .textField || $0.kind == .searchField) && ($0.style.id == id || id == "any") && ($0.style.binding != nil || $0.style.onChange != nil) }
    }

    /// One interaction and the layout after it. False when the page has nothing to interact with.
    func step(_ action: Substring, _ argument: String, _ index: Int) -> Bool {
        let runtime = session.runtime
        switch action {
        case "tap":
            guard let target = tapTarget(argument), let tap = target.style.onTap else { return false }
            runtime.perform(action: tap, on: target)
        case "type":
            guard let field = field(argument) else { return false }
            let value = Value.string(doc.queries[index % doc.queries.count])
            if field.style.binding != nil { runtime.writeBinding(field, value) } else { runtime.perform(action: field.style.onChange!, on: field, arguments: [value]) }
        case "push":
            guard let source = document.sources.first(where: { document.state[Int($0.slot)].name == argument }), let emit = feeds.emit[document.functions[Int(source.function)]],
                  let next = nudged(runtime.value(of: argument) ?? .null, index) else { return false }
            emit(next)
        case "scroll":
            guard let scroll = first({ $0.kind == .scroll && $0.maxScrollOffset > 0 }) else { return false }
            let next = scroll.scrollOffset.y + 400
            scroll.scrollOffset = CGPoint(x: 0, y: next > scroll.maxScrollOffset ? 0 : next)
        case "event":
            let parts = argument.split(separator: "~", omittingEmptySubsequences: false).map(String.init)
            let choices = parts.dropFirst().map { part -> Value in part.first == "#" ? .int(Int(part.dropFirst()) ?? 0) : .string(part) }
            guard runtime.handle(parts[0], choices.isEmpty ? [] : [choices[index % choices.count]]) else { return false }
        default: return false
        }
        layout()
        return true
    }
}

enum Shared {
    nonisolated(unsafe) static let world = World()
    nonisolated(unsafe) static let registry = try! libraries()
    nonisolated(unsafe) static let preludeSource = try! preludeText()
    nonisolated(unsafe) static let prelude = try! LoomCompiler.PreparedPrelude(preludeSource)
    static let out = "../../out/"
    static let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL.resolvingSymlinksInPath().path + "/"
    nonisolated(unsafe) static let names = ["Olivia Bennett", "Marcus Reed", "Мария Соколова", "Weekend Trips", "Анна Ким", "Book Club", "Иван Петров", "Noah Fischer", "Lisbon Friends", "Рабочий чат"]
}

struct Prepared {
    let doc: Doc
    let document: Document
    let state: [String: Value]
    let size: CGSize
    let feeds: Feeds
    let libraries: LoomLibraries

    func show() -> Page {
        let session = LoomLayoutSession(document: document, state: state, measurer: Ruler(), environment: Shared.world, libraries: libraries, trust: .app, visibleRowsOnly: true)
        session.runtime.activateSources()
        doc.prepare(session.runtime)
        let page = Page(doc: doc, document: document, session: session, size: size, feeds: feeds)
        page.layout()
        if session.runAppearanceHandlers() { page.layout() }
        return page
    }
}

/// Replaces ranges of UTF-16 offsets. Edits are kept as `[start, end, text]` by the name of the source.
typealias Edits = [String: [Edit]]
struct Edit: Codable, Equatable { let start: Int, end: Int, order: Int, text: String }

func apply(_ edits: [Edit]?, to text: String) -> String {
    guard let edits, !edits.isEmpty else { return text }
    let units = Array(text.utf16)
    var result: [UInt16] = []
    var at = 0
    for edit in edits.sorted(by: { ($0.start, $0.order) < ($1.start, $1.order) }) {
        result += units[at..<edit.start]
        result += Array(edit.text.utf16)
        at = edit.end
    }
    return String(decoding: result + units[at...], as: UTF16.self)
}

func prelude(_ edits: Edits) throws -> LoomCompiler.PreparedPrelude {
    guard edits.keys.contains(where: { $0.hasPrefix("prelude#") }), var bundle = LoomPreludeBundle(Shared.preludeSource) else { return Shared.prelude }
    bundle.core = apply(edits["prelude#0"], to: bundle.core)
    for index in bundle.families.indices { bundle.families[index].text = apply(edits["prelude#\(index + 1)"], to: bundle.families[index].text) }
    return try LoomCompiler.PreparedPrelude(bundle.text)
}

func resolver(_ base: URL, _ edits: Edits) -> LoomModuleResolver {
    let files = LoomScreenBuild.moduleFiles(root: base)
    return { path, importer in
        let found = try files(path, importer)
        guard let changed = edits[String(found.id.dropFirst(Shared.root.count))] else { return found }
        return LoomModuleSource(id: found.id, text: apply(changed, to: found.text))
    }
}

func compiled(_ path: String, _ libraries: LoomLibraries, _ edits: Edits = [:]) throws -> Document {
    let url = file(path + ".loom").standardizedFileURL.resolvingSymlinksInPath()
    let base = url.deletingLastPathComponent()
    return try LoomCompiler.compile(apply(edits[path + ".loom"], to: try text(path + ".loom")), prelude: try prelude(edits), libraries: libraries,
                                    resources: LoomSVG.fileResolver(base: base), modules: resolver(base, edits), sourceID: url.path)
}

func prepared(_ doc: Doc, _ edits: Edits = [:]) throws -> Prepared {
    let path = "\(doc.folder)/Loom/\(doc.file)"
    let mocked = FileManager.default.fileExists(atPath: file(path + ".mock.json").path) ? try parsed(path + ".mock.json") : [:]
    let scenario = doc.scenario.isEmpty ? [:] : fields(fields(mocked["scenarios"])[doc.scenario])
    var state = fields(mocked["state"]).merging(fields(scenario["state"])) { $1 }
    var answers = fields(mocked["libraries"]).merging(fields(scenario["libraries"])) { $1 }.compactMapValues { fields($0)["value"] }
    for (route, count) in doc.grow {
        let keys = route.split(separator: "/").map(String.init)
        if let old = state[keys[0]] { state[keys[0]] = grown(old, keys.dropFirst(), count) }
        if let old = answers[keys[0]] { answers[keys[0]] = grown(old, keys.dropFirst(), count) }
    }
    state.merge(doc.state) { $1 }
    answers.merge(doc.answers) { $1 }
    let feeds = Feeds()
    let own = LoomLibraries.standard.merged(with: Shared.registry)
    for library in Shared.registry.libraries.values {
        for function in library.functions {
            switch function.kind {
            case .source where LoomLibraries.standard.function(function.name, kind: .source) == nil || answers[function.name] != nil:
                let answer = answers[function.name], name = function.name
                own.implementSource(name) { _, _, emit in
                    feeds.emit[name] = emit
                    if let answer { emit(answer) }
                    return {}
                }
            case .pure: if let answer = answers[function.name] { own.implement(function.name) { _ in answer } }
            case .action where LoomLibraries.standard.function(function.name, kind: .action) == nil: own.implementAction(function.name) { _, _ in }
            default: break
            }
        }
    }
    own.implement("app.wordTokens") { arguments in
        .list((arguments.first?.text ?? "").lowercased().split { !$0.isLetter && !$0.isNumber }.map { .list($0.utf16.map { .int(Int($0)) }) })
    }
    own.implement("app.formatPhone") { arguments in arguments.first ?? .null }
    own.implement("app.now") { _ in .int(1_798_000_000) }
    own.implement("app.dateMoment") { arguments in
        let at = Int(arguments.first?.asDouble ?? 0) + 10_800, second = at % 86_400
        let hours = second / 3_600, minutes = second / 60 % 60, day = at / 86_400
        let pairs: [(String, Value)] = [("start", .int(at - second - 10_800)), ("title", .string("Day \(day)")), ("today", .bool(day == 20_810)), ("hours", .int(hours)),
                                        ("minutes", .int(minutes)), ("seconds", .int(second % 60)), ("time", .string("\(hours):\(minutes)"))]
        return .record(LoomRecord(pairs: pairs))
    }
    let document = try Document(data: compiled(path, own, edits).encoded(), limits: .bundled)
    let size = doc.size ?? CGSize(width: mocked["width"]?.asDouble ?? 420, height: mocked["height"]?.asDouble ?? 720)
    return Prepared(doc: doc, document: document, state: state, size: size, feeds: feeds, libraries: own)
}


struct Reads {
    var together = 0, always = 0, copies = 0
    var perItem = false
}
typealias Counts = [Int: Reads]

func adding(_ a: Counts, _ b: Counts) -> Counts {
    if a.isEmpty { return b }
    return a.merging(b) { Reads(together: $0.together + $1.together, always: $0.always + $1.always, copies: $0.copies + $1.copies, perItem: $0.perItem || $1.perItem) }
}

func either(_ a: Counts, _ b: Counts) -> Counts {
    var result: Counts = [:]
    for id in Set(a.keys).union(b.keys) {
        let x = a[id] ?? Reads(), y = b[id] ?? Reads()
        result[id] = Reads(together: max(x.together, y.together), always: min(x.always, y.always), copies: x.copies + y.copies, perItem: x.perItem || y.perItem)
    }
    return result
}

func repeated(_ a: Counts) -> Counts {
    a.mapValues { Reads(together: $0.together, always: 0, copies: $0.copies, perItem: true) }
}

final class Param {
    let expression: ExprAST?
    let env: Env
    var instance: Int?
    var counted: Counts?
    init(_ expression: ExprAST?, _ env: Env, _ instance: Int? = nil) { self.expression = expression; self.env = env; self.instance = instance }
}

final class Env {
    let parent: Env?
    let module: Int
    var params: [String: Param] = [:]
    var locals: Set<String> = []
    var constants: [String: Value] = [:]
    var isComponent = false
    var slots: (caller: Env, bodies: [String: (names: [String], body: [ViewAST])])?
    init(parent: Env?, module: Int) { self.parent = parent; self.module = module }

    enum Found { case param(Param), local(Value?) }
    func find(_ name: String) -> Found? {
        var env: Env? = self
        while let here = env {
            if let param = here.params[name] { return .param(param) }
            if here.locals.contains(name) { return .local(here.constants[name]) }
            env = here.parent
        }
        return nil
    }
    var component: Env? {
        var env: Env? = self
        while let here = env { if here.isComponent { return here }; env = here.parent }
        return nil
    }
}

struct Place: Hashable { let source: String, call: Int, argument: Int }

struct Site {
    let place: Place
    let line: Int
    let component: String, parameter: String
    let functions: [String]
    let kind: String
    var reads = Reads()
    var uses = 0
    var argumentStart = 0
    var isRoot = false
}

struct TooLarge: Error {}

final class Walker {
    var file: FileAST
    var graph: ModuleGraph
    let parts: LoomCompiler.PreludeParts
    let name: String
    let functions: Set<String>
    let roots: Set<Int>
    var sites: [Place: Site] = [:]
    var instances: [Place] = []
    var visits = 0
    var depth = 0

    init(_ path: String, _ parts: LoomCompiler.PreludeParts) throws {
        name = path + ".loom"
        self.parts = parts
        let url = URL(fileURLWithPath: name).standardizedFileURL.resolvingSymlinksInPath()
        var lexer = Lexer(try text(name))
        var parser = Parser(try lexer.documentTokens(), recordsViewSpans: true)
        let parsed = try parser.file()
        var linker = ModuleGraph.Linker(resolver: LoomScreenBuild.moduleFiles(root: url.deletingLastPathComponent()), entry: parsed)
        let linked = try linker.link(rootID: url.path)
        file = linked.0
        graph = linked.1
        roots = Set(parsed.roots.compactMap { if case let .call(_, _, _, _, _, loc) = $0 { loc.offset } else { nil } })
        for (name, component) in parts.components where file.components[name] == nil { file.components[name] = component }
        functions = Set(file.functions.map(\.name)).union(parts.functions.keys)
    }

    func source(_ offset: Int, _ module: Int) -> String {
        if module > 0 {
            let id = graph.sources[module] ?? "?"
            return id.hasPrefix(Shared.root) ? String(id.dropFirst(Shared.root.count)) : id
        }
        return offset >= LoomCompiler.preludeBase ? "prelude#\((offset - LoomCompiler.preludeBase) >> 32)" : name
    }

    func literal(_ e: ExprAST, _ env: Env, _ depth: Int = 0) -> (ExprAST, Env) {
        guard depth < 24 else { return (e, env) }
        switch e {
        case let .ident(name, _):
            if case let .param(p)? = env.find(name), let inner = p.expression { return literal(inner, p.env, depth + 1) }
        case let .field(base, name, _):
            let (b, s) = literal(base, env, depth + 1)
            if case let .record(fields) = b, let v = fields.last(where: { $0.0 == name }) { return literal(v.1, s, depth + 1) }
        case let .index(base, .literal(.int(k))):
            let (b, s) = literal(base, env, depth + 1)
            if case let .list(items) = b, items.indices.contains(k) { return literal(items[k], s, depth + 1) }
        default: break
        }
        return (e, env)
    }

    func value(_ e: ExprAST, _ env: Env, _ depth: Int = 0) -> Value? {
        guard depth < 24 else { return nil }
        func inner(_ e: ExprAST) -> Value? { value(e, env, depth + 1) }
        switch e {
        case let .literal(v): return v
        case let .enumCase(name, _): return .string(name)
        case let .ident(name, _):
            switch env.find(name) {
            case let .param(p)?: return p.expression.flatMap { value($0, p.env, depth + 1) }
            case let .local(known)?: return known
            case nil:
                let linked = graph.symbol(name, module: env.module)
                if let constant = graph.constants[linked] { return value(constant.0, Env(parent: nil, module: graph.origins[linked] ?? 0), depth + 1) }
                if file.constantNames.contains(name), let own = file.state.first(where: { $0.0 == name }) { return value(own.1, Env(parent: nil, module: 0), depth + 1) }
                return parts.constants.values["@prelude." + name]
            }
        case let .field(base, name, _):
            let (found, scope) = literal(e, env)
            if case .field = found {
                guard case let .record(record)? = inner(base) else { return nil }
                return zip(record.keys, record.values).first { $0.0 == name }?.1
            }
            return value(found, scope, depth + 1)
        case .index:
            let (found, scope) = literal(e, env)
            if case .index = found { return nil }
            return value(found, scope, depth + 1)
        case let .unary(op, x):
            guard op == .not, let v = inner(x) else { return nil }
            return .bool(!v.isTruthy)
        case let .binary(op, a, b):
            let x = inner(a)
            switch op {
            case .and:
                if let x, !x.isTruthy { return .bool(false) }
                guard let y = inner(b) else { return nil }
                return y.isTruthy ? x.map { .bool($0.isTruthy) } : .bool(false)
            case .or:
                if let x, x.isTruthy { return .bool(true) }
                guard let y = inner(b) else { return nil }
                return y.isTruthy ? .bool(true) : x.map { .bool($0.isTruthy) }
            case .coalesce:
                guard let x else { return nil }
                return x == .null ? inner(b) : x
            case .eq, .ne:
                if x == .null || x == nil { switch literal(a, env).0 { case .record, .list: if case .literal(.null) = literal(b, env).0 { return .bool(op == .ne) }; default: break } }
                guard let x, let y = inner(b) else { return nil }
                return .bool((x == y) == (op == .eq))
            case .lt, .le, .gt, .ge:
                guard let x = x?.asDouble, let y = inner(b)?.asDouble else { return nil }
                return .bool(op == .lt ? x < y : op == .le ? x <= y : op == .gt ? x > y : x >= y)
            default: return nil
            }
        case let .ternary(c, a, b): return inner(c).flatMap { inner($0.isTruthy ? a : b) }
        default: return nil
        }
    }

    func called(_ e: ExprAST, _ env: Env, _ into: inout [String], _ kind: inout String) {
        switch e {
        case .literal, .ident, .binding, .enumCase: break
        case let .interpolation(items), let .list(items): for item in items { called(item, env, &into, &kind) }
        case let .record(fields): for field in fields { called(field.1, env, &into, &kind) }
        case let .unary(_, x), let .field(x, _, _), let .lambda(_, x, _): called(x, env, &into, &kind)
        case let .binary(_, a, b), let .index(a, b): called(a, env, &into, &kind); called(b, env, &into, &kind)
        case let .ternary(a, b, c): for x in [a, b, c] { called(x, env, &into, &kind) }
        case let .call(name, args, _):
            let own = functions.contains(graph.symbol(name, module: env.module)) || env.module != 0 && parts.functions[name] != nil
            if own { kind = "function" } else if kind.isEmpty { kind = "library" }
            if !into.contains(name) { if own { into.insert(name, at: 0) } else { into.append(name) } }
            for x in args { called(x, env, &into, &kind) }
        case let .awaitCall(_, args, _, _): for x in args { called(x, env, &into, &kind) }
        }
    }

    func reads(_ e: ExprAST, _ env: Env) throws -> Counts {
        visits += 1
        guard visits < 6_000_000 else { throw TooLarge() }
        switch e {
        case .literal, .enumCase, .binding: return [:]
        case let .ident(name, _):
            guard case let .param(p)? = env.find(name), let inner = p.expression else { return [:] }
            let known: Counts
            if let counted = p.counted { known = counted } else {
                known = try reads(inner, p.env)
                p.counted = known
            }
            return p.instance.map { adding(known, [$0: Reads(together: 1, always: 1, copies: 1)]) } ?? known
        case let .interpolation(items), let .list(items): return try items.reduce([:]) { adding($0, try reads($1, env)) }
        case let .record(fields): return try fields.reduce([:]) { adding($0, try reads($1.1, env)) }
        case let .unary(_, x): return try reads(x, env)
        case let .field(x, _, _):
            let (found, scope) = literal(e, env)
            if case .field = found { return try reads(x, env) }
            return try reads(found, scope)
        case let .index(a, b):
            let (found, scope) = literal(e, env)
            if case .index = found { return adding(try reads(a, env), try reads(b, env)) }
            return try reads(found, scope)
        case let .lambda(names, x, _):
            let inner = Env(parent: env, module: env.module)
            inner.locals = Set(names)
            return repeated(try reads(x, inner))
        case let .binary(op, a, b):
            guard op.shortCircuits else { return adding(try reads(a, env), try reads(b, env)) }
            if let known = value(a, env) {
                let stops = op == .and ? !known.isTruthy : op == .or ? known.isTruthy : known != .null
                return stops ? [:] : try reads(b, env)
            }
            return adding(try reads(a, env), either(try reads(b, env), [:]))
        case let .ternary(c, a, b):
            if let known = value(c, env) { return try reads(known.isTruthy ? a : b, env) }
            return adding(try reads(c, env), either(try reads(a, env), try reads(b, env)))
        case let .call(name, args, _):
            var result: Counts = try args.reduce([:]) { adding($0, try reads($1, env)) }
            if case let .param(p)? = env.find(name), let closure = p.expression { result = adding(result, try reads(closure, p.env)) }
            return result
        case let .awaitCall(_, args, _, _): return try args.reduce([:]) { adding($0, try reads($1, env)) }
        }
    }

    func arguments(_ args: [Arg], _ env: Env) throws -> Counts {
        try args.reduce([:]) { if case let .expr(e) = $1.value { adding($0, try reads(e, env)) } else { $0 } }
    }

    func modifiers(_ list: [Modifier], _ env: Env) throws -> Counts {
        try list.reduce([:]) { adding(adding($0, try arguments($1.args, env)), try views($1.views ?? [], env)) }
    }

    func views(_ list: [ViewAST], _ outer: Env) throws -> Counts {
        var result: Counts = [:]
        var env = outer
        for view in list {
            visits += 1
            guard visits < 6_000_000 else { throw TooLarge() }
            if case let .local(name, e, _, _) = view {
                let inner = Env(parent: env, module: env.module)
                if case .lambda = literal(e, env).0 { inner.params[name] = Param(e, env) } else {
                    result = adding(result, try reads(e, env))
                    inner.locals = [name]
                    inner.constants[name] = value(e, env)
                }
                env = inner
                continue
            }
            result = adding(result, try self.view(view, env))
        }
        return result
    }

    func slot(_ name: String, _ arguments: [ExprAST], _ fallback: [ViewAST]?, _ env: Env, _ loc: Location?) throws -> Counts {
        guard let slots = env.component?.slots, let binding = slots.bodies[name] else { return try views(fallback ?? [], env) }
        let inner = Env(parent: slots.caller, module: slots.caller.module)
        var own: [Int] = []
        for (index, (parameter, argument)) in zip(binding.names, arguments).enumerated() {
            let instance = self.instance(argument, env, component: "slot " + name, parameter: parameter, call: loc, argument: index, start: 0)
            if let instance { own.append(instance) }
            inner.params[parameter] = Param(argument, env, instance)
        }
        var result = try views(binding.body, inner)
        finish(own, &result)
        return result
    }

    func instance(_ e: ExprAST, _ env: Env, component: String, parameter: String, call: Location?, argument: Int, start: Int) -> Int? {
        guard let call else { return nil }
        if case .lambda = e { return nil }
        var names: [String] = [], kind = ""
        called(e, env, &names, &kind)
        guard !names.isEmpty else { return nil }
        let place = Place(source: source(call.offset, env.module), call: call.offset, argument: argument)
        if sites[place] == nil {
            sites[place] = Site(place: place, line: call.line, component: component, parameter: parameter, functions: names, kind: kind,
                                argumentStart: start, isRoot: env.module == 0 && call.offset < LoomCompiler.preludeBase && roots.contains(call.offset))
        }
        instances.append(place)
        return instances.count - 1
    }

    func finish(_ own: [Int], _ result: inout Counts) {
        for id in own {
            let found = result.removeValue(forKey: id) ?? Reads()
            let place = instances[id], old = sites[place]!.reads
            sites[place]!.uses += 1
            sites[place]!.reads = Reads(together: max(old.together, found.together), always: max(old.always, found.always), copies: max(old.copies, found.copies), perItem: old.perItem || found.perItem)
        }
    }

    func view(_ view: ViewAST, _ env: Env) throws -> Counts {
        switch view {
        case .local: return [:]
        case .content: return try slot("content", [], [], env, nil)
        case let .slot(name, arguments, fallback, loc): return try slot(name, arguments, fallback, env, loc)
        case let .conditional(condition, then, otherwise):
            if let known = value(condition, env) { return try views(known.isTruthy ? then : otherwise ?? [], env) }
            return adding(try reads(condition, env), either(try views(then, env), try views(otherwise ?? [], env)))
        case let .forEach(item, index, items, key, body, modifiers, _):
            let inner = Env(parent: env, module: env.module)
            inner.locals = [item, index ?? "@index"]
            var row = try views(body, inner)
            if let key { row = adding(row, try reads(key, inner)) }
            for modifier in modifiers { row = adding(row, try arguments(modifier.args, inner)) }
            return adding(try reads(items, env), repeated(row))
        case let .inlineFor(item, index, items, body, _):
            let (found, scope) = literal(items, env)
            var result: Counts = [:]
            func row(_ e: ExprAST?, _ scope: Env, _ place: Int) throws {
                let inner = Env(parent: env, module: env.module)
                if let e { inner.params[item] = Param(e, scope) } else { inner.locals = [item] }
                if let index { inner.params[index] = Param(.literal(.int(place)), env) }
                result = adding(result, try views(body, inner))
            }
            if case let .list(elements) = found { for (place, element) in elements.enumerated() { try row(element, scope, place) } }
            else if case let .list(elements)? = value(items, env) { for (place, element) in elements.enumerated() { try row(.literal(element), scope, place) } }
            else { try row(nil, scope, 0) }
            return result
        case let .call(name, args, children, _, modifiers, loc):
            let linked = graph.symbol(name, module: env.module)
            guard let component = file.components[linked] ?? (env.module != 0 ? parts.components[name] : nil) else {
                return adding(adding(try arguments(args, env), try views(children ?? [], env)), try self.modifiers(modifiers, env))
            }
            depth += 1
            defer { depth -= 1 }
            guard depth < 33 else { throw TooLarge() }
            let inner = Env(parent: nil, module: file.components[linked] == nil ? 0 : graph.origins[linked] ?? 0)
            inner.isComponent = true
            var position = 0
            var own: [Int] = []
            let positional = args.indices.filter { args[$0].label == nil }
            for (parameter, fallback) in component.params {
                var place = args.firstIndex { $0.label == parameter }
                if place == nil, position < positional.count { place = positional[position]; position += 1 }
                if let place, case let .expr(e) = args[place].value {
                    let instance = self.instance(e, env, component: name, parameter: parameter, call: loc, argument: place, start: args[place].loc?.offset ?? 0)
                    if let instance { own.append(instance) }
                    inner.params[parameter] = Param(e, env, instance)
                } else { inner.params[parameter] = Param(fallback, inner) }
            }
            if let children {
                var bodies: [String: (names: [String], body: [ViewAST])] = [:]
                var content: [ViewAST] = []
                for child in children {
                    guard case let .slot(name, arguments, body?, _) = child else { content.append(child); continue }
                    bodies[name] = (arguments.compactMap { if case let .ident(name, _) = $0 { name } else { nil } }, body)
                }
                if !content.isEmpty { bodies["content"] = ([], content) }
                inner.slots = (env, bodies)
            }
            var result = try views(component.body, inner)
            finish(own, &result)
            return adding(result, try self.modifiers(modifiers, env))
        }
    }
}

/// The change for one argument: `let __aN = argument` before the component call, and its name in the call.
struct Rewriter {
    let path: String
    let file: FileAST
    nonisolated(unsafe) static var cache: [String: (units: [UInt16], tokens: [Token])] = [:]

    func content(_ source: String) throws -> (units: [UInt16], tokens: [Token]) {
        if let known = Self.cache[source] { return known }
        let whole: String
        if source.hasPrefix("prelude#") {
            let bundle = LoomPreludeBundle(Shared.preludeSource)!, index = Int(source.dropFirst(8))!
            whole = index == 0 ? bundle.core : bundle.families[index - 1].text
        } else { whole = try text(source) }
        var lexer = Lexer(whole)
        let made = (Array(whole.utf16), try lexer.tokens())
        Self.cache[source] = made
        return made
    }

    func offset(_ value: Int, _ source: String) -> Int { value < LoomCompiler.preludeBase ? value : (value - LoomCompiler.preludeBase) & 0xFFFF_FFFF }

    func range(_ site: Site) throws -> Range<Int>? {
        let (_, tokens) = try content(site.place.source)
        guard var at = tokens.firstIndex(where: { $0.loc.offset == offset(site.argumentStart, site.place.source) }) else { return nil }
        if at + 1 < tokens.count, case .ident = tokens[at].kind, tokens[at + 1].kind == .symbol(":") { at += 2 }
        let start = tokens[at].loc.offset
        var depth = 0
        while at < tokens.count {
            if case let .symbol(symbol) = tokens[at].kind {
                if depth == 0, symbol == "," || symbol == ")" { return start..<tokens[at - 1].end }
                if ["(", "[", "{"].contains(symbol) { depth += 1 } else if [")", "]", "}"].contains(symbol) { depth -= 1 }
            }
            at += 1
        }
        return nil
    }

    func expression(_ site: Site) -> String {
        guard site.argumentStart > 0, let range = try? range(site), let units = try? content(site.place.source).units else { return "" }
        return String(decoding: units[range], as: UTF16.self).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func edits(_ sites: [Site]) throws -> Edits {
        var result: Edits = [:]
        var wrapped: Set<Int> = []
        for site in sites {
            guard let range = try range(site) else { continue }
            let source = site.place.source, call = offset(site.place.call, source)
            let name = "__a\(range.lowerBound)"
            let body = String(decoding: try content(source).units[range], as: UTF16.self)
            if site.isRoot, wrapped.insert(call).inserted, let end = file.spans[site.place.call] {
                result[source, default: []].append(Edit(start: call, end: call, order: 0, text: "component __Root\(call)() {\n"))
                result[source, default: []].append(Edit(start: end, end: end, order: 3, text: "\n}\n__Root\(call)()\n"))
            }
            result[source, default: []].append(Edit(start: call, end: call, order: 1, text: "let \(name) = \(body)\n"))
            result[source, default: []].append(Edit(start: range.lowerBound, end: range.upperBound, order: 2, text: name))
        }
        return result
    }
}

func merged(_ a: Edits, _ b: Edits) -> Edits { a.merging(b) { old, new in old + new.filter { !old.contains($0) } } }

func operations(_ page: Page) -> [String] {
    var result: [String] = []
    var seen: Set<String> = []
    page.all { element in
        let id = element.style.id
        if !id.isEmpty, seen.insert(id).inserted {
            if (element.kind == .textField || element.kind == .searchField), page.field(id) != nil { result.append("type " + id) }
            else if result.count < 10, page.tapTarget(id) != nil { result.append("tap " + id) }
        }
    }
    if page.field("any") != nil, !result.contains(where: { $0.hasPrefix("type") }) { result.append("type any") }
    for source in page.document.sources { result.append("push " + page.document.state[Int(source.slot)].name) }
    result.append("scroll page")
    return result
}

func digest(_ page: Page) -> UInt64 { var result = Digest(); scan(page.session.runtime.root, &result); return result.state }

func milliseconds(_ body: () -> Void) -> Double {
    let taken = ContinuousClock().measure(body).components
    return Double(taken.seconds) * 1_000 + Double(taken.attoseconds) / 1e15
}

func log(_ name: String, _ lines: [String]) { try? (lines.joined(separator: "\n") + "\n").write(to: file(Shared.out + name), atomically: true, encoding: .utf8) }
func short(_ error: Error) -> String { "\(error)".split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(220).description }

func documents() throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: ".").sorted().flatMap { folder -> [String] in
        ((try? FileManager.default.contentsOfDirectory(atPath: file(folder + "/Loom").path)) ?? []).sorted()
            .filter { $0.hasSuffix(".loom") && !$0.hasSuffix(".test.loom") && !$0.hasSuffix(".mock.loom") }.map { folder + "/Loom/" + $0.dropLast(5) }
    }
}

/// Finds the arguments of one document, moves each repeated one into a `let` and keeps those that compile.
func analyze(_ path: String, _ index: Int) throws {
    var lines: [String] = []
    defer { log("sites/\(index).tsv", lines) }
    let bundle = LoomPreludeBundle(Shared.preludeSource)!
    var parts = try LoomCompiler.PreludeParts.parse(bundle.core, ordinal: 0)
    for (index, family) in bundle.families.enumerated() { parts.add(try LoomCompiler.PreludeParts.parse(family.text, ordinal: index + 1)) }
    let walker: Walker
    do { walker = try Walker(path, parts) } catch { lines.append("error\t\(path)\tparse\t\(short(error))"); return }
    guard !walker.file.roots.isEmpty else { lines.append("module\t\(path)"); return }
    lines.append("document\t\(path)")
    do { _ = try walker.views(walker.file.roots, Env(parent: nil, module: 0)) } catch { lines.append("error\t\(path)\twalk\t\(short(error))"); return }
    let rewriter = Rewriter(path: path, file: walker.file)
    let sites = walker.sites.values.sorted { ($0.place.source, $0.place.call, $0.place.argument) < ($1.place.source, $1.place.call, $1.place.argument) }
    let chosen = sites.filter { $0.kind == "function" && ($0.reads.copies >= 2 || $0.reads.perItem) && $0.argumentStart > 0 && !$0.place.source.hasPrefix("telegram:") }
    var accepted: [Site] = [], refused: [Place: String] = [:]
    if !chosen.isEmpty {
        do { _ = try compiled(path, Shared.registry) } catch { lines.append("error\t\(path)\tcompile\t\(short(error))"); return }
        func attempt(_ part: [Site]) {
            guard !part.isEmpty else { return }
            do {
                _ = try compiled(path, Shared.registry, try rewriter.edits(accepted + part))
                accepted += part
            } catch {
                if part.count == 1 { refused[part[0].place] = short(error); return }
                attempt(Array(part[..<(part.count / 2)]))
                attempt(Array(part[(part.count / 2)...]))
            }
        }
        attempt(chosen)
    }
    for site in sites {
        let state = accepted.contains { $0.place == site.place } ? "let" : refused[site.place].map { "refused " + $0 } ?? "-"
        lines.append(["site", path, site.place.source, "\(site.line)", site.component, site.parameter, site.kind, site.functions.joined(separator: ","), "\(site.reads.together)", "\(site.reads.always)",
                      "\(site.reads.copies)", site.reads.perItem ? "rows" : "-", "\(site.uses)", state, String(rewriter.expression(site).prefix(160))].joined(separator: "\t"))
    }
    try JSONEncoder().encode(try rewriter.edits(accepted)).write(to: file("edits/\(index).json"))
}

/// Shows one document in both forms and times opening and every interaction.
func survey(_ path: String, _ index: Int) throws {
    var lines: [String] = []
    defer { log("times/\(index).tsv", lines) }
    let edits = try JSONDecoder().decode(Edits.self, from: Data(contentsOf: file("edits/\(index).json")))
    let folder = String(path.prefix { $0 != "/" }), name = String(path.dropFirst(folder.count + 6))
    let doc = Doc(id: path, folder: folder, file: name)
    let old = try prepared(doc), new = try prepared(doc, edits)
    func compare(_ operation: String, _ times: Int, _ state: String, _ a: (Int) -> Void, _ b: (Int) -> Void) {
        var least = (Double.infinity, Double.infinity)
        for index in 0..<times { least = (min(least.0, milliseconds { a(index) }), min(least.1, milliseconds { b(index) })) }
        lines.append([state, path, operation, String(format: "%.4f", least.0), String(format: "%.4f", least.1), String(format: "%+.1f", (least.1 / least.0 - 1) * 100)].joined(separator: "\t"))
    }
    let first = old.show(), second = new.show()
    compare("open", 8, digest(first) == digest(second) ? "same" : "DIFFERENT", { _ in _ = old.show() }, { _ in _ = new.show() })
    for operation in operations(first) {
        let parts = operation.split(separator: " ", maxSplits: 1)
        let x = old.show(), y = new.show()
        var states: Set<UInt64> = [digest(x)]
        var works = true, same = true
        for index in 0..<4 where works {
            works = x.step(parts[0], String(parts[1]), index)
            _ = y.step(parts[0], String(parts[1]), index)
            states.insert(digest(x))
            same = same && digest(x) == digest(y)
        }
        guard works else { continue }
        compare(operation, 12, !same ? "DIFFERENT" : states.count > 1 ? "same" : "still", { _ = x.step(parts[0], String(parts[1]), $0) }, { _ = y.step(parts[0], String(parts[1]), $0) })
    }
}

/// Each document runs in a process of its own: a trap in one does not lose the others.
func spread(_ mode: String, _ indices: [Int]) {
    nonisolated(unsafe) var waiting = indices[...]
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: 4) { _ in
        while true {
            lock.lock()
            let next = waiting.popFirst()
            lock.unlock()
            guard let next else { return }
            let child = Process()
            child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            child.arguments = [mode, "\(next)"]
            child.standardOutput = FileHandle.nullDevice
            child.standardError = FileHandle.nullDevice
            do { try child.run() } catch { continue }
            child.waitUntilExit()
            if child.terminationStatus != 0 { log("failed/\(mode)-\(next).txt", ["\(child.terminationStatus)"]) }
        }
    }
}

let arguments = CommandLine.arguments
if arguments.count == 3, let index = Int(arguments[2]) {
    let path = try documents()[index]
    do { if arguments[1] == "analyze" { try analyze(path, index) } else { try survey(path, index) } } catch { log("failed/\(arguments[1])-\(index)-error.txt", [path, short(error)]) }
    exit(0)
}
if arguments.count == 2, !FileManager.default.fileExists(atPath: file("ready").path) {
    for folder in ["edits", Shared.out + "sites", Shared.out + "times", Shared.out + "failed"] { try FileManager.default.createDirectory(at: file(folder), withIntermediateDirectories: true) }
    let all = try documents()
    log("documents.tsv", all.enumerated().map { "\($0.offset)\t\($0.element)" })
    spread("analyze", Array(all.indices))
    spread("survey", all.indices.filter { index in
        guard let data = try? Data(contentsOf: file("edits/\(index).json")), let edits = try? JSONDecoder().decode(Edits.self, from: data), !edits.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: file(all[index] + ".mock.json").path)
    })
    try? FileManager.default.copyItem(at: file("edits"), to: file(Shared.out + "edits"))
    _ = FileManager.default.createFile(atPath: file("ready").path, contents: nil)
}

try count([Workload("parse", iterations: 1) { { _ in try preludeText().utf8.count } } digest: { $1.add($0) }])
