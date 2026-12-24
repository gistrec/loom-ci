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

func roster(_ count: Int) -> Screen {
    Screen(name: "roster-speaker-\(count)", file: "roster.loom", start: { _ in }, change: { runtime, index in
        func member(_ row: Int) -> Value {
            record(["peerId": .string(id(row)), "title": .string(name(row)), "compactTitle": .string(name(row)), "about": .string(""), "joined": .int(1_798_000_000 - row * 13),
                    "speaking": .bool(row == index % 10), "muted": .bool(row % 2 == 0), "camera": row % 25 == 0 ? .string("v\(row)") : .null, "screen": .null, "volume": .null])
        }
        runtime.set("call", record(["account": record(["peerId": .string(id(0)), "about": .string("")]), "participants": list(count, member), "invited": list(5) { member(count + $0) },
                                    "activeVideos": list(count / 25) { record(["endpoint": .string("v\($0 * 25)"), "mode": .string("list"), "order": .int($0)]) }, "isMuted": .bool(false)]))
    })
}

let screens = [
    shareLink(100), shareLink(200), shareLink(100, "sharelink.hoisted.loom", "sharelink-hoisted"), shareLink(200, "sharelink.hoisted.loom", "sharelink-hoisted"),
    stickers("stickers-scroll", saved: 5), stickers("stickers-scroll", saved: 10), stickers("stickers-sunk", saved: 5, "stickers.sunk.loom"), stickers("stickers-sunk", saved: 10, "stickers.sunk.loom"),
]
try count(screens.compactMap { screen in
    let arguments = CommandLine.arguments
    return arguments.count < 4 || arguments[2].contains(screen.name) ? screen.workload() : nil
})
