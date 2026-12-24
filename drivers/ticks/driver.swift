import Foundation
#if canImport(Glibc)
import Glibc
#endif
import LoomCompiler
import LoomCore
import LoomTools
@_spi(LoomTools) import LoomCore
@_spi(LoomDesktop) import LoomTools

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


struct Compiled {
    static let declared = Result { try libraries() }
    static let prelude = Result { try LoomCompiler.PreparedPrelude(try preludeText()) }
    static let strings = Result { try Strings("en_US") }
    let document: Document

    init(_ address: URL, _ registry: LoomLibraries, _ edit: (String) -> String = { $0 }) throws {
        let url = address.standardizedFileURL.resolvingSymlinksInPath()
        let base = url.deletingLastPathComponent()
        document = try LoomCompiler.compile(edit(try String(contentsOf: url, encoding: .utf8)), prelude: try Compiled.prelude.get(), libraries: registry,
                                            resources: LoomSVG.fileResolver(base: base), modules: LoomScreenBuild.moduleFiles(root: base), sourceID: url.path)
    }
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


var media = 1000.0

final class Clock {
    let name: String
    let arguments: [Value]
    let seconds: Double
    let fire: () -> Void
    init(_ name: String, _ arguments: [Value], _ seconds: Double, _ fire: @escaping () -> Void) {
        self.name = name
        self.arguments = arguments
        self.seconds = seconds
        self.fire = fire
    }
}

final class Holder {
    var clocks: [Clock] = []
    var emitters: [String: (Value) -> Void] = [:]
    func add(_ clock: Clock) -> () -> Void {
        clocks.append(clock)
        return { [weak self] in self?.clocks.removeAll { $0 === clock } }
    }
}

let fed = ["calls.levels"]
let start = 1_767_225_600.0

final class Page: LoomTestScreen, LoomRuntimeDelegate {
    let test: LoomTestState
    let session: LoomLayoutSession
    let size: CGSize
    let holder = Holder()
    var results: [UpdateResult] = []
    var runtime: LoomRuntime { session.runtime }

    init(_ document: Document, _ base: LoomLibraries, _ scenario: LoomScenario) throws {
        test = try LoomTestState(scenario, for: document, registry: base, recordCalls: false)
        size = test.size(for: document)
        let libraries = LoomLibraries().merged(with: test.libraries(base, for: document))
        let holder = self.holder
        func scripted(_ name: String) -> Value? {
            guard var value = scenario.libraries[name] else { return nil }
            if let sequence = fields(value)["sequence"]?.asList { value = sequence.first ?? .null }
            return fields(value)["value"] ?? value
        }
        for name in ["time.tick", "time.now", "time.frame"] where document.functions.contains(name) {
            let first = scripted(name)
            libraries.implementSource(name) { arguments, call, emit in
                var current = first ?? call.current
                if let first { emit(first) }
                let running: Bool
                let seconds: Double
                switch name {
                case "time.tick": (running, seconds) = (arguments.count > 3 ? arguments[3].isTruthy : true, max(33, arguments.first?.asDouble ?? 1000) / 1000)
                case "time.now": (running, seconds) = (arguments.count > 1 ? arguments[1].isTruthy : true, max(33, arguments.first?.asDouble ?? 1000) / 1000)
                default:
                    let most = arguments.first?.asDouble ?? 0
                    (running, seconds) = (arguments.count > 2 ? arguments[2].isTruthy : true, most > 0 ? 1 / most : 1 / 60)
                }
                guard running else { return {} }
                let limit = name == "time.tick" && arguments.count > 1 ? arguments[1].asInt ?? 0 : 0
                return holder.add(Clock(name, arguments, seconds) {
                    switch name {
                    case "time.tick":
                        let next = (current.asInt ?? 0) + 1
                        guard limit <= 0 || next <= limit else { return }
                        current = .int(next)
                    case "time.now": current = .double((current.asDouble ?? 0) > 1_000_000 ? current.asDouble! + seconds : start)
                    default: current = .double((current.asDouble ?? 0) + seconds * 1000)
                    }
                    emit(current)
                })
            }
        }
        for name in fed where document.functions.contains(name) && scenario.libraries[name] == nil {
            libraries.implementSource(name) { _, _, emit in
                holder.emitters[name] = emit
                return {}
            }
        }
        session = LoomLayoutSession(document: document, state: scenario.state, measurer: Ruler(), environment: try Compiled.strings.get(), libraries: libraries, trust: .app, visibleRowsOnly: true)
        test.installClocks(on: runtime)
        let mocked = runtime.developerTimerClock
        runtime.developerTimerClock = { kind, seconds, fire in
            let cancel = mocked?(kind, seconds, fire)
            guard kind == .every else { return cancel }
            let remove = holder.add(Clock("every", [], seconds, fire))
            return { cancel?(); remove() }
        }
        session.flushed = { [weak self] result, _ in self?.results.append(result) }
        runtime.delegate = self
        update()
        runtime.activateSources()
        update()
        if session.runAppearanceHandlers() { update() }
        results.removeAll()
    }

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { test.record(name, args) }
    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}

    func update() { _ = session.layout(in: size) }
    func settle() { update() }
    func pinShift(_ element: Element) -> CGFloat { 0 }
    func isVisible(_ element: Element) -> Bool { true }
    func hiddenReason(_ element: Element) -> String? { nil }
    func tapProblem(_ element: Element) -> String? { nil }

    func tap(_ element: Element, at local: CGPoint?) -> Bool {
        guard let target = sequence(first: element, next: { $0.parent }).first(where: { $0.style.onTap != nil }), let action = target.style.onTap else { return false }
        runtime.perform(action: action, on: target)
        return true
    }

    func enter(_ text: String, into element: Element) -> Bool {
        let value = Value.string(element.style.text + text)
        if element.style.binding != nil { runtime.writeBinding(element, value) } else if let action = element.style.onChange { runtime.perform(action: action, on: element, arguments: [value]) } else { return false }
        return true
    }

    func openMenu(of element: Element, at local: CGPoint?) -> Bool { false }
    func focus(on element: Element) {}
    func press(_ key: String) -> Bool { false }
    func scroll(_ element: Element, by distance: Double) {
        element.scrollOffset.y = max(0, min(element.maxScrollOffset, element.scrollOffset.y + distance))
    }
    func select(_ index: Int, in element: Element) -> Bool { false }
    func move(_ element: Element, to index: Int) -> String? { nil }

    func digest() -> Digest {
        var digest = Digest()
        if let root = runtime.root { scan(root, Handlers.of(runtime), &digest) }
        return digest
    }

    var elements: Int {
        var count = 1
        runtime.root?.forEachDescendant { if $0.kind != .bind { count += 1 } }
        return count
    }
}

func makeRegistry(_ screen: URL) throws -> LoomLibraries {
    let base = LoomLibraries().merged(with: try LoomPortableCheck.fixtureRegistry(for: screen, base: try Compiled.declared.get()))
    let ruler = Ruler()
    for name in ["text.measure", "text.size", "text.drawingSize", "text.containerSize"] where base.function(name, kind: .pure) != nil { base.implement(name) { measured(ruler, $0) } }
    base.implement("text.font") { arguments in
        let size = arguments.first?.asDouble ?? fields(arguments.first)["size"]?.asDouble ?? 13
        return ["ascender": .double(size * 0.95), "descender": .double(size * -0.24), "leading": 0, "capHeight": .double(size * 0.7), "xHeight": .double(size * 0.5)]
    }
    base.implement("time.media") { _ in .double(media) }
    return base
}

/// Expectations need the fonts of the Mac, so the tests keep only what they do.
func stripped(_ source: String) -> String {
    let bytes = Array(source.utf8)
    var out: [UInt8] = []
    var at = 0, line = true
    let word = Array("expect".utf8)
    while at < bytes.count {
        if line, bytes[at] == 32 || bytes[at] == 9 { out.append(bytes[at]); at += 1; continue }
        if line, at + 6 < bytes.count, Array(bytes[at..<at + 6]) == word {
            while bytes[at] != 40 { at += 1 }
            var depth = 0, quoted = false
            repeat {
                if quoted {
                    if bytes[at] == 92 { at += 1 } else if bytes[at] == 34 { quoted = false }
                } else if bytes[at] == 34 { quoted = true } else if bytes[at] == 40 { depth += 1 } else if bytes[at] == 41 { depth -= 1 }
                at += 1
            } while depth > 0 && at < bytes.count
            continue
        }
        line = bytes[at] == 10
        out.append(bytes[at])
        at += 1
    }
    return String(decoding: out, as: UTF8.self)
}

/// Tests of ours for one document, after a line `// name`.
func more(_ name: String) throws -> String {
    try text("more.loom").components(separatedBy: "// ").filter { $0.hasPrefix(name + "\n") }.map { "\n" + $0.dropFirst(name.count + 1) }.joined()
}

let work = FileManager.default.temporaryDirectory.appendingPathComponent("ticks-\(getpid())")

/// The screen with its tests in a folder of this process.
func copied(_ test: URL) throws -> URL {
    let folder = test.deletingLastPathComponent()
    let target = work.appendingPathComponent(folder.path.split(separator: "/").suffix(4).joined(separator: "-"))
    if !FileManager.default.fileExists(atPath: target.path) {
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: folder, to: target)
        for name in try FileManager.default.contentsOfDirectory(atPath: target.path) where name.hasSuffix(".test.loom") {
            let url = target.appendingPathComponent(name)
            try (stripped(String(contentsOf: url, encoding: .utf8)) + more(name)).write(to: url, atomically: true, encoding: .utf8)
        }
    }
    return target.appendingPathComponent(test.lastPathComponent)
}

func names(_ test: URL) throws -> [String] {
    try String(contentsOf: test, encoding: .utf8).split(separator: "\n").compactMap { line in
        guard line.hasPrefix("test \"") else { return nil }
        let rest = line.dropFirst(6)
        return rest.lastIndex(of: "\"").map { String(rest[..<$0]) }
    }
}

struct Opened {
    let document: Document
    let registry: LoomLibraries

    init(_ screen: URL, _ edit: (String) -> String = { $0 }) throws {
        registry = try makeRegistry(screen)
        document = try Compiled(screen, registry, edit).document
    }

    func play(_ test: URL, _ name: String) throws -> (Page, String) {
        var pages: [Page] = []
        let report = try LoomTestReport.run(test, filter: name, scenario: nil) { _ in
            { scenario in
                let page = try Page(document, registry, scenario)
                pages.append(page)
                return page
            }
        }
        guard let index = report.tests.firstIndex(where: { $0.name == name }), pages.count == report.tests.count else {
            throw Failure(report.tests.first?.error ?? "no page")
        }
        return (pages[index], report.tests[index].error ?? "")
    }
}


struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

func testFiles() throws -> [URL] {
    var out: [URL] = []
    let root = file(".")
    for name in try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() where name.hasSuffix("UI") || name.hasSuffix("Rows") || name.hasSuffix("Bubbles") || name.hasSuffix("Screen") {
        out += LoomPortableCheck.walk(root.appendingPathComponent(name)) { $0.lastPathComponent.hasSuffix(".test.loom") }
    }
    return out
}

func now() -> UInt64 {
    var time = timespec()
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
    return UInt64(time.tv_sec) * 1_000_000_000 + UInt64(time.tv_nsec)
}

func note(_ name: String, _ text: String) {
    let path = "../../out/\(name)-\(getpid()).tsv"
    if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
    guard let handle = FileHandle(forWritingAtPath: path) else { return }
    handle.seekToEndOfFile()
    handle.write(Data((text + "\n").utf8))
    try? handle.close()
}

func flat(_ text: String) -> String { String(text.map { $0 == "\n" || $0 == "\t" ? " " : $0 }.prefix(160)) }

func describe(_ clock: Clock) -> String { "\(clock.name)(\(clock.arguments.map(\.text).joined(separator: ",")))" }

func tick(_ page: Page, _ index: Int) -> Bool {
    guard index < page.holder.clocks.count else { return false }
    let clock = page.holder.clocks[index]
    media += clock.seconds
    clock.fire()
    return true
}

func survey() throws {
    for source in try testFiles() {
        let label = source.lastPathComponent.replacing(".test.loom", with: "")
        let screen = source.deletingPathExtension().deletingPathExtension().appendingPathExtension("loom")
        guard let text = try? String(contentsOf: screen, encoding: .utf8), text.contains("time.") || text.contains("every(") else { continue }
        do {
            let test = try copied(source)
            let opened = try Opened(test.deletingPathExtension().deletingPathExtension().appendingPathExtension("loom"))
            for name in try names(source) {
                let (page, problem) = try opened.play(test, name)
                let count = page.holder.clocks.count
                note("tests", [label, flat(name), "\(count)", flat(problem)].joined(separator: "\t"))
                for index in 0..<count {
                    let (page, _) = try opened.play(test, name)
                    guard index < page.holder.clocks.count else { continue }
                    let clock = page.holder.clocks[index], rate = 1 / clock.seconds, title = flat(describe(clock))
                    guard tick(page, index) else { continue }
                    page.update()
                    guard tick(page, index) else { continue }
                    page.update()
                    var best = (UInt64.max, UInt64.max), evaluations = 0, changed = 0, laid = 0, same = 0, ticks = 0
                    let elements = page.elements
                    for step in 0..<24 {
                        let before = step < 8 ? page.digest().state : 0
                        page.results.removeAll()
                        let work = page.runtime.stats.evaluations
                        let from = now()
                        guard tick(page, index) else { break }
                        let middle = now()
                        page.update()
                        let to = now()
                        best = (min(best.0, middle - from), min(best.1, to - middle))
                        evaluations += page.runtime.stats.evaluations - work
                        changed += page.results.reduce(0) { $0 + $1.changed.count }
                        laid += page.results.contains(where: \.needsLayout) ? 1 : 0
                        if step < 8, page.digest().state == before { same += 1 }
                        ticks += 1
                    }
                    guard ticks > 0 else { continue }
                    var idle = UInt64.max
                    for _ in 0..<5 {
                        let from = now()
                        page.update()
                        idle = min(idle, now() - from)
                    }
                    let row: [String] = [label, flat(name), title, String(format: "%.1f", rate), "\(elements)", "\(ticks)", "\(best.0 / 1000)", "\(best.1 / 1000)", "\(idle / 1000)",
                                         "\(evaluations / ticks)", "\(changed / ticks)", "\(laid)", "\(same)", page.runtime.exceeded ?? "no"]
                    note("ticks", row.joined(separator: "\t"))
                }
            }
        } catch { note("tests", [label, "FAILED", "0", flat(String(describing: error))].joined(separator: "\t")) }
    }
}

let hashing = CommandLine.arguments.count > 1 && CommandLine.arguments[1] == "hash"

/// name, screen, test, a part of the description of the clock, ticks before the count
func cases() throws -> [Workload] {
    try text("cases.txt").split(separator: "\n").map { line in
        let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        return Workload(parts[0], iterations: 10) {
            guard let source = try testFiles().first(where: { $0.lastPathComponent == parts[1] + ".test.loom" }) else { throw Failure(parts[1]) }
            let test = try copied(source)
            let opened = try Opened(test.deletingPathExtension().deletingPathExtension().appendingPathExtension("loom"))
            var (page, _) = try opened.play(test, parts[2])
            guard let index = page.holder.clocks.firstIndex(where: { describe($0).contains(parts[3]) }) else { throw Failure("no clock \(parts[3])") }
            for _ in 0..<Int(parts[4])! { _ = tick(page, index); page.update() }
            if hashing {
                tally(parts[0], page) { _ in _ = tick(page, index); page.update() }
                (page, _) = try opened.play(test, parts[2])
                for _ in 0..<Int(parts[4])! { _ = tick(page, index); page.update() }
            }
            let played = page
            return { _ in
                _ = tick(played, index)
                played.update()
                return played
            }
        } digest: { page, digest in
            if let root = page.runtime.root { scan(root, Handlers.of(page.runtime), &digest) }
        }
    }
}


func tally(_ name: String, _ page: Page, _ operation: (Int) -> Void) {
    let before = page.runtime.stats
    page.results.removeAll()
    for index in 0..<10 { operation(index) }
    let after = page.runtime.stats
    note("counts", "\(name)\telelements \(page.elements)\tchanged \(page.results.reduce(0) { $0 + $1.changed.count } / 10)\texceeded \(page.runtime.exceeded ?? "no")")
}

/// `ProfileGiftOrbitDriver.render` for one display frame: three handlers, then one update.
func orbit(_ name: String, gifts: Int, glass: Bool, _ edit: @escaping (String) -> String = { $0 }) -> Workload {
    Workload(name, iterations: 10) {
        let screen = file("PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.gift.orbit.loom")
        let opened = try Opened(screen, edit)
        var scenario = LoomScenario()
        (scenario.width, scenario.height) = (431, 250)
        let page = try Page(opened.document, opened.registry, scenario)
        let tints = ["#f2a35e", "#7cc6fe", "#b088f9", "#8bd17c", "#f28ab2", "#ffd166"]
        let runtime = page.runtime
        runtime.handle("facts", [true, 0, false, 88, 88, 431, 250, .int(gifts), true])
        func render(_ index: Int) -> Page {
            let now = 5000 + Double(index) / 60
            runtime.handle("prepare", [431, ["x": 171, "y": 26, "w": 88, "h": 88], ["x": 0, "y": 0, "w": 431, "h": 250], 0, 0, 0, false])
            var moments: [Value] = [], satellites: [Value] = [], ids: [Value] = [], sets: [Value] = []
            for gift in 0..<gifts {
                let angle = now * 0.35 + Double(gift) * 2 * .pi / Double(gifts), radius = 90 + Double(gift % 3) * 26
                let id = Value.string("gift-\(gift)"), x = Value.double(cos(angle) * radius), y = Value.double(sin(angle) * radius * 0.6), z = Value.double(sin(angle + Double(gift)) * 80)
                moments.append(["id": id, "x": x, "y": y, "z": z, "radius": 24, "pullX": .double(sin(now) * 0.4), "pullY": .double(cos(now) * 0.3), "squashX": 0, "squashY": 0,
                                "glow": .double(0.2 + 0.1 * sin(now + Double(gift))), "grow": 0, "glass": .bool(glass), "plain": false, "playing": true, "tint": .string(tints[gift % 6]), "r": 0.8, "g": 0.6, "b": 0.4])
                satellites.append(["id": id, "x": x, "y": y, "z": z, "radius": 24, "grab": true])
                if !glass {
                    ids.append(id)
                    sets.append(.list((0..<12).flatMap { star -> [Value] in
                        let turn = now * 0.7 + Double(star) * 0.52
                        return [cos(turn) * 24, sin(turn * 1.3) * 20, 3 + sin(turn), cos(turn), sin(turn), 0.5 + 0.4 * sin(turn * 2), 0, star < 7 ? 1 : -1].map(Value.double)
                    }))
                }
            }
            runtime.handle("frame", [.double(now), .list(moments), .list(satellites), true])
            runtime.handle("sparkle", [.list(ids), .list(sets)])
            page.update()
            return page
        }
        for index in 0..<20 { _ = render(index) }
        if hashing { tally(name, page) { _ = render(20 + $0) } }
        return { render(30 + $0) }
    } digest: { page, digest in
        if let root = page.runtime.root { scan(root, Handlers.of(page.runtime), &digest) }
        digest.add(page.elements)
    }
}

/// `GroupCallRoom` sends the levels of the people who speak ten times a second, and the own level as often.
func groupCall(_ name: String, members count: Int, speaking: Int) -> Workload {
    Workload(name, iterations: 10) {
        let screen = file("GroupCallScreenUI/Sources/GroupCallScreenUI/Loom/calls.groupcall.loom")
        let opened = try Opened(screen)
        var scenario = try LoomScenarioFile.load(beside: screen).resolve("default")
        guard case var .record(data)? = scenario.state["data"], case let .record(member)? = data["members"]?.asList?.first, case let .record(facts)? = data["callMembers"]?.asList?.first else { throw Failure("no data") }
        func people(_ base: LoomRecord) -> Value {
            .list((0..<count).map { index in
                var person = base
                person["key"] = .string("m\(index)")
                person["peerId"] = .string("\(1000 + index)")
                person["index"] = .int(index)
                for field in ["title", "compactTitle"] { person[field] = .string("Member \(index)") }
                person["isSpeaking"] = .bool(index < speaking)
                return .record(person)
            })
        }
        data["members"] = people(member)
        data["callMembers"] = people(facts)
        data["memberCount"] = .int(count)
        data["participantCount"] = .int(count)
        data["isMuted"] = false
        scenario.state["data"] = .record(data)
        let page = try Page(opened.document, opened.registry, scenario)
        guard let emit = page.holder.emitters["calls.levels"] else { throw Failure("no levels") }
        func send(_ index: Int) -> Page {
            let levels = (0..<speaking).map { person in ("\(1000 + person)", Value.double(0.5 + 0.4 * sin(Double(index) * 0.7 + Double(person)))) }
            emit(["own": .double(0.3 + 0.2 * sin(Double(index))), "peers": .record(LoomRecord(Dictionary(uniqueKeysWithValues: levels)))])
            page.update()
            return page
        }
        for index in 0..<20 { _ = send(index) }
        if hashing { tally(name, page) { _ = send(20 + $0) } }
        return { send(30 + $0) }
    } digest: { page, digest in
        if let root = page.runtime.root { scan(root, Handlers.of(page.runtime), &digest) }
        digest.add(page.elements)
    }
}

/// `PeerCallSurface` writes the level of the other side into a slot.
func peerCall(_ name: String) -> Workload {
    Workload(name, iterations: 10) {
        let screen = file("PrivateCallScreen/Sources/Loom/call.peer.loom")
        let opened = try Opened(screen)
        let scenario = try LoomScenarioFile.load(beside: screen).resolve("connected")
        let page = try Page(opened.document, opened.registry, scenario)
        try page.playScenario()
        func send(_ index: Int) -> Page {
            page.runtime.set("level", .double(0.5 + 0.4 * sin(Double(index) * 0.7)))
            page.update()
            return page
        }
        for index in 0..<20 { _ = send(index) }
        if hashing { tally(name, page) { _ = send(20 + $0) } }
        return { send(30 + $0) }
    } digest: { page, digest in
        if let root = page.runtime.root { scan(root, Handlers.of(page.runtime), &digest) }
        digest.add(page.elements)
    }
}

setenv("TZ", "Europe/Moscow", 1)

try count([Workload("survey", iterations: 1) {
    if hashing, FileManager.default.fileExists(atPath: "survey.on") { try survey() }
    return { $0 }
} digest: { $1.add($0) }] + cases() + [orbit("orbit-bubbles-12", gifts: 12, glass: false), orbit("orbit-bubbles-12-direct", gifts: 12, glass: false) { source in
        let direct = source.replacing("ProfileGiftBubble(b: hidden ? [...spec, \"opacity\": 0] : spec)", with: "ProfileGiftBubble(b: spec)")
        precondition(direct != source)
        return direct
    }, orbit("orbit-glass-12", gifts: 12, glass: true), orbit("orbit-glass-6", gifts: 6, glass: true),
    groupCall("levels-40", members: 40, speaking: 3), groupCall("levels-8", members: 8, speaking: 2), peerCall("level-peer")])
