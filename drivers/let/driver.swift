import Foundation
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


func add(_ value: Value, _ digest: inout Digest) {
    switch value {
    case let .list(items):
        digest.add(items.count)
        for item in items { add(item, &digest) }
    case let .record(record):
        digest.add(record.count)
        for (key, item) in zip(record.keys, record.values) { digest.add(key); add(item, &digest) }
    default: digest.add(value.text)
    }
}

func record(_ fields: [String: Value]) -> Value { .record(LoomRecord(fields)) }
func list(_ count: Int, _ make: (Int) -> Value) -> Value { .list((0..<count).map(make)) }

let latin = ["Olivia Bennett", "Marcus Reed", "Design Team", "Weekend Trips", "Anna Petrova", "Book Club", "Lisbon Friends", "Noah Fischer"]
let cyrillic = ["Мария Соколова", "Иван Петров", "Рабочий чат", "Книжный клуб", "Анна Ким", "Соседи по дому", "Олег Смирнов", "Поездка в Казань"]
func name(_ index: Int) -> String { (index % 3 == 0 ? cyrillic : latin)[index * 7 % 8] + " \(index * 37 % 1_000)" }
func id(_ index: Int) -> String { String(5_000_000_000 + index * 7_919) }

struct Screen {
    let name: String
    let file: String
    var size = CGSize(width: 420, height: 720)
    var state: [String: Value] = [:]
    var watched: [String] = []
    var iterations = 6
    let start: (LoomRuntime) -> Void
    let change: (LoomRuntime, Int) -> Void

    func open() throws -> LoomLayoutSession {
        let url = CountDriver.file(file).standardizedFileURL.resolvingSymlinksInPath()
        let base = url.deletingLastPathComponent()
        let registry = try libraries()
        let document = try LoomCompiler.compile(try text(file), prelude: try prelude(), libraries: registry,
                                                resources: LoomSVG.fileResolver(base: base), modules: LoomScreenBuild.moduleFiles(root: base), sourceID: url.path)
        let session = LoomLayoutSession(document: document, state: state, measurer: Ruler(), libraries: registry, trust: .app, visibleRowsOnly: true)
        start(session.runtime)
        _ = session.layout(in: size)
        return session
    }

    func step(_ session: LoomLayoutSession, _ index: Int) {
        change(session.runtime, index)
        _ = session.layout(in: size)
    }

    func scan(_ session: LoomLayoutSession, _ digest: inout Digest) {
        CountDriver.scan(session.runtime.root, &digest)
        for slot in watched { add(session.runtime.value(of: slot) ?? .null, &digest) }
    }

    func probed() throws -> String {
        let session = try open()
        var seen: Set<UInt64> = []
        for index in 0..<4 {
            step(session, index)
            var digest = Digest()
            scan(session, &digest)
            seen.insert(digest.state)
        }
        return seen.count > 1 ? name : "still-" + name
    }

    func workload() -> Workload {
        do {
            let label = CommandLine.arguments.count == 4 ? CommandLine.arguments[2] : try probed()
            return Workload(label, iterations: iterations) {
                let session = try open()
                for index in 0..<20 { step(session, index) }
                return { index -> LoomLayoutSession in step(session, index + 20); return session }
            } digest: { scan($0, &$1) }
        } catch {
            let reason = "\(error)".unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "-" }.joined()
            return Workload("broken-" + name + "-" + reason.prefix(300), iterations: 1) { { (index: Int) -> Int in index } } digest: { $1.add($0 + 1) }
        }
    }
}

func shareLink(_ count: Int, _ file: String = "folder.sharelink.loom", _ label: String = "sharelink-tap") -> Screen {
    Screen(name: "\(label)-\(count)", file: file, watched: ["selectionOverrides", "button"], start: { runtime in
        runtime.set("folderName", .string("Friends"))
        runtime.set("includedIds", record(Dictionary(uniqueKeysWithValues: (0..<count).map { (id($0), Value.bool(true)) })))
        runtime.set("link", record(["title": .string("Friends"), "url": .string("https://t.me/addlist/abcdef"), "peers": list(count / 2) { .string(id($0 * 2)) }]))
        runtime.set("data", record(["ready": .bool(true), "peers": list(count) { index in
            record(["id": .string(id(index)), "title": .string(name(index)), "kind": .string("group"), "eligible": .bool(index % 10 != 9)])
        }]))
        runtime.handle("appear")
    }, change: { runtime, index in runtime.handle("pick", [.string(id(index * 13 % count / 10 * 10))]) })
}

func contacts(_ count: Int) -> Screen {
    func directory(_ step: Int) -> Value {
        record(["now": .int(1_798_000_000 + step), "timeDifference": .int(0), "items": list(count) { index in
            let online = (index + step) % 50 == 0
            return record(["id": .string(id(index)), "title": .string(name(index)), "avatar": .string("peer:" + id(index)), "isSelf": .bool(false),
                           "deleted": .bool(false), "scam": .bool(false), "fake": .bool(false), "verified": .bool(false), "premium": .bool(index % 4 == 0),
                           "hasEmojiStatus": .bool(false), "hasVerificationIcon": .bool(false),
                           "presence": record(["status": .string(online ? "online" : "offline"), "at": .int(online ? 1_798_000_300 : 1_797_000_000 + index * 911 % 90_000)])])
        }])
    }
    return Screen(name: "contacts-presence-\(count)", file: "contacts.list.loom", watched: ["data"], start: { runtime in
        runtime.set("visible", .bool(true))
        runtime.set("directory", directory(0))
    }, change: { runtime, index in runtime.set("directory", directory(index + 1)) })
}

func stream(_ count: Int) -> Screen {
    Screen(name: "stream-comment-\(count)", file: "stories.stream.messages.loom", watched: ["streamPlan"], start: { _ in }, change: { runtime, index in
        let messages = list(count) { offset in
            let at = index + offset
            return record(["id": .string("m\(at)"), "author": .string(id(at % 40)), "text": .string(name(at)), "stars": at % 9 == 0 ? .int(at % 50 + 1) : .null, "date": .int(at)])
        }
        runtime.handle("prepareStream", [record(["pinned": .list([]), "now": .int(index), "messages": messages, "minimum": .null, "top": .list([.string(id(1)), .string(id(2))]),
                                                 "animated": .bool(true), "time": .int(index), "me": .string("me")])])
    })
}

func stickers(_ label: String, saved: Int, _ file: String = "entertainment.stickers.loom") -> Screen {
    Screen(name: "\(label)-\(saved)", file: file, size: CGSize(width: 350, height: 520), watched: ["selected", "topSection"], start: { $0.set("packs", stickerPacks(0, saved: saved)) }, change: { runtime, index in
        runtime.set("viewport", record(["offset": .int(400 * (index % 12)), "key": .string("h.pack.0_\(index % 12)")]))
        runtime.handle("change", [.string("viewport")])
    })
}

func sticker(_ index: Int) -> Value {
    record(["id": .string(id(index)), "premium": .bool(index % 17 == 0), "w": .int(512), "h": .int(512), "label": .string("😀"), "token": .int(index), "set": .bool(true), "staticSticker": .bool(true)])
}

let installedPacks = list(40) { pack in
    record(["packId": .string("0_\(pack)"), "title": .string(name(pack)), "shortName": .string("pack\(pack)"), "cover": record(["firstItem": .bool(true)]), "items": list(40) { sticker(pack * 40 + $0) }])
}

func stickerPacks(_ step: Int, saved: Int) -> Value {
    record(["installed": installedPacks, "saved": list(saved) { sticker(3_000 + step + $0) }, "recent": list(20) { sticker(5_000 + step + $0) }, "favLimit": .int(5), "favPremiumLimit": .int(200), "premiumBlocked": .bool(false)])
}

func languages(_ count: Int) -> Screen {
    let queries = ["e", "en", "eng", "a", "an", "и", "Ма", "9", "te", ""]
    return Screen(name: "language-typing-\(count)", file: "settings.language.loom", start: { runtime in
        runtime.set("data", record(["current": .string("c1"), "baseLanguage": .string("en"), "saved": .list([]), "official": list(count) {
            record(["code": .string("c\($0)"), "title": .string(name($0)), "localized": .string(cyrillic[$0 % 8] + " \($0)")])
        }, "translateChats": .bool(true), "premium": .bool(true), "ignoredCodes": .list([]), "translationLanguages": .list([]), "rightToLeftLanguage": .bool(false), "rightToLeftInterface": .bool(false)]))
    }, change: { runtime, index in runtime.set("query", .string(queries[index % queries.count])) })
}

func timezones(_ count: Int) -> Screen {
    let queries = ["e", "eu", "a", "as", "+5", "10", "ber", "be", "i", ""]
    return Screen(name: "timezone-typing-\(count)", file: "business.timezones.loom", start: { runtime in
        runtime.set("data", record(["ready": .bool(true), "selected": .null, "timezones": list(count) {
            record(["id": .string("z\($0)"), "title": .string(latin[$0 % 8] + "/\($0)"), "utcOffset": .int(($0 % 27 - 12) * 3_600 + ($0 % 7 == 0 ? 1_800 : 0))])
        }]))
    }, change: { runtime, index in runtime.set("query", .string(queries[index % queries.count])) })
}

func switcher(_ count: Int) -> Screen {
    func peer(_ index: Int) -> Value {
        record(["id": .string(id(index)), "peerId": .string(id(index)), "title": .string(name(index)), "kind": .string("peer"), "avatar": .string("peer:" + id(index)), "isSelf": .bool(false),
                "isVerified": .bool(false), "isScam": .bool(false), "isFake": .bool(false), "premium": .bool(false), "hasEmojiStatus": .bool(false), "hasVerificationIcon": .bool(false), "forum": .bool(false)])
    }
    return Screen(name: "switcher-results-\(count)", file: "quick.switcher.loom", watched: ["highlighted"], start: { _ in }, change: { runtime, index in
        runtime.set("list", record(["ready": .bool(true), "recent": list(15) { peer($0 + index) }, "peers": list(count) { peer($0 + index * 3) }, "me": .null, "accountsLimit": .int(3), "premiumBlocked": .bool(false)]))
    })
}

func inactive(_ count: Int) -> Screen {
    Screen(name: "inactive-tap-\(count)", file: "channel.inactive.loom", watched: ["selected"], start: { runtime in
        runtime.set("channels", list(count) { record(["id": .string(id($0)), "title": .string(name($0)), "lastActivityDate": .int(1_700_000_000 + $0 * 1_000)]) })
        for index in 0..<(count / 3) { runtime.handle("pick", [.string("_id_peer_" + id(index * 3))]) }
    }, change: { runtime, index in runtime.handle("pick", [.string("_id_peer_" + id(index % 9))]) })
}

func storage(_ count: Int) -> Screen {
    Screen(name: "storage-tick-\(count)", file: "storage.chats.loom", start: { _ in }, change: { runtime, index in
        runtime.set("chats", record(["ready": .bool(true), "editing": .bool(true), "peers": list(count) { row in
            record(["id": .string(id(row)), "peerId": .int(row * 7_919), "namespace": .int(row % 3), "title": .string(name(row)), "bytes": .int(row * 7_919 % 1_000 * 65_536),
                    "avatar": .string("peer:" + id(row)), "isSelf": .bool(false), "selected": .bool(row == index % count)])
        }]))
    })
}


func parsed(_ path: String) throws -> [String: Value] {
    guard case let .record(record)? = LoomJSON.decodeUTF8(try Data(contentsOf: file(path)), maxBytes: 1_000_000, maxNodes: 100_000) else { fatalError(path) }
    return Dictionary(uniqueKeysWithValues: zip(record.keys, record.values))
}

func fields(_ value: Value?) -> [String: Value] {
    guard case let .record(record)? = value else { return [:] }
    return Dictionary(uniqueKeysWithValues: zip(record.keys, record.values))
}

struct Fixture {
    let compile: () throws -> Document
    let state: [String: Value]
    let size: CGSize
    let libraries: LoomLibraries
    let ruler = Ruler()

    init(_ path: String, mock: String, scenario: String? = nil) throws {
        let source = try text(path), parts = try prelude()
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

func compiling(_ name: String, _ make: @escaping () throws -> Fixture) -> Workload {
    Workload("compile-" + name, iterations: 2) {
        let fixture = try make()
        return { _ in (fixture, try fixture.compile()) }
    } digest: { scan($0.0.open($0.1).runtime.root, &$1) }
}

func opening(_ name: String, _ make: @escaping () throws -> Fixture) -> Workload {
    Workload("open-" + name, iterations: 10) {
        let fixture = try make(), document = try fixture.compile()
        for _ in 0..<3 { _ = fixture.open(document) }
        return { _ -> LoomLayoutSession in fixture.open(document) }
    } digest: { scan($0.runtime.root, &$1) }
}

func updating(_ name: String, _ make: @escaping () throws -> Fixture, _ change: @escaping (LoomRuntime, Int) -> Void) -> Workload {
    Workload("update-" + name, iterations: 20) {
        let fixture = try make(), session = fixture.open(try fixture.compile())
        for step in 0..<20 { change(session.runtime, step); _ = session.layout(in: fixture.size) }
        return { step -> LoomLayoutSession in
            change(session.runtime, step + 20)
            _ = session.layout(in: fixture.size)
            return session
        }
    } digest: { scan($0.runtime.root, &$1) }
}

func again(_ value: Value) -> Value {
    switch value {
    case let .list(items): return .list(items.map(again))
    case let .record(record): return .record(LoomRecord(pairs: zip(record.keys, record.values).map { ($0, again($1)) }))
    default: return value
    }
}

func republish(_ slot: String) -> (LoomRuntime, Int) -> Void {
    { runtime, _ in runtime.set(slot, again(runtime.value(of: slot)!)) }
}

func with(_ value: Value, _ changes: [String: Value]) -> Value {
    guard case var .record(record) = value else { fatalError("not a record") }
    for (field, value) in changes { record[field] = value }
    return .record(record)
}

func rowChange(_ rows: Int, _ change: @escaping (Value, Int) -> Value) -> (LoomRuntime, Int) -> Void {
    { runtime, step in
        let value = again(runtime.value(of: "rows")!)
        var items = fields(value)["rest"]!.asList!
        let window = min(items.count, 6)
        for offset in 0..<min(rows, window) { items[(step + offset) % window] = change(items[(step + offset) % window], step) }
        runtime.set("rows", with(value, ["rest": .list(items)]))
    }
}

let settings = { try Fixture("fixtures/settings.root.loom", mock: "fixtures/settings.root.mock.json") }
let chats = { try Fixture("fixtures/chatlist.list.loom", mock: "fixtures/chatlist.list.desktop.mock.json") }
let history = { try Fixture("fixtures/chat.history.list.drawn.loom", mock: "fixtures/chat.history.list.drawn.mock.json") }
let peer = { try Fixture("fixtures/peer.info.page.loom", mock: "fixtures/peer.info.page.mock.json", scenario: "user") }

func bare(_ source: String) throws -> LoomLayoutSession {
    let session = LoomLayoutSession(document: try LoomCompiler.compile(source), state: [:], measurer: Ruler(), trust: .app, visibleRowsOnly: true)
    _ = session.layout(in: CGSize(width: 420, height: 720))
    return session
}

func made(_ name: String, _ function: String) -> Workload {
    Workload("made-" + name, iterations: 20) {
        let session = try bare("state a = 0\nstate out = []\n\(function)\non tick(step) { out = map(range(200), i => f(i, step)) }\nText(str(count(out)))")
        for step in 0..<20 { session.runtime.handle("tick", [.int(step)]) }
        return { step -> LoomLayoutSession in session.runtime.handle("tick", [.int(step + 20)]); return session }
    } digest: { add($0.runtime.value(of: "out") ?? .null, &$1) }
}

func ladders(_ name: String, bindings: Int, functions: Int, _ value: @escaping (Int) -> String) -> Workload {
    Workload("compile-" + name, iterations: 2) {
        let source = (0..<functions).map { number -> String in
            let lets = (0..<bindings).map { "    let v\($0) = \(value($0)) + \(number)\n" }.joined()
            let steps = (0..<bindings).map { "a == \($0) ? v\($0) : " }.joined()
            return "func f\(number)(a) {\n\(lets)    return \(steps)0\n}\n"
        }.joined() + "state n = 3\nText(str(\((0..<functions).map { "f\($0)(n)" }.joined(separator: " + "))))"
        return { _ in try LoomCompiler.compile(source) }
    } digest: { document, digest in
        let session = LoomLayoutSession(document: document, state: [:], measurer: Ruler(), trust: .app, visibleRowsOnly: true)
        _ = session.layout(in: CGSize(width: 420, height: 720))
        scan(session.runtime.root, &digest)
    }
}

struct Survey {
    var row: [String] = []

    init(_ path: String, _ parts: LoomCompiler.PreparedPrelude, _ registry: LoomLibraries) {
        let url = file(path).standardizedFileURL.resolvingSymlinksInPath()
        let base = url.deletingLastPathComponent()
        do {
            let document = try LoomCompiler.compile(try text(path), prelude: parts, libraries: registry, resources: LoomSVG.fileResolver(base: base), modules: LoomScreenBuild.moduleFiles(root: base), sourceID: url.path)
            var instructions = 0, functions = 0, framed = 0, moved: [String] = []
            var kernels = [0, 0], digests = [Digest(), Digest()]
            for (index, expression) in document.exprs.enumerated() {
                instructions += expression.code.count
                for (tier, speculate) in [true, false].enumerated() where expression.compiles {
                    guard VM.kernelListing(program: document.exprs, index: index, speculate: speculate) != nil else { continue }
                    kernels[tier] += 1
                    digests[tier].add(index)
                }
            }
            for (index, expression) in document.exprs.enumerated() where expression.isShared {
                functions += 1
                moved.append(document.symbols?.exprs[Int32(index)]?.name ?? "f\(index)")
            }
            for (index, action) in document.actions.enumerated() {
                let found = Survey.rewritten(action.ops, document)
                framed += found.count
                for name in found { moved.append("write:\(index):" + name) }
            }
            row = [document.exprs.count, instructions, document.encoded().count, functions, framed, kernels[0], kernels[1]].map(String.init) + digests.map { String($0.state, radix: 16) } + [moved.joined(separator: "+")]
        } catch {
            row = ["!" + "\(error)".unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "-" }.joined().prefix(90)]
        }
    }

    static func rewritten(_ ops: [ActionOp], _ document: Document) -> [String] {
        func calls(_ roots: [Int32]) -> Set<Int32> {
            var found = Set<Int32>(), seen = Set<Int32>(), pending = roots
            while let e = pending.popLast() {
                guard document.exprs.indices.contains(Int(e)), seen.insert(e).inserted else { continue }
                if document.exprs[Int(e)].isShared { found.insert(e) }
                for instruction in document.exprs[Int(e)].code {
                    switch instruction {
                    case let .apply(f, _), let .each(_, f, _): pending.append(f)
                    default: break
                    }
                }
            }
            return found
        }
        var again = Set<Int32>()
        func read(_ roots: [Int32], _ called: inout Set<Int32>, _ stale: Set<Int32>) {
            let now = calls(roots)
            again.formUnion(now.intersection(stale))
            called.formUnion(now)
        }
        func walk(_ ops: [ActionOp], _ called: inout Set<Int32>, _ stale: inout Set<Int32>) {
            for op in ops {
                switch op {
                case let .set(_, e), let .append(_, e), let .remove(_, e): read([e], &called, stale); stale.formUnion(called)
                case let .setField(_, i, _, e), let .setIndex(_, i, e): read([i, e], &called, stale); stale.formUnion(called)
                case .toggle: stale.formUnion(called)
                case let .bind(e), let .setLocal(_, e), let .cancelTimer(e): read([e], &called, stale)
                case let .emit(_, args): read(args, &called, stale)
                case let .host(_, args): read(args, &called, stale); stale.formUnion(called)
                case let .animate(_, inner): walk(inner, &called, &stale)
                case let .ifElse(c, then, otherwise):
                    read([c], &called, stale)
                    var other = called, old = stale
                    walk(then, &called, &stale)
                    walk(otherwise, &other, &old)
                    called.formUnion(other)
                    stale.formUnion(old)
                case let .awaitHost(_, args, _, _, _, _, _): read(args, &called, stale)
                case let .awaitGroup(_, branches, _, _, _, _, _): read(branches.flatMap(\.args), &called, stale)
                case .timer, .jump: break
                }
            }
        }
        var called = Set<Int32>(), stale = Set<Int32>()
        walk(ops, &called, &stale)
        return again.sorted().map { document.symbols?.exprs[$0]?.name ?? "f\($0)" }
    }

    static func names() throws -> [String] {
        let parts = try prelude(), registry = try libraries()
        let paths = try sources(".").filter { $0 != "prelude.loom" }
        var names = ["survey"]
        for path in paths {
            let row = ([String(path.dropLast(5))] + Survey(path, parts, registry).row).joined(separator: ",")
            if names[names.count - 1].utf8.count + row.utf8.count > 60_000 { names.append("survey") }
            names[names.count - 1] += ";" + row
        }
        return names
    }
}

if FileManager.default.fileExists(atPath: file("survey.txt").path) {
    let names = CommandLine.arguments.count == 4 ? [CommandLine.arguments[2]] : try Survey.names()
    try count(names.map { Workload($0, iterations: 1) { { (index: Int) -> Int in index } } digest: { $1.add($0 + 1) } })
} else {
    let screens = [stickers("stickers-scroll", saved: 5), stickers("stickers-scroll", saved: 10), contacts(200), stream(60), languages(80), timezones(200), switcher(60), inactive(60), storage(100), shareLink(100)]
    try count([
        compiling("settings", settings), compiling("chatlist", chats), compiling("history", history), compiling("peer", peer),
        opening("settings", settings), opening("chatlist", chats), opening("history", history), opening("peer", peer),
        updating("settings-republish", settings, republish("data")), updating("chatlist-republish", chats, republish("rows")),
        updating("history-republish", history, republish("rows")), updating("peer-republish", peer, republish("rows")),
        updating("chatlist-badge", chats, rowChange(1) { with($0, ["badge": .string("\($1)")]) }),
        updating("chatlist-all-dates", chats, rowChange(6) { with($0, ["date": .string("10:\($1)")]) }),
        updating("chatlist-select", chats) { runtime, step in runtime.set("selected", .string("chat-\(step % 5 + 1)")) },
        made("taken", "func f(i, a) {\n    let s = i * a\n    let t = s + i\n    return i >= 0 ? s + t : a\n}"),
        made("record", "func f(i, a) {\n    let s = [\"x\": i, \"y\": a]\n    return i >= 0 ? [s.x, s.y, s.x + s.y] : []\n}"),
        made("text", "func f(i, a) {\n    let s = str(i) + \"-\" + str(a)\n    return i >= 0 ? upper(s) + s : \"\"\n}"),
        ladders("ladder", bindings: 60, functions: 40) { "a * \($0)" },
        ladders("chain", bindings: 60, functions: 40) { $0 == 0 ? "a" : "v\($0 - 1)" },
        ladders("lambdas", bindings: 30, functions: 40) { "sum(map(range(a), x => reduce(range(x), \($0), (s, y) => s + x * y)))" },
    ] + screens.compactMap { screen in
        let arguments = CommandLine.arguments
        return arguments.count < 4 || arguments[2].contains(screen.name) ? screen.workload() : nil
    })
}
