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

/// A `let` in a view draws nothing, so a document with one more `let` has to give the same digest.
func scan(_ element: Element, _ digest: inout Digest) {
    if element.kind == .bind {
        for child in element.children { scan(child, &digest) }
        return
    }
    digest.add(Double(element.frame.minX)); digest.add(Double(element.frame.minY))
    digest.add(Double(element.frame.width)); digest.add(Double(element.frame.height))
    let style = element.style
    digest.add(style.text)
    digest.add(Double(style.opacity)); digest.add(Double(style.offsetY))
    digest.add(String(describing: style.background)); digest.add(String(describing: style.foreground))
    digest.add("(")
    for child in element.children { scan(child, &digest) }
    digest.add(")")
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


func merged(_ old: Value?, _ new: Value) -> Value {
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

/// A document that does not compile must not stop the others: its row says why instead of counting.
func guarded<Output>(_ make: () throws -> Output) -> Output? {
    do { return try make() } catch {
        if CommandLine.arguments.dropFirst().first == "hash" { print("NOT RUN: \(String(describing: error).prefix(300).replacing("\n", with: " "))") }
        return nil
    }
}

func open(_ name: String, _ make: @escaping () throws -> Screen) -> Workload {
    Workload("open-" + name, iterations: 3) {
        let screen = guarded(make)
        if screen != nil { for _ in 0..<3 { _ = screen?.open() } }
        return { _ in screen?.open() }
    } digest: { if let session = $0 { scan(session.runtime.root, &$1) } else { $1.add(false) } }
}

typealias Step = (Screen, LoomLayoutSession, Int) -> Void

func act(_ name: String, warm: Int = 20, _ make: @escaping () throws -> Screen, _ step: @escaping Step) -> Workload {
    Workload(name, iterations: 8) {
        let screen = guarded(make)
        let session = screen?.open()
        func run(_ index: Int) -> LoomLayoutSession? {
            guard let screen, let session else { return nil }
            step(screen, session, index)
            _ = session.layout(in: screen.size)
            return session
        }
        for index in 0..<warm { _ = run(index) }
        return { run($0 + warm) }
    } digest: { if let session = $0 { scan(session.runtime.root, &$1) } else { $1.add(false) } }
}

func handle(_ name: String, _ inputs: [[Value]]) -> Step {
    { _, session, index in _ = session.runtime.handle(name, inputs[index % inputs.count]) }
}
func emits(_ name: String, _ values: @autoclosure @escaping () -> [Value]) -> Step {
    var kept: [Value] = []
    return { screen, _, index in
        if kept.isEmpty { kept = values() }
        guard let emit = screen.host.emits[name] else {
            if CommandLine.arguments.dropFirst().first == "hash", index == 0 { print("NOBODY LISTENS: \(name)") }
            return
        }
        emit(kept[index % kept.count])
    }
}
func sets(_ name: String, _ values: [Value]) -> Step {
    { _, session, index in session.runtime.set(name, values[index % values.count]) }
}
/// Scrolls the tallest list, as the wheel does, and writes the bound offset.
func scrolls(_ step: CGFloat, bound: String? = nil) -> Step {
    { screen, session, index in
        var best: Element?
        session.runtime.root.forEachDescendant { if $0.kind == .scroll, $0.maxScrollOffset > (best?.maxScrollOffset ?? 0) { best = $0 } }
        guard let best else { return }
        let end = best.maxScrollOffset
        let y = (CGFloat(index + 1) * step).truncatingRemainder(dividingBy: max(1, end))
        best.scrollOffset = CGPoint(x: 0, y: y)
        if let bound { session.runtime.set(bound, .double(Double(y))) }
    }
}
func list(_ count: Int, _ make: (Int) -> Value) -> Value { .list((0..<count).map(make)) }

setenv("TZ", "Europe/Moscow", 1)

// Emoji panel: 8 sections with 1,400 emoji of the system, 40 recent ones, 40 installed packs of 100 and 12 dyed emoji.
let segments = LoomJSON.decodeUTF8(try Data(contentsOf: file("segments.json")), maxBytes: 1_000_000, maxNodes: 100_000)!
func animated(_ pack: Int, _ index: Int) -> Value {
    var r: [String: Value] = [:]
    r["id"] = .string("\(1000 + pack)_\(5_000_000 + pack * 1000 + index)")
    r["isAnimatedSticker"] = true
    r["isCustomEmoji"] = true
    r["isPremium"] = .bool(pack % 2 == 0)
    r["customText"] = .string(["😀", "❤", "👍🏻", "🔥"][index % 4])
    r["placeholder"] = false
    return .record(LoomRecord(r))
}
func pack(_ id: Int, _ size: Int) -> Value {
    var r: [String: Value] = [:]
    r["id"] = .string("\(1000 + id)")
    r["kind"] = .string(id < 40 ? "installed" : "featured")
    r["title"] = .string("Pack \(id)")
    r["count"] = .int(size)
    r["emojiPack"] = true
    r["hasPremium"] = .bool(id % 2 == 0)
    r["thumbnail"] = true
    r["hasCover"] = true
    r["items"] = list(size) { animated(id, $0) }
    return .record(LoomRecord(r))
}
let words = ["love", "approval", "disapproval", "cheers", "laughter", "astonishment", "sadness", "anger", "neutral", "doubt", "silly", "hi"]
let categories = list(words.count) { ["id": .string(words[$0]), "title": .string(words[$0]), "identifiers": ["❤", "😍", "😘", "🥰"]] }
func glyphs(_ segment: Int) -> [Value] { fields(segments.asList![segment])["glyphs"]!.asList! }
func emojiData(_ mode: String, recent: Int = 0) -> Value {
    let faces = glyphs(0)
    var r: [String: Value] = [:]
    r["ready"] = true
    r["mode"] = .string(mode)
    r["isPremium"] = true
    r["userIsPremium"] = true
    r["ignorePremium"] = false
    r["isSelfChat"] = false
    r["isGlass"] = true
    r["showsGlassSurface"] = false
    r["dark"] = false
    r["bottomInset"] = 50
    r["canDrag"] = true
    r["canSendLarge"] = false
    r["packs"] = list(40) { pack($0, 100) }
    r["previewBudget"] = 0
    r["categories"] = categories
    r["segments"] = segments
    r["recentEmoji"] = .list((0..<40).map { faces[($0 + recent) % faces.count] })
    r["skins"] = list(12) { ["base": faces[150 + $0], "modifier": "🏽"] }
    r["recentAnimated"] = list(24) { animated(50, $0 + recent) }
    r["topics"] = []
    r["topReactions"] = []
    r["recentReactions"] = []
    r["statusDefaults"] = []
    r["recentStatus"] = []
    r["featuredStatus"] = []
    r["statusSearch"] = []
    r["gifts"] = []
    r["timestamp"] = 0
    return .record(LoomRecord(r))
}
let emojiPath = "EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.emojies"
func emojiScreen(_ mode: String = "emoji") throws -> Screen {
    try Screen(emojiPath, state: ["width": 350, "height": 420, "data": emojiData(mode)], sources: ["stickers.emojiWindow": emojiData(mode), "emojiPanel.mediaSelection": []], respond: [
        "stickers.emojiKeywords": { arguments in
            let query = arguments.first?.asString ?? ""
            return query == "" ? .null : ["query": .string(query), "values": .list(Array(glyphs(0)[query.utf8.count * 7..<query.utf8.count * 7 + 40]))]
        },
        "stickers.emojiFound": { arguments in
            ["query": arguments[0], "values": arguments[1], "items": list(48) { animated(3, $0) }, "local": [], "infos": [], "entries": [], "loading": false, "more": false]
        }
    ], bare: true)
}

// Sticker panel: 100 installed packs of 60 stickers, 20 recent and 10 favourite ones.
func sticker(_ pack: Int, _ index: Int) -> Value {
    var r: [String: Value] = [:]
    r["id"] = .string("\(pack * 1000 + index)")
    r["token"] = .int(pack * 1000 + index)
    r["premium"] = .bool(index % 20 == 0)
    r["w"] = 512
    r["h"] = .int(index % 5 == 0 ? 400 : 512)
    r["label"] = "🔥"
    r["set"] = true
    r["staticSticker"] = false
    r["animatedSticker"] = true
    r["animated"] = true
    return .record(LoomRecord(r))
}
func grid(_ recent: Int, packs: Int = 100, size: Int = 60) -> Value {
    var r: [String: Value] = [:]
    r["installed"] = list(packs) { pack in ["packId": .string("p\(pack)"), "title": .string("Pack \(pack)"), "shortName": .string("pack\(pack)"), "cover": ["fileId": true], "items": list(size) { sticker(pack, $0) }] }
    r["recent"] = list(20) { sticker(7 + ($0 + recent) % 9, $0 + recent) }
    r["saved"] = list(10) { sticker(30, $0) }
    r["favLimit"] = 5
    r["favPremiumLimit"] = 200
    return .record(LoomRecord(r))
}
let stickersPath = "EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.stickers"
func stickers(_ packs: Int, _ size: Int) throws -> Screen {
    let start = grid(0, packs: packs, size: size)
    return try Screen(stickersPath, state: ["width": 350, "height": 420], sources: ["stickers.grid": start, "stickers.categories": categories, "account.isPremium": true, "stickerPanel.mediaViewport": .null], bare: true)
}
let stickerScreen = { try Screen(stickersPath, state: ["width": 350, "height": 420, "packs": grid(0)], sources: ["stickers.grid": grid(0), "stickers.categories": categories, "account.isPremium": true, "stickerPanel.mediaViewport": .null], bare: true) }
func found(_ start: Int) -> Value {
    var r: [String: Value] = [:]
    r["categorySearch"] = false
    r["relatedFinal"] = true
    r["relatedCount"] = 80
    r["related"] = list(80) { sticker(200 + start, $0) }
    r["premium"] = []
    r["local"] = ["infos": list(6) { ["packId": .string("p\($0 + start)"), "title": "Found", "installed": true, "count": 60] }, "entries": list(60) { ["packId": .string("p\($0 % 6 + start)"), "file": sticker($0 % 6 + start, $0)] }, "entryCount": 60]
    r["remote"] = ["infos": [], "entries": [], "entryCount": 0]
    return .record(LoomRecord(r))
}

// GIF panel: 200 saved GIFs and pages of 50.
func gif(_ index: Int) -> Value { ["id": .string("g\(index)"), "type": "gif", "hasMedia": true] }
let gifPath = "EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.gifs"
func savedGifs(_ start: Int) -> Value { ["items": list(200) { gif($0 + start) }, "limit": 200, "premiumLimit": 400] }
let gifScreen = { try Screen(gifPath, state: ["saved": savedGifs(0), "width": 350, "height": 420], sources: ["gifs.saved": savedGifs(0), "stickers.animatedEmoji": .null], bare: true) }

// Group call: 60 loaded participants, 6 of them speaking.
func participant(_ index: Int, _ speaking: Int) -> Value {
    var r: [String: Value] = [:]
    r["peerId"] = .string("\(100 + index)")
    r["title"] = .string("Participant Name \(index)")
    r["compactTitle"] = .string("Participant \(index)")
    r["avatar"] = .string("peer:\(100 + index)")
    r["verified"] = false
    r["scam"] = false
    r["fake"] = false
    r["premium"] = .bool(index % 3 == 0)
    r["hasEmojiStatus"] = false
    r["isChannel"] = false
    r["about"] = ""
    r["joined"] = .int(10 + index)
    r["joinedVideo"] = true
    r["muted"] = .bool(index > 8)
    r["canUnmute"] = true
    r["mutedByYou"] = false
    r["raisedHand"] = false
    r["speaking"] = .bool((index + speaking) % 10 == 0)
    r["isAdmin"] = .bool(index == 1)
    r["volume"] = .null
    r["audioSource"] = .int(1100 + index)
    r["presentationAudioSource"] = .null
    r["camera"] = .null
    r["cameraPaused"] = false
    r["screen"] = .null
    r["screenPaused"] = false
    return .record(LoomRecord(r))
}
func room(_ speaking: Int) -> Value {
    var r: [String: Value] = [:]
    r["width"] = 380
    r["height"] = 600
    r["title"] = "Design Sync"
    r["participantCount"] = 60
    r["isCreator"] = false
    r["videoAllowed"] = true
    r["isRecording"] = false
    r["isStream"] = false
    r["isConference"] = false
    r["scheduleTimestamp"] = .null
    r["subscribedToScheduled"] = false
    r["callStartedAt"] = 1_765_800_000
    r["networkState"] = "connected"
    r["windowIsFullscreen"] = false
    r["windowPinned"] = false
    r["encryptionKeyEmoji"] = []
    r["isMuted"] = true
    r["mutePermission"] = true
    r["raisedHand"] = false
    r["canManageCall"] = true
    r["hasVideo"] = false
    r["hasScreencast"] = false
    r["screencastDevice"] = .null
    r["sharingFailed"] = false
    r["presentationEndpoint"] = .null
    r["hasMessagesSetting"] = true
    r["commentsEnabled"] = true
    r["hasChat"] = true
    r["reactionsReady"] = false
    r["videoLimit"] = 30
    r["messageLimit"] = 128
    r["conferenceLimit"] = 10
    r["peer"] = ["peerId": "900", "title": "Design", "avatar": "peer:900", "isCreator": false, "isChannel": true]
    r["account"] = ["peerId": "100", "title": "Me", "compactTitle": "Me", "avatar": "peer:100", "verified": false, "scam": false, "fake": false, "premium": false, "hasEmojiStatus": false, "isChannel": false, "about": ""]
    r["participants"] = list(60) { participant($0, speaking) }
    r["invited"] = []
    r["activeVideos"] = []
    r["messages"] = []
    r["captions"] = []
    return .record(LoomRecord(r))
}
func levels(_ step: Int) -> Value {
    ["own": .double(Double(step % 5) / 10), "peers": .record(LoomRecord(Dictionary(uniqueKeysWithValues: (0..<6).map { ("\(100 + $0 * 10)", Value.double(Double((step + $0) % 7) / 10)) })))]
}
let roomPath = "GroupCallScreenUI/Sources/GroupCallScreenUI/Loom/calls.groupcall"
let roomScreen = { try Screen(roomPath, state: ["width": 380, "height": 600], sources: ["calls.room": room(0), "calls.levels": levels(0), "calls.connection": .null, "time.now": .null], bare: true) }

// Recent calls: 200 groups.
func recentCalls(_ start: Int) -> Value {
    var r: [String: Value] = [:]
    r["ready"] = true
    r["calls"] = list(200) { ["id": .string("c\($0 - start)"), "peerId": .string("\(100 + $0)"), "title": .string("Person Name \($0)"), "peerName": "Person", "action": ["kind": "phone", "discardReason": .int($0 % 4)], "timestamp": .int(1_789_990_000 - ($0 - start) * 40_000), "avatar": "peer:1", "incoming": .bool($0 % 2 == 0), "firstPhoneDuration": .int($0 * 13), "isVerified": .bool($0 % 9 == 0), "messageIds": [.string("m\($0 - start)")]] }
    return .record(LoomRecord(r))
}
let callsPath = "CallsUI/Sources/CallsUI/Loom/calls.recent"
let callsScreen = { try Screen(callsPath, state: ["data": recentCalls(0), "width": 380, "height": 700], sources: ["calls.recent": recentCalls(0), "time.now": 1_790_000_000]) }

// Stars: 100 transactions.
func ledger(_ rows: Int) -> Value {
    var r: [String: Value] = [:]
    r["blurEnabled"] = false
    r["currency"] = "stars"
    r["source"] = "account"
    r["suffix"] = ""
    r["peerTitle"] = ""
    r["giftAvatar"] = ""
    r["balance"] = .int(1_520 + rows)
    r["tonTopUpAvailable"] = false
    r["canWithdraw"] = true
    r["options"] = .null
    r["isLoading"] = false
    r["canLoadMoreSubscriptions"] = false
    r["canLoadMoreTransactions"] = true
    r["subscriptions"] = list(3) { ["key": .string("s\($0)"), "cancelled": false, "observedAt": 1_790_000_000, "renewDate": .int(1_790_500_000 + $0), "peerTitle": "Channel", "title": "Channel", "amount": 250, "avatar": "peer:1"] }
    r["transactions"] = list(rows) { ["key": .string("t\($0)"), "currency": "stars", "amount": .int(($0 % 2 == 0 ? 1 : -1) * (50 + $0 * 25)), "nanos": 0, "source": "peer", "peerTitle": .string("Person \($0)"), "avatar": "peer:1", "date": .int(1_789_000_000 - $0 * 5000), "gift": .bool($0 % 3 == 0)] }
    return .record(LoomRecord(r))
}
let starsPath = "StarsUI/Sources/StarsUI/Loom/stars.list"
let starsScreen = { try Screen(starsPath, state: ["data": ledger(100)], sources: ["payments.ledger": ledger(100), "time.now": 1_790_000_000]) }

// Gifts: cards of the catalogue, of a profile and of the market.
let palette: Value = ["dark": false, "accent": "#0088ffff", "background": "#ffffffff", "text": "#000000ff"]
func gift(_ index: Int, profile: Bool, market: Bool = false) -> Value {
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
func inventory(_ count: Int, _ selected: Int = -1) -> Value {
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
let inventoryPath = "StarsUI/Sources/StarsUI/Loom/stars.peer_gifts"
let inventoryScreen = { try Screen(inventoryPath, state: ["data": inventory(100), "width": 420, "height": 700], sources: ["gifts.inventory": inventory(100)]) }
let catalogue: Value = ["ready": true, "gifts": list(120) { gift($0, profile: false) }, "collectibles": list(30) { gift($0, profile: true) }, "products": [], "peerName": "Alice"]
let giftingScreen = { try Screen("StarsUI/Sources/StarsUI/Loom/stars.gifting", state: ["catalog": catalogue, "height": 700], sources: ["gifts.catalog": catalogue, "time.now": 1_790_000_000]) }
func market(_ count: Int) -> Value {
    var r: [String: Value] = [:]
    r["ready"] = true
    r["market"] = true
    r["loading"] = false
    r["hasListingState"] = true
    r["sorting"] = "date"
    r["stars"] = 100
    r["selected"] = []
    r["selectedCollections"] = []
    r["currencies"] = ["stars", "ton"]
    r["selectedCurrencies"] = []
    r["listingCount"] = 48_120
    r["groupingSeparator"] = ","
    r["decimalSeparator"] = "."
    r["collections"] = list(100) { ["id": .string("\($0)"), "name": .string("Collection \($0)"), "count": 200] }
    r["attributes"] = list(60) { ["id": .string("model:\($0)"), "name": "Model"] }
    r["listings"] = list(count) { gift($0, profile: false, market: true) }
    return .record(LoomRecord(r))
}
let marketScreen = { try Screen("StarsUI/Sources/StarsUI/Loom/stars.marketplace", state: ["data": market(60), "height": 700], sources: ["gifts.resale": market(60)]) }

// Wallet: 100 transactions, 40 currencies.
func transaction(_ index: Int) -> Value {
    var r: [String: Value] = [:]
    r["tx"] = .string("tx-\(index)")
    r["history"] = true
    r["kind"] = "transfer"
    r["peer"] = index % 3 == 0 ? ["kind": "address", "address": "UQBy4mR3kV0p9QwErTyUiOpAsDfGhJkLzXcVbNm1234567"] : ["kind": "user", "name": .string("Person \(index)"), "avatar": "peer:1"]
    r["direction"] = .string(index % 2 == 0 ? "incoming" : "outgoing")
    r["status"] = "completed"
    r["rawAmount"] = .int(12_345_678_900 + index * 1_000_003)
    r["timestamp"] = .int(1_789_000_000 - index * 40_000)
    return .record(LoomRecord(r))
}
func dashboard(_ first: Int) -> Value {
    let codes = ["USD", "EUR", "RUB", "CNY", "AED", "JPY", "GBP", "KZT", "UAH", "BYN", "INR", "BRL", "TRY", "PLN", "CHF", "CAD", "AUD", "SGD", "HKD", "KRW", "THB", "VND", "IDR", "MYR", "PHP", "MXN", "ARS", "CLP", "COP", "ILS", "SAR", "EGP", "ZAR", "NGN", "KES", "SEK", "NOK", "DKK", "CZK", "HUF"]
    var r: [String: Value] = [:]
    r["ready"] = true
    r["phase"] = "wallet"
    r["hasAddress"] = true
    r["resolvingSigningAccess"] = false
    r["twoStepAuth"] = ["password": true, "unconfirmedEmail": false]
    r["canLoadMoreCollectibles"] = false
    r["collectibles"] = []
    r["transactions"] = list(100) { transaction($0 - first) }
    r["canLoadMore"] = true
    r["loadingMore"] = false
    r["minimumAmount"] = "10000000"
    r["freeTransfers"] = 3
    r["selectedCurrency"] = "USD"
    r["currencies"] = .list(codes.map { .string($0) })
    r["balance"] = 12_500_000_000
    r["address"] = "UQBy4mR3kV0p9QwErTyUiOpAsDfGhJkLzXcVbNm1234567"
    return .record(LoomRecord(r))
}
let walletPath = "WalletUI/Sources/WalletUI/Loom/wallet.home"
let walletScreen = { try Screen(walletPath, state: ["home": dashboard(0), "showsAll": true, "opening": ["pending": false, "started": 0, "ends": 0], "width": 400, "height": 640], sources: ["payments.walletDashboard": dashboard(0)]) }
let cardScreen = { try Screen("WalletUI/Sources/WalletUI/Loom/wallet.card", scenario: "filled") }
let sendScreen = { try Screen("WalletUI/Sources/WalletUI/Loom/wallet.send", scenario: "peer", state: ["amountText": "12", "amountSel": [2, 2], "amountIntroDone": true]) }

// Players and other screens with frequent updates.
let videoScreen = { try Screen("GalleryUI/Sources/GalleryUI/Loom/gallery.video", state: ["controlsHidden": false, "viewWidth": 900, "viewHeight": 600]) }
func sample(_ index: Int) -> Value { ["status": "playing", "timestamp": .double(Double(index)), "duration": 600, "generationTimestamp": .double(1000 + Double(index) * 1.4), "seekId": 0, "baseRate": 1, "bufferingRanges": [["start": 0, "end": .double(Double(index + 40) / 600)]]] }
let storyScreen = { try Screen("StoriesUI/Sources/StoriesUI/Loom/stories.viewer.chrome", scenario: "pending", state: ["width": 400, "height": 700, "menuPending": false]) }
func storyFacts(_ index: Int) -> Value { var r: [String: Value] = [:]
    r["isSelf"] = false
    r["isBot"] = false
    r["title"] = .string("Person \(index)")
    r["peerId"] = .string("\(index)")
    r["position"] = .int(index % 9)
    r["total"] = 9
    r["date"] = .string("\(index % 50) minutes ago")
    r["canMute"] = true
    r["contacts"] = true
    r["repostName"] = "Channel"
    r["repostId"] = "5"
    return .record(LoomRecord(r)) }
let barScreen = { try Screen("CallsUI/Sources/CallsUI/Loom/calls.navigationbar") }
let peerCallScreen = { try Screen("PrivateCallScreen/Sources/Loom/call.peer", state: ["data": ["width": 720, "height": 560, "backingScale": 2, "peer": ["isUser": true, "firstName": "Alex", "lastName": "Morgan"], "callStatus": ["phase": "active", "start": 1_789_999_000, "reception": 4], "participants": [], "videos": [], "callStateKnown": true, "videoAvailable": true, "isMuted": true, "supportsConferenceCalls": true, "mouseInside": true, "secretKey": "🐶🍎🚗🎲", "avatar": "peer:1"]], sources: ["time.now": 1_790_000_000], bare: true) }
let reactionScreen = { try Screen("StarsUI/Sources/StarsUI/Loom/stars.reaction") }
let bidScreen = { try Screen("StarsUI/Sources/StarsUI/Loom/stars.auctionbid", scenario: "acquired", sources: ["time.now": 1_790_000_000]) }
let craftScreen = { try Screen("StarsUI/Sources/StarsUI/Loom/stars.gift.craft") }
let featuresScreen = { try Screen("PremiumUI/Sources/PremiumUI/Loom/premium.features") }

var workloads: [Workload] = []
workloads.append(open("emoji-panel") { try emojiScreen() })
workloads.append(act("emoji-panel-data", { try emojiScreen() }, emits("stickers.emojiWindow", [emojiData("emoji", recent: 1), emojiData("emoji", recent: 2)])))
workloads.append(act("emoji-panel-tab", { try emojiScreen() }, handle("selectPackTab", [["1003"], ["1020"]])))
workloads.append(act("emoji-panel-scroll", { try emojiScreen() }, scrolls(380, bound: "offset")))
workloads.append(act("emoji-panel-typing", { try emojiScreen() }) { _, session, index in
    let query = String("smiling".prefix(index % 6 + 1))
    session.runtime.set("query", .string(query))
    _ = session.runtime.handle("queryChanged", [.string(query)])
})
workloads.append(open("reaction-panel") { try emojiScreen("reactions") })
workloads.append(open("sticker-panel", stickerScreen))
workloads.append(act("sticker-panel-recent", stickerScreen, emits("stickers.grid", [grid(1), grid(2)])))
workloads.append(act("sticker-panel-tab", stickerScreen, handle("selectTab", [["pack.p10"], ["pack.p60"]])))
workloads.append(act("sticker-panel-scroll", stickerScreen) { screen, session, index in
    scrolls(380, bound: "offset")(screen, session, index)
    screen.host.emits["stickerPanel.mediaViewport"]?(["key": .string("l.pack.p\(index % 100).0"), "offset": .int(index * 380)])
})
workloads.append(act("sticker-panel-found", stickerScreen) { _, session, index in
    session.runtime.set("query", .string("fire\(index % 2)"))
    _ = session.runtime.handle("queryChanged", [""])
    _ = session.runtime.handle("searched", [session.runtime.value(of: "generation") ?? .null, found(index % 2 * 10), .int(index)])
})
workloads.append(open("gif-panel", gifScreen))
workloads.append(act("gif-panel-saved", gifScreen, emits("gifs.saved", [savedGifs(1), savedGifs(2)])))
workloads.append(act("gif-panel-scroll", gifScreen, scrolls(300, bound: "offset")))
workloads.append(act("gif-panel-page", warm: 0, gifScreen) { _, session, index in
    session.runtime.set("tab", "trending")
    session.runtime.set("pending", ["trending": 7])
    _ = session.runtime.handle("loaded", ["trending", "", .string("\(index)"), 7, list(50) { gif(1000 + index * 50 + $0) }, .string("\(index + 1)")])
})
workloads.append(open("group-call", roomScreen))
workloads.append(act("group-call-levels", roomScreen, emits("calls.levels", (0..<35).map(levels))))
workloads.append(act("group-call-speaker", roomScreen, emits("calls.room", (0..<10).map(room))))
workloads.append(act("group-call-scroll", roomScreen, scrolls(300)))
workloads.append(open("recent-calls", callsScreen))
workloads.append(act("recent-calls-minute", callsScreen, emits("time.now", [1_790_000_060, 1_790_086_460])))
workloads.append(act("recent-calls-new", callsScreen, emits("calls.recent", [recentCalls(1), recentCalls(0)])))
workloads.append(act("recent-calls-scroll", callsScreen, scrolls(500)))
workloads.append(open("stars-list", starsScreen))
workloads.append(act("stars-list-tab", starsScreen, sets("transactionMode", [1, 2, 0])))
workloads.append(act("stars-list-page", starsScreen, emits("payments.ledger", [ledger(140), ledger(100)])))
workloads.append(act("stars-list-scroll", starsScreen, scrolls(400, bound: "scrollOffset")))
workloads.append(open("gift-inventory", inventoryScreen))
workloads.append(act("gift-inventory-page", inventoryScreen, emits("gifts.inventory", [inventory(150), inventory(100)])))
workloads.append(act("gift-inventory-album", inventoryScreen, emits("gifts.inventory", [inventory(9, 1), inventory(9, 2)])))
workloads.append(act("gift-inventory-scroll", inventoryScreen, scrolls(400)))
workloads.append(open("gift-catalogue", giftingScreen))
workloads.append(act("gift-catalogue-filter", giftingScreen, handle("filterSelected", [["resale"], ["mine"], ["all"]])))
workloads.append(act("gift-catalogue-scroll", giftingScreen, scrolls(400)))
workloads.append(open("gift-market", marketScreen))
workloads.append(act("gift-market-page", marketScreen, emits("gifts.resale", [market(90), market(60)])))
workloads.append(act("gift-market-scroll", marketScreen, scrolls(400)))
workloads.append(open("wallet-full", walletScreen))
workloads.append(act("wallet-new-transaction", walletScreen, emits("payments.walletDashboard", [dashboard(1), dashboard(0)])))
workloads.append(act("wallet-tab", walletScreen, handle("selectTab", [["collectibles"], ["transactions"]])))
workloads.append(act("wallet-scroll", walletScreen, scrolls(400, bound: "offset")))
workloads.append(act("wallet-menu", walletScreen, handle("rightButton", [[]])))
workloads.append(act("wallet-card-frame", cardScreen) { _, session, index in
    session.runtime.set("surfaceClock", .double(Double(index) * 90)); _ = session.runtime.handle("change", ["surfaceClock"])
})
workloads.append(act("wallet-card-sway", cardScreen) { _, session, index in
    session.runtime.set("spinRate", 2); session.runtime.set("swayClock", .double(Double(index) * 16.7)); _ = session.runtime.handle("change", ["swayClock"])
})
workloads.append(act("wallet-send-key", sendScreen, handle("amountKey", [[["kind": "insert", "text": "3"]], [["kind": "command", "name": "deleteBackward:", "shift": false]]])))
workloads.append(act("wallet-send-frame", sendScreen) { _, session, index in
    if index % 12 == 0 { _ = session.runtime.handle("amountKey", [["kind": "insert", "text": .string("\(index % 9 + 1)")]]) }
    if index % 12 == 6 { _ = session.runtime.handle("amountKey", [["kind": "command", "name": "deleteBackward:", "shift": false]]) }
    session.runtime.set("amountClock", .double(Double(index) * 16.7)); _ = session.runtime.handle("change", ["amountClock"])
})
workloads.append(act("video-sample", videoScreen) { _, session, index in _ = session.runtime.handle("playerSample", [sample(index), ["videoRate": 1]]) })
workloads.append(act("story-next", storyScreen) { _, session, index in
    _ = session.runtime.handle("setHeader", [storyFacts(index), 376, true, ["liveW": 0, "liveH": 0]])
    _ = session.runtime.handle("playback", [.int(index % 9), true, 15, 0, false, ["seek": .int(index), "speed": 1, "duration": 15, "offset": 0, "begin": .int(index * 15)]])
})
workloads.append(act("call-bar-level", barScreen, handle("audio", [[0.1], [0.4], [0.7]])))
workloads.append(act("call-second", peerCallScreen, emits("time.now", (1...30).map { .int(1_790_000_000 + $0) })))
workloads.append(act("call-level", peerCallScreen, sets("level", [0.1, 0.4, 0.7])))
workloads.append(act("reaction-slide", reactionScreen, handle("slide", [[0.2], [0.5], [0.8]])))
workloads.append(act("auction-second", bidScreen, emits("time.now", (1...30).map { .int(1_790_000_000 + $0) })))
workloads.append(act("auction-slide", bidScreen, handle("sliderChanged", [[["progress": 0.2, "snap": false]], [["progress": 0.6, "snap": false]]])))
workloads.append(act("craft-frame", craftScreen, handle("tick", [[0.016]])))
workloads.append(act("premium-page", featuresScreen, handle("next", [["next", 0]])))
for (packs, size) in [(10, 30), (30, 40), (50, 50)] {
    workloads.append(open("size-stickers-\(packs)x\(size)") { try stickers(packs, size) })
    workloads.append(act("size-stickers-recent-\(packs)x\(size)", { try stickers(packs, size) }, emits("stickers.grid", [grid(1, packs: packs, size: size), grid(2, packs: packs, size: size)])))
}
for line in try text("sweep.txt").split(separator: "\n") {
    let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    workloads.append(open("doc-" + parts[0].split(separator: "/").last!) { try Screen(parts[0], scenario: parts[1]) })
}

// The same screens with the argument of the row component named by a `let` first, so that it is evaluated once.
let giftOnce = ("GiftCard(g: profileGiftTile(g),", "let shownGift = profileGiftTile(g)\nGiftCard(g: shownGift,")
let offerOnce = ("GiftCard(g: displayGift(g, true, false),", "let shownGift = displayGift(g, true, false)\nGiftCard(g: shownGift,")
let mediaOnce = ("else { MediaRow(row: formattedRow(row)) }", "else {\nlet shownRow = formattedRow(row)\nMediaRow(row: shownRow)\n}")
let mediaPath = "PeerMediaUI/Sources/PeerMediaUI/Loom/peermedia.list"
func media(_ kind: String, _ count: Int) throws -> Value {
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
        row["duration"] = .int(60 + index)
        row["postedAt"] = .int(1_790_000_000 - index * 40_000)
        row["bytes"] = .int(200_000 + index * 91_337)
        row["status"] = "remote"
        row["thumb"] = "icon.peerMediaDownloadFileStart"
        return .record(LoomRecord(row))
    }
    return .record(LoomRecord(r))
}
for (label, once) in [("today", false), ("once", true)] {
    let gifts = { try Screen(inventoryPath, state: ["data": inventory(100), "width": 420, "height": 700], sources: ["gifts.inventory": inventory(100)], rewrite: once ? giftOnce : nil) }
    let offers = { try Screen("StarsUI/Sources/StarsUI/Loom/stars.gifting", state: ["catalog": catalogue, "height": 700], sources: ["gifts.catalog": catalogue, "time.now": 1_790_000_000], rewrite: once ? offerOnce : nil) }
    workloads.append(open("argument-gifts-" + label, gifts))
    workloads.append(act("argument-gifts-scroll-" + label, gifts, scrolls(400)))
    workloads.append(act("argument-gifts-album-" + label, gifts, emits("gifts.inventory", [inventory(9, 1), inventory(9, 2)])))
    workloads.append(open("argument-offers-" + label, offers))
    workloads.append(act("argument-offers-filter-" + label, offers, handle("filterSelected", [["resale"], ["mine"], ["all"]])))
    for kind in ["file", "music", "voice"] {
        let rows = { try Screen(mediaPath, scenario: "paging", state: ["width": 420, "height": 700], sources: ["media.shared": try media(kind, 100)], rewrite: once ? mediaOnce : nil) }
        workloads.append(open("argument-\(kind)-" + label, rows))
        workloads.append(act("argument-\(kind)-scroll-" + label, rows, scrolls(400)))
    }
}

// The record that `GiftCardsLoom.record` builds for a gift in a profile, field by field, in accounts of three sizes.
// Every third gift is a plain one. The first six are pinned, every fifth collectible is for sale.
func profileGift(_ index: Int) -> Value {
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
func profile(_ total: Int) -> Value {
    var data = fields(inventory(1))
    data["gifts"] = list(total) { profileGift($0) }
    data["count"] = .int(total)
    data["inProfile"] = true
    return .record(LoomRecord(data))
}
// The grid has two columns below 411 points and three from there.
for (total, width) in [(3, 380), (9, 380), (30, 380), (100, 380), (30, 420), (100, 420)] {
    for (label, once) in [("today", false), ("once", true)] {
        let kept = profile(total)
        let make = { try Screen(inventoryPath, state: ["data": kept, "width": .int(width), "height": 700], sources: ["gifts.inventory": kept], rewrite: once ? giftOnce : nil) }
        let name = "real-gifts-\(total)-\(width)-\(label)"
        workloads.append(open(name, make))
        if total == 100 { workloads.append(act("real-gifts-scroll-\(width)-\(label)", make, scrolls(120))) }
        if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "hash", CommandLine.arguments[2] == "open-" + name {
            var cards = 0
            try make().open().runtime.root.forEachDescendant { if $0.style.id.hasPrefix("gift.0_") { cards += 1 } }
            print("CARDS \(cards) of \(total)")
        }
    }
}
try count(workloads)
