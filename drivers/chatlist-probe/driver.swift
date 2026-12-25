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

/// Wall time of the parts of a process, for finding what a count spends its time on.
nonisolated(unsafe) var marks: [(String, Double)] = []
func uptime() -> Double { Double((try! String(contentsOfFile: "/proc/uptime", encoding: .utf8)).split(separator: " ")[0])! }
func mark(_ name: String) { marks.append((name, uptime())) }
func finish() {
    mark("operations")
    let began = Double((try! String(contentsOfFile: "/proc/self/stat", encoding: .utf8)).split(separator: ")").last!.split(separator: " ")[19])! / 100
    var last = began, text = CommandLine.arguments.dropFirst().joined(separator: " ")
    for (name, time) in marks { text += "\t\(name) \((time - last) * 100 / 100)"; last = time }
    try? text.write(toFile: "../../out/times-\(getpid()).tsv", atomically: false, encoding: .utf8)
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
    mark("prelude text")
    precondition(whole.replacing("{{barFadeColors}}", with: colors).replacing("{{barFadeStops}}", with: stops).utf8.count > 0)
    mark("old search")
    // A search in bytes: `replacing` takes 480 million instructions for this text, in every process.
    var bytes = Data(whole.utf8)
    for (mark, value) in [("{{barFadeColors}}", colors), ("{{barFadeStops}}", stops)] {
        while let place = bytes.range(of: Data(mark.utf8)) { bytes.replaceSubrange(place, with: Data(value.utf8)) }
    }
    defer { mark("new search") }
    return String(decoding: bytes, as: UTF8.self)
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
    digest.add(style.text); digest.add(style.pathData)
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
    var answered = false
    var rows: [String: [String: Value]] = [:]
}

final class Clock {
    private var timers: [(id: Int, repeats: Bool, fire: () -> Void)] = []
    private var next = 0

    func add(_ kind: LoomTimerKind, _ fire: @escaping () -> Void) -> () -> Void {
        next += 1
        let id = next
        timers.append((id, kind == .every, fire))
        return { [weak self] in self?.timers.removeAll { $0.id == id } }
    }

    func tick() {
        let due = timers
        timers.removeAll { !$0.repeats }
        for timer in due { timer.fire() }
    }
}

func spans(_ value: Value) -> Value {
    let runs = list(value)
    if runs.count == 1, fields(runs[0]).count == 1, let text = fields(runs[0])["text"]?.asString { return .spans(LoomParsedSpans(plain: text)) }
    return .spans(LoomParsedSpans(LoomSpans.parse(value)))
}

/// The app hands the text of a chat over as parsed spans, not as a list.
func chat(_ value: Value) -> Value {
    guard case var .record(record) = value, record["kind"]?.asString == "chat", let text = record["text"], case .list = text else { return value }
    record["text"] = spans(text)
    return .record(record)
}

func sections(_ value: Value) -> Value {
    guard case var .record(record) = value, record["rest"] != nil else { return value }
    for name in ["head", "pinned", "rest"] { record[name] = .list(list(record[name]).map(chat)) }
    return .record(record)
}

func operation(_ value: Value) -> LoomListOp {
    let record = fields(value)
    let key = record["key"] ?? .null, at = record["at"]?.asInt
    switch record["op"]?.asString {
    case "insert": return .insert(at: at!, record: chat(record["record"]!))
    case "remove": return .remove(key: key, at: at)
    case "move": return .move(key: key, to: record["to"]!.asInt!, from: record["from"]?.asInt)
    default: return .update(key: key, record: chat(record["record"]!), at: at)
    }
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
    let clock = Clock()
    var held: [Value] = []

    init(_ compiled: Compiled, state: [String: Value], answers: [String: Value], data: [Step] = [], size: CGSize) throws {
        self.size = size
        let registry = LoomLibraries().merged(with: try Compiled.declared.get())
        let sources = Sources()
        self.sources = sources
        let ruler = Ruler()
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
        for name in ["app.rowData"] where registry.function(name, kind: .pure) != nil {
            sources.rows[name] = [:]
            registry.implement(name) { arguments in
                guard let key = arguments.first?.asInt else { return .null }
                return sources.rows[name]?[String(key)] ?? .null
            }
        }
        for (name, response) in answers {
            let value = sections(answer(response))
            if registry.function(name, kind: .source) != nil {
                registry.implementSource(name) { _, _, emit in
                    sources.emitters[name] = [emit]
                    if !sources.answered { emit(value) }
                    return {}
                }
            } else if registry.function(name, kind: .pure) != nil {
                registry.implement(name) { _ in value }
            }
        }
        session = LoomLayoutSession(document: compiled.document, state: state, measurer: ruler, environment: try Compiled.strings.get(), libraries: registry, trust: .app, visibleRowsOnly: true)
        session.runtime.delegate = listener
        let clock = self.clock
        session.runtime.actionTimerClock = { kind, _, fire in clock.add(kind, fire) }
        for step in data { perform(step) }
        session.runtime.activateSources()
        sources.answered = true
        _ = session.layout(in: size)
        if session.runAppearanceHandlers() { _ = session.layout(in: size) }
    }

    func perform(_ step: Step) {
        switch step {
        case let .handle(name, arguments): session.runtime.handle(name, arguments)
        case let .set(values): for (name, value) in values { session.runtime.set(name, value) }
        case let .source(name, value): for emit in sources.emitters[name] ?? [] { emit(value) }
        case .layout: layout()
        case let .snapshot(name, value): session.runtime.setKeyedListSnapshot(name, value)
        case let .operations(name, field, operations):
            guard session.runtime.applyListOps(name, field: field, operations) else { fatalError("\(name).\(field) refused") }
        case let .publish(name, count, operations):
            held = []
            let result = session.runtime.publishList(name, updates: operations, count: count) { fatalError("\(name) not updated in place") }
            held = result.rows
        case let .data(name, key, value): sources.rows[name]![key] = value
        case let .tick(times): for _ in 0..<times { clock.tick(); layout() }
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
        for slot in session.runtime.document.state where !slot.name.hasSuffix("Job") && !slot.name.hasSuffix("Timer") { digest.add(String(describing: session.runtime.value(of: slot.name) ?? .null)) }
        for (name, arguments) in listener.events { digest.add(name + String(describing: arguments)) }
    }
}

enum Step {
    case handle(String, [Value])
    case set([(String, Value)])
    case source(String, Value)
    case layout
    case snapshot(String, Value)
    case operations(String, String, [LoomListOp])
    case publish(String, Int, [LoomListOp])
    case data(String, String, Value)
    case tick(Int)

    init(_ value: Value) {
        let record = fields(value)
        if let name = record["handle"]?.asString {
            self = .handle(name, list(record["args"]))
        } else if let name = record["source"]?.asString {
            self = .source(name, sections(record["value"] ?? .null))
        } else if record["layout"] != nil {
            self = .layout
        } else if let name = record["snapshot"]?.asString {
            self = .snapshot(name, sections(record["value"]!))
        } else if let name = record["ops"]?.asString {
            self = .operations(name, record["field"]!.asString!, list(record["list"]).map(operation))
        } else if let name = record["publish"]?.asString {
            self = .publish(name, record["count"]!.asInt!, list(record["list"]).map(operation))
        } else if let name = record["data"]?.asString {
            self = .data(name, record["key"]!.asString!, record["value"] ?? .null)
        } else if let times = record["tick"]?.asInt {
            self = .tick(times)
        } else {
            self = .set(fields(record["set"]).sorted { $0.key < $1.key })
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

func elements(_ element: Element) -> Int { element.children.reduce(1) { $0 + elements($1) } }

/// The case with this name. The file has one case on a line, so that a process reads only its own.
func played(_ name: String) throws -> Value {
    let all = try Data(contentsOf: file("cases.jsonl"))
    guard let start = all.range(of: Data("{\"name\":\"\(name)\",".utf8))?.lowerBound, start == 0 || all[start - 1] == 10, let end = all[start...].firstIndex(of: 10),
          let value = LoomJSON.decodeUTF8(all.subdata(in: start..<end), maxBytes: 20_000_000, maxNodes: 2_000_000, maxDepth: 48) else { fatalError(name) }
    return value
}

func play(_ name: String) -> () throws -> (Int) throws -> Page {
    return {
        let record = fields(try played(name))
        let path = record["document"]!.asString!
        let fresh = record["fresh"]?.isTruthy == true, cold = record["cold"]?.isTruthy == true
        mark("case")
        _ = try Compiled.declared.get()
        mark("libraries")
        _ = try Compiled.prelude.get()
        mark("prelude read")
        let compiled = try Compiled(path)
        mark("compile")
        let data = list(record["data"]).map(Step.init), setup = list(record["setup"]).map(Step.init), loop = list(record["loop"]).map { list($0).map(Step.init) }
        let state = fields(record["state"]), answers = fields(record["libraries"]), bounds = size(record)
        func start() throws -> Page {
            if cold { LoomDocumentCache.purge() }
            let page = try Page(compiled, state: state, answers: answers, data: data, size: bounds)
            for step in setup { page.perform(step); page.layout() }
            return page
        }
        let shared = fresh ? nil : try start()
        mark("start")
        func run(_ index: Int) throws -> Page {
            let page = try shared ?? start()
            page.listener.events.removeAll(keepingCapacity: true)
            for step in loop[index % loop.count] { page.perform(step) }
            page.layout()
            return page
        }
        if hashing {
            var seen: [String] = []
            if let shared { seen.append("start:\(String(shared.scanned().state, radix: 16))/\(elements(shared.session.runtime.root))") }
            var last: Page?
            for index in 0..<loop.count {
                let page = try run(index)
                seen.append("\(String(page.scanned().state, radix: 16))/\(elements(page.session.runtime.root))")
                last = page
            }
            note("cases", "\(name)\t\(seen.joined(separator: " "))\texceeded \(last!.session.runtime.exceeded ?? "no")")
        }
        let warm = fresh ? 3 : loop.count > 40 ? 40 : loop.count * max(2, (40 + loop.count - 1) / loop.count)
        for index in 0..<warm { _ = try run(index) }
        mark("warm-up")
        return { index in try run(warm + index) }
    }
}

func look(_ page: Page, _ digest: inout Digest) { page.add(&digest) }

func read(_ name: String) -> () throws -> (Int) throws -> Document {
    return {
        let data = try Compiled(name).document.encoded()
        _ = try Document(data: data)
        return { _ in try Document(data: data) }
    }
}

func compile(_ name: String) -> () throws -> (Int) throws -> Document {
    return {
        _ = try Compiled(name)
        return { _ in try Compiled(name).document }
    }
}

func look(_ document: Document, _ digest: inout Digest) { for byte in document.encoded() { digest.add(byte) } }

mark("before main")
setenv("TZ", "Europe/Moscow", 1)

try count([
    Workload("list-message-moves-up", iterations: 12, play("list-message-moves-up"), digest: look),
    Workload("list-message-on-top", iterations: 12, play("list-message-on-top"), digest: look),
    Workload("list-typing", iterations: 12, play("list-typing"), digest: look),
    Workload("list-counter", iterations: 12, play("list-counter"), digest: look),
    Workload("list-counter-and-select", iterations: 12, play("list-counter-and-select"), digest: look),
    Workload("list-select", iterations: 12, play("list-select"), digest: look),
    Workload("list-folder", iterations: 12, play("list-folder"), digest: look),
    Workload("list-many-counters", iterations: 12, play("list-many-counters"), digest: look),
    Workload("list-open", iterations: 4, play("list-open"), digest: look),
    Workload("list-first-fill", iterations: 4, play("list-first-fill"), digest: look),
    Workload("list-placeholder", iterations: 4, play("list-placeholder"), digest: look),
    Workload("folders-counter", iterations: 12, play("folders-counter"), digest: look),
    Workload("folders-select", iterations: 12, play("folders-select"), digest: look),
    Workload("folders-swipe", iterations: 12, play("folders-swipe"), digest: look),
    Workload("switcher-arrow", iterations: 12, play("switcher-arrow"), digest: look),
    Workload("switcher-typing", iterations: 12, play("switcher-typing"), digest: look),
    Workload("switcher-open", iterations: 4, play("switcher-open"), digest: look),
    Workload("history-open", iterations: 4, play("history-open"), digest: look),
    Workload("history-send", iterations: 12, play("history-send"), digest: look),
    Workload("history-edit", iterations: 12, play("history-edit"), digest: look),
    Workload("history-reaction", iterations: 12, play("history-reaction"), digest: look),
    Workload("composer-sync", iterations: 12, play("composer-sync"), digest: look),
    Workload("composer-reply-and-send", iterations: 12, play("composer-reply-and-send"), digest: look),
    Workload("search-letter-none", iterations: 12, play("search-letter-none"), digest: look),
    Workload("search-letter-ten", iterations: 12, play("search-letter-ten"), digest: look),
    Workload("search-first-results", iterations: 12, play("search-first-results"), digest: look),
    Workload("search-letter-four-app", iterations: 12, play("search-letter-four-app"), digest: look),
    Workload("worst-new-argument-340", iterations: 12, play("worst-new-argument-340"), digest: look),
    Workload("worst-new-argument-500", iterations: 12, play("worst-new-argument-500"), digest: look),
    Workload("worst-new-argument-600", iterations: 12, play("worst-new-argument-600"), digest: look),
    Workload("worst-new-argument-700", iterations: 12, play("worst-new-argument-700"), digest: look),
    Workload("worst-new-argument-1400", iterations: 12, play("worst-new-argument-1400"), digest: look),
    Workload("worst-new-sum-700", iterations: 12, play("worst-new-sum-700"), digest: look),
    Workload("worst-new-sum-1000", iterations: 12, play("worst-new-sum-1000"), digest: look),
    Workload("worst-new-sum-1200", iterations: 12, play("worst-new-sum-1200"), digest: look),
    Workload("worst-new-sum-1400", iterations: 12, play("worst-new-sum-1400"), digest: look),
    Workload("worst-new-sum-1800", iterations: 12, play("worst-new-sum-1800"), digest: look),
    Workload("worst-new-sum-2500", iterations: 12, play("worst-new-sum-2500"), digest: look),
    Workload("worst-costly-and-cheap", iterations: 12, play("worst-costly-and-cheap"), digest: look),
    Workload("same-argument", iterations: 12, play("same-argument"), digest: look),
    Workload("list-first-fill-cold", iterations: 4, play("list-first-fill-cold"), digest: look),
    Workload("list-placeholder-cold", iterations: 4, play("list-placeholder-cold"), digest: look),
    Workload("read-chatlist.list", iterations: 4, read("ChatListUI/Loom/chatlist.list"), digest: look),
    Workload("compile-chatlist.list", iterations: 2, compile("ChatListUI/Loom/chatlist.list"), digest: look),
    Workload("read-chatlist.search", iterations: 4, read("ChatListUI/Loom/chatlist.search"), digest: look),
    Workload("compile-chatlist.search", iterations: 2, compile("ChatListUI/Loom/chatlist.search"), digest: look),
])
if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "run" { finish() }
