import Foundation
#if canImport(Glibc)
import Glibc
#endif
import LoomCompiler
@testable import LoomCore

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

final class Kit {
    let registry: LoomLibraries
    let sources = Sources()
    let ruler = Ruler()

    init(answers: [String: Value]) throws {
        registry = LoomLibraries().merged(with: try Compiled.declared.get())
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

final class Page {
    let session: LoomLayoutSession
    let listener = Listener()
    let sources: Sources
    let size: CGSize

    init(_ compiled: Compiled, state: [String: Value], kit: Kit, size: CGSize) throws {
        self.size = size
        sources = kit.sources
        session = LoomLayoutSession(document: compiled.document, state: state, measurer: kit.ruler, environment: try Compiled.strings.get(), libraries: kit.registry, trust: .app, visibleRowsOnly: true)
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

struct View {
    let name: String
    let state: [String: Value]
    let kit: Kit
    let size: CGSize
    let steps: [Step]

    func open(_ compiled: Compiled, _ rounds: Int) throws -> Page {
        let page = try Page(compiled, state: state, kit: kit, size: size)
        for _ in 0..<rounds { for step in steps { page.perform(step); page.layout() } }
        return page
    }
}

func scenes(_ record: [String: Value]) throws -> [View] {
    let scenarios = fields(record["scenarios"])
    return try list(record["tests"]).map { entry in
        let test = fields(entry), usual = fields(scenarios["default"]), named = fields(scenarios[test["scenario"]!.asString!])
        return View(name: test["name"]!.asString!, state: fields(usual["state"]).merging(fields(named["state"])) { $1 },
                    kit: try Kit(answers: fields(usual["libraries"]).merging(fields(named["libraries"])) { $1 }),
                    size: size(usual.merging(named) { $1 }), steps: list(test["steps"]).map(Step.init))
    }
}

func cases() throws -> [Workload] {
    var workloads: [Workload] = []
    for entry in list(try document("cases.json", "cases")) {
        let record = fields(entry)
        let name = record["name"]!.asString!, path = record["document"]!.asString!
        let setup = list(record["setup"]).map(Step.init), loop = list(record["loop"]).map { list($0).map(Step.init) }
        for operations in [4, 10, 50] {
            workloads.append(Workload("\(name)-\(operations)", iterations: 3) {
                    let compiled = try Compiled(path), kit = try Kit(answers: fields(record["libraries"]))
                    func open(_ count: Int) throws -> Page {
                        let page = try Page(compiled, state: fields(record["state"]), kit: kit, size: size(record))
                        for step in setup { page.perform(step); page.layout() }
                        for index in 0..<count {
                            for step in loop[index % loop.count] { page.perform(step) }
                            page.layout()
                        }
                        return page
                    }
                    for _ in 0..<2 { _ = try open(60) }
                    if hashing {
                        note("sizes", "\(name)\t\(path)\tencoded \(compiled.document.encoded().count)\tkernel bytes \(LoomDocumentCache.statistics.bytes)")
                        note("pages", "\(name)\t\(operations)\t\(String(try open(operations).scanned().state, radix: 16))")
                    }
                    return { _ in try open(operations) }
                } digest: { $0.add(&$1) })
        }
    }
    return workloads
}

func documents() throws -> [Workload] {
    let held = fields(try document("holds.json", "holds")), guessed = Set(list(try document("guessed.json", "guessed")).compactMap(\.asString))
    return list(try document("survey.json", "survey")).flatMap { entry -> [Workload] in
        let record = fields(entry)
        let path = record["document"]!.asString!, name = String(path.split(separator: "/").last!)
        guard guessed.contains(path) else { return [] }
        let holds = Set(list(held[path]).compactMap(\.asInt))
        return [("all", nil), ("holds", holds)].compactMap { kind, only -> Workload? in
            guard only != [] else { return nil }
            return Workload("\(kind)-\(name)", iterations: 2) {
                let compiled = try Compiled(path), every = try scenes(record)
                let used = every.indices.filter { name != "chat.screen" || holds.contains($0) || $0 % 4 == 0 }
                for index in used { _ = try every[index].open(compiled, 10) }
                let chosen = used.filter { only?.contains($0) ?? true }.map { every[$0] }
                if hashing {
                    for view in chosen {
                        let first = try view.open(compiled, 5).scanned().state, second = try view.open(compiled, 5).scanned().state
                        if first != second { note("changing", "\(name)\t\(view.name)") }
                    }
                }
                return { _ in try chosen.map { try $0.open(compiled, 5) } }
            } digest: { pages, digest in for page in pages { page.add(&digest) } }
        }
    }
}

func leaves() throws {
    let guessed = Set(list(try document("guessed.json", "guessed")).compactMap(\.asString))
    for entry in list(try document("survey.json", "survey")) {
        let record = fields(entry)
        let path = record["document"]!.asString!
        guard guessed.contains(path) else { continue }
        let compiled = try Compiled(path), every = try scenes(record)
        LoomDocumentCache.purge()
        for view in every { _ = try view.open(compiled, 30) }
        for (index, view) in every.enumerated() {
            for rounds in [1, 30] {
                let hits = LoomDocumentCache.statistics.hits
                let page = try view.open(compiled, rounds)
                let adopted = page.session.runtime.adoptedKernels
                note("leaves", "\(path)\t\(index)\t\(rounds)\t\(LoomDocumentCache.statistics.hits - hits - adopted)\t\(adopted)")
            }
        }
    }
}

func changes() -> [Workload] {
    let source = """
    state items = []
    state k = 1
    Text(str(sum(map(items, x => x.v * k + x.w * 2 - 1))))
    """
    let numbers = Value.list((0..<40).map { ["v": .int($0), "w": .double(Double($0) / 2)] })
    let texts = Value.list((0..<40).map { ["v": .string(String($0)), "w": .double(Double($0) / 2)] })
    let kinds: [(String, (Int) -> Bool)] = [("holds", { _ in false }), ("misses-once", { $0 == 0 }), ("alternates", { $0 % 2 == 0 }), ("alternates-later", { $0 % 2 == 1 }),
                                            ("one-in-five", { $0 % 5 == 0 }), ("one-in-five-later", { $0 % 5 == 4 }), ("always-misses", { _ in true })]
    return kinds.flatMap { name, misses in
        [10, 50].map { updates in
            Workload("change-\(name)-\(updates)", iterations: 5) {
                let document = try LoomCompiler.compile(source), ruler = Ruler()
                func open(_ count: Int, _ misses: (Int) -> Bool) -> LoomLayoutSession {
                    let session = LoomLayoutSession(document: document, state: ["items": misses(0) ? texts : numbers], measurer: ruler, trust: .app)
                    _ = session.layout(in: CGSize(width: 300, height: 300))
                    for index in 1..<count {
                        session.runtime.set("items", misses(index) ? texts : numbers)
                        session.runtime.set("k", .int(index % 7))
                        _ = session.layout(in: CGSize(width: 300, height: 300))
                    }
                    return session
                }
                _ = open(30) { _ in true }
                for _ in 0..<2 { _ = open(updates, misses) }
                return { _ in open(updates, misses) }
            } digest: { session, digest in
                digest.add(session.runtime.root.style.text)
                session.runtime.root.forEachDescendant { digest.add($0.style.text) }
            }
        }
    }
}

setenv("TZ", "Europe/Moscow", 1)

try count([Workload("leaves", iterations: 1) {
    if hashing { try leaves() }
    return { $0 }
} digest: { $1.add($0) }] + cases() + documents() + changes())
