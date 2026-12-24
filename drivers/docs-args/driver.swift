import Foundation
#if canImport(Glibc)
import Glibc
#endif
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

enum Shared {
    nonisolated(unsafe) static let world = World()
    nonisolated(unsafe) static let registry = try! libraries()
    nonisolated(unsafe) static let preludeSource = try! preludeText()
    nonisolated(unsafe) static let prelude = try! LoomCompiler.PreparedPrelude(preludeSource)
    static let out = "../../out/"
    static let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL.resolvingSymlinksInPath().path + "/"
    nonisolated(unsafe) static let names = ["Olivia Bennett", "Marcus Reed", "Мария Соколова", "Weekend Trips", "Анна Ким", "Book Club", "Иван Петров", "Noah Fischer", "Lisbon Friends", "Рабочий чат"]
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

final class Listener: LoomRuntimeDelegate {
    var events: [(String, [Value])] = []
    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append((name, args)) }
    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}
}

final class Sources {
    var emitters: [String: [(Value) -> Void]] = [:]
}

func list(_ value: Value?) -> [Value] { value?.asList ?? [] }

func answer(_ response: Value) -> Value {
    let record = fields(response)
    if let sequence = record["sequence"], record.count == 1 { return list(sequence).first.map(answer) ?? .null }
    return record["value"] ?? (record["error"] == nil ? response : .null)
}

func measured(_ ruler: Ruler, _ arguments: [Value]) -> Value {
    var text = ""
    if let spans = arguments.first?.asList { for span in spans { text += fields(span)["text"]?.asString ?? "" } } else { text = arguments.first?.text ?? "" }
    let font = arguments.count > 1 ? arguments[1] : .null
    let size = font.asDouble ?? fields(font)["size"]?.asDouble ?? 13
    var units = 0
    for byte in text.utf8 where byte & 0xC0 != 0x80 { units += byte == 32 || byte == 105 || byte == 108 ? 4 : byte < 97 ? 9 : 8 }
    let whole = Double(units) * size / 16
    let limit = arguments.count > 2 ? arguments[2].asDouble ?? .infinity : .infinity
    var lines = limit.isFinite && limit > 0 ? max(1, Int((whole / limit).rounded(.up))) : 1
    if arguments.count > 3, let most = arguments[3].asDouble, most > 0 { lines = min(lines, Int(most)) }
    return .list([.double(min(whole, limit).rounded(.up)), .double((size * 1.25).rounded(.up) * Double(lines)), .int(lines)])
}

final class Kit {
    let registry: LoomLibraries
    let sources = Sources()
    let ruler = Ruler()

    init(answers: [String: Value]) throws {
        registry = LoomLibraries().merged(with: Shared.registry)
        let sources = sources, ruler = ruler
        for name in ["text.measure", "text.size", "text.drawingSize", "text.containerSize"] where registry.function(name, kind: .pure) != nil {
            registry.implement(name) { measured(ruler, $0) }
        }
        registry.implement("text.font") { arguments in
            let size = arguments.first?.asDouble ?? fields(arguments.first)["size"]?.asDouble ?? 13
            return ["ascender": .double(size * 0.95), "descender": .double(size * -0.24), "leading": 0, "capHeight": .double(size * 0.7), "xHeight": .double(size * 0.5)]
        }
        for name in registry.unimplemented {
            for function in registry.functions(named: name) {
                switch function.kind {
                case .pure: registry.implement(name) { _ in .null }
                case .action: registry.implementAction(name) { _, _ in }
                case .async: registry.implementAsync(name) { _, _ in }
                case .source: registry.implementSource(name) { _, _, emit in
                    sources.emitters[name] = [emit]
                    return {}
                }
                }
            }
        }
        for name in ["time.now", "time.tick", "time.frame"] where answers[name] == nil && registry.function(name, kind: .source) != nil {
            registry.implementSource(name) { _, _, emit in
                emit(name == "time.now" ? 1_800_000_000 : 0)
                return {}
            }
        }
        for (name, response) in answers {
            let value = answer(response)
            if registry.function(name, kind: .source) != nil {
                registry.implementSource(name) { _, _, emit in
                    sources.emitters[name] = [emit]
                    emit(value)
                    return {}
                }
            } else if registry.function(name, kind: .pure) != nil {
                registry.implement(name) { _ in value }
            }
        }
    }
}

/// A value as text. Loom gives every timer a random name, so the names are left out.
func plain(_ value: Any) -> String { String(describing: value).replacing(#/loom-timer:[0-9A-F-]+/#, with: "loom-timer") }

final class Page {
    let session: LoomLayoutSession
    let listener = Listener()
    let sources: Sources
    let size: CGSize

    init(_ document: Document, state: [String: Value], kit: Kit, size: CGSize) {
        self.size = size
        sources = kit.sources
        session = LoomLayoutSession(document: document, state: state, measurer: kit.ruler, environment: Shared.world, libraries: kit.registry, trust: .app, visibleRowsOnly: true)
        session.runtime.delegate = listener
        session.runtime.activateSources()
        layout()
        if session.runAppearanceHandlers() { layout() }
    }

    func first(_ match: (Element) -> Bool, in root: Element? = nil) -> Element? {
        let element: Element = root ?? session.runtime.root!
        if match(element) { return element }
        for child in element.children { if let found = first(match, in: child) { return found } }
        return nil
    }

    func perform(_ step: Step) {
        let runtime = session.runtime
        switch step {
        case let .handle(name, arguments): runtime.handle(name, arguments)
        case let .set(values): for (name, value) in values { runtime.set(name, value) }
        case let .source(name, value): for emit in sources.emitters[name] ?? [] { emit(value) }
        case let .tap(id):
            guard let named = first({ $0.style.id == id }) else { fatalError("no " + id) }
            var target = first({ $0.style.onTap != nil && !$0.style.disabled }, in: named)
            var above = named.parent
            while target == nil, let current = above { if current.style.onTap != nil { target = current }; above = current.parent }
            guard let target, let tap = target.style.onTap else { fatalError("no tap on " + id) }
            runtime.perform(action: tap, on: target)
        case let .scroll(distance):
            guard let scroll = first({ $0.kind == .scroll && $0.maxScrollOffset > 0 }) else { return }
            let next = scroll.scrollOffset.y + distance
            scroll.scrollOffset = CGPoint(x: 0, y: next > scroll.maxScrollOffset ? 0 : next)
        case let .nudge(name, index): runtime.set(name, nudged(runtime.value(of: name) ?? .null, index) ?? .null)
        case .layout: layout()
        }
    }

    func layout() { _ = session.layout(in: size) }

    /// What the view shows, its state and what it told the app. Leaves out the nodes of `let`.
    func add(_ digest: inout Digest) {
        scan(session.runtime.root, &digest)
        for slot in session.runtime.document.state { digest.add(plain(session.runtime.value(of: slot.name) ?? .null)) }
        for (name, arguments) in listener.events { digest.add(name + plain(arguments)) }
    }

    var shown: UInt64 { var digest = Digest(); scan(session.runtime.root, &digest); return digest.state }
    var whole: UInt64 { var digest = Digest(); add(&digest); return digest.state }
}

enum Step {
    case handle(String, [Value])
    case set([(String, Value)])
    case source(String, Value)
    case tap(String)
    case scroll(Double)
    case nudge(String, Int)
    case layout

    init(_ value: Value) {
        let record = fields(value)
        if let name = record["handle"]?.asString { self = .handle(name, list(record["args"])) }
        else if let name = record["source"]?.asString { self = .source(name, record["value"] ?? .null) }
        else if let id = record["tap"]?.asString { self = .tap(id) }
        else if let distance = record["scroll"]?.asDouble { self = .scroll(distance) }
        else if let name = record["nudge"]?.asString { self = .nudge(name, record["step"]?.asInt ?? 0) }
        else if record["layout"] != nil { self = .layout }
        else { self = .set(fields(record["set"]).sorted { $0.key < $1.key }) }
    }
}

func big(_ name: String) throws -> Value {
    guard let value = LoomJSON.decodeUTF8(try Data(contentsOf: file(name)), maxBytes: 20_000_000, maxNodes: 2_000_000, maxDepth: 48) else { fatalError(name) }
    return value
}

let allEdits = try JSONDecoder().decode([String: Edits].self, from: Data(contentsOf: file("edits.json")))

/// The compiled form of a document, kept for each binary on its own: base and head may compile it differently.
func cached(_ path: String, _ moved: Bool) throws -> Document {
    let binary = CommandLine.arguments[0].map { $0.isLetter || $0.isNumber ? $0 : "_" }
    let folder = "compiled/" + String(binary.suffix(120))
    let place = file(folder + "/" + path.replacing("/", with: "_") + (moved ? ".let" : ".is"))
    if let data = try? Data(contentsOf: place) { return try Document(data: data, limits: .bundled) }
    try? FileManager.default.createDirectory(at: file(folder), withIntermediateDirectories: true)
    let data = try compiled(path, Shared.registry, moved ? allEdits[path] ?? [:] : [:]).encoded()
    try data.write(to: place, options: .atomic)
    return try Document(data: data, limits: .bundled)
}

struct Case {
    let name: String, path: String
    let state: [String: Value], answers: [String: Value]
    let size: CGSize
    let setup: [Step], loop: [[Step]]
    let opens: Bool

    init(_ entry: Value) throws {
        let record = fields(entry)
        name = record["name"]!.asString!
        path = record["document"]!.asString!
        let mock = record["scenario"].map { _ in try! parsed(record["document"]!.asString! + ".mock.json") } ?? [:]
        let scenario = fields(fields(mock["scenarios"])[record["scenario"]?.asString ?? ""])
        var state = fields(mock["state"]).merging(fields(scenario["state"])) { $1 }
        for (route, count) in fields(record["grow"]) {
            let keys = route.split(separator: "/").map(String.init)
            if let old = state[keys[0]] { state[keys[0]] = grown(old, keys.dropFirst(), Int(count.asDouble ?? 0)) }
        }
        self.state = state.merging(fields(record["state"])) { $1 }
        answers = fields(mock["libraries"]).merging(fields(scenario["libraries"])) { $1 }.merging(fields(record["libraries"])) { $1 }
        size = CGSize(width: record["width"]?.asDouble ?? mock["width"]?.asDouble ?? 400, height: record["height"]?.asDouble ?? mock["height"]?.asDouble ?? 700)
        setup = list(record["setup"]).map(Step.init)
        loop = list(record["loop"]).map { list($0).map(Step.init) }
        opens = loop.isEmpty
    }

    func open(_ moved: Bool) throws -> Page {
        let page = Page(try cached(path, moved), state: state, kit: try Kit(answers: answers), size: size)
        for step in setup { page.perform(step); page.layout() }
        return page
    }

    func turn(_ page: Page, _ index: Int) {
        for step in loop[index % loop.count] { page.perform(step) }
        page.layout()
    }
}

func milliseconds(_ body: () throws -> Void) rethrows -> Double {
    let taken = try ContinuousClock().measure(body).components
    return Double(taken.seconds) * 1_000 + Double(taken.attoseconds) / 1e15
}

func write(_ name: String, _ lines: [String]) throws { try (lines.joined(separator: "\n") + "\n").write(to: file("../../out/" + name), atomically: true, encoding: .utf8) }

/// Shows every case in both forms and says whether the screen changes with each step.
func check(_ cases: [Case]) throws {
    var lines: [String] = []
    for one in cases {
        let old = try one.open(false), new = try one.open(true)
        var screens = Set([old.shown]), same = old.whole == new.whole, steps = 0
        if !one.opens {
            for index in 0..<8 {
                one.turn(old, index); one.turn(new, index)
                steps += screens.insert(old.shown).inserted ? 1 : 0
                same = same && old.whole == new.whole
            }
        }
        var elements = 0
        old.session.runtime.root.forEachDescendant { _ in elements += 1 }
        lines.append([one.name, same ? "same" : "DIFFERENT", one.opens ? "open" : "\(steps + 1) screens", "\(elements) elements"].joined(separator: "\t"))
        try write("cases.tsv", lines)
    }
}

/// Runs the steps of the documents' own tests in both forms, comparing the whole view after each step.
func replay() throws {
    var lines: [String] = []
    for entry in list(try big("tests.json")) {
        let record = fields(entry), path = record["document"]!.asString!
        let scenarios = fields(record["scenarios"])
        for test in list(record["tests"]) {
            let test = fields(test), steps = list(test["steps"]).map(Step.init)
            let scenario = fields(scenarios[test["scenario"]?.asString ?? "default"])
            func open(_ moved: Bool) throws -> Page { Page(try cached(path, moved), state: fields(scenario["state"]), kit: try Kit(answers: fields(scenario["libraries"])), size: CGSize(width: 400, height: 700)) }
            let old = try open(false), new = try open(true)
            var same = old.whole == new.whole, screens = Set([old.shown]), least = (Double.infinity, Double.infinity), differs = ""
            for step in steps {
                old.perform(step); old.layout(); new.perform(step); new.layout()
                same = same && old.whole == new.whole
                screens.insert(old.shown)
            }
            if old.shown != new.shown { differs += " screen" }
            if plain(old.listener.events) != plain(new.listener.events) { differs += " events" }
            for slot in old.session.runtime.document.state {
                let x = old.session.runtime.value(of: slot.name) ?? .null, y = new.session.runtime.value(of: slot.name) ?? .null
                let one = plain(x), other = plain(y)
                if one != other { differs += " \(slot.name) \(one.suffix(one.count - max(0, one.commonPrefix(with: other).count - 40)).prefix(120)) | \(other.suffix(40))" }
            }
            for turn in 0..<8 {
                let moved = turn % 2 == 1, page = try open(moved)
                let taken = milliseconds { for step in steps { page.perform(step); page.layout() } }
                if moved { least.1 = min(least.1, taken) } else { least.0 = min(least.0, taken) }
            }
            lines.append([path, test["name"]?.asString ?? "", same ? "same" : "DIFFERENT", "\(steps.count) steps", "\(screens.count) screens", String(format: "%.4f\t%.4f\t%+.1f", least.0, least.1, (least.1 / least.0 - 1) * 100), differs].joined(separator: "\t"))
        }
        try write("tests.tsv", lines)
    }
}

setenv("TZ", "Europe/Moscow", 1)
let arguments = CommandLine.arguments
let cases = try list(try big("cases.json")).map(Case.init)
if arguments.count == 2 {
    if !FileManager.default.fileExists(atPath: file("ready").path) {
        try check(cases)
        try replay()
        _ = FileManager.default.createFile(atPath: file("ready").path, contents: nil)
    }
    for one in cases { _ = try cached(one.path, false); _ = try cached(one.path, true) }
}
if arguments.count == 4, arguments[1] == "hash" {
    let folder = file("..").path, out = file("../../out").path
    for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasPrefix("callgrind.base") && !name.hasSuffix(".0") {
        try? FileManager.default.copyItem(atPath: folder + "/" + name, toPath: out + "/" + name)
    }
}

/// `-is` is the document as it is, `-let` the same document with each repeated argument in a `let` before the call.
try count(cases.flatMap { one in
    [false, true].map { moved in
        Workload(one.name + (moved ? "-let" : "-is"), iterations: one.opens ? 3 : 6) {
            if one.opens {
                _ = try one.open(moved)
                return { _ in try one.open(moved) }
            }
            let page = try one.open(moved)
            for index in 0..<24 { one.turn(page, index) }
            return { index in one.turn(page, index); return page }
        } digest: { $0.add(&$1) }
    }
})
