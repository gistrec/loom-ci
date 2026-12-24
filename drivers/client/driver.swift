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

/// What `ClientChats.row` reads from one entry of the chat list.
struct Chat: Equatable {
    let id: Int64
    let title: String
    var unread: Int
    let isMuted: Bool
    let isGroup: Bool
    let isPinned: Bool
    var timestamp: Int32
    let author: String
    let isOutgoing: Bool
    var text: String
}

/// `ClientLabels.brief` and its formatters.
final class Labels {
    private let time = DateFormatter()
    private let weekday = DateFormatter()
    private let short = DateFormatter()

    init() {
        for (formatter, format) in [(time, "HH:mm"), (weekday, "EEE"), (short, "d.MM.yy")] {
            formatter.locale = Locale(identifier: "en_US")
            formatter.dateFormat = format
        }
    }

    func brief(_ timestamp: Int32) -> String {
        let at = Date(timeIntervalSince1970: Double(timestamp)), calendar = Calendar.current
        if calendar.isDateInToday(at) { return time.string(from: at) }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: at), to: calendar.startOfDay(for: Date())).day ?? 0
        return (days < 7 ? weekday : short).string(from: at)
    }
}

/// `ClientChats.fill`, `row` and `linked` of tools/portable-client. Reading the engine's peers, media and service messages is left out.
final class Rows {
    let labels = Labels()
    var typing: [Int64: String] = [:]
    private var kept: [Int64: (chat: Chat, typing: String, next: Int64?, value: Value)] = [:]

    func line(_ chat: Chat) -> [String: Value] {
        let sender = !chat.isGroup ? "" : chat.isOutgoing ? "You" : chat.author
        var line: [String: Value] = ["date": .string(labels.brief(chat.timestamp)), "senderName": .string(sender), "senderAvatar": "", "failed": .bool(false),
                                     "text": [["text": .string(chat.text.replacingOccurrences(of: "\n", with: " "))]]]
        if chat.isOutgoing { line["sending"] = .bool(false) }
        return line
    }

    func row(_ chat: Chat) -> [String: Value] {
        let badge = chat.unread > 0 ? String(chat.unread) : "", typing = typing[chat.id] ?? ""
        let fields: [String: Value] = [
            "id": .string("chat-\(chat.id)"), "kind": "chat", "peerId": .string(String(chat.id)), "avatar": .string("peer:\(chat.id)"), "title": .string(chat.title), "titleColor": "text",
            "typing": .string(typing), "badge": .string(badge), "label": .string(chat.title), "tags": [], "timer": "", "topic": .string(""), "topicIcon": "", "inset": 70, "canMove": false, "forum": .bool(false),
            "pinned": .bool(chat.isPinned), "muted": .bool(chat.isMuted), "failed": .bool(false), "online": .bool(false),
            "peerStatus": .null,
        ]
        var row = line(chat).merging(fields) { $1 }
        if row["sending"] != nil { row["outgoingRead"] = .bool(true) }
        return row
    }

    func linked(_ rows: [[String: Value]]) -> Value {
        .list(rows.indices.map { index in
            var row = rows[index]
            if index + 1 < rows.count { row["next"] = rows[index + 1]["id"] }
            return .record(LoomRecord(row))
        })
    }

    func all(_ chats: [Chat]) -> Value {
        var pinned: [[String: Value]] = [], rest: [[String: Value]] = []
        for chat in chats { if chat.isPinned { pinned.append(row(chat)) } else { rest.append(row(chat)) } }
        return ["head": [], "pinned": linked(pinned), "rest": linked(rest)]
    }

    /// The best that a fix in the client can reach: a row is made again only when something it shows has changed.
    func changed(_ chats: [Chat]) -> Value {
        func list(_ chats: ArraySlice<Chat>) -> Value {
            .list(chats.indices.map { index in
                let chat = chats[index], typing = typing[chat.id] ?? "", next = index + 1 < chats.endIndex ? chats[index + 1].id : nil
                if let old = kept[chat.id], old.next == next, old.typing == typing, old.chat == chat { return old.value }
                var row = row(chat)
                if let next { row["next"] = .string("chat-\(next)") }
                let value = Value.record(LoomRecord(row))
                kept[chat.id] = (chat, typing, next, value)
                return value
            })
        }
        let cut = chats.firstIndex { !$0.isPinned } ?? chats.count
        return ["head": [], "pinned": list(chats[..<cut]), "rest": list(chats[cut...])]
    }
}

func sample(_ count: Int) -> [Chat] {
    let midnight = Int32(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
    let words = ["See you at the station", "The build is green again", "Can you send the photos from yesterday?", "Готово, посмотри документ", "Thanks!\nI will read it tonight"]
    return (0..<count).map { index in
        let age = index < 40 ? -Int32(60 * (600 - index)) : index < 120 ? Int32(86_400 * (index % 6 + 1) - 3600) : Int32(86_400 * (index % 300 + 8))
        return Chat(id: Int64(777_000_000 + index), title: index % 3 == 0 ? "Design Review \(index)" : "Anna Petrova \(index)", unread: index % 4 == 0 ? index % 9 + 1 : 0, isMuted: index % 5 == 0, isGroup: index % 3 == 0,
                    isPinned: index < 3, timestamp: midnight - age, author: "Pavel", isOutgoing: index % 7 == 2, text: words[index % words.count] + " \(index)")
    }
}

enum Change: String, CaseIterable { case typing, away, message }

func update(_ change: Change, _ count: Int, reuse: Bool) -> Workload {
    Workload("\(change.rawValue)-\(count)-\(reuse ? "reuse" : "now")", iterations: 10) {
        let prepared = try Prepared("fixtures/chatlist.list.loom", mock: "fixtures/chatlist.list.desktop.mock.json", telegram: true)
        let session = prepared.open(), rows = Rows()
        var chats = sample(count)
        func step(_ index: Int) {
            switch change {
            case .typing: rows.typing = index % 2 == 0 ? [chats[4].id: "typing"] : [:]
            case .away: rows.typing = index % 2 == 0 ? [chats[count - 2].id: "typing"] : [:]
            case .message:
                var chat = chats.remove(at: 6)
                chat.unread += 1
                chat.text = "Message \(index)"
                chat.timestamp = chats[3].timestamp + 60
                chats.insert(chat, at: 3)
            }
            session.runtime.set("rows", reuse ? rows.changed(chats) : rows.all(chats))
            _ = session.layout(in: prepared.size)
        }
        for index in 0..<20 { step(index) }
        return { index -> LoomLayoutSession in step(index + 20); return session }
    } digest: { scan($0.runtime.root, &$1) }
}

func building(_ count: Int) -> Workload {
    Workload("rows-only-\(count)", iterations: 10) {
        let rows = Rows(), chats = sample(count)
        for _ in 0..<3 { _ = rows.all(chats) }
        return { _ -> Value in rows.all(chats) }
    } digest: { $1.add(String(describing: $0).utf8.count) }
}

try count([60, 300, 600].flatMap { size in
    [building(size)] + Change.allCases.flatMap { change in [update(change, size, reuse: false), update(change, size, reuse: true)] }
})
