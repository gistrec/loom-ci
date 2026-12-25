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

func scan(_ element: Element, _ digest: inout Digest, nodes: Bool = true) {
    if nodes { digest.add(Int(element.node)) }
    digest.add(Double(element.frame.minX)); digest.add(Double(element.frame.minY))
    digest.add(Double(element.frame.width)); digest.add(Double(element.frame.height))
    let style = element.style
    digest.add(style.text); digest.add(style.id)
    digest.add(Double(style.opacity)); digest.add(Double(style.offsetX)); digest.add(Double(style.offsetY)); digest.add(Double(style.scale)); digest.add(Double(style.cornerRadius))
    digest.add(style.hidden); digest.add(style.disabled); digest.add(style.value); digest.add(style.image)
    digest.add(String(describing: style.background)); digest.add(String(describing: style.foreground))
    digest.add(element.children.count)
    for child in element.children { scan(child, &digest, nodes: nodes) }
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

enum Shared {
    nonisolated(unsafe) static let world = World()
    nonisolated(unsafe) static let registry = try! libraries()
    nonisolated(unsafe) static let prelude = try! LoomCompiler.PreparedPrelude(preludeText())
    nonisolated(unsafe) static let names = ["Olivia Bennett", "Marcus Reed", "Мария Соколова", "Weekend Trips", "Анна Ким", "Book Club", "Иван Петров", "Noah Fischer", "Lisbon Friends", "Рабочий чат"]
    nonisolated(unsafe) static let cases = LoomJSON.decodeUTF8(try! Data(contentsOf: file("cases.json")), maxBytes: 20_000_000, maxNodes: 2_000_000, maxDepth: 48)!.asList!
    nonisolated(unsafe) static let missing = Set(registry.unimplemented)
}

let now = 1_800_000_000
let given = ["Anna", "Борис", "Carla", "Дмитрий", "Elena", "Фёдор", "Greta", "Henry", "Ирина", "Jonas", "Ксения", "Liam"]
let family = ["Smith", "Иванов", "Garcia", "Петрова", "Müller", "Novak", "Сидоров", "Brown", "Rossi", "Кузнецова", "Lee"]
func person(_ index: Int) -> Value { .string(given[index % given.count] + " " + family[index % family.count]) }
func key(_ index: Int) -> Value { .string(String(100_000 + index * 7_919 % 100_003)) }
func away(_ row: Int, _ online: Bool) -> Value {
    let past: Int = now - 700 - row * 3_571
    return .int(online ? now + 300 : past)
}

func at(_ value: [String: Value], _ path: String...) -> [String: Value] { path.reduce(value) { fields($0[$1]) } }
func record(_ values: [String: Value]) -> Value { .record(LoomRecord(values)) }

func book(_ index: Int, minute: Int = 0) -> Value {
    ["ready": true, "now": .int(now + minute * 60), "timeDifference": 0, "items": .list((0..<300).map { row -> Value in
        let online = row % 30 == 0 || (row == 11 && index == 1)
        let status: Value = row % 5 == 3 ? "recently" : row % 5 == 4 ? "lastWeek" : online ? "online" : "offline"
        let presence: Value = ["status": status, "at": row % 5 < 3 ? away(row, online) : .int(now - 90_000)]
        return ["id": key(row), "title": person(row), "avatar": .string("peer:\(row)"), "hasVerificationIcon": false, "hasEmojiStatus": .bool(row % 9 == 0), "presence": presence, "scam": false, "verified": .bool(row % 50 == 0), "fake": false, "premium": .bool(row % 4 == 0), "isSelf": false, "deleted": false]
    })]
}

let accounts: Value = list(3) { ["id": .string("\($0 + 1)"), "user": ["firstName": .string(Shared.names[$0]), "lastName": "", "phone": "15550100"], "avatar": .string("peer:\($0)"), "unread": .int(12 * $0), "premium": .bool($0 == 0), "title": .string(Shared.names[$0])] }
let root: Value = ["ready": true, "g": 1, "premiumBlocked": false, "header": ["user": ["firstName": "Anna", "lastName": "Mills", "phone": "442079460000", "username": "anna"], "username": "anna", "avatar": "avatar", "video": "", "markWidth": 0],
                   "accounts": accounts, "currentAccount": ["id": "1"], "addAccountCount": 1, "language": "English", "sessions": 7, "filters": true, "proxy": ["servers": 3, "enabled": true, "status": "online"], "isPremium": true,
                   "stars": ["units": 1250, "nanos": 0], "nanotons": 0, "hasPassport": true, "unread": 3, "decimalSeparator": ".", "groupingSeparator": ","]

func facts(_ index: Int, gift: Bool = false) -> Value {
    ["block": ["width": 420, "height": 300, "scale": 2, "top": 8, "bottom": 0, "left": 8, "right": 8, "legacy": false, "compact": false, "card": .null],
     "media": ["scale": 2, "profile": true, "photoTop": 20, "size": 120, "imageW": 640, "imageH": 640, "dimension": 120, "expanded": .null, "story": true],
     "corners": ["compact": false, "topLeading": true, "topTrailing": true, "bottomLeading": false, "bottomTrailing": false, "radius": .int(10 + index), "unique": .null, "patternSource": .null, "patternHosted": false, "expanded": false, "border": true, "innerLeft": 14, "innerRight": 14, "move": false],
     "identity": ["canPin": true, "pinHost": false, "topic": false, "editing": false, "innerTop": 12], "topicColors": .null,
     "avatar": ["peer": "7", "dimension": 120, "forum": false, "expanded": false, "editing": false, "editable": ["canEdit": false, "uploading": false, "forum": false, "dimension": 120], "photo": ["size": 120, "progress": .null, "upload": .null],
                "scroll": ["height": 300, "unique": .bool(gift), "emoji": false, "expanded": false]]]
}
let page = try? parsed("PeerInfoUI/Loom/peer.info.page.mock.json")
func profileRows(_ scenario: String, _ index: Int) -> Value {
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
func rawHeader(_ index: Int) -> Value {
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

struct Doc {
    let id: String
    let folder: String
    let file: String
    var scenario = ""
    var size = CGSize(width: 420, height: 720)
    var state: [String: Value] = [:]
    var answers: [String: Value] = [:]
    var steps: [Step] = []
}

enum Step {
    case handle(String, [Value])
    case set([String: Value])
    case layout

    init(_ value: Value) {
        let record = fields(value)
        if record["layout"] != nil { self = .layout; return }
        if let name = record["handle"]?.asString { self = .handle(name, record["args"]?.asList ?? []) } else { self = .set(fields(record["set"])) }
    }
}

final class Feed {
    var position = 0
    var slots: [String] = []
    var values: [String: Value] = [:]
    var byFunction: [String: String] = [:]

    func answer(_ function: String) -> Value? {
        defer { position += 1 }
        let slot = position < slots.count ? slots[position] : byFunction[function] ?? ""
        return values[slot]
    }
}

final class Ready {
    let doc: Doc
    let data: Data
    let state: [String: Value]
    let libraries: LoomLibraries
    let feed = Feed()
    let ruler = Ruler()

    init(_ doc: Doc) throws {
        self.doc = doc
        let path = "\(doc.folder)/Loom/\(doc.file)"
        let mocked = FileManager.default.fileExists(atPath: file(path + ".mock.json").path) ? try parsed(path + ".mock.json") : [:]
        let scenario = doc.scenario.isEmpty ? [:] : fields(fields(mocked["scenarios"])[doc.scenario])
        var state = fields(mocked["state"]).merging(fields(scenario["state"])) { $1 }.merging(doc.state) { $1 }.filter { $0.value != .null }
        let own = LoomLibraries.standard.merged(with: Shared.registry)
        for library in Shared.registry.libraries.values {
            for function in library.functions {
                switch function.kind {
                case .source: break
                case .pure: if own.unimplementedPure(function.name) { own.implement(function.name) { _ in .null } }
                case .action where LoomLibraries.standard.function(function.name, kind: .action) == nil: own.implementAction(function.name) { _, _ in }
                case .async where LoomLibraries.standard.function(function.name, kind: .async) == nil: own.implementAsync(function.name) { _, _ in }
                default: break
                }
            }
        }
        own.implement("app.localizedOrder") { values in
            let names = (values.first?.asList ?? []).map { $0.asString ?? "" }
            return .list(names.indices.sorted { names[$0] < names[$1] }.map { .int($0) })
        }
        for (name, value) in fields(mocked["libraries"]).merging(fields(scenario["libraries"])) { $1 } {
            if let answer = fields(value)["value"], own.function(name, kind: .pure) != nil { own.implement(name) { _ in answer } }
        }
        for (name, answer) in doc.answers where own.function(name, kind: .pure) != nil { own.implement(name) { _ in answer } }

        let cache = file("compiled/\(doc.id).bin")
        if let data = try? Data(contentsOf: cache) { self.data = data } else {
            try? FileManager.default.createDirectory(at: file("compiled"), withIntermediateDirectories: true)
            let url = file(path + ".loom").standardizedFileURL.resolvingSymlinksInPath()
            let base = url.deletingLastPathComponent()
            data = try LoomCompiler.compile(try text(path + ".loom"), prelude: Shared.prelude, libraries: own, resources: LoomSVG.fileResolver(base: base),
                                            modules: LoomScreenBuild.moduleFiles(root: base), sourceID: url.path).encoded()
            try data.write(to: cache)
        }
        // Reading the slots here warms nothing that a later reading of the bytes could reuse, except the runtime itself.
        let plan = try JSONSerialization.jsonObject(with: Self.plan(doc, data)) as! [[String]]
        for (slot, function) in plan.map({ ($0[0], $0[1]) }) {
            feed.slots.append(slot)
            if feed.byFunction[function] == nil { feed.byFunction[function] = slot }
            let steady: [String: Value] = ["time.now": 1_800_000_000, "time.tick": 0, "motion.reduced": false, "account.isPremium": false,
                                           "theme.components": .list([.list([0.1, 0.1, 0.1, 1]), .list([0.2, 0.7, 0.3, 1]), .list([0.9, 0.2, 0.2, 1])])]
            if let value = doc.answers[function] ?? state[slot] ?? steady[function] { feed.values[slot] = value }
            state[slot] = nil
            let feed = feed
            own.implementSource(function) { _, _, emit in
                if let value = feed.answer(function) { emit(value) }
                return {}
            }
        }
        self.state = state
        libraries = own
    }

    /// The slots and functions of the sources in the order of the document, written once so that the first opening stays the first reading.
    static func plan(_ doc: Doc, _ data: Data) throws -> Data {
        let path = file("compiled/\(doc.id).json")
        if let known = try? Data(contentsOf: path) { return known }
        let document = try Document(data: data, limits: .bundled)
        let plan = document.sources.map { [document.state[Int($0.slot)].name, document.functions[Int($0.function)]] }
        let result = try JSONSerialization.data(withJSONObject: plan)
        try result.write(to: path)
        return result
    }

    func document() throws -> Document { try Document(data: data, limits: .bundled) }

    func open(_ document: Document, state given: [String: Value]? = nil, steps: Bool = true) -> LoomLayoutSession {
        feed.position = 0
        let session = make(document, given ?? state)
        start(session)
        if steps { for step in doc.steps { perform(step, session) } }
        lay(session)
        if steps, session.runtime.handle("appear", []) { lay(session) }
        if session.runAppearanceHandlers() { lay(session) }
        return session
    }

    @inline(never) func make(_ document: Document, _ state: [String: Value]) -> LoomLayoutSession {
        LoomLayoutSession(document: document, state: state, measurer: ruler, environment: Shared.world, libraries: libraries, trust: .app, visibleRowsOnly: true)
    }
    @inline(never) func start(_ session: LoomLayoutSession) { session.runtime.activateSources() }
    @inline(never) func perform(_ step: Step, _ session: LoomLayoutSession) {
        switch step {
        case let .handle(name, arguments): session.runtime.handle(name, arguments)
        case let .set(values): for (name, value) in values.sorted(by: { $0.key < $1.key }) { session.runtime.set(name, value) }
        case .layout: lay(session)
        }
    }
    @inline(never) func lay(_ session: LoomLayoutSession) { _ = session.layout(in: doc.size) }

    /// The state after opening, as if the data had been there from the start.

}

extension LoomLibraries {
    func unimplementedPure(_ name: String) -> Bool { Shared.missing.contains(name) }
}

func cased(_ id: String, _ folder: String) -> Doc {
    let record = Shared.cases.map { fields($0) }.first { $0["name"]?.asString == id }!
    let answers = fields(record["libraries"]).mapValues { value -> Value in fields(value)["value"] ?? value }
    return Doc(id: id, folder: folder, file: String(record["document"]!.asString!.split(separator: "/").last!),
               size: CGSize(width: record["width"]!.asDouble!, height: record["height"]!.asDouble!), state: fields(record["state"]), answers: answers,
               steps: (record["steps"]?.asList ?? []).map(Step.init))
}

func emojiWindow() throws -> Value {
    let base = fields(fields(fields(fields(try parsed("EntertainmentUI/Loom/entertainment.emojies.mock.json")["scenarios"])["emoji"])["state"])["data"])
    var data = base
    let ranges: [(String, ClosedRange<UInt32>)] = [("smile", 0x1F600...0x1F64F), ("animals", 0x1F400...0x1F43F), ("food", 0x1F32D...0x1F37F), ("sport", 0x1F3A0...0x1F3FA), ("travel", 0x1F680...0x1F6C5), ("objects", 0x1F4A0...0x1F53D), ("symbols", 0x1F300...0x1F320), ("people", 0x1F440...0x1F4A9)]
    data["categories"] = .list(ranges.map { id, range -> Value in ["id": .string(id), "title": .string(id.capitalized), "identifiers": .list(range.map { .string(String(Unicode.Scalar($0)!)) })] })
    if let pack = data["packs"]?.asList?.first {
        data["packs"] = .list((0..<10).map { index -> Value in
            var fresh = fields(pack)
            fresh["id"] = .string("pack\(index)")
            fresh["title"] = .string("Pack \(index)")
            fresh["cover"] = .string("pack:\(index)")
            fresh["count"] = 40
            fresh["items"] = .list((0..<40).map { ["id": .string("\(index)_\($0)"), "media": .string("emoji:\(index * 100 + $0)")] })
            return record(fresh)
        })
    }
    return record(data)
}

func all() throws -> [Doc] {
    let phone = CGSize(width: 420, height: 720)
    var share = try parsed("FeatureScreensUI/Loom/share.modal.mock.json")
    let items = fields(share["state"])["items"] ?? .null
    share = [:]
    let header = [Step.handle("headerFacts", [facts(0)]), .handle("updatePage", [profileRows("user", 0), rawHeader(0), 420, 2]), .set(["navigationBackdrop": ["x": 0, "y": 0, "w": 420, "h": 83, "bar": 50]])]
    return [
        cased("chatlist", "ChatListUI"), cased("history", "ChatUI"), cased("chat-screen", "ChatUI"), cased("message-menu", "ChatUI"), cased("search", "ChatListUI"), cased("reactions", "ChatCompactRows"),
        Doc(id: "profile", folder: "PeerInfoUI", file: "peer.info.page", size: CGSize(width: 420, height: 900), steps: header),
        Doc(id: "settings", folder: "SettingsUI", file: "settings.root", size: phone, state: ["data": root]),
        Doc(id: "contacts", folder: "ChatListUI", file: "contacts.list", size: CGSize(width: 320, height: 720), state: ["visible": true, "directory": book(0), "location": ["peer": "2", "thread": false], "data": .null]),
        Doc(id: "share", folder: "FeatureScreensUI", file: "share.modal", size: CGSize(width: 360, height: 600), state: ["items": grown(items, ["rows"], 200), "ready": false]),
        Doc(id: "emoji", folder: "EntertainmentUI", file: "entertainment.emojies", scenario: "emoji", size: CGSize(width: 350, height: 520), state: ["data": try emojiWindow(), "activeTab": "segments", "ready": true]),
        Doc(id: "gifs", folder: "EntertainmentUI", file: "entertainment.gifs", scenario: "recent", size: CGSize(width: 350, height: 520)),
        Doc(id: "sticker-set", folder: "EntertainmentUI", file: "stickers.set", size: CGSize(width: 350, height: 500)),
        Doc(id: "notifications", folder: "SettingsUI", file: "settings.notifications", size: phone),
        Doc(id: "gallery", folder: "GalleryUI", file: "gallery.controls", size: CGSize(width: 960, height: 150)),
    ]
}

/// Opens a document and then goes on with the steps of other cases, each followed by a layout.
final class Flow {
    let parts: [(ready: Ready, document: Document)]
    let more: [String: [Step]]
    var usual: String { more.keys.contains("chat-in-use") ? "chat-in-use" : "search-letters" }

    init(_ ids: [(String, String)], more: [(String, String)] = []) throws {
        parts = try ids.map { let ready = try Ready(cased($0.0, $0.1)); return (ready, try ready.document()) }
        self.more = Dictionary(uniqueKeysWithValues: more.map { ($0.0, cased($0.0, $0.1).steps) })
    }

    func run(_ steps: [String]) -> [LoomLayoutSession] {
        let sessions = parts.map { $0.ready.open($0.document) }
        for name in steps {
            for step in more[name]! { parts[0].ready.perform(step, sessions[0]) }
            parts[0].ready.lay(sessions[0])
        }
        return sessions
    }

    static func add(_ sessions: [LoomLayoutSession], _ digest: inout Digest) {
        for session in sessions {
            scan(session.runtime.root, &digest)
            for slot in session.runtime.document.state { digest.add(String(describing: session.runtime.value(of: slot.name) ?? .null)) }
        }
    }
}

func flow(_ steps: [String], used: Int = 0, first: Bool = false, _ make: @escaping () throws -> Flow) -> () throws -> (Int) throws -> [LoomLayoutSession] {
    return {
        let flow = try make()
        for _ in 0..<2 { _ = flow.run([String](repeating: flow.usual, count: used)) }
        for _ in 0..<3 { _ = flow.run(steps) }
        return { _ in
            if first { LoomDocumentCache.purge() }
            return flow.run(steps)
        }
    }
}

func again(_ doc: Doc) -> () throws -> (Int) throws -> LoomLayoutSession {
    return {
        let ready = try Ready(doc)
        let document = try ready.document()
        for _ in 0..<2 { _ = ready.open(document) }
        return { _ in ready.open(document) }
    }
}

func look(_ session: LoomLayoutSession, _ digest: inout Digest) { scan(session.runtime.root, &digest) }

/// `hash` runs come after all counting: keep the profiles of the base for a closer look.
func keepProfiles() {
    let folder = file("..").path, out = file("../../out").path
    for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasPrefix("callgrind.") && !name.hasSuffix(".0") && !FileManager.default.fileExists(atPath: out + "/" + name) {
        try? FileManager.default.copyItem(atPath: folder + "/" + name, toPath: out + "/" + name)
    }
}

func note(_ text: String) {
    let path = "../../out/notes-\(getpid()).tsv"
    if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
    guard let handle = FileHandle(forWritingAtPath: path) else { return }
    handle.seekToEndOfFile()
    handle.write(Data((text + "\n").utf8))
    try? handle.close()
}

func describe(_ doc: Doc) throws {
    let ready = try Ready(doc)
    let document = try ready.document()
    func size(_ root: Element) -> (Int, UInt64) {
        var count = 0, digest = Digest()
        root.forEachDescendant { _ in count += 1 }
        scan(root, &digest, nodes: false)
        return (count, digest.state)
    }
    let made = ready.make(document, ready.state)
    let fresh = size(made.runtime.root)
    let opened = ready.open(document)
    let whole = size(opened.runtime.root)
    var visible = 0
    let screen = CGRect(origin: .zero, size: doc.size)
    func walk(_ element: Element, _ origin: CGPoint) {
        for child in element.children {
            let frame = child.frame.offsetBy(dx: origin.x, dy: origin.y)
            if frame.intersects(screen) || frame.isEmpty { visible += 1 }
            walk(child, CGPoint(x: frame.minX - child.scrollOffset.x, y: frame.minY - child.scrollOffset.y))
        }
    }
    walk(opened.runtime.root, .zero)
    note([doc.id, "nodes \(document.nodes.count)", "exprs \(document.exprs.count)", "bytes \(ready.data.count)", "built first \(fresh.0)", "after opening \(whole.0)", "touching the window \(visible)",
          "look \(String(whole.1, radix: 16))", "exceeded \(opened.runtime.exceeded ?? "no")",
          "sources \(ready.feed.slots.map { $0 + (ready.feed.values[$0] == nil ? "-" : "+") }.joined(separator: " "))"].joined(separator: "\t"))
}

setenv("TZ", "Europe/Moscow", 1)
let docs = try all()
if CommandLine.arguments.count == 2, !FileManager.default.fileExists(atPath: file("compiled/ready").path) {
    for doc in docs { do { try describe(doc) } catch { note("\(doc.id)\tFAILED \(error)") } }
    FileManager.default.createFile(atPath: file("compiled/ready").path, contents: nil)
}
if CommandLine.arguments.count == 2 {
    LoomDocumentCache.purge()
    var kept: [Document] = []
    for doc in docs {
        let ready = try Ready(doc), document = try ready.document()
        kept.append(document)
        for _ in 0..<3 { _ = ready.open(document) }
        let stats = LoomDocumentCache.statistics
        note("cache after \(doc.id)\tdocuments \(stats.documents)\tkernels \(stats.kernels)\tbytes \(stats.bytes)\tevictions \(stats.evictions)\tkept \(kept.count)")
    }
    LoomDocumentCache.purge()
}
if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "hash" { keepProfiles() }

let chat = { try Flow([("chat-screen", "ChatUI"), ("history", "ChatUI")], more: [("chat-letter", "ChatUI"), ("chat-later-letter", "ChatUI"), ("chat-in-use", "ChatUI")]) }
let find = { try Flow([("search", "ChatListUI")], more: [("search-letters", "ChatListUI"), ("search-rows", "ChatListUI")]) }

let doc = Dictionary(uniqueKeysWithValues: docs.map { ($0.id, $0) })

try count([
    Workload("again-chatlist", iterations: 4, again(doc["chatlist"]!), digest: look),
    Workload("again-history", iterations: 4, again(doc["history"]!), digest: look),
    Workload("again-chat-screen", iterations: 4, again(doc["chat-screen"]!), digest: look),
    Workload("again-message-menu", iterations: 4, again(doc["message-menu"]!), digest: look),
    Workload("again-search", iterations: 4, again(doc["search"]!), digest: look),
    Workload("again-reactions", iterations: 4, again(doc["reactions"]!), digest: look),
    Workload("again-profile", iterations: 4, again(doc["profile"]!), digest: look),
    Workload("again-settings", iterations: 4, again(doc["settings"]!), digest: look),
    Workload("again-contacts", iterations: 4, again(doc["contacts"]!), digest: look),
    Workload("again-share", iterations: 4, again(doc["share"]!), digest: look),
    Workload("again-emoji", iterations: 4, again(doc["emoji"]!), digest: look),
    Workload("again-gifs", iterations: 4, again(doc["gifs"]!), digest: look),
    Workload("again-sticker-set", iterations: 4, again(doc["sticker-set"]!), digest: look),
    Workload("again-notifications", iterations: 4, again(doc["notifications"]!), digest: look),
    Workload("again-gallery", iterations: 4, again(doc["gallery"]!), digest: look),
    Workload("chat-open", iterations: 4, flow([], chat), digest: Flow.add),
    Workload("chat-open-and-letter", iterations: 4, flow(["chat-letter"], chat), digest: Flow.add),
    Workload("chat-open-and-ten-letters", iterations: 4, flow(["chat-letter"] + [String](repeating: "chat-later-letter", count: 9), chat), digest: Flow.add),
    Workload("chat-open-in-an-empty-cache", iterations: 4, flow([], first: true, chat), digest: Flow.add),
    Workload("chat-open-after-use", iterations: 4, flow([], used: 30, chat), digest: Flow.add),
    Workload("chat-open-and-letter-after-use", iterations: 4, flow(["chat-letter"], used: 30, chat), digest: Flow.add),
    Workload("chat-open-and-ten-letters-after-use", iterations: 4, flow(["chat-letter"] + [String](repeating: "chat-later-letter", count: 9), used: 30, chat), digest: Flow.add),
    Workload("search-open", iterations: 4, flow([], find), digest: Flow.add),
    Workload("search-open-and-rows", iterations: 4, flow(["search-rows"], find), digest: Flow.add),
])
