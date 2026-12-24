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
    if element.kind == .bind {
        for child in element.children { scan(child, &digest) }
        return
    }
    digest.add(Double(element.frame.minX)); digest.add(Double(element.frame.minY))
    digest.add(Double(element.frame.width)); digest.add(Double(element.frame.height))
    let style = element.style
    digest.add(style.text)
    digest.add(Double(style.opacity)); digest.add(Double(style.offsetY)); digest.add(Double(style.offsetX)); digest.add(Double(style.scale)); digest.add(Double(style.blur))
    digest.add(Double(style.cornerRadius)); digest.add(style.value); digest.add(style.image); digest.add(style.hidden); digest.add(style.disabled)
    digest.add(style.id)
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

    init(_ name: String, state: [String: Value] = [:], sources: [String: Value] = [:], skin: [String: String] = [:], edits: [(String, String)] = [], size: CGSize = CGSize(width: 420, height: 720), written: String? = nil) throws {
        let path = name + ".loom"
        var source = try written ?? text(path)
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

enum Step {
    case deliver(String, (Int) -> Value)
    case handle(String, (Int) -> [Value])
    case put(String, (Int) -> Value)
    case change(String, (Int) -> Value)
    case scroll(CGFloat)
    case find((Int) -> String)
}

func firstScroll(_ element: Element) -> Element? {
    if element.kind == .scroll { return element }
    for child in element.children { if let found = firstScroll(child) { return found } }
    return nil
}

func digest(_ root: Element) -> UInt64 {
    var result = Digest()
    scan(root, &result)
    return result.state
}

struct Spec {
    let name: String
    let before: [Step]
    let step: Step?
    let make: () throws -> Screen
    var compiles = false, decodes = false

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
        case let .find(name):
            let names = [name(0), name(1)]
            run = { precondition(session.runtime.realizeRow(withId: names[$0 % 2]) == nil) }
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
            if compiles || decodes {
                let session = screen.open(), data = screen.document.encoded()
                return (screen, { _ in
                    if compiles { _ = try! make() } else { precondition(try! Document(data: data).exprs.count == screen.document.exprs.count) }
                    return session
                })
            }
            for _ in 0..<3 { _ = screen.open() }
            return (screen, { _ in screen.open() })
        }
        let session = screen.open()
        for step in before { _ = stepper(screen, session, step)(0) }
        let run = stepper(screen, session, step)
        for index in 0..<60 { _ = run(index) }
        return (screen, run)
    }

    func probe() -> String {
        do {
            let (_, run) = try prepared()
            let first = digest(run(0).runtime.root)
            return step != nil && digest(run(1).runtime.root) == first ? "STILL:" + name : name
        } catch {
            return "FAILED \(error)".prefix(160).map { $0.isLetter || $0.isNumber || " ._-".contains($0) ? String($0) : " " }.joined() + ":" + name
        }
    }

    func workload(_ shown: String) -> Workload {
        if shown.hasPrefix("FAILED") { return Workload(shown, iterations: 1) { { $0 } } digest: { $1.add($0) } }
        return Workload(shown, iterations: step == nil ? 4 : 10) { try prepared().1 } digest: { scan($0.runtime.root, &$1) }
    }
}

func open(_ name: String, _ make: @escaping () throws -> Screen) -> Spec { Spec(name: "open-" + name, before: [], step: nil, make: make) }
func update(_ name: String, _ step: Step, after before: [Step] = [], _ make: @escaping () throws -> Screen) -> Spec { Spec(name: "update-" + name, before: before, step: step, make: make) }

setenv("TZ", "Europe/Moscow", 1)

let now = 1_800_000_000
let given = ["Anna", "Борис", "Carla", "Дмитрий", "Elena", "Фёдор", "Greta", "Henry", "Ирина", "Jonas", "Ксения", "Liam"]
let family = ["Smith", "Иванов", "Garcia", "Петрова", "Müller", "Novak", "Сидоров", "Brown", "Rossi", "Кузнецова", "Lee"]
func person(_ index: Int) -> Value { .string(given[index % given.count] + " " + family[index % family.count]) }
func key(_ index: Int) -> Value { .string(String(100_000 + index * 7_919 % 100_003)) }
func mocked(_ name: String) throws -> [String: Value] { try parsed(name + ".mock.json") }
func at(_ value: [String: Value], _ path: String...) -> [String: Value] { path.reduce(value) { fields($0[$1]) } }
func record(_ values: [String: Value]) -> Value { .record(LoomRecord(values)) }

func member(_ index: Int, online: Bool) -> Value {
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

func members(_ count: Int, _ index: Int, basic: Bool = false, editing: Bool = false, minute: Int = 0) -> Value {
    ["rows": .list((0..<count).map { member($0, online: $0 % 24 == 0 || ($0 == 14 && index == 1)) }), "editing": .bool(editing), "radius": 20, "memberCount": .int(max(count, 160)), "basicGroup": .bool(basic), "highlightAdmins": true, "isAdmin": true,
     "removing": [:], "background": "card", "text": "text", "secondary": "secondary", "border": "separator", "accent": "accent", "accountId": "1", "basicRole": "owner", "now": .int(now + minute * 60), "timeDifference": 0,
     "channelRights": ["manageRanks": true, "editRank": true, "banMembers": true, "isCreator": false, "addAdmins": true]]
}

let group = { try Screen("peerinfo.groupmembers", state: ["source": "g"], sources: ["peers.memberList": members(200, 0)], size: CGSize(width: 440, height: 720)) }
let smallGroup = { try Screen("peerinfo.groupmembers", state: ["source": "g"], sources: ["peers.memberList": members(100, 0, basic: true)], size: CGSize(width: 440, height: 720)) }
let expand = Step.put("expanded") { _ in true }

func joined(_ row: Int) -> Int {
    let shift: Int = row * 7_919 % 99_991
    return 1_700_000_000 + shift
}
func away(_ row: Int, _ online: Bool) -> Value {
    let past: Int = now - 700 - row * 3_571
    return .int(online ? now + 300 : past)
}
func seen(_ row: Int, _ online: Bool) -> Value {
    if row % 6 < 3 { return ["status": "present", "timestamp": away(row, online)] }
    let kinds: [Value] = ["recently", "lastWeek", "lastMonth"]
    return ["status": kinds[row % 3], "lastActivity": .int(now - 90_000)]
}
func participants(_ range: Range<Int>, _ index: Int) -> Value {
    .list(range.map { row -> Value in
        let online = row % 24 == 0 || (row == 13 && index == 1)
        let role: Value = row == 0 ? "owner" : row % 25 == 1 ? "admin" : "member"
        return ["id": key(row), "title": person(row), "presence": seen(row, online), "isBot": false, "role": role, "rank": .null, "promotedBy": .null, "invitedAt": .int(joined(row))]
    })
}
func roster(_ index: Int, contacts: Int = 30, recent: Int = 200) -> Value {
    ["ready": true, "isChannel": false, "canAdd": true, "canAddMembers": true, "canBanMembers": true, "canManageRanks": false, "canEditOwnRank": true, "isCreator": false, "accountId": "10", "membersHidden": false, "memberCount": 1200,
     "hiddenMembersMinSize": 100, "removingId": .null, "contacts": participants(0..<contacts, index), "recent": participants(contacts / 2..<contacts / 2 + recent, index)]
}
let rosterOnce: [(String, String)] = [
    ("            SectionGap()\n            if showHideMembers() {", "            SectionGap()\n            let mine = contactRows()\n            let others = otherRows()\n            if showHideMembers() {"),
    ("if count(contactRows()) > 0 {", "if count(mine) > 0 {"), ("if count(otherRows()) > 0 {", "if count(others) > 0 {"),
    ("Members(section: \"contacts\")", "Members(section: \"contacts\", rows: mine, total: count(mine) + count(others))"), ("Members(section: \"others\")", "Members(section: \"others\", rows: others, total: count(mine) + count(others))"),
    ("component Members(section) {\n    let rows = sectionRows(section)\n", "component Members(section, rows, total) {\n"), ("token: count(contactRows()) + count(otherRows())", "token: total"),
]
let peopleOnce = { try Screen("peer.members", state: ["peerId": "100"], sources: ["peers.channelMembers": roster(0)], edits: rosterOnce, size: CGSize(width: 480, height: 800)) }
let people = { try Screen("peer.members", state: ["peerId": "100"], sources: ["peers.channelMembers": roster(0)], size: CGSize(width: 480, height: 800)) }
let directory = { try Screen("peer.members", state: ["peerId": "100"], sources: ["peers.channelMembers": roster(0)], skin: ["profileMediaList": "1"], size: CGSize(width: 480, height: 800)) }

func book(_ index: Int, minute: Int = 0) -> Value {
    ["ready": true, "now": .int(now + minute * 60), "timeDifference": 0, "items": .list((0..<300).map { row -> Value in
        let online = row % 30 == 0 || (row == 11 && index == 1)
        let status: Value = row % 5 == 3 ? "recently" : row % 5 == 4 ? "lastWeek" : online ? "online" : "offline"
        let presence: Value = ["status": status, "at": row % 5 < 3 ? away(row, online) : .int(now - 90_000)]
        return ["id": key(row), "title": person(row), "avatar": .string("peer:\(row)"), "hasVerificationIcon": false, "hasEmojiStatus": .bool(row % 9 == 0), "presence": presence, "scam": false, "verified": .bool(row % 50 == 0), "fake": false, "premium": .bool(row % 4 == 0), "isSelf": false, "deleted": false]
    })]
}
let contacts = { try Screen("contacts.list", state: ["visible": true], sources: ["contacts.directory": book(0), "chats.location": ["peer": "2", "thread": false]], size: CGSize(width: 320, height: 720)) }

func candidates(_ query: Int) -> Value {
    let rows = query == 0 ? Array(0..<300) : (0..<300).filter { $0 % 12 == 0 }
    return ["ready": true, "revision": .int(query + 1), "items": .list(rows.enumerated().map { place, row in
        ["id": .string("peer:\(row)"), "index": .int(place), "kind": "peer", "peerId": key(row), "title": person(row), "shortTitle": person(row), "avatar": .string("peer:\(row)"), "presence": row % 8 == 0 ? "online" : "last seen recently", "presenceAccent": .bool(row % 8 == 0), "enabled": true, "verified": false, "premium": .bool(row % 4 == 0)]
    })]
}
let creation = { () throws -> Screen in
    try Screen("create.group.members", state: ["initData": ["ready": true, "selected": [], "limit": 200, "okTitle": "", "preventsConcurrent": false, "isNewGroup": true, "maxGroupMembers": 200, "maxSupergroupMembers": 200000], "list": candidates(0)],
               sources: ["peers.list": .list([]), "account.limits": ["maxGroupMembers": 200, "maxSupergroupMembers": 200000]], size: CGSize(width: 420, height: 640))
}

let rights = { () throws -> Screen in try Screen("channel.admin", state: at(try mocked("channel.admin"), "state"), size: CGSize(width: 364, height: 760)) }
func administrators(_ index: Int) -> Value {
    ["kind": "channel", "broadcast": false, "forum": true, "memberCount": 1200, "antispamMinSize": 100, "antispamOn": true, "canAdd": true, "canChangeInfo": false, "creator": true, "accountId": "1", "signed": false, "showProfile": false,
     "admins": .list((0..<20).map { ["id": key($0), "title": person($0 + ($0 == 3 ? index : 0)), "isOwner": .bool($0 == 0), "promotedBy": $0 == 0 ? .null : person(0), "promotedById": $0 == 0 ? .null : "1", "invitedAt": .int(joined($0))] })]
}
let admins = { try Screen("channel.admins", state: ["peerId": "1"], sources: ["channelAdmins.state": administrators(0)]) }

func banned(_ count: Int, _ index: Int) -> Value {
    ["loading": false, "more": false, "members": .list((0..<count).map { row -> Value in
        let admin: Value = person(row % 3 + (row == 2 ? index : 0))
        return ["peer": ["id": key(row), "kind": "user", "title": person(row), "avatar": .string("peer:\(row)"), "deleted": false], "bannedBy": ["id": "5", "kind": "user", "title": admin, "avatar": "peer:5", "deleted": false], "blocked": true, "botAccess": .null, "invitedAt": .int(joined(row))]
    })]
}
let blocked = { () throws -> Screen in
    try Screen("peer.blocklist", state: ["peerId": "1"], sources: ["peers.permissions": ["defaults": 0, "isForum": false, "isGroup": true, "isChannel": true, "canBan": true], "peers.peer": ["id": "1", "kind": "group", "title": "Group", "avatar": "peer:1"],
                                                                "account.timeDifference": 0, "peers.banned": banned(100, 0)])
}

func moderation(_ flags: Int) -> Value {
    ["kind": "channel", "isForum": false, "isPublic": false, "defaultFlags": .int(flags), "maxStars": 10000, "commissionPermille": 850, "gigagroup": false, "isCreator": true, "memberCount": 1200, "maxSupergroupMembers": 200000, "paidMessagesAvailable": true,
     "price": .null, "slowMode": 60, "boosters": .null, "kickedCount": 4]
}
func exceptions(_ index: Int) -> Value {
    let kinds: [Int] = [524_292, 33_554_432, 1_048_580, 8]
    let members = (0..<40).map { row -> Value in
        let extra: Int = row == 2 ? index * 131_072 : 0
        let flags: Int = kinds[row % 4] + extra
        return ["peer": ["id": key(row), "title": person(row), "deleted": false], "ban": ["flags": .int(flags), "until": 0, "by": "2", "at": 100]]
    }
    return ["more": false, "loading": false, "members": .list(members)]
}
let permissions = { try Screen("peer.permissions", state: ["peerId": "42"], sources: ["peers.moderation": moderation(0), "peers.restricted": exceptions(0)], size: CGSize(width: 480, height: 900)) }
let restricted = { () throws -> Screen in
    try Screen("peer.restricted", state: ["peerId": "10", "memberId": "1", "participant": "member", "reference": clock],
               sources: ["peers.permissions": ["defaults": 8_388_608, "isForum": false, "isGroup": true, "isChannel": true], "peers.peer": ["id": "1", "kind": "user", "title": "Member", "deleted": false, "presence": ["status": "offline", "at": .int(now - 5_000)]], "account.timeDifference": 0], size: CGSize(width: 350, height: 900))
}

func links(_ index: Int) -> Value {
    func link(_ row: Int, _ revoked: Bool) -> Value {
        let joined: Int = row * 137 + (row == 1 ? index : 0)
        let title: Value = row % 2 == 0 ? .string("Campaign \(row)") : .null
        let limit: Value = row % 3 == 0 ? 10_000 : .null
        let expires: Value = row % 4 == 0 ? .int(now + 3_600 * (row + 1)) : .null
        return ["url": .string("https://t.me/+\(revoked ? "Old" : "New")AbCdEf\(row)"), "revoked": .bool(revoked), "permanent": false, "approval": .bool(row % 5 == 0), "title": title, "joined": .int(joined),
                "limit": limit, "requested": .int(row % 5 == 0 ? 4 : 0), "expires": expires, "start": .int(now - 90_000)]
    }
    return ["ready": true, "isAdmin": false, "isChannel": false, "primary": ["url": "https://t.me/+AbCdEfGhIjK", "revoked": false, "permanent": true, "approval": false, "joined": 321], "publicURL": .null, "joined": ["peer:5", "peer:6", "peer:7"],
            "active": .list((0..<30).map { link($0, false) }), "revoked": .list((0..<30).map { link($0, true) }), "creators": .list((0..<5).map { ["id": key($0), "title": person($0), "avatar": .string("peer:\($0)"), "count": .int($0 + 2)] }),
            "canLoadMore": false, "totalCount": 30, "peer": ["id": "1", "title": "Group"], "admin": .null]
}
let invites = { try Screen("invite.links", state: ["peerId": "1", "width": 420], sources: ["peers.inviteLinks": links(0)]) }
let invitesOnce = { () throws -> Screen in
    try Screen("invite.links", state: ["peerId": "1", "width": 420], sources: ["peers.inviteLinks": links(0)], edits: [
        ("component InviteRow(link) {\n", "component InviteRow(link) {\n    let used = usage(link)\n    let ended = expired(link)\n    let name = link.title ?? label(link.url)\n    let row = rowID(link)\n"),
        ("id: rowID(link), url: link.url, title: link.title ?? label(link.url), status: usage(link),", "id: row, url: link.url, title: name, status: used,"),
        ("expired: expired(link), revoked", "expired: ended, revoked"),
    ])
}
func requests(_ count: Int, _ index: Int, query: String = "") -> Value {
    ["query": .string(query), "hasChat": true, "broadcast": false, "loaded": true, "count": .int(count + index), "more": false, "requests": .list((0..<count + index).map { row in
        ["id": key(row), "avatar": .string("peer:\(row)"), "user": ["firstName": .string(given[row % given.count]), "lastName": .string(family[row % family.count]), "phone": .null, "anonymous": false], "date": .int(now - row * 7_200), "about": row % 3 == 0 ? "I would like to join and follow the discussion." : .null]
    })]
}
let joining = { try Screen("invitelinks.joinrequests", state: ["peerId": "100"], sources: ["peers.joinRequests": requests(60, 0)]) }

func chart(_ id: String, _ days: Int, _ lines: Int, _ kind: String) -> Value {
    let x: [Value] = (0..<days).map { .int(1_760_000_000 + $0 * 86_400) }
    let series: [Value] = (0..<lines).map { line in
        let values: [Value] = (0..<days).map { day in
            let noise: Int = (day * 7_919 + line * 104_729) % 977
            return .int(1_000 * (line + 1) + noise + day * 3)
        }
        return ["id": .string("y\(line)"), "name": .string("Series \(line)"), "color": .string(["#3497ED", "#2373DB", "#9ED448", "#5FB641", "#F5BD25"][line % 5]), "values": .list(values)]
    }
    return ["id": .string(id), "source": .string(id + ":1"), "state": "chart", "kind": .string(kind), "x": .list(x), "series": .list(series), "zoomable": true, "zoomed": false]
}
func overview(_ index: Int) -> [String: Value] {
    func value(_ current: Int, _ previous: Int) -> Value { ["current": .int(current + index), "previous": .int(previous)] }
    return ["followers": value(120_142, 115_821), "enabledNotifications": ["value": 34.5, "total": 100.0], "viewsPerPost": value(9_950, 10_400), "viewsPerStory": value(812, 640), "sharesPerPost": value(57, 50), "sharesPerStory": value(3, 2), "reactionsPerPost": value(212, 180), "reactionsPerStory": value(12, 9),
            "members": value(12_430, 12_001), "messages": value(94_310, 101_000), "viewers": value(5_031, 4_800), "posters": value(612, 700)]
}
func posts(_ index: Int) -> Value {
    .list((0..<100).map { row -> Value in
        let views: Int = 12_345 + row * 731 + (row == 0 ? index : 0)
        return ["id": .string("p\(row)"), "title": .string("Новости проекта и план на неделю \(row)"), "date": .int(now - row * 50_000), "views": .int(views), "shares": .int(150 + row), "likes": .int(2_400 + row), "image": row % 2 == 0 ? "photo" : "", "story": false, "live": false]
    })
}
func channel(_ index: Int) -> Value {
    let charts: [String: Value] = ["growthGraph": chart("growthGraph", 365, 1, "lines"), "followersGraph": chart("followersGraph", 365, 2, "lines"), "muteGraph": chart("muteGraph", 365, 2, "lines"), "topHoursGraph": chart("topHoursGraph", 24, 2, "hourlyStep"),
                                   "viewsBySourceGraph": chart("viewsBySourceGraph", 90, 5, "bars"), "newFollowersBySourceGraph": chart("newFollowersBySourceGraph", 90, 5, "bars"), "languagesGraph": chart("languagesGraph", 90, 5, "pie"),
                                   "interactionsGraph": chart("interactionsGraph", 365, 2, "twoAxisStep"), "reactionsByEmotionGraph": chart("reactionsByEmotionGraph", 90, 4, "bars")]
    return ["ready": true, "loading": false, "overview": record(overview(index)), "charts": record(charts), "posts": posts(index)]
}
let statistics = { try Screen("channel.statistics", state: ["peerId": "-1001"], sources: ["stats.channel": channel(0)], size: CGSize(width: 480, height: 900)) }
func supergroup(_ index: Int) -> Value {
    let charts: [String: Value] = ["growthGraph": chart("growthGraph", 365, 1, "lines"), "membersGraph": chart("membersGraph", 365, 2, "lines"), "newMembersBySourceGraph": chart("newMembersBySourceGraph", 90, 5, "bars"), "languagesGraph": chart("languagesGraph", 90, 5, "pie"),
                                   "messagesGraph": chart("messagesGraph", 365, 1, "bars"), "actionsGraph": chart("actionsGraph", 365, 2, "lines"), "topHoursGraph": chart("topHoursGraph", 24, 1, "hourlyStep")]
    func ranked(_ range: Range<Int>, _ values: (Int) -> [String: Value]) -> Value { .list(range.map { record(values($0).merging(["id": key($0), "hasTitle": true]) { $1 }) }) }
    return ["dates": ["start": "Nov 1", "end": "Nov 30"], "overview": record(overview(index)), "charts": record(charts), "posters": ranked(0..<50) { ["messageCount": .int(900 - $0), "averageChars": .int(40 + $0)] },
            "admins": ranked(0..<10) { ["deletedCount": .int(90 - $0), "kickedCount": 2, "bannedCount": 1] }, "inviters": ranked(20..<40) { ["inviteCount": .int(70 - $0)] }]
}
let groupStatistics = { () throws -> Screen in
    try Screen("statistics.groups", state: ["peerId": "-100"], sources: ["stats.group": supergroup(0), "peers.get": .list((0..<50).map { ["id": key($0), "title": person($0), "avatar": .string("peer:\($0)")] })], size: CGSize(width: 480, height: 900))
}

let address = { () throws -> Screen in
    let state = at(try mocked("channel.visibility"), "state")
    return try Screen("channel.visibility", state: ["peerId": "1"], sources: ["peers.visibility": state["data"] ?? .null, "peers.checkPublicName": .null], size: CGSize(width: 420, height: 900))
}
let boosters = { () throws -> Screen in
    var source = at(try mocked("channel.booststats"), "libraries", "boosts.channel", "value")
    source["boosters"] = .list((0..<50).map { ["id": .string("b\($0)"), "peer": ["id": key($0), "title": person($0), "avatar": .string("peer:\($0)")], "date": 1_790_000_000, "expiresAt": 1_797_776_000, "expires": .int(1_801_000_000 + $0 * 86_400), "multiplier": .int(1 + $0 % 3), "giveaway": .bool($0 % 5 == 0), "gift": .bool($0 % 7 == 0), "unclaimed": false] })
    source["boosterCount"] = 50
    return try Screen("channel.booststats", state: ["peerId": "-1001"], sources: ["boosts.channel": record(source), "account.config": true], size: CGSize(width: 480, height: 900))
}
let common = { () throws -> Screen in
    try Screen("profile.groupsincommon", state: ["standalone": true], sources: ["peers.groupsInCommon": ["hasMore": false, "peers": .list((0..<100).map { ["id": key($0), "title": .string("Weekend Hikers \($0)")] })]])
}
let filter = { () throws -> Screen in
    try Screen("channel.eventfilter", state: ["model": ["ready": true, "channel": false, "admins": .list((0..<20).map { ["id": key($0), "creator": .bool($0 == 0), "user": ["firstName": .string(given[$0 % given.count]), "lastName": .string(family[$0 % family.count]), "anonymous": false]] })], "expanded": ["members", "messages"]],
               sources: ["account.config": .null, "peers.peer": .null], size: CGSize(width: 350, height: 720))
}
let money = { () throws -> Screen in
    var revenue = at(try mocked("monetization.revenue"), "state", "revenue")
    revenue["graphs"] = .list([chart("top", 24, 1, "hourlyStep"), chart("revenue", 180, 1, "currency")])
    revenue["starRows"] = .list((0..<40).map { row -> Value in
        let amount: Int = row % 3 == 0 ? -50 - row : 50 + row
        return ["id": .string("s\(row)"), "source": "peer", "title": person(row), "date": .int(now - row * 90_000), "amountValue": .int(amount), "amountNanos": 0, "isTon": false, "image": "", "paidMedia": false]
    })
    revenue["hasStarsHistory"] = true
    return try Screen("monetization.revenue", state: ["revenue": record(revenue)], size: CGSize(width: 400, height: 900))
}

func facts(_ index: Int, gift: Bool = false) -> Value {
    ["block": ["width": 420, "height": 300, "scale": 2, "top": 8, "bottom": 0, "left": 8, "right": 8, "legacy": false, "compact": false, "card": .null],
     "media": ["scale": 2, "profile": true, "photoTop": 20, "size": 120, "imageW": 640, "imageH": 640, "dimension": 120, "expanded": .null, "story": true],
     "corners": ["compact": false, "topLeading": true, "topTrailing": true, "bottomLeading": false, "bottomTrailing": false, "radius": .int(10 + index), "unique": .null, "patternSource": .null, "patternHosted": false, "expanded": false, "border": true, "innerLeft": 14, "innerRight": 14, "move": false],
     "identity": ["canPin": true, "pinHost": false, "topic": false, "editing": false, "innerTop": 12], "topicColors": .null,
     "avatar": ["peer": "7", "dimension": 120, "forum": false, "expanded": false, "editing": false, "editable": ["canEdit": false, "uploading": false, "forum": false, "dimension": 120], "photo": ["size": 120, "progress": .null, "upload": .null],
                "scroll": ["height": 300, "unique": .bool(gift), "emoji": false, "expanded": false]]]
}
let page = try? parsed("peer.info.page.mock.json")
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
let pulled = "headerPulledAvatar(pageScrolledAvatar(pageResolvedAvatar(headerAvatar, expandedPhoto, avatarVideo)), avatarPullProgress)"
let headerOnce: [(String, String)] = [
    ("avatar: " + pulled, "avatar: lifted"), ("                        ProfileHeader(row: header,", "                        let lifted = " + pulled + "\n                        let bubble = headerGiftTooltipRecord()\n                        ProfileHeader(row: header,"),
    ("tooltip: headerGiftTooltipRecord()", "tooltip: bubble"),
]
func profile(_ scenario: String, sidebar: Bool = false, edits: [(String, String)] = []) -> () throws -> Screen {
    return {
        let sources: [String: Value] = sidebar ? ["peers.memberList": members(200, 0)] : [:]
        return try Screen("peer.info.page", state: sidebar ? ["memberKey": "g"] : [:], sources: sources, edits: edits, size: CGSize(width: 420, height: 900))
    }
}
func shown(_ scenario: String, gift: Bool = false) -> [Step] {
    [.handle("headerFacts") { [facts($0, gift: gift)] }, .handle("updatePage") { [profileRows(scenario, $0), rawHeader($0), 420, 2] }, .put("navigationBackdrop") { _ in ["x": 0, "y": 0, "w": 420, "h": 83, "bar": 50] }]
}
let user = profile("user"), team = profile("group"), side = profile("group", sidebar: true), teamOnce = profile("group", edits: headerOnce)

let folderLink = { () throws -> Screen in
    let peers: Value = .list((0..<100).map { ["id": key($0), "title": person($0), "eligible": .bool($0 % 10 != 9), "kind": "group"] })
    return try Screen("folder.sharelink", state: ["folderName": "Work", "includedIds": record(Dictionary(uniqueKeysWithValues: (0..<100).map { (String(100_000 + $0 * 7_919 % 100_003), Value.bool(true)) })),
                                                  "link": ["url": "https://t.me/addlist/AbCdEfGh123", "title": "Team chats", "peers": .list((0..<50).map { key($0 * 2) })]],
                      sources: ["folders.linkPeers": ["ready": true, "peers": peers]])
}
func devices(_ index: Int) -> Value {
    ["loading": false, "ttlDays": 180, "deviceModel": .null, "monochrome": false, "sessions": .list((0..<20).map { row -> Value in
        let moved: Int = row == 3 ? index * 60 : 0
        return ["id": .string("\(row)"), "current": .bool(row == 0), "deviceModel": .string(["MacBook Pro", "iPhone 16", "Chrome", "Pixel 9"][row % 4]), "platform": .string(["macOS", "iOS", "Windows", "Android"][row % 4]), "systemVersion": "15.1",
                "appName": "Telegram", "appVersion": "11.2", "ip": "1.2.3.1", "country": "Dubai, UAE", "activityDate": .int(now - row * 40_000 + moved), "passwordPending": .bool(row == 7)]
    })]
}
let sessions = { try Screen("settings.sessions", sources: ["sessions.list": devices(0)], size: CGSize(width: 480, height: 800)) }
func targets(_ count: Int, _ index: Int) -> Value {
    ["ready": true, "scope": "", "communityChildren": [:], "rows": .list((0..<count).map { row -> Value in
        let status: Value = .string(row == 2 && index == 1 ? "online" : "last seen recently")
        return ["id": .string("peer:\(row)"), "kind": "peer", "peerId": .string("\(row)"), "threadId": "", "aiId": 0, "avatar": "", "topicMedia": "", "title": person(row), "tokenTitle": person(row), "status": status, "statusActive": false, "isSelf": .bool(row == 0),
                "isVerified": .bool(row % 9 == 4), "section": "", "photoBadge": "", "paidStars": 0, "selectable": true, "separator": true, "isCommunity": false, "isForum": false, "isMonoforum": false, "premiumRequired": false, "countsTowardLimit": true,
                "isScam": false, "isFake": false, "isPremium": .bool(row % 5 == 0), "hasEmojiStatus": false, "hasVerificationIcon": false]
    })]
}
let sharing = { try Screen("share.modal", state: ["ready": true], sources: ["share.folders": ["ready": true, "folders": [["id": 0, "title": .null], ["id": 1, "title": "Work"]]], "share.defaults": ["ready": true, "selected": []], "share.items": targets(100, 0)]) }
let invitation = { () throws -> Screen in
    let peers: Value = .list((0..<50).map { ["id": key($0), "title": person($0), "joined": .bool($0 % 5 == 0), "isChannel": .bool($0 % 2 == 0), "isForum": false] })
    return try Screen("folder.sharing", state: ["folder": ["mode": "join", "name": "Work", "nameEmoji": [], "localFilterId": 3, "hasSharedLinks": false, "defaultSelection": .null, "peers": peers]], sources: ["folders.memberCounts": [:], "folders.invitations": []])
}
func found(_ index: Int) -> Value {
    ["ready": true, "accountsLimit": 3, "premiumBlocked": false, "me": .null, "recent": .list((0..<15).map { found(row: $0 + index) }), "peers": .list((0..<60).map { found(row: $0 + index * 3) })]
}
func found(row: Int) -> Value {
    ["id": key(row), "peerId": key(row), "title": person(row), "forum": false, "isSelf": false, "avatar": "", "savedAvatar": "", "secret": false, "account": "1", "primary": false, "premium": false, "isVerified": false, "isScam": false, "isFake": false, "hasEmojiStatus": false, "hasVerificationIcon": false]
}
let switcher = { try Screen("quick.switcher", sources: ["peers.discovery": found(0)], size: CGSize(width: 360, height: 480)) }

func written(_ body: String) -> () throws -> Screen { { try Screen("folder.sharing", written: body) } }
let onceEach = written("state n = 0\nstate items = [1, 2, 3, 4, 5, 6, 7, 8]\n" + (0..<60).map { "func f\($0)() = filter(items, x => x > n + \($0 % 4))\n" }.joined()
    + "VStack {\n" + (0..<60).map { "Text(n % 2 == 0 ? str(count(f\($0)())) : str(count(f\($0)()) + 1))\n" }.joined() + "}\n")
let smallRows = written("state n = 0\nstate items = [1, 2, 3]\nfunc f() = filter(items, x => x > n % 2)\nVStack { for i in range(100) key i { Text(i % 2 == 0 ? str(count(f())) : str(count(f()) + i)) } }\n")
let writes = written("state n = 0\nstate total = 0\nstate items = [1, 2, 3, 4]\nfunc f() = filter(items, x => x > total % 3)\non go(k) { for i in range(100) { total = total + count(f()); total = total + count(f()) + k } }\nVStack { Text(str(total)) }\n")

func rows(_ info: String, _ test: String) -> () throws -> Screen {
    written("state n = 0\nstate items = range(600)\nfunc info(it) = \(info)\nScrollView { List { for it in items key it { let d = info(it)\nHStack { Text(d.title)\nif \(test) { Text(\"new\")\nText(d.title) } else { VStack { Text(\"old\") } } } } } }\n")
}
let cheap = "[\"title\": \"row \" + str(it), \"on\": it % 3 == 0]"
let costly = "[\"title\": \"row \" + str(sum(map(range(60), x => x * it % 7))), \"on\": sum(map(range(60), x => x * it % 7)) % 3 == 0]"
let namedRows = { () throws -> Screen in
    try Screen("folder.sharing", state: ["items": .list((0..<1000).map { ["id": .int($0), "name": .string("name-\($0)")] })], written: "state n = 0\nstate items = []\nScrollView { List { for it in items key it.id { let title = \"row \" + str(it.id)\nVStack { Text(title) }.id(it.name) } } }\n")
}

let specs: [Spec] = [
    update("bind-scroll-cheap-same", .scroll(300), rows(cheap, "it >= 0")),
    update("bind-scroll-cheap-read-same", .scroll(300), rows(cheap, "d.title != \"\"")),
    update("bind-scroll-cheap-mixed", .scroll(300), rows(cheap, "d.on")),
    update("bind-scroll-costly-same", .scroll(300), rows(costly, "it >= 0")),
    update("bind-scroll-costly-read-same", .scroll(300), rows(costly, "d.title != \"\"")),
    update("bind-scroll-costly-mixed", .scroll(300), rows(costly, "d.on")),
    update("bind-find-missing", .find { "missing-\($0)" }, namedRows),
    open("worst-once", onceEach),
    update("worst-once", .put("n") { .int($0) }, onceEach),
    open("worst-rows", smallRows),
    update("worst-rows", .put("n") { .int($0) }, smallRows),
    update("worst-writes", .handle("go") { [.int($0 + 1)] }, writes),
    Spec(name: "decode-roster", before: [], step: nil, make: people, decodes: true),
    Spec(name: "decode-link", before: [], step: nil, make: folderLink, decodes: true),
    Spec(name: "decode-share", before: [], step: nil, make: sharing, decodes: true),
    Spec(name: "decode-switcher", before: [], step: nil, make: switcher, decodes: true),
    Spec(name: "decode-contacts", before: [], step: nil, make: contacts, decodes: true),
    Spec(name: "decode-profile", before: [], step: nil, make: team, decodes: true),
    Spec(name: "compile-contacts", before: [], step: nil, make: contacts, compiles: true),
    Spec(name: "compile-profile", before: [], step: nil, make: team, compiles: true),
    Spec(name: "compile-switcher", before: [], step: nil, make: switcher, compiles: true),
    Spec(name: "compile-roster", before: [], step: nil, make: people, compiles: true),
    Spec(name: "compile-link", before: [], step: nil, make: folderLink, compiles: true),
    Spec(name: "compile-share", before: [], step: nil, make: sharing, compiles: true),
    open("folder-link", folderLink),
    update("folder-link-pick", .handle("pick") { _ in [key(3)] }, folderLink),
    update("folder-link-all", .handle("toggleAll") { _ in [] }, folderLink),
    open("sessions", sessions),
    update("sessions-status", .deliver("sessions.list") { devices($0) }, sessions),
    update("sessions-minute", .deliver("time.now") { .int(now + $0 * 60) }, sessions),
    open("share", sharing),
    update("share-status", .deliver("share.items") { targets(100, $0) }, sharing),
    update("share-search", .deliver("share.items") { targets($0 == 0 ? 100 : 20, 0) }, sharing),
    update("share-pick", .handle("togglePeer") { _ in ["3", "Anna", true, ""] }, sharing),
    open("invitation", invitation),
    update("invitation-pick", .handle("pick") { _ in [key(3)] }, invitation),
    open("switcher", switcher),
    update("switcher-results", .deliver("peers.discovery") { found($0) }, switcher),
    open("members-group-200", group),
    update("members-status", .deliver("peers.memberList") { members(200, $0) }, group),
    update("members-status-expanded", .deliver("peers.memberList") { members(200, $0) }, after: [expand], group),
    update("members-status-basic", .deliver("peers.memberList") { members(100, $0, basic: true) }, smallGroup),
    update("members-minute", .deliver("peers.memberList") { members(200, 0, minute: $0) }, after: [expand], group),
    update("members-more", .deliver("peers.memberList") { members(200 + 100 * $0, 0) }, after: [expand], group),
    update("members-editing", .deliver("peers.memberList") { members(200, 0, editing: $0 == 1) }, after: [expand], group),
    update("members-viewport", .handle("viewportChanged") { [.int(520 * ($0 + 1)), 720, 0] }, after: [expand], group),
    update("members-scroll", .scroll(500), after: [expand], group),
    open("roster-230", people),
    update("roster-status", .deliver("peers.channelMembers") { roster($0) }, people),
    update("roster-minute", .deliver("time.now") { .int(now + $0 * 60) }, people),
    update("roster-more", .deliver("peers.channelMembers") { roster(0, recent: 200 + 200 * $0) }, people),
    update("roster-edit", .handle("barButton") { _ in ["edit"] }, people),
    update("roster-scroll", .scroll(600), people),
    open("roster-230-once", peopleOnce),
    update("roster-status-once", .deliver("peers.channelMembers") { roster($0) }, peopleOnce),
    update("roster-more-once", .deliver("peers.channelMembers") { roster(0, recent: 200 + 200 * $0) }, peopleOnce),
    update("invites-second-once", .deliver("time.now") { .int(now + $0) }, invitesOnce),
    open("invites-30-once", invitesOnce),
    update("profile-gift-scroll-frame", .put("pageScroll") { [40, 47][$0] }, after: shown("group", gift: true), team),
    update("profile-gift-scroll-frame-once", .put("pageScroll") { [40, 47][$0] }, after: shown("group", gift: true), teamOnce),
    update("profile-scroll-frame-once", .put("pageScroll") { [40, 47][$0] }, after: shown("group"), teamOnce),
    update("profile-group-page-once", .handle("updatePage") { [profileRows("group", $0), rawHeader($0), 420, 2] }, after: shown("group"), teamOnce),
    update("profile-gift-facts", .handle("headerFacts") { [facts($0, gift: true)] }, after: shown("group", gift: true), team),
    update("profile-gift-facts-once", .handle("headerFacts") { [facts($0, gift: true)] }, after: shown("group", gift: true), teamOnce),
    open("roster-directory", directory),
    update("roster-directory-typing", .put("query") { ["an", "ann"][$0] }, directory),
    open("contacts-300", contacts),
    update("contacts-status", .deliver("contacts.directory") { book($0) }, contacts),
    update("contacts-minute", .deliver("time.tick") { .int($0) }, contacts),
    update("contacts-select", .handle("validated") { [key(3 + 5 * $0), ""] }, contacts),
    update("contacts-by-name", .change("byName") { .bool($0 == 0) }, contacts),
    update("contacts-scroll", .scroll(700), contacts),
    open("create-300", creation),
    update("create-toggle", .handle("togglePeer") { _ in [key(3)] }, creation),
    update("create-toggle-20-chosen", .handle("togglePeer") { _ in [key(3)] }, after: (10..<30).map { row in .handle("togglePeer") { _ in [key(row)] } }, creation),
    update("create-search", .change("list") { candidates(1 - $0) }, creation),
    update("create-scroll", .scroll(600), creation),
    open("admin-rights", rights),
    update("admin-right", .handle("right") { _ in ["changeInfo"] }, rights),
    update("admin-group-of-rights", .handle("rightGroup") { _ in ["messages"] }, rights),
    update("admin-expand", .handle("expand") { _ in ["messages"] }, rights),
    open("admins-20", admins),
    update("admins-edit", .handle("done") { _ in [] }, admins),
    update("admins-data", .deliver("channelAdmins.state") { administrators($0) }, admins),
    open("blocked-100", blocked),
    update("blocked-data", .deliver("peers.banned") { banned(100, $0) }, blocked),
    update("blocked-search", .deliver("peers.banned") { banned($0 == 0 ? 100 : 9, 0) }, blocked),
    update("blocked-edit", .handle("barButton") { _ in ["edit"] }, blocked),
    update("blocked-scroll", .scroll(600), blocked),
    open("permissions", permissions),
    update("permissions-toggle", .handle("toggleRight") { _ in [131_072] }, permissions),
    update("permissions-media", .handle("toggleRight") { _ in [4] }, permissions),
    update("permissions-reveal", .handle("reveal") { _ in ["perm.4"] }, permissions),
    update("permissions-member", .deliver("peers.restricted") { exceptions($0) }, permissions),
    open("restricted", restricted),
    update("restricted-toggle", .handle("toggleRight") { [131_072, .bool($0 == 0)] }, restricted),
    update("restricted-media", .handle("toggleRight") { [4, .bool($0 == 0)] }, restricted),
    open("invites-30", invites),
    update("invites-second", .deliver("time.now") { .int(now + $0) }, invites),
    update("invites-data", .deliver("peers.inviteLinks") { links($0) }, invites),
    open("requests-60", joining),
    update("requests-data", .deliver("peers.joinRequests") { requests(60, $0) }, joining),
    open("statistics", statistics),
    update("statistics-data", .deliver("stats.channel") { channel($0) }, statistics),
    update("statistics-scroll", .scroll(400), statistics),
    open("group-statistics", groupStatistics),
    update("group-statistics-expand", .put("expanded") { ["posters": .bool($0 == 0), "admins": false, "inviters": false] }, groupStatistics),
    update("group-statistics-data", .deliver("stats.group") { supergroup($0) }, groupStatistics),
    open("address", address),
    update("address-typing", .handle("typed") { [["loomnew", "loomnews"][$0]] }, after: [.handle("open") { _ in ["public"] }], address),
    open("boosters-50", boosters),
    open("common-groups-100", common),
    open("event-filter", filter),
    update("event-filter-toggle", .handle("toggleEvent") { _ in ["restrictions"] }, filter),
    update("event-filter-admins", .handle("toggleAdmins") { _ in [] }, filter),
    open("revenue", money),
    open("profile-user", user),
    update("profile-user-page", .handle("updatePage") { [profileRows("user", $0), rawHeader($0), 420, 2] }, after: shown("user"), user),
    update("profile-group-page", .handle("updatePage") { [profileRows("group", $0), rawHeader($0), 420, 2] }, after: shown("group"), team),
    update("profile-facts", .handle("headerFacts") { [facts($0)] }, after: shown("group"), team),
    update("profile-scroll-frame", .put("pageScroll") { [40, 47][$0] }, after: shown("group"), team),
    update("profile-member-status", .deliver("peers.memberList") { members(200, $0) }, after: shown("group"), side),
    open("profile-members", side),
]

let arguments = CommandLine.arguments
if arguments.count == 3, arguments[1] == "probe" {
    print(specs.first { $0.name == arguments[2] }!.probe())
} else if arguments.count == 2, arguments[1] == "list" {
    var shown = [String](repeating: "", count: specs.count)
    for start in stride(from: 0, to: specs.count, by: 4) {
        var running: [(Int, Process, Pipe)] = []
        for index in start..<min(start + 4, specs.count) {
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: arguments[0])
            process.arguments = ["probe", specs[index].name]
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            running.append((index, process, output))
        }
        for (index, process, output) in running {
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            process.waitUntilExit()
            shown[index] = process.terminationStatus == 0 && !text.isEmpty ? text : "FAILED crash:" + specs[index].name
        }
    }
    try count(zip(specs, shown).map { $0.workload($1) })
} else {
    try count(specs.filter { arguments.count > 2 && (arguments[2] == $0.name || arguments[2].hasSuffix(":" + $0.name)) }.map { $0.workload(arguments[2]) })
}
