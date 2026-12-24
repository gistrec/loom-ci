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
    let changed = try LoomCompiler.compile(source.replacing("\"b\"", with: "\"c\""))
    var renumbered = document, swapped = document
    guard document.actions.count == 2 else { return false }
    swapped.actions.swapAt(0, 1)
    renumbered.actions.swapAt(0, 1)
    renumbered.nodes = document.nodes.map { node in
        var node = node
        for index in node.props.indices { if case let .action(action) = node.props[index].value { node.props[index].value = .action(1 - action) } }
        return node
    }
    return shown(changed) != shown(document) && shown(swapped) != shown(document) && shown(renumbered) == shown(document)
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

func parsed(_ path: String) throws -> [String: Value] {
    guard case let .record(record)? = LoomJSON.decodeUTF8(try Data(contentsOf: file(path)), maxBytes: 4_000_000, maxNodes: 400_000) else { fatalError(path) }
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


final class Outlets {
    var emit: [String: (Value) -> Void] = [:]
}

let clock: Value = 1_800_000_000

struct Screen {
    let document: Document
    let state: [String: Value]
    let size: CGSize
    let libraries: LoomLibraries
    let environment: Strings
    let outlets = Outlets()
    let ruler = Ruler()

    init(_ name: String, state: [String: Value] = [:], sources: [String: Value] = [:], skin: [String: String] = [:], edits: [(String, String)] = [], size: CGSize = CGSize(width: 420, height: 720)) throws {
        let path = name + ".loom"
        var source = try text(path)
        for (old, new) in edits {
            guard source.contains(old) else { fatalError("nothing to edit: \(old)") }
            source = source.replacing(old, with: new)
        }
        let url = file(path).standardizedFileURL.resolvingSymlinksInPath()
        let base = url.deletingLastPathComponent()
        let registry = try CountDriver.libraries()
        let outlets = self.outlets
        var answers: [String: Value] = ["time.now": clock, "time.tick": 0, "motion.reduced": false, "theme.components": .list([.list([0.1, 0.1, 0.1, 1]), .list([0.2, 0.7, 0.3, 1]), .list([0.9, 0.2, 0.2, 1])])]
        for (key, value) in sources { answers[key] = value }
        for (name, answer) in answers {
            guard registry.function(name, kind: .source) != nil else { fatalError("no source \(name)") }
            registry.implementSource(name) { _, _, emit in
                outlets.emit[name] = emit
                emit(answer)
                return {}
            }
        }
        for name in ["ui.menu", "ui.toast", "ui.publish", "ui.info", "peers.refreshMemberStories"] where registry.function(name, kind: .action) != nil { registry.implementAction(name) { _, _ in } }
        for name in ["app.fullDate", "app.listDate"] where registry.function(name, kind: .pure) != nil {
            registry.implement(name) { values in
                let day: Int = (values.first?.asInt ?? 0) / 86_400 % 28
                return .string("Nov \(1 + day), 2026")
             }
        }
        if registry.function("app.localizedOrder", kind: .pure) != nil {
            registry.implement("app.localizedOrder") { values in
                let names = (values.first?.asList ?? []).map { $0.asString ?? "" }
                return .list(names.indices.sorted { names[$0] < names[$1] }.map { .int($0) })
            }
        }
        self.state = state
        self.size = size
        libraries = registry
        environment = try Strings("en_US")
        var prelude = try preludeText()
        for (name, value) in skin {
            let line = prelude.range(of: "let \(name) = [^\\n]*", options: .regularExpression)!
            prelude.replaceSubrange(line, with: "let \(name) = \(value)")
        }
        document = try LoomCompiler.compile(source, prelude: try LoomCompiler.PreparedPrelude(prelude), libraries: registry,
                                            resources: LoomSVG.fileResolver(base: base), modules: LoomScreenBuild.moduleFiles(root: base), sourceID: url.path)
    }

    func open() -> LoomLayoutSession {
        let session = LoomLayoutSession(document: document, state: state, measurer: ruler, environment: environment, libraries: libraries, trust: .app, visibleRowsOnly: true)
        session.runtime.activateSources()
        _ = session.layout(in: size)
        if session.runAppearanceHandlers() { _ = session.layout(in: size) }
        return session
    }
}

func firstScroll(_ element: Element) -> Element? {
    if element.kind == .scroll { return element }
    for child in element.children { if let found = firstScroll(child) { return found } }
    return nil
}

enum Step {
    case deliver(String, (Int) -> Value)
    case handle(String, (Int) -> [Value])
    case put(String, (Int) -> Value)
    case change(String, (Int) -> Value)
    case scroll(CGFloat)
}

struct Spec {
    let name: String
    let before: [Step]
    let step: Step?
    let make: () throws -> Screen

    func stepper(_ screen: Screen, _ session: LoomLayoutSession, _ step: Step) -> (Int) -> LoomLayoutSession {
        let run: (Int) -> Void
        switch step {
        case let .deliver(source, value):
            let values = [value(0), value(1)]
            run = { screen.outlets.emit[source]!(values[$0 % 2]) }
        case let .handle(name, arguments):
            let values = [arguments(0), arguments(1)]
            precondition(session.runtime.hasHandler(name), "no handler \(name)")
            run = { _ = session.runtime.handle(name, values[$0 % 2]) }
        case let .put(name, value):
            let values = [value(0), value(1)]
            run = { session.runtime.set(name, values[$0 % 2]) }
        case let .change(name, value):
            let values = [value(0), value(1)]
            run = {
                session.runtime.set(name, values[$0 % 2])
                _ = session.runtime.handle("change", [.string(name)])
            }
        case let .scroll(distance):
            let scroll = firstScroll(session.runtime.root)!
            run = { index in
                let place = index % 20
                scroll.scrollOffset.y = distance * CGFloat(place < 10 ? place + 1 : 20 - place - 1)
            }
        }
        return { index in
            run(index)
            _ = session.layout(in: screen.size)
            return session
        }
    }

    func prepared() throws -> (Screen, (Int) -> LoomLayoutSession) {
        let screen = try make()
        guard let step else {
            for _ in 0..<3 { _ = screen.open() }
            return (screen, { _ in screen.open() })
        }
        let session = screen.open()
        for step in before { _ = stepper(screen, session, step)(0) }
        let run = stepper(screen, session, step)
        for index in 0..<60 { _ = run(index) }
        return (screen, run)
    }

    var workload: Workload {
        let title = name
        return Workload(title, iterations: step == nil ? 4 : 10) { try prepared().1 } digest: { scan($0.runtime, &$1) }
    }
}

enum People {
static func open(_ name: String, _ make: @escaping () throws -> Screen) -> Spec { Spec(name: "open-" + name, before: [], step: nil, make: make) }
static func update(_ name: String, _ step: Step, after before: [Step] = [], _ make: @escaping () throws -> Screen) -> Spec { Spec(name: "update-" + name, before: before, step: step, make: make) }

static let now = 1_800_000_000
static let given = ["Anna", "Борис", "Carla", "Дмитрий", "Elena", "Фёдор", "Greta", "Henry", "Ирина", "Jonas", "Ксения", "Liam"]
static let family = ["Smith", "Иванов", "Garcia", "Петрова", "Müller", "Novak", "Сидоров", "Brown", "Rossi", "Кузнецова", "Lee"]
static func person(_ index: Int) -> Value { .string(given[index % given.count] + " " + family[index % family.count]) }
static func key(_ index: Int) -> Value { .string(String(100_000 + index * 7_919 % 100_003)) }
static func mocked(_ name: String) throws -> [String: Value] { try parsed(name + ".mock.json") }
static func at(_ value: [String: Value], _ path: String...) -> [String: Value] { path.reduce(value) { fields($0[$1]) } }
static func record(_ values: [String: Value]) -> Value { .record(LoomRecord(values)) }

static func away(_ row: Int, _ online: Bool) -> Value {
    let past: Int = now - 700 - row * 3_571
    return .int(online ? now + 300 : past)
}
static func member(_ index: Int, online: Bool) -> Value {
    var row: [String: Value] = ["id": key(index), "avatar": .string("peer:\(index)"), "peerNumber": .int(index), "title": person(index), "channelParticipant": true, "joinedAt": .int(1_700_000_000 + index * 4_321),
                                "role": index == 0 ? "owner" : index % 25 == 1 ? "admin" : "member", "verified": .bool(index % 40 == 3), "premium": .bool(index % 5 == 0), "scam": false, "fake": false]
    switch index % 6 {
    case 0, 1, 2:
        row["presence"] = "present"
        row["until"] = away(index, online)
    case 3: row["presence"] = "recently"
    case 4: row["presence"] = "lastWeek"
    default: row["presence"] = "lastMonth"
    }
    return record(row)
}

static func members(_ count: Int, _ index: Int, basic: Bool = false, editing: Bool = false, minute: Int = 0) -> Value {
    ["rows": .list((0..<count).map { member($0, online: $0 % 24 == 0 || ($0 == 14 && index == 1)) }), "editing": .bool(editing), "radius": 20, "memberCount": .int(max(count, 160)), "basicGroup": .bool(basic), "highlightAdmins": true, "isAdmin": true,
     "removing": [:], "background": "card", "text": "text", "secondary": "secondary", "border": "separator", "accent": "accent", "accountId": "1", "basicRole": "owner", "now": .int(now + minute * 60), "timeDifference": 0,
     "channelRights": ["manageRanks": true, "editRank": true, "banMembers": true, "isCreator": false, "addAdmins": true]]
}

static let group = { try Screen("peerinfo.groupmembers", state: ["source": "g"], sources: ["peers.memberList": members(200, 0)], size: CGSize(width: 440, height: 720)) }
static func links(_ index: Int) -> Value {
    func link(_ row: Int, _ revoked: Bool) -> Value {
        let joined: Int = row * 137 + (row == 1 ? index : 0)
        var link: [String: Value] = [:]
        link["url"] = .string("https://t.me/+\(revoked ? "Old" : "New")AbCdEf\(row)")
        link["title"] = row % 2 == 0 ? .string("Campaign \(row)") : .null
        link["permanent"] = false
        link["revoked"] = .bool(revoked)
        link["approval"] = .bool(row % 5 == 0)
        link["paid"] = false
        link["price"] = .null
        link["expires"] = row % 4 == 0 ? .int(now + 3_600 * (row + 1)) : .null
        link["start"] = .int(now - 90_000)
        link["limit"] = row % 3 == 0 ? 10_000 : .null
        link["joined"] = .int(joined)
        link["requested"] = .int(row % 5 == 0 ? 4 : 0)
        return .record(LoomRecord(link))
    }
    func named(_ id: Int, _ fields: [String: Value] = [:]) -> Value {
        let user: Value = ["firstName": person(id), "lastName": .null, "phone": .null, "anonymous": false]
        return .record(LoomRecord(fields.merging(["id": key(id), "avatar": .string("peer:\(id)"), "user": user]) { $1 }))
    }
    var data: [String: Value] = [:]
    data["ready"] = true
    data["isAdmin"] = false
    data["isChannel"] = false
    data["peer"] = ["id": "1", "title": "Weekend Trips", "avatar": "peer:1"]
    data["admin"] = .null
    data["totalCount"] = 30
    data["primary"] = link(40, false)
    data["publicURL"] = .null
    data["active"] = .list((0..<30).map { link($0, false) })
    data["revoked"] = .list((0..<30).map { link($0, true) })
    data["creators"] = .list((0..<5).map { named($0, ["count": .int($0 + 2)]) })
    data["joined"] = .list((0..<3).map { ["key": key($0)] })
    data["canLoadMore"] = false
    return .record(LoomRecord(data))
}
static let invites = { try Screen("invite.links", state: ["peerId": "1", "width": 420], sources: ["peers.inviteLinks": links(0)]) }
static func facts(_ index: Int, gift: Bool = false) -> Value {
    let layout: Value = ["height": 300, "pin": true, "photoTop": 20, "expanded": .null, "fills": ["tint": .null], "music": .null, "balance": .null, "inlinePills": false]
    let flags: Value = ["management": false, "profileLayout": true, "photo": 120, "topic": false, "canExpandAvatar": true, "canEditPhoto": false, "editing": false]
    let palette: Value = ["gradient": .null, "giftTitle": gift ? "Plush Pepe #1234" : .null]
    let model: Value = ["flags": flags, "avatar": ["forum": false, "stories": false, "editing": false], "decor": ["topicCover": false], "palette": palette, "tooltipFill": "#2f5f94", "story": false, "ringStory": .null,
                        "subscribe": ["online": .null], "editing": false, "decorFacts": .null]
    let unique: Value = gift ? ["center": "#5b9bd5", "edge": "#2f5f94", "ink": "#12345a", "glyph": "uniqueGiftGlyph:7"] : .null
    var facts: [String: Value] = [:]
    facts["layout"] = layout
    facts["onlinePeer"] = "7"
    facts["block"] = ["width": 420, "scale": 2, "top": 8, "bottom": 0, "left": 8, "right": 8, "legacy": false, "compact": false, "card": .null]
    facts["media"] = ["imageW": 640, "imageH": 640]
    facts["corners"] = ["position": "single", "plainList": false, "radius": .int(10 + index), "unique": unique, "patternSource": .null, "patternHosted": false, "expanded": false, "innerLeft": 14, "innerRight": 14, "move": false]
    facts["identity"] = ["pinHost": false, "innerTop": 12]
    facts["model"] = model
    facts["pills"] = .null
    facts["avatar"] = ["peer": "7", "topicIcon": .null, "title": "Weekend Trips", "expanded": false, "loading": false, "ringAnimated": false, "editable": ["uploading": false], "scroll": ["unique": .bool(gift), "emoji": false],
                       "photo": ["progress": .null, "upload": .null]]
    return .record(LoomRecord(facts))
}
static let page = try? parsed("peer.info.page.mock.json")
static func profileRows(_ scenario: String, _ index: Int) -> Value {
    let rows = (at(page ?? [:], "scenarios", scenario, "state")["rows"]?.asList ?? []).enumerated().map { place, row -> Value in
        var row = fields(row)
        if place == 0 { row["height"] = 300 }
        if place == 1, var card = Optional(fields(row["card"])), var lines = card["rows"]?.asList, !lines.isEmpty {
            var line = fields(lines[0])
            line["spans"] = .list([["text": .string("Weekly lab meetings and notes, part \(index)")]])
            lines[0] = record(line)
            card["rows"] = .list(lines)
            row["card"] = record(card)
        }
        return record(row)
    }
    return .list(rows)
}
static func rawHeader(_ index: Int) -> Value {
    let header = at(page ?? [:], "scenarios", "header-bot", "state", "header")
    var actions = fields(header["actions"])
    if index == 1, var buttons = actions["buttons"]?.asList, buttons.count > 1 {
        var mute = fields(buttons[1])
        mute["label"] = "Unmute"
        buttons[1] = record(mute)
        actions["buttons"] = .list(buttons)
    }
    return ["media": "peerinfo-row:1", "height": 300, "width": 420, "viewportH": 900, "scale": 2, "editing": false, "actions": record(actions),
            "layout": ["actionsWidth": 380, "top": 8, "bottom": 4, "profile": true, "actions": 208, "topicBottom": 16, "gap": 16, "actionHeight": 78, "tileFill": "card", "fills": ["tint": .null], "management": false]]
}
static func profile(_ scenario: String, sidebar: Bool = false, edits: [(String, String)] = []) -> () throws -> Screen {
    return {
        let sources: [String: Value] = sidebar ? ["peers.memberList": members(200, 0)] : [:]
        return try Screen("peer.info.page", state: sidebar ? ["memberKey": "g"] : [:], sources: sources, edits: edits, size: CGSize(width: 420, height: 900))
    }
}
static func shown(_ scenario: String, gift: Bool = false) -> [Step] {
    [.handle("headerFacts") { [facts($0, gift: gift)] }, .handle("updatePage") { [profileRows(scenario, $0), rawHeader($0), 420, 2] }, .put("navigationBackdrop") { _ in ["x": 0, "y": 0, "w": 420, "h": 83, "bar": 50] }]
}
static let user = profile("user"), team = profile("group"), side = profile("group", sidebar: true)

static let all: [Spec] = [
    update("profile-scroll-frame", .put("pageScroll") { [40, 47][$0] }, after: shown("group"), team),
    update("profile-gift-scroll-frame", .put("pageScroll") { [40, 47][$0] }, after: shown("group", gift: true), team),
    update("profile-group-page", .handle("updatePage") { [profileRows("group", $0), rawHeader($0), 420, 2] }, after: shown("group"), team),
    update("profile-user-page", .handle("updatePage") { [profileRows("user", $0), rawHeader($0), 420, 2] }, after: shown("user"), user),
    update("profile-facts", .handle("headerFacts") { [facts($0)] }, after: shown("group"), team),
    update("profile-gift-facts", .handle("headerFacts") { [facts($0, gift: true)] }, after: shown("group", gift: true), team),
    update("profile-member-status", .deliver("peers.memberList") { members(200, $0) }, after: shown("group"), side),
    open("profile-user", user),
    open("profile-members", side),
    open("invites-30", invites),
    update("invites-second", .deliver("time.now") { .int(now + $0) }, invites),
    update("invites-data", .deliver("peers.inviteLinks") { links($0) }, invites),
]
}

enum Money {
static func merged(_ old: Value?, _ new: Value) -> Value {
    guard let old, case .record = old, case .record = new else { return new }
    var all = fields(old)
    for (key, value) in fields(new) { all[key] = merged(all[key], value) }
    return .record(LoomRecord(all))
}

final class Host {
    var emits: [String: (Value) -> Void] = [:]
}

final class Screen {
    let document: Document
    let state: [String: Value]
    let size: CGSize
    let libraries: LoomLibraries
    let environment: Strings
    let ruler = Ruler()
    let host = Host()

    init(_ name: String, scenario: String = "", state extra: [String: Value] = [:], sources: [String: Value] = [:], respond: [String: ([Value]) -> Value] = [:], bare: Bool = false, rewrite: (String, String)? = nil) throws {
        let path = name + ".loom"
        var source = try text(path)
        if let (old, new) = rewrite {
            precondition(source.contains(old), old)
            source = source.replacing(old, with: new)
        }
        let url = file(path).standardizedFileURL.resolvingSymlinksInPath()
        let base = url.deletingLastPathComponent()
        let registry = try CountDriver.libraries()
        var mocked = bare ? [:] : try parsed(name + ".mock.json")
        if scenario != "" { mocked = fields(merged(.record(LoomRecord(mocked)), fields(mocked["scenarios"])[scenario] ?? .null)) }
        var answers = fields(mocked["libraries"]).compactMapValues { fields($0)["value"] }
        if answers["app.now"] == nil { answers["app.now"] = 1_790_000_000 }
        if answers["app.fullDate"] == nil { answers["app.fullDate"] = "Dec 15, 2025 at 12:00 PM" }
        for (key, value) in sources { answers[key] = value }
        let host = host
        for (name, answer) in answers {
            if registry.function(name, kind: .source) != nil {
                registry.implementSource(name) { arguments, _, emit in
                    host.emits[name] = emit
                    emit(answer)
                    return {}
                }
            } else if registry.function(name, kind: .pure) != nil {
                registry.implement(name) { _ in answer }
            }
        }
        for (name, body) in respond {
            guard registry.function(name, kind: .source) != nil else { continue }
            registry.implementSource(name) { arguments, _, emit in
                host.emits[name] = emit
                emit(body(arguments))
                return {}
            }
        }
        for action in ["ui.menu", "ui.toast", "ui.publish"] where registry.function(action, kind: .action) != nil { registry.implementAction(action) { _, _ in } }
        size = CGSize(width: extra["width"]?.asDouble ?? mocked["width"]?.asDouble ?? 420, height: extra["height"]?.asDouble ?? mocked["height"]?.asDouble ?? 640)
        libraries = registry
        environment = try Strings("en_US")
        let compiled = try LoomCompiler.compile(source, prelude: try LoomCompiler.PreparedPrelude(try preludeText()), libraries: registry,
                                            resources: LoomSVG.fileResolver(base: base), modules: LoomScreenBuild.moduleFiles(root: base), sourceID: url.path)
        var start = fields(mocked["state"]).merging(extra) { $1 }
        for source in compiled.sources where sources[compiled.functions[Int(source.function)]] != nil || respond[compiled.functions[Int(source.function)]] != nil {
            start[compiled.state[Int(source.slot)].name] = nil
        }
        document = compiled
        state = start
    }

    func open() -> LoomLayoutSession {
        let session = LoomLayoutSession(document: document, state: state, measurer: ruler, environment: environment, libraries: libraries, trust: .app, visibleRowsOnly: true)
        session.runtime.activateSources()
        _ = session.layout(in: size)
        if session.runAppearanceHandlers() { _ = session.layout(in: size) }
        return session
    }
}


static func open(_ name: String, _ make: @escaping () throws -> Screen) -> Workload {
    let title = "open-" + name
    return Workload(title, iterations: 3) {
        let screen = try make()
        for _ in 0..<3 { _ = screen.open() }
        return { _ in screen.open() }
    } digest: { scan($0.runtime, &$1) }
}

typealias Step = (Screen, LoomLayoutSession, Int) -> Void

static func act(_ name: String, warm: Int = 20, _ make: @escaping () throws -> Screen, _ step: @escaping Step) -> Workload {
    return Workload(name, iterations: 8) {
        let screen = try make()
        let session = screen.open()
        func run(_ index: Int) -> LoomLayoutSession {
            step(screen, session, index)
            _ = session.layout(in: screen.size)
            return session
        }
        for index in 0..<warm { _ = run(index) }
        return { run($0 + warm) }
    } digest: { scan($0.runtime, &$1) }
}

static func handle(_ name: String, _ inputs: [[Value]]) -> Step {
    { _, session, index in _ = session.runtime.handle(name, inputs[index % inputs.count]) }
}
static func emits(_ name: String, _ values: @autoclosure @escaping () -> [Value]) -> Step {
    var kept: [Value] = []
    return { screen, _, index in
        if kept.isEmpty { kept = values() }
        guard let emit = screen.host.emits[name] else { fatalError(name) }
        emit(kept[index % kept.count])
    }
}
static func sets(_ name: String, _ values: [Value]) -> Step {
    { _, session, index in session.runtime.set(name, values[index % values.count]) }
}
static func scrolls(_ step: CGFloat, bound: String? = nil) -> Step {
    var found: Element?
    return { screen, session, index in
        if found == nil {
            session.runtime.root.forEachDescendant { if $0.kind == .scroll, $0.maxScrollOffset > (found?.maxScrollOffset ?? 0) { found = $0 } }
        }
        guard let best = found else { fatalError("no list in \(screen.document.title)") }
        let end = best.maxScrollOffset
        let y = (CGFloat(index + 1) * step).truncatingRemainder(dividingBy: max(1, end))
        best.scrollOffset = CGPoint(x: 0, y: y)
        if let bound { session.runtime.set(bound, .double(Double(y))) }
    }
}
static func list(_ count: Int, _ make: (Int) -> Value) -> Value { .list((0..<count).map(make)) }
static let palette: Value = ["dark": false, "accent": "#0088ffff", "background": "#ffffffff", "text": "#000000ff"]
static func gift(_ index: Int, profile: Bool, market: Bool = false) -> Value {
    let unique = profile ? index % 3 != 0 : market
    var r: [String: Value] = [:]
    r["key"] = .string("k\(index)")
    r["id"] = .string("gift.\(index)")
    r["asset"] = .string("a\(index)")
    r["media"] = true
    r["palette"] = palette
    r["profile"] = .bool(profile)
    r["market"] = .bool(market)
    r["title"] = "Plush Pepe"
    r["number"] = unique ? .int(1000 + index * 37) : .null
    r["total"] = unique ? .null : 500_000
    r["stars"] = profile || market ? .null : .int(15 + index * 5)
    r["resellStars"] = market || (profile && index % 5 == 0) ? .int(1_200 + index * 77) : .null
    r["backdropKey"] = unique ? .string("b\(index % 30)") : .null
    r["collectibleOuter"] = unique ? .int(5_394_507 + index * 40_961) : .null
    r["glassTint"] = "#66779900"
    r["liquid"] = true
    r["scale"] = 2
    r["saved"] = true
    r["pinned"] = .bool(index < 6)
    r["sender"] = "Person"
    r["senderAvatar"] = "peer:1"
    r["soldOut"] = .bool(!profile && !market && index % 4 == 0)
    r["resale"] = .bool(!profile && !market && index % 4 == 0)
    r["minResale"] = 500
    r["isUnique"] = .bool(unique)
    r["collectionIds"] = []
    r["decimal"] = "."
    r["grouping"] = ","
    r["giftId"] = .int(index)
    r["traits"] = []
    r["now"] = 1_790_000_000
    r["unavailable"] = .bool(index % 4 == 0)
    return .record(LoomRecord(r))
}
static func inventory(_ count: Int, _ selected: Int = -1) -> Value {
    var r: [String: Value] = [:]
    r["ready"] = true
    r["loading"] = false
    r["ownProfile"] = true
    r["creator"] = false
    r["selectedCollection"] = .int(selected)
    r["count"] = 200
    r["collectionsLimit"] = 10
    r["allGiftCount"] = 200
    r["inProfile"] = false
    r["liquidGlass"] = true
    r["accentColor"] = ["red": 0, "green": 0.5, "blue": 1, "alpha": 1]
    r["collections"] = list(5) { ["id": .int($0), "title": .string("Album \($0)"), "hasIcon": false, "giftCount": 9] }
    r["gifts"] = list(count) { gift($0 + max(0, selected) * 7, profile: true) }
    return .record(LoomRecord(r))
}
static let inventoryPath = "StarsUI/Sources/StarsUI/Loom/stars.peer_gifts"
static let catalogue: Value = ["ready": true, "gifts": list(120) { gift($0, profile: false) }, "collectibles": list(30) { gift($0, profile: true) }, "products": [], "peerName": "Alice"]
static let mediaPath = "PeerMediaUI/Sources/PeerMediaUI/Loom/peermedia.list"
static func media(_ kind: String, _ count: Int) throws -> Value {
    var r = fields(fields(fields(fields(try parsed(mediaPath + ".mock.json")["scenarios"])["paging"])["state"])["data"])
    r["loading"] = false
    r["kind"] = .string(kind)
    r["rows"] = list(count) { index in
        var row: [String: Value] = [:]
        row["id"] = .string("m\(index)")
        row["kind"] = .string(kind)
        row["title"] = .string("Document \(index).pdf")
        row["performer"] = "Artist"
        row["author"] = "Alice"
        for name in ["fileProtected", "complete", "selected", "hasVideo"] { row[name] = false }
        row["canForward"] = true
        row["canDelete"] = true
        row["uploadFlags"] = 0
        row["progress"] = 0
        row["hasNext"] = .bool(index + 1 < count)
        row["position"] = .string(index == 0 ? "first" : index == count - 1 ? "last" : "inner")
        row["duration"] = .int(60 + index)
        row["postedAt"] = .int(1_790_000_000 - index * 40_000)
        row["bytes"] = .int(200_000 + index * 91_337)
        row["status"] = "remote"
        row["thumb"] = "icon.peerMediaDownloadFileStart"
        return .record(LoomRecord(row))
    }
    return .record(LoomRecord(r))
}
static func profileGift(_ index: Int) -> Value {
    let unique = index % 3 != 0
    var r: [String: Value] = [:]
    let key = "0_\(5_000_000 + index)"
    r["asset"] = .string(key); r["key"] = .string(key); r["id"] = .string("gift." + key); r["giftId"] = .string("\(5_170_145_012_310_081_000 + index)")
    r["decimal"] = "."; r["grouping"] = ","
    r["liquid"] = true; r["media"] = true; r["animated"] = true
    for name in ["payment", "market", "bare", "preview", "transfer"] { r[name] = false }
    r["profile"] = true; r["grid"] = true; r["scale"] = 2; r["now"] = 1_790_000_000
    r["title"] = unique ? "Plush Pepe" : .null
    r["saved"] = .bool(index % 11 != 0); r["pinned"] = .bool(index < 6)
    r["sender"] = "Alexandra Petrova"; r["senderAvatar"] = .string("peer:\(1_000_000 + index)")
    if unique {
        r["number"] = .int(1000 + index * 37)
        r["collectibleOuter"] = .int(5_394_507 + index * 40_961)
        r["backdropKey"] = .string("uniqueGiftBackdrop:\(index % 30)"); r["glassTint"] = "#667799d9"; r["tonOnly"] = false
        if index % 5 == 0 { r["resellStars"] = .int(1_200 + index * 77) }
    } else {
        r["emoji"] = "🎁"; r["upgrade"] = true; r["stars"] = .int(15 + index); r["auction"] = false; r["soldOut"] = false; r["premiumOnly"] = false
        if index % 2 == 0 { r["total"] = 500_000; r["resale"] = true; r["unavailable"] = false; r["minResale"] = 500 }
    }
    r["palette"] = ["dark": false, "accent": "#0088ffff", "background": "#ffffffff", "text": "#000000ff", "filter": ["saturation": 1, "tint": .null]]
    r["isUnique"] = .bool(unique); r["collectionIds"] = []; r["invisible"] = false
    return .record(LoomRecord(r))
}
static func profile(_ total: Int) -> Value {
    var data = fields(inventory(1))
    data["gifts"] = list(total) { profileGift($0) }
    data["count"] = .int(total)
    data["inProfile"] = true
    return .record(LoomRecord(data))
}
static func gifts(_ total: Int) -> () throws -> Screen {
    { try Screen(inventoryPath, state: ["data": profile(total), "width": 380, "height": 700], sources: ["gifts.inventory": profile(total)]) }
}
static let offers = { try Screen("StarsUI/Sources/StarsUI/Loom/stars.gifting", state: ["catalog": catalogue, "height": 700], sources: ["gifts.catalog": catalogue, "time.now": 1_790_000_000]) }
static func shared(_ kind: String) -> () throws -> Screen {
    { try Screen(mediaPath, scenario: "paging", state: ["width": 420, "height": 700], sources: ["media.shared": try media(kind, 100)]) }
}
static let all: [Workload] = [
    open("gifts-9", gifts(9)), open("gifts-30", gifts(30)), open("gifts-100", gifts(100)), act("gifts-scroll-100", gifts(100), scrolls(120)),
    
    open("files", shared("file")), open("music", shared("music")),
    open("voice", shared("voice")),
]
}

enum Fixed {
static func record(_ fields: [String: Value]) -> Value { .record(LoomRecord(fields)) }
static func list(_ count: Int, _ make: (Int) -> Value) -> Value { .list((0..<count).map(make)) }

static let latin = ["Olivia Bennett", "Marcus Reed", "Design Team", "Weekend Trips", "Anna Petrova", "Book Club", "Lisbon Friends", "Noah Fischer"]
static let cyrillic = ["Мария Соколова", "Иван Петров", "Рабочий чат", "Книжный клуб", "Анна Ким", "Соседи по дому", "Олег Смирнов", "Поездка в Казань"]
static func name(_ index: Int) -> String { (index % 3 == 0 ? cyrillic : latin)[index * 7 % 8] + " \(index * 37 % 1_000)" }
static func id(_ index: Int) -> String { String(5_000_000_000 + index * 7_919) }

struct Source {
    let compile: () throws -> Document

    init(_ path: String) throws {
        let source = try text(path), parts = try LoomCompiler.PreparedPrelude(try preludeText())
        let url = file(path).standardizedFileURL.resolvingSymlinksInPath()
        let base = url.deletingLastPathComponent()
        let registry = try CountDriver.libraries()
        compile = {
            try LoomCompiler.compile(source, prelude: parts, libraries: registry, resources: LoomSVG.fileResolver(base: base), modules: LoomScreenBuild.moduleFiles(root: base), sourceID: url.path)
        }
    }
}

static func names(_ document: Document, _ digest: inout Digest) {
    digest.add(document.title)
    for slot in document.state { digest.add(slot.name) }
    for handler in document.handlers { digest.add(handler.name) }
}

static func building(_ name: String, _ path: String) -> Workload {
    let title = "compile-" + name
    return Workload(title, iterations: 2) {
        let source = try Source(path)
        return { _ in try source.compile() }
    } digest: { names($0, &$1) }
}

static func reading(_ name: String, _ path: String) -> Workload {
    let title = "read-" + name
    return Workload(title, iterations: 4) {
        let bytes = try Source(path).compile().encoded()
        return { _ in try Document(data: bytes, limits: .bundled) }
    } digest: { names($0, &$1) }
}

struct Fixture {
    let compile: () throws -> Document
    let state: [String: Value]
    let size: CGSize
    let libraries: LoomLibraries
    let ruler = Ruler()

    init(_ path: String, mock: String, scenario: String? = nil) throws {
        let source = try text(path), parts = try LoomCompiler.PreparedPrelude(try preludeText())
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

static func compiling(_ name: String, _ make: @escaping () throws -> Fixture) -> Workload {
    let title = "compile-" + name
    return Workload(title, iterations: 2) {
        let fixture = try make()
        return { _ in (fixture, try fixture.compile()) }
    } digest: { scan($0.0.open($0.1).runtime, &$1) }
}

static func opening(_ name: String, _ make: @escaping () throws -> Fixture) -> Workload {
    let title = "open-" + name
    return Workload(title, iterations: 10) {
        let fixture = try make(), document = try fixture.compile()
        for _ in 0..<3 { _ = fixture.open(document) }
        return { _ -> LoomLayoutSession in fixture.open(document) }
    } digest: { scan($0.runtime, &$1) }
}

static func updating(_ name: String, _ make: @escaping () throws -> Fixture, _ change: @escaping (LoomRuntime, Int) -> Void) -> Workload {
    let title = "update-" + name
    return Workload(title, iterations: 20) {
        let fixture = try make(), session = fixture.open(try fixture.compile())
        for step in 0..<20 { change(session.runtime, step); _ = session.layout(in: fixture.size) }
        return { step -> LoomLayoutSession in
            change(session.runtime, step + 20)
            _ = session.layout(in: fixture.size)
            return session
        }
    } digest: { scan($0.runtime, &$1) }
}

static func again(_ value: Value) -> Value {
    switch value {
    case let .list(items): return .list(items.map(again))
    case let .record(record): return .record(LoomRecord(pairs: zip(record.keys, record.values).map { ($0, again($1)) }))
    default: return value
    }
}

static func republish(_ slot: String) -> (LoomRuntime, Int) -> Void {
    { runtime, _ in runtime.set(slot, again(runtime.value(of: slot)!)) }
}

static func with(_ value: Value, _ changes: [String: Value]) -> Value {
    guard case var .record(record) = value else { fatalError("not a record") }
    for (field, value) in changes { record[field] = value }
    return .record(record)
}

static func rowChange(_ rows: Int, _ change: @escaping (Value, Int) -> Value) -> (LoomRuntime, Int) -> Void {
    { runtime, step in
        let value = again(runtime.value(of: "rows")!)
        var items = fields(value)["rest"]!.asList!
        let window = min(items.count, 6)
        for offset in 0..<min(rows, window) { items[(step + offset) % window] = change(items[(step + offset) % window], step) }
        runtime.set("rows", with(value, ["rest": .list(items)]))
    }
}

static let settings = { try Fixture("fixtures/settings.root.loom", mock: "fixtures/settings.root.mock.json") }
static let chats = { try Fixture("fixtures/chatlist.list.loom", mock: "fixtures/chatlist.list.desktop.mock.json") }
static let history = { try Fixture("fixtures/chat.history.list.drawn.loom", mock: "fixtures/chat.history.list.drawn.mock.json") }
static let peer = { try Fixture("fixtures/peer.info.page.loom", mock: "fixtures/peer.info.page.mock.json", scenario: "user") }

static let typed = ["s", "sh", "shi", "ship", "ship ", "ship i", "ship it", "ship i", "ship"]

static func searching(_ step: Int) -> Value {
    func person(_ index: Int) -> Value {
        record(["id": .string(id(index)), "title": .string(name(index)), "username": .string("user\(index)"), "status": .string("last seen recently"), "isVerified": .bool(index % 7 == 0)])
    }
    let messages = list(20) { record(["id": .string("message.10.0.\($0 + step)"), "peerId": .string("10"), "version": .int($0 + step)]) }
    return record(["mode": .string("active"), "target": .string("common"), "query": .string(typed[step % typed.count]), "listType": .string(""), "publicPosts": .bool(false), "myMessages": .bool(false),
                   "messagesSource": .string("allChats"), "accountPeerId": .string("1"), "localPeers": list(12) { person($0 + step % 3) }, "remoteLocalPeers": list(3) { person($0 + 40) },
                   "remoteGlobalPeers": list(10) { person($0 + 60) }, "adPeers": .list([]), "messages": messages, "loading": .bool(false),
                   "visibility": record(["isPrivate": .bool(false), "hiddenIds": .list([])])])
}

static func bare(_ source: String) throws -> LoomLayoutSession {
    let session = LoomLayoutSession(document: try LoomCompiler.compile(source), state: [:], measurer: Ruler(), trust: .app, visibleRowsOnly: true)
    _ = session.layout(in: CGSize(width: 420, height: 720))
    return session
}

static func made(_ name: String, _ body: String, row: Bool = false) -> Workload {
    let title = "made-" + name
    return Workload(title, iterations: 20) {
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

static func madeOpen(_ name: String, _ body: String) -> Workload {
    let title = "made-open-" + name
    return Workload(title, iterations: 10) {
        let document = try LoomCompiler.compile("state n = 0\nstate data = [\"a\": 1, \"b\": 2]\nfunc label(k) {\n    let half = floor(k / 2)\n    return str(half) + \":\" + str(k - half)\n}\n" + body)
        return { _ -> LoomLayoutSession in
            let session = LoomLayoutSession(document: document, state: [:], measurer: Ruler(), trust: .app, visibleRowsOnly: true)
            _ = session.layout(in: CGSize(width: 420, height: 720))
            return session
        }
    } digest: { scan($0.runtime, &$1) }
}

static func madeCompile(_ name: String, _ source: String) -> Workload {
    let title = "compile-made-" + name
    return Workload(title, iterations: 2) { { _ in try LoomCompiler.compile(source) } } digest: { document, digest in
        let session = LoomLayoutSession(document: document, state: [:], measurer: Ruler(), trust: .app, visibleRowsOnly: true)
        _ = session.layout(in: CGSize(width: 420, height: 720))
        scan(session.runtime, &digest)
    }
}

static func own(_ name: String, _ scenario: String? = nil) -> () throws -> Fixture { { try Fixture(name + ".loom", mock: name + ".mock.json", scenario: scenario) } }

static let two = "component Two(d) { HStack { Text(str(d)) Text(str(d)) } }\n"
static let close = two + "func near(k) {\n    let half = floor(k / 2)\n    let rest = k - half\n    return str(half) + \":\" + str(rest) + \"/\" + str(k)\n}\n"
static let deep = (1...8).reduce("component Deep0(d) { HStack { Text(d.text) Text(str(d.sum)) } }\n") { $0 + "component Deep\($1)(d) { VStack { Text(d.text) Deep\($1 - 1)(d: [...d, \"sum\": label(d.sum)]) } }\n" }
static let wide = "component Wide(" + (0..<40).map { "p\($0)" }.joined(separator: ", ") + ") { VStack {\n" + (0..<40).map { "Text(str(p\($0)))\nText(p\($0) == nil ? \"\" : str(p\($0)))" }.joined(separator: "\n") + "\n} }\n"
static let branches = "component Leaf(d) { VStack { if d { Text(str(d)) } else { Text(\"none\") } } }\n" + (1...12).map { "component Level\($0)(d) { VStack { if n > \($0) { \($0 == 1 ? "Leaf" : "Level\($0 - 1)")(d: d) } else { \($0 == 1 ? "Leaf" : "Level\($0 - 1)")(d: label(n + \($0))) } } }\n" }.joined()

static let documents = [("settings", "fixtures/settings.root.loom"), ("chatlist", "fixtures/chatlist.list.loom"), ("history", "fixtures/chat.history.list.drawn.loom"), ("peer", "fixtures/peer.info.page.loom"),
                 ("profile-page", "peer.info.page.loom"), ("invites", "invite.links.loom"), ("gifts", "StarsUI/Sources/StarsUI/Loom/stars.peer_gifts.loom"), ("files", "PeerMediaUI/Sources/PeerMediaUI/Loom/peermedia.list.loom")]
static let all: [Workload] = documents.dropFirst(4).map { building($0.0, $0.1) } + documents.map { reading($0.0, $0.1) } + [
    compiling("settings", settings), compiling("chatlist", chats), compiling("history", history), compiling("peer", peer),
    opening("settings", settings), opening("chatlist", chats), opening("history", history), opening("peer", peer),
    updating("settings-republish", settings, republish("data")), updating("chatlist-republish", chats, republish("rows")),
    updating("history-republish", history, republish("rows")), updating("peer-republish", peer, republish("rows")),
    updating("chatlist-badge", chats, rowChange(1) { with($0, ["badge": .string("\($1)")]) }),
    updating("chatlist-all-dates", chats, rowChange(6) { with($0, ["date": .string("10:\($1)")]) }),
    updating("chatlist-select", chats) { runtime, step in runtime.set("selected", .string("chat-\(step % 5 + 1)")) },
    updating("search-typing", own("chatlist.search")) { $0.handle("applyRaw", [searching($1)]) },
    made("light", two + "VStack {\n" + String(repeating: "Two(d: label(n))\n", count: 60) + "}"),
    made("still", two + "VStack {\nText(str(n))\n" + String(repeating: "Two(d: label(3 + data.b))\n", count: 60) + "}"),
    made("record", "component Row(d) { HStack { Text(d.text) Text(str(d.sum)) Text(str(d.c)) } }\nVStack {\n" + String(repeating: "Row(d: parts(data))\n", count: 60) + "}"),
    made("one-field", "component Row(d) { HStack { Text(str(d.c)) Text(str(d.d)) } }\nVStack {\n" + String(repeating: "Row(d: parts(data))\n", count: 60) + "}"),
    made("close", close + "VStack {\n" + String(repeating: "Two(d: near(n))\n", count: 60) + "}"),
    made("hidden", "component Pick(d) { HStack { if n < 0 { Text(str(d)) } else { Text(\"-\") } if n < 0 { Text(str(d)) } } }\nVStack {\n" + String(repeating: "Pick(d: label(n))\n", count: 60) + "}"),
    made("rows", two + "VStack { for i in range(100) { Two(d: label(n + i)) } }"),
    made("deep", deep + "VStack {\n" + String(repeating: "Deep8(d: parts(data))\n", count: 6) + "}"),
    madeOpen("light", two + "VStack {\n" + String(repeating: "Two(d: label(n))\n", count: 60) + "}"),
    madeOpen("rows", two + "VStack { for i in range(100) { Two(d: label(n + i)) } }"),
    madeCompile("deep", "state data = [\"text\": \"a\", \"sum\": 2]\nstate n = 1\nfunc label(k) {\n    let t = str(k)\n    return t + t\n}\nfunc parts(d) {\n    let t = d.sum\n    return [...d, \"sum\": t]\n}\n" + deep + "VStack {\n" + String(repeating: "Deep8(d: parts(data))\n", count: 20) + "}"),
    madeCompile("wide", "state n = 1\nfunc label(k) {\n    let t = str(k)\n    return t + t\n}\n" + wide + "VStack {\n" + (0..<8).map { group in "Wide(" + (0..<40).map { "p\($0): label(n + \(group * 40 + $0))" }.joined(separator: ", ") + ")\n" }.joined() + "}"),
    madeCompile("branches", "state n = 1\nfunc label(k) {\n    let t = str(k)\n    return t + t\n}\n" + branches + "Level8(d: label(n))"),
    madeCompile("error-free", "state n = 1\n" + two + "VStack {\n" + String(repeating: "Two(d: n)\n", count: 400) + "}"),
    madeCompile("locals-limit", "state n = 1\nfunc label(k) {\n    let t = str(k)\n    return t + t\n}\ncomponent Row(d) { VStack { Text(str(d)) Text(str(d))\n" + (0..<255).map { "let v\($0) = n + \($0)" }.joined(separator: "\n") + "\nText(str(v254)) } }\nRow(d: label(n))"),
]
}

setenv("TZ", "Europe/Moscow", 1)
guard try swapIsSeen() else { fatalError("the digest misses a swapped handler or a changed text") }
try count(People.all.map(\.workload) + Money.all + Fixed.all)
