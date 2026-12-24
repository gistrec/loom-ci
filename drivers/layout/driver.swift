import Foundation
import Dispatch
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
    var calls = 0
    var last: [ObjectIdentifier: Int] = [:]
    var widths: [String: Int] = [:]
    var kept: [Element] = []
    var records = false

    private func advance(_ text: Substring, _ size: CGFloat) -> CGFloat {
        var units = 0
        for byte in text.utf8 where byte & 0xC0 != 0x80 { units += byte == 32 || byte == 105 || byte == 108 ? 4 : byte < 97 ? 9 : 8 }
        return CGFloat(units) * size / 16
    }

    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
        if records {
            calls += 1
            last[ObjectIdentifier(element), default: 0] += 1
            widths["\(ObjectIdentifier(element).hashValue) \(maxWidth) \(element.style.text)", default: 0] += 1
            kept.append(element)
        }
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


final class Strings: LoomEnvironment {
    let loomLocale: Locale
    let loomTimeZone = TimeZone(identifier: "Europe/Moscow")!
    let strings: [String: String]

    init(_ locale: String) throws {
        loomLocale = Locale(identifier: locale)
        strings = try json("strings.json") as! [String: String]
    }

    func localized(_ key: String) -> String { strings[key] ?? key }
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

func document(_ data: String, _ name: String) throws -> Value {
    guard let value = LoomJSON.decodeUTF8(try Data(contentsOf: file(data)), maxBytes: 20_000_000, maxNodes: 2_000_000, maxDepth: 48) else { fatalError(name) }
    return value
}

struct Compiled {
    static let declared = Result { try libraries() }
    static let prelude = Result { try LoomCompiler.PreparedPrelude(try preludeText()) }
    static let strings = Result { try Strings("en_US") }
    let document: Document

    init(_ name: String) throws {
        let path = name + ".loom"
        let url = file(path).standardizedFileURL.resolvingSymlinksInPath()
        let base = url.deletingLastPathComponent()
        document = try LoomCompiler.compile(try text(path), prelude: try Compiled.prelude.get(), libraries: try Compiled.declared.get(),
                                            resources: LoomSVG.fileResolver(base: base), modules: LoomScreenBuild.moduleFiles(root: base), sourceID: url.path)
    }
}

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

final class Page {
    let session: LoomLayoutSession
    let listener = Listener()
    let sources: Sources
    let size: CGSize
    let ruler = Ruler()

    init(_ compiled: Compiled, state: [String: Value], answers: [String: Value], size: CGSize) throws {
        self.size = size
        let registry = LoomLibraries().merged(with: try Compiled.declared.get())
        let sources = Sources()
        let ruler = self.ruler
        self.sources = sources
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
                    sources.emitters[name, default: []].append(emit)
                    return {}
                }
                }
            }
        }
        for (name, response) in answers {
            let value = answer(response)
            if registry.function(name, kind: .source) != nil {
                registry.implementSource(name) { _, _, emit in
                    sources.emitters[name, default: []].append(emit)
                    emit(value)
                    return {}
                }
            } else if registry.function(name, kind: .pure) != nil {
                registry.implement(name) { _ in value }
            }
        }
        session = LoomLayoutSession(document: compiled.document, state: state, measurer: ruler, environment: try Compiled.strings.get(), libraries: registry, trust: .app, visibleRowsOnly: true)
        session.runtime.delegate = listener
        _ = session.layout(in: size)
        if session.runAppearanceHandlers() { _ = session.layout(in: size) }
    }

    func perform(_ step: Step) {
        switch step {
        case let .handle(name, arguments): session.runtime.handle(name, arguments)
        case let .set(values): for (name, value) in values { session.runtime.set(name, value) }
        case let .source(name, value): for emit in sources.emitters[name] ?? [] { emit(value) }
        case .layout: layout()
        }
    }

    func layout() { _ = session.layout(in: size) }

    func scanned() -> Digest {
        var digest = Digest()
        add(&digest)
        return digest
    }

    func add(_ digest: inout Digest) {
        scan(session.runtime.root, &digest)
        for slot in session.runtime.document.state { digest.add(String(describing: session.runtime.value(of: slot.name) ?? .null)) }
        for (name, arguments) in listener.events { digest.add(name + String(describing: arguments)) }
    }
}

enum Step {
    case handle(String, [Value])
    case set([(String, Value)])
    case source(String, Value)
    case layout

    init(_ value: Value) {
        let record = fields(value)
        if let name = record["handle"]?.asString {
            self = .handle(name, list(record["args"]))
        } else if let name = record["source"]?.asString {
            self = .source(name, record["value"] ?? .null)
        } else if record["layout"] != nil {
            self = .layout
        } else {
            self = .set(fields(record["set"]).sorted { $0.key < $1.key })
        }
    }

    var name: String {
        switch self {
        case let .handle(name, _): name
        case let .set(values): "set " + values.map(\.0).joined(separator: ",")
        case let .source(name, _): "source " + name
        case .layout: "layout"
        }
    }
}

func size(_ record: [String: Value]) -> CGSize { CGSize(width: record["width"]?.asDouble ?? 400, height: record["height"]?.asDouble ?? 700) }

let hashing = CommandLine.arguments.count > 1 && CommandLine.arguments[1] == "hash"

func note(_ name: String, _ text: String) {
    let path = "../../out/\(name)-\(getpid()).tsv"
    if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
    guard let handle = FileHandle(forWritingAtPath: path) else { return }
    handle.seekToEndOfFile()
    handle.write(Data((text + "\n").utf8))
    try? handle.close()
}

extension Page {
    func layout(_ size: CGSize) { _ = session.layout(in: size) }

    func first(_ match: (Element) -> Bool, in root: Element? = nil) -> Element? {
        let element: Element = root ?? session.runtime.root!
        if match(element) { return element }
        for child in element.children { if let found = first(match, in: child) { return found } }
        return nil
    }

    var elements: Int {
        func walk(_ e: Element) -> Int { e.children.reduce(1) { $0 + walk($1) } }
        return walk(session.runtime.root)
    }
}

/// The route to the longest list of records in a value, at most four names deep.
func longest(_ value: Value, _ depth: Int = 0) -> (route: [String], count: Int)? {
    switch value {
    case let .list(items):
        guard items.count > 0, items.allSatisfy({ if case .record = $0 { true } else { false } }) else { return nil }
        return ([], items.count)
    case let .record(record):
        guard depth < 4 else { return nil }
        var best: (route: [String], count: Int)?
        for (key, item) in zip(record.keys, record.values) {
            if let found = longest(item, depth + 1), found.count > best?.count ?? 0 { best = ([key] + found.route, found.count) }
        }
        return best
    default: return nil
    }
}

func edited(_ value: Value, _ route: ArraySlice<String>, _ change: ([Value]) -> [Value]) -> Value {
    guard let key = route.first else { return .list(change(list(value))) }
    guard case var .record(record) = value, let old = record[key] else { return value }
    record[key] = edited(old, route.dropFirst(), change)
    return .record(record)
}

func renamed(_ item: Value, _ suffix: String) -> Value {
    guard case let .record(record) = item else { return item }
    return .record(LoomRecord(pairs: zip(record.keys, record.values).map { key, old -> (String, Value) in
        switch (key, old) {
        case let ("id", .string(text)), let ("key", .string(text)), let ("peerId", .string(text)): (key, .string(text + "-" + suffix))
        case let ("id", .int(number)), let ("key", .int(number)), let ("peerId", .int(number)): (key, .int(number &+ 7_000_000 &+ (Int(suffix) ?? 0)))
        default: (key, old)
        }
    }))
}

func retitled(_ item: Value) -> Value {
    guard case let .record(record) = item else { return item }
    var changed = false
    return .record(LoomRecord(pairs: zip(record.keys, record.values).map { key, old -> (String, Value) in
        guard !changed, key != "id", key != "key", key != "kind", key != "type", key != "avatar", case let .string(text) = old, text.contains(" ") else { return (key, old) }
        changed = true
        return (key, .string(text + " again"))
    }))
}

func grown(_ items: [Value], _ count: Int) -> [Value] {
    guard items.count < count else { return items }
    return (0..<count).map { $0 < items.count ? items[$0] : renamed(items[$0 % items.count], String($0)) }
}

struct Place {
    let path: String
    let scenario: String
    let rows: Int

    func state(_ mocked: [String: Value]) -> (state: [String: Value], answers: [String: Value], size: CGSize) {
        let own = fields(fields(mocked["scenarios"])[scenario])
        var state = fields(mocked["state"]).merging(fields(own["state"])) { $1 }
        var answers = fields(mocked["libraries"]).merging(fields(own["libraries"])) { $1 }
        let size = size(mocked.merging(own) { $1 })
        if rows > 0 {
            for (key, value) in state { if let found = longest(value) { state[key] = edited(value, found.route[...]) { grown($0, rows) } } }
            for (key, response) in answers {
                let value = answer(response)
                if let found = longest(value) { answers[key] = ["value": edited(value, found.route[...]) { grown($0, rows) }] }
            }
        }
        return (state, answers, size)
    }

    func open() throws -> Opened {
        let mocked = try parsed(path)
        var document = String(path.dropLast(".mock.json".count))
        while !FileManager.default.fileExists(atPath: file(document + ".loom").path), let dot = document.lastIndex(of: "."), document[dot...].contains("/") == false { document = String(document[..<dot]) }
        let (state, answers, size) = state(mocked)
        return Opened(page: try Page(Compiled(document), state: state, answers: answers, size: size), answers: answers.mapValues(answer), size: size)
    }
}

final class Opened {
    let page: Page
    let answers: [String: Value]
    let size: CGSize

    init(page: Page, answers: [String: Value], size: CGSize) {
        self.page = page
        self.answers = answers
        self.size = size
    }

    /// The change of the longest list in the state or in a source, applied and taken back in turn.
    func lists(_ change: @escaping ([Value]) -> [Value]) -> ((Int) -> Void)? {
        let runtime = page.session.runtime
        var best: (count: Int, run: (Int) -> Void) = (0, { _ in })
        for (name, value) in answers {
            guard let found = longest(value), found.count > best.count, let emitters = page.sources.emitters[name] else { continue }
            let values = [edited(value, found.route[...], change), value]
            best = (found.count, { index in for emit in emitters { emit(values[index % 2]) } })
        }
        if best.count == 0 {
            for slot in runtime.document.state {
                guard let value = runtime.value(of: slot.name), let found = longest(value), found.count > best.count else { continue }
                let values = [edited(value, found.route[...], change), value], name = slot.name
                best = (found.count, { index in runtime.set(name, values[index % 2]) })
            }
        }
        return best.count == 0 ? nil : best.run
    }

    func largestScroll() -> Element? {
        var scroll: Element?
        func walk(_ e: Element) {
            if e.kind == .scroll, e.maxScrollOffset > scroll?.maxScrollOffset ?? 0 { scroll = e }
            for child in e.children { walk(child) }
        }
        walk(page.session.runtime.root)
        return scroll
    }

    /// What a person sees: every element inside the window, in the coordinates of the window.
    func shown() -> [String] {
        var seen: [String] = []
        let window = CGRect(origin: .zero, size: size)
        func walk(_ e: Element, _ origin: CGPoint, _ clip: CGRect) {
            guard !e.style.hidden else { return }
            let frame = CGRect(x: origin.x + e.frame.minX, y: origin.y + e.frame.minY, width: e.frame.width, height: e.frame.height)
            if !e.kind.isTransparent, e.children.isEmpty, frame.intersects(clip) { seen.append("\(e.node) \(frame.minX) \(frame.minY) \(frame.width) \(frame.height) \(e.style.text)") }
            let inner = CGPoint(x: frame.minX - e.scrollOffset.x, y: frame.minY - e.scrollOffset.y)
            let scrolls = e.kind == .scroll || e.kind == .hscroll
            for child in e.children { walk(child, inner, scrolls ? clip.intersection(frame) : clip) }
        }
        walk(page.session.runtime.root, .zero, window)
        return seen
    }

    func operation(_ name: String) -> ((Int) -> Void)? {
        let page = page, size = size
        switch name {
        case "again": return { _ in page.layout(size) }
        case "width": return { index in
            let place = index % 20
            page.layout(CGSize(width: size.width - 3 * CGFloat(place < 10 ? place + 1 : 19 - place), height: size.height))
        }
        case "middle", "wait", "waitmiddle":
            guard page.session.runtime.lazyForEaches.contains(where: { $0.rowCount > 0 }) else { return nil }
            if name != "wait" {
                guard let scroll = largestScroll(), scroll.maxScrollOffset > 50 else { return nil }
                let goal = scroll.maxScrollOffset * 0.4
                while scroll.scrollOffset.y < goal - 1 {
                    let before = scroll.scrollOffset.y
                    scroll.scrollOffset.y = min(goal, before + 300)
                    page.layout(size)
                    if scroll.scrollOffset.y <= before { break }
                }
            }
            let engine = page.session.engine, waits = name != "middle"
            return { index in
                let place = index % 20
                engine.visibleReflowOnly = waits
                page.layout(CGSize(width: size.width - 3 * CGFloat(place < 10 ? place + 1 : 19 - place), height: size.height))
                guard waits, index % 10 == 9 else { return }
                engine.visibleReflowOnly = false
                if engine.takeDeferredResize() { page.layout(CGSize(width: size.width - 3 * CGFloat(place < 10 ? place + 1 : 19 - place), height: size.height)) }
            }
        case "height": return { index in
            let place = index % 20
            page.layout(CGSize(width: size.width, height: size.height - 3 * CGFloat(place < 10 ? place + 1 : 19 - place)))
        }
        case "scroll":
            guard let scroll = largestScroll(), scroll.maxScrollOffset > 50 else { return nil }
            let step = min(300, scroll.maxScrollOffset / 10)
            return { index in
                let place = index % 20
                scroll.scrollOffset.y = step * CGFloat(place < 10 ? place + 1 : 19 - place)
                page.layout(size)
            }
        case "insert", "edit":
            let run = lists { items in
                var items = items
                let at = min(items.count - 1, 2)
                if name == "insert" { items.insert(renamed(items[at], "9999"), at: at) } else { items[at] = retitled(items[at]) }
                return items
            }
            guard let run else { return nil }
            return { index in run(index); page.layout(size) }
        default: return nil
        }
    }
}

let operations: [String] = []

func now() -> UInt64 {
    var time = timespec()
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
    return UInt64(time.tv_sec) * 1_000_000_000 + UInt64(time.tv_nsec)
}

func look(_ mock: String) throws {
    if mock.hasPrefix("case:") {
        let name = String(mock.dropFirst(5))
        for operation in operations { try look(try sized(name), name, "case", 0, operation) }
        for (usual, waiting) in [("width", "wait"), ("middle", "waitmiddle")] {
            let first = try sized(name), second = try sized(name)
            if let one = first.operation(usual), let other = second.operation(waiting) { compare(first, one, second, other, [name, "case", "0", waiting]) }
        }
        return
    }
    let named = fields(try parsed(mock)["scenarios"]).keys.sorted()
    let label = String(mock.split(separator: "/").last!.dropLast(".mock.json".count))
    for scenario in named.isEmpty ? [""] : Array(named.prefix(4)) {
        for rows in [0, 60] {
            guard (try? Place(path: mock, scenario: scenario, rows: rows).open()) != nil else {
                note("look", "\(label)\t\(scenario)\t\(rows)\tfailed")
                continue
            }
            for name in operations {
                guard let opened = try? Place(path: mock, scenario: scenario, rows: rows).open() else { continue }
                try look(opened, label, scenario, rows, name)
            }
            for (usual, waiting) in [("width", "wait"), ("middle", "waitmiddle")] {
                guard let first = try? Place(path: mock, scenario: scenario, rows: rows).open(), let second = try? Place(path: mock, scenario: scenario, rows: rows).open(),
                      let one = first.operation(usual), let other = second.operation(waiting) else { continue }
                compare(first, one, second, other, [label, scenario, String(rows), waiting])
            }
        }
    }
}

func sized(_ name: String) throws -> Opened {
    let record = fields(list(try document("cases.json", "cases")).first { fields($0)["name"]?.asString == name }!)
    let answers = fields(record["libraries"]), size = size(record)
    let page = try Page(Compiled(record["document"]!.asString!), state: fields(record["state"]), answers: answers, size: size)
    for step in list(record["setup"]).map(Step.init) { page.perform(step); page.layout() }
    return Opened(page: page, answers: answers.mapValues(answer), size: size)
}

/// The window step by step with every row laid out and with the rows outside it left for later.
func compare(_ first: Opened, _ one: (Int) -> Void, _ second: Opened, _ other: (Int) -> Void, _ label: [String]) {
    var different: [Int] = []
    var example = ""
    var bars = 0
    for index in 0..<40 {
        one(index)
        other(index)
        if first.largestScroll().map({ [$0.contentSize.height, $0.scrollOffset.y] }) != second.largestScroll().map({ [$0.contentSize.height, $0.scrollOffset.y] }) { bars += 1 }
        let usual = first.shown(), waiting = second.shown()
        guard usual != waiting else { continue }
        different.append(index)
        if example.isEmpty { example = "\(usual.count)/\(waiting.count) " + (zip(usual, waiting).first { $0 != $1 }.map { "\($0) <> \($1)" } ?? "") }
    }
    note("compare", (label + [String(different.count), different.map(String.init).joined(separator: ","), String(example.replacing("\n", with: " ").replacing("\t", with: " ").prefix(200)), String(bars)]).joined(separator: "\t"))
}

func look(_ opened: Opened, _ label: String, _ scenario: String, _ rows: Int, _ name: String) throws {
    let page = opened.page, ruler = page.ruler, engine = page.session.engine
    do {
        guard let run = opened.operation(name) else { return }
        for index in 0..<20 { run(index) }
        var best = UInt64.max
        for _ in 0..<4 {
            let before = now()
            for index in 0..<20 { run(index) }
            best = min(best, now() - before)
        }
        ruler.records = true
        (ruler.calls, ruler.last) = (0, [:])
        let measured = engine.measureCount, placed = engine.placeCount
        var most = 0, repeated = 0
        for index in 0..<20 {
            (ruler.last, ruler.widths, ruler.kept) = ([:], [:], [])
            run(index)
            repeated += ruler.widths.values.reduce(0) { $0 + $1 - 1 }
            most = max(most, ruler.last.values.max() ?? 0)
        }
        ruler.records = false
        let columns = [Int(best / 20), page.elements, engine.measureCount - measured, engine.placeCount - placed, ruler.calls, most, repeated].map(String.init)
        note("look", ([String(label), scenario, String(rows), name] + columns + [page.session.runtime.exceeded ?? "no"]).joined(separator: "\t"))
    }
}

func mocks() -> [String] {
    let files = FileManager.default.enumerator(atPath: FileManager.default.currentDirectoryPath)!
    return files.compactMap { $0 as? String }.filter { $0.hasSuffix(".mock.json") }.sorted()
}

func survey() throws {
    let all = mocks() + list(try document("cases.json", "cases")).compactMap { fields($0)["name"]?.asString }.map { "case:" + $0 }
    let lock = NSLock()
    nonisolated(unsafe) var next = 0
    DispatchQueue.concurrentPerform(iterations: 4) { _ in
        while true {
            lock.lock()
            let index = next
            next += 1
            lock.unlock()
            guard index < all.count else { return }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            process.arguments = ["look", all[index]]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { continue }
            process.waitUntilExit()
            if process.terminationStatus != 0 { note("crash", all[index]) }
        }
    }
}

func chosen(_ line: String) -> Workload {
    let parts = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
    return Workload(parts.joined(separator: "~"), iterations: 20) {
        let opened = parts[1] == "case" ? try sized(parts[0]) : try Place(path: mocks().first { $0.hasSuffix("/" + parts[0] + ".mock.json") }!, scenario: parts[1], rows: Int(parts[2])!).open()
        let run = opened.operation(parts[3])!
        for index in 0..<60 { run(index) }
        return { index in
            run(index)
            return opened.page
        }
    } digest: { $0.add(&$1) }
}

setenv("TZ", "Europe/Moscow", 1)

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "look" {
    try look(CommandLine.arguments[2])
} else {
    let lines = try text("chosen.txt").split(separator: "\n").map(String.init)
    try count([Workload("survey", iterations: 1) {
        if hashing { try survey() }
        return { $0 }
    } digest: { $1.add($0) }] + lines.map(chosen))
}
