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

/// The same value with one small change, as an update from the account brings it.
func nudged(_ value: Value, _ step: Int) -> Value? {
    switch value {
    case let .bool(flag): return .bool(flag != (step % 2 == 0))
    case let .int(number): return .int(number + 1 + step % 2)
    case let .double(number): return .double(number + 1 + Double(step % 2))
    case let .list(items):
        let middle = items.count / 2
        guard items.indices.contains(middle), let changed = nudged(items[middle], step) else { return nil }
        var next = items
        next[middle] = changed
        return .list(next)
    case let .record(record):
        let pairs = Array(zip(record.keys, record.values))
        func size(_ value: Value) -> Int { if case let .list(items) = value { items.count } else { 0 } }
        let largest = pairs.indices.max { size(pairs[$0].1) < size(pairs[$1].1) }
        let order = (largest.map { size(pairs[$0].1) > 0 ? [$0] : [] } ?? [])
            + pairs.indices.filter { ["title", "bytes", "activityDate", "seconds", "unread", "percent", "total", "localized"].contains(pairs[$0].0) }
            + pairs.indices.filter { if case .int = pairs[$0].1 { true } else if case .double = pairs[$0].1 { true } else { false } }
            + pairs.indices.filter { if case .bool = pairs[$0].1 { pairs[$0].0 != "ready" && pairs[$0].0 != "loaded" && pairs[$0].0 != "loading" } else { false } }
        for index in order {
            let changed: Value? = if case let .string(text) = pairs[index].1 { .string(text + (step % 2 == 0 ? " a" : " b")) } else { nudged(pairs[index].1, step) }
            guard let changed else { continue }
            var next = pairs
            next[index].1 = changed
            return .record(LoomRecord(pairs: next))
        }
        return nil
    default: return nil
    }
}

final class Feeds { var emit: [String: (Value) -> Void] = [:] }

struct Doc {
    let id: String
    let folder: String
    let file: String
    var scenario = ""
    var size: CGSize?
    var grow: [(String, Int)] = []
    var state: [String: Value] = [:]
    var answers: [String: Value] = [:]
    var queries = ["a", "an", "ann", "an", "a", ""]
    var prepare: (LoomRuntime) -> Void = { _ in }
}

struct Page {
    let doc: Doc
    let document: Document
    let session: LoomLayoutSession
    let size: CGSize
    let feeds: Feeds

    func layout() { _ = session.layout(in: size) }

    func all(_ visit: (Element) -> Void) { session.runtime.root.forEachDescendant(visit) }

    func first(_ match: (Element) -> Bool, in root: Element? = nil) -> Element? {
        let element: Element = root ?? session.runtime.root!
        if match(element) { return element }
        for child in element.children { if let found = first(match, in: child) { return found } }
        return nil
    }

    func tapTarget(_ id: String) -> Element? {
        guard let named = first({ $0.style.id == id }) else { return nil }
        if let inner = first({ $0.style.onTap != nil && !$0.style.disabled }, in: named) { return inner }
        var node = named.parent
        while let current = node { if current.style.onTap != nil { return current }; node = current.parent }
        return nil
    }

    func field(_ id: String) -> Element? {
        first { ($0.kind == .textField || $0.kind == .searchField) && ($0.style.id == id || id == "any") && ($0.style.binding != nil || $0.style.onChange != nil) }
    }

    /// One interaction and the layout after it. False when the page has nothing to interact with.
    func step(_ action: Substring, _ argument: String, _ index: Int) -> Bool {
        let runtime = session.runtime
        switch action {
        case "tap":
            guard let target = tapTarget(argument), let tap = target.style.onTap else { return false }
            runtime.perform(action: tap, on: target)
        case "type":
            guard let field = field(argument) else { return false }
            let value = Value.string(doc.queries[index % doc.queries.count])
            if field.style.binding != nil { runtime.writeBinding(field, value) } else { runtime.perform(action: field.style.onChange!, on: field, arguments: [value]) }
            if doc.id == "root-search" { runtime.handle("change", [.string("query")]) }
        case "push":
            guard let source = document.sources.first(where: { document.state[Int($0.slot)].name == argument }), let emit = feeds.emit[document.functions[Int(source.function)]],
                  let next = nudged(runtime.value(of: argument) ?? .null, index) else { return false }
            emit(next)
        case "select":
            guard let source = document.sources.first(where: { document.state[Int($0.slot)].name == "chats" }), let emit = feeds.emit[document.functions[Int(source.function)]] else { return false }
            emit(chats(argument, selected: index % 8))
        case "scroll":
            guard let scroll = first({ $0.kind == .scroll && $0.maxScrollOffset > 0 }) else { return false }
            let next = scroll.scrollOffset.y + 400
            scroll.scrollOffset = CGPoint(x: 0, y: next > scroll.maxScrollOffset ? 0 : next)
        case "event":
            let parts = argument.split(separator: "~", omittingEmptySubsequences: false).map(String.init)
            let choices = parts.dropFirst().map { part -> Value in part.first == "#" ? .int(Int(part.dropFirst()) ?? 0) : .string(part) }
            guard runtime.handle(parts[0], choices.isEmpty ? [] : [choices[index % choices.count]]) else { return false }
        default: return false
        }
        layout()
        return true
    }
}

enum Shared {
    nonisolated(unsafe) static let world = World()
    nonisolated(unsafe) static let registry = try! libraries()
    nonisolated(unsafe) static let prelude = try! LoomCompiler.PreparedPrelude(preludeText())
    nonisolated(unsafe) static let names = ["Olivia Bennett", "Marcus Reed", "Мария Соколова", "Weekend Trips", "Анна Ким", "Book Club", "Иван Петров", "Noah Fischer", "Lisbon Friends", "Рабочий чат"]
}

struct Prepared {
    let doc: Doc
    let document: Document
    let state: [String: Value]
    let size: CGSize
    let feeds: Feeds
    let libraries: LoomLibraries

    func show() -> Page {
        let session = LoomLayoutSession(document: document, state: state, measurer: Ruler(), environment: Shared.world, libraries: libraries, trust: .app, visibleRowsOnly: true)
        session.runtime.activateSources()
        doc.prepare(session.runtime)
        let page = Page(doc: doc, document: document, session: session, size: size, feeds: feeds)
        page.layout()
        if session.runAppearanceHandlers() { page.layout() }
        return page
    }
}

func prepared(_ doc: Doc) throws -> Prepared {
    let path = "\(doc.folder)/Loom/\(doc.file)"
    let mocked = FileManager.default.fileExists(atPath: file(path + ".mock.json").path) ? try parsed(path + ".mock.json") : [:]
    let scenario = doc.scenario.isEmpty ? [:] : fields(fields(mocked["scenarios"])[doc.scenario])
    var state = fields(mocked["state"]).merging(fields(scenario["state"])) { $1 }
    var answers = fields(mocked["libraries"]).merging(fields(scenario["libraries"])) { $1 }.compactMapValues { fields($0)["value"] }
    for (route, count) in doc.grow {
        let keys = route.split(separator: "/").map(String.init)
        if let old = state[keys[0]] { state[keys[0]] = grown(old, keys.dropFirst(), count) }
        if let old = answers[keys[0]] { answers[keys[0]] = grown(old, keys.dropFirst(), count) }
    }
    state.merge(doc.state) { $1 }
    answers.merge(doc.answers) { $1 }
    let feeds = Feeds()
    let own = LoomLibraries.standard.merged(with: Shared.registry)
    for library in Shared.registry.libraries.values {
        for function in library.functions {
            switch function.kind {
            case .source where LoomLibraries.standard.function(function.name, kind: .source) == nil || answers[function.name] != nil:
                let answer = answers[function.name], name = function.name
                own.implementSource(name) { _, _, emit in
                    feeds.emit[name] = emit
                    if let answer { emit(answer) }
                    return {}
                }
            case .pure: if let answer = answers[function.name] { own.implement(function.name) { _ in answer } }
            case .action where LoomLibraries.standard.function(function.name, kind: .action) == nil: own.implementAction(function.name) { _, _ in }
            default: break
            }
        }
    }
    own.implement("app.wordTokens") { arguments in
        .list((arguments.first?.text ?? "").lowercased().split { !$0.isLetter && !$0.isNumber }.map { .list($0.utf16.map { .int(Int($0)) }) })
    }
    own.implement("app.formatPhone") { arguments in arguments.first ?? .null }
    own.implement("app.now") { _ in .int(1_798_000_000) }
    own.implement("app.dateMoment") { arguments in
        let at = Int(arguments.first?.asDouble ?? 0) + 10_800, second = at % 86_400
        let hours = second / 3_600, minutes = second / 60 % 60, day = at / 86_400
        let pairs: [(String, Value)] = [("start", .int(at - second - 10_800)), ("title", .string("Day \(day)")), ("today", .bool(day == 20_810)), ("hours", .int(hours)),
                                        ("minutes", .int(minutes)), ("seconds", .int(second % 60)), ("time", .string("\(hours):\(minutes)"))]
        return .record(LoomRecord(pairs: pairs))
    }
    let cache = file("compiled/\(doc.id).bin")
    let document: Document
    if let data = try? Data(contentsOf: cache) {
        document = try Document(data: data, limits: .bundled)
    } else {
        try? FileManager.default.createDirectory(at: file("compiled"), withIntermediateDirectories: true)
        let url = file(path + ".loom").standardizedFileURL.resolvingSymlinksInPath()
        let base = url.deletingLastPathComponent()
        let fresh = try LoomCompiler.compile(try text(path + ".loom"), prelude: Shared.prelude, libraries: own, resources: LoomSVG.fileResolver(base: base), modules: LoomScreenBuild.moduleFiles(root: base), sourceID: url.path)
        let data = fresh.encoded()
        try data.write(to: cache)
        document = try Document(data: data, limits: .bundled)
    }
    let size = doc.size ?? CGSize(width: mocked["width"]?.asDouble ?? 420, height: mocked["height"]?.asDouble ?? 720)
    return Prepared(doc: doc, document: document, state: state, size: size, feeds: feeds, libraries: own)
}

// ISO code, calling code and, after a dash, the prefixes that Telegram's country list gives for shared calling codes.
let dial = """
AC247 AD376 AE971 AF93 AG1-268 AI1-264 AL355 AM374 AO244 AR54 AS1-684 AT43 AU61 AW297 AZ994 BA387 BB1-246 BD880 BE32 BF226 BG359 BH973 BI257 BJ229 BM1-441 BN673 BO591 BQ599 BR55 BS1-242 BT975 BW267 BY375 BZ501 \
CA1-204-226-236-249-250-289-306-343-365-387-403-416-418-431-437-438-450-506-514-519-548-579-581-587-604-613-639-647-672-705-709-742-778-780-782-807-819-825-867-873-902-905 CD243 CF236 CG242 CH41 CI225 CK682 CL56 CM237 CN86 CO57 CR506 CU53 CV238 CW599-9 CY357 CZ420 DE49 DJ253 DK45 DM1-767 DO1-809-829-849 DZ213 EC593 EE372 EG20 ER291 ES34 ET251 FI358 FJ679 FK500 FM691 FO298 FR33 \
GA241 GB44 GD1-473 GE995 GF594 GH233 GI350 GL299 GM220 GN224 GP590 GQ240 GR30 GT502 GU1-671 GW245 GY592 HK852 HN504 HR385 HT509 HU36 ID62 IE353 IL972 IN91 IO246 IQ964 IR98 IS354 IT39 JM1-658-876 JO962 JP81 KE254 KG996 KH855 KI686 KM269 KN1-869 KP850 KR82 KW965 KY1-345 KZ7-6-7 LA856 LB961 LC1-758 LI423 LK94 LR231 LS266 LT370 LU352 LV371 LY218 \
MA212 MC377 MD373 ME382 MG261 MH692 MK389 ML223 MM95 MN976 MO853 MP1-670 MQ596 MR222 MS1-664 MT356 MU230 MV960 MW265 MX52 MY60 MZ258 NA264 NC687 NE227 NF672 NG234 NI505 NL31 NO47 NP977 NR674 NU683 NZ64 OM968 PA507 PE51 PF689 PG675 PH63 PK92 PL48 PM508 PR1-787-939 PS970 PT351 PW680 PY595 QA974 RE262 RO40 RS381 RU7 RW250 SA966 SB677 SC248 SD249 SE46 SG65 SH290 SI386 SK421 SL232 SM378 SN221 SO252 SR597 SS211 ST239 SV503 SX1-721 SY963 SZ268 \
TC1-649 TD235 TG228 TH66 TJ992 TK690 TL670 TM993 TN216 TO676 TR90 TT1-868 TV688 TW886 TZ255 UA380 UG256 US1 UY598 UZ998 VC1-784 VE58 VG1-284 VI1-340 VN84 VU678 WF681 WS685 XK383 YE967 YT262 ZA27 ZM260 ZW263
"""
let countries: [Value] = dial.split(whereSeparator: \.isWhitespace).map { entry -> Value in
    let iso = String(entry.prefix(2)), numbers = entry.dropFirst(2).split(separator: "-").map(String.init)
    let name = Locale(identifier: "en_US").localizedString(forRegionCode: iso) ?? iso
    let flag = String(String.UnicodeScalarView(iso.unicodeScalars.map { Unicode.Scalar(127_397 + $0.value)! }))
    let patterns: [Value] = ["RU", "US", "CA"].contains(iso) ? [.string("XXX XXX XXXX")] : [.string("XX XXX XXXX"), .string("9XX XXX XXX")]
    let prefixes: [Value] = numbers.dropFirst().map { Value.string($0) }
    let code: [(String, Value)] = [("code", .string(numbers[0])), ("patterns", .list(patterns)), ("prefixes", .list(prefixes))]
    let pairs: [(String, Value)] = [("id", .string(iso)), ("name", .string(name)), ("localizedName", .string(name)), ("sortName", .string(name.lowercased())), ("englishName", .string(name)),
                                    ("hidden", .bool(false)), ("flag", .string(flag)), ("countryCodes", .list([.string(numbers[0])])), ("codes", .list([.record(LoomRecord(pairs: code))]))]
    return .record(LoomRecord(pairs: pairs))
}
let phoneData: Value = ["ready": true, "locked": false, "error": "", "qrEnabled": true, "passkeyAvailable": true, "appName": "Telegram", "countries": .list(countries), "region": "AE", "entry": .null, "external": ""]

let tongues = ["en", "ar", "be", "ca", "hr", "cs", "nl", "fi", "fr", "de", "he", "hu", "id", "it", "kk", "ko", "ms", "no", "fa", "pl", "pt", "ro", "ru", "sr", "sk", "es", "sv", "tr", "uk", "uz", "vi", "af", "sq", "am", "hy", "az", "eu", "bn", "bs", "bg", "et", "gl", "ka", "el", "gu", "hi", "is", "ga", "ja", "kn", "km", "ky", "lo", "lv", "lt", "mk", "ml", "mr", "mn", "ne", "pa", "si", "sl", "so", "sw", "ta", "te", "th", "ur", "cy"]
func tongue(_ code: String, in locale: String) -> Value { .string(Locale(identifier: locale).localizedString(forLanguageCode: code) ?? code) }
let packs: [Value] = tongues.map { code -> Value in ["code": .string(code), "title": tongue(code, in: "en"), "localized": tongue(code, in: code)] }
let translations: [Value] = tongues.map { code -> Value in ["language": tongue(code, in: "en"), "codes": .list([.string(code)]), "localizationKey": .string("Translate.Language." + code)] }
let languageData: Value = ["current": "en", "baseLanguage": "en", "saved": [], "official": .list(packs), "translateChats": true, "premium": true, "ignoredCodes": ["en", "ru"], "rightToLeftLanguage": false, "rightToLeftInterface": true,
                           "translationLanguages": .list(translations)]

let settings = "SettingsUI", feature = "FeatureScreensUI", data = "DataUsageUI", auth = "AuthUI"
func catalog() throws -> Value {
    let page = try prepared(Doc(id: "search-match", folder: settings, file: "settings.search.match")).show()
    page.session.runtime.handle("catalog", [["canAddAccount": true, "proxyKinds": ["socks5"], "languages": .list(packs)]])
    let items = page.session.runtime.value(of: "entries") ?? .null
    page.session.runtime.handle("questions", [list(60) { ["title": .string("How do I use feature \($0) of my \(Shared.names[$0 % 10]) chat?"), "section": .string("Section \($0 / 10)"), "anchor": .string("q\($0)")] }])
    return ["items": items, "faq": page.session.runtime.value(of: "entries") ?? .null, "recentIds": .null]
}
let accounts: Value = list(3) { ["id": .string("\($0 + 1)"), "user": ["firstName": .string(Shared.names[$0]), "lastName": "", "phone": "15550100"], "avatar": .string("peer:\($0)"), "unread": .int(12 * $0), "premium": .bool($0 == 0), "title": .string(Shared.names[$0])] }
let root: Value = ["ready": true, "g": 1, "premiumBlocked": false, "header": ["user": ["firstName": "Anna", "lastName": "Mills", "phone": "442079460000", "username": "anna"], "username": "anna", "avatar": "avatar", "video": "", "markWidth": 0],
                   "accounts": accounts, "currentAccount": ["id": "1"], "addAccountCount": 1, "language": "English", "sessions": 7, "filters": true, "proxy": ["servers": 3, "enabled": true, "status": "online"], "isPremium": true,
                   "stars": ["units": 1250, "nanos": 0], "nanotons": 0, "hasPassport": true, "unread": 3, "decimalSeparator": ".", "groupingSeparator": ","]

func medium(_ index: Int, _ kind: String) -> Value {
    let pairs: [(String, Value)] = [("id", .string("m\(index)")), ("kind", .string(kind)), ("name", kind == "file" ? .string("Report \(index * 37 % 1_000).pdf") : .null), ("timestamp", .int(1_797_000_000 - index * 7_919)),
                                    ("bytes", .int(40_000 + index * 77_777)), ("size", .int(40_000 + index * 77_777)), ("selected", .bool(false))]
    return .record(LoomRecord(pairs: pairs))
}

let people: (latin: [String], cyrillic: [String]) = {
    func pairs(_ first: String, _ last: String) -> [String] {
        let last = last.split(separator: " ")
        return first.split(separator: " ").enumerated().flatMap { place, name in last.indices.map { "\(name) \(last[($0 * 7 + place) % last.count])" } }
    }
    return (pairs("Olivia Marcus Anna Noah Emma Liam Sofia Lucas Mia Ethan Clara Hugo Alice Oscar Nina Leo Julia Adam Eva Max", "Bennett Reed Fischer Novak Silva Moreau Rossi Kim Garcia Larsen Weber Costa Meyer"),
            pairs("Мария Иван Анна Олег Елена Дмитрий Ольга Сергей Наталья Павел Юлия Андрей Ирина Михаил Вера", "Соколова Петров Ким Смирнов Кузнецов Попова Волков Лебедев Морозова Новиков Егоров"))
}()

/// 300 chats, every third with a Russian name. `cyrillic` differs from `latin` only in the order of the first two chats.
func chats(_ order: String, selected: Int) -> Value {
    let peers = list(300) { row -> Value in
        let place = order == "cyrillic" && row < 2 ? 1 - row : row
        let title = place % 3 == 1 && order != "ascii" ? people.cyrillic[(place / 3 * 47) % people.cyrillic.count] : people.latin[(place * 101) % people.latin.count]
        let pairs: [(String, Value)] = [("id", .string("p\(row)")), ("peerId", .int(1_000 + row)), ("namespace", .int(0)), ("avatar", ""), ("title", .string(title)), ("isSelf", .bool(false)),
                                        ("bytes", .int(420_000_000 - place * 1_000_003 % 400_000_000)), ("selected", .bool(row == selected))]
        return .record(LoomRecord(pairs: pairs))
    }
    return ["ready": true, "editing": true, "peers": peers]
}

let big: [Doc] = [
    Doc(id: "chats", folder: data, file: "storage.chats", scenario: "editing", state: ["chats": chats("latin", selected: 0)]),
    Doc(id: "phone", folder: auth, file: "auth.phone", state: ["data": phoneData, "country": countries[2], "dialing": ["code": "971", "patterns": ["XX XXX XXXX"], "prefixes": []]],
        queries: ["5", "50", "501", "501 2", "501 23", "501 234"], prepare: { $0.handle("change", [.string("data")]) }),
    Doc(id: "phone-code", folder: auth, file: "auth.phone", state: ["data": phoneData], queries: ["+", "+4", "+44", "+4", "+7", "+77"], prepare: { $0.handle("change", [.string("data")]) }),
    Doc(id: "countries", folder: auth, file: "app.country_picker", answers: ["app.countries": .list(countries)]),
    Doc(id: "language", folder: settings, file: "settings.language", state: ["data": languageData], queries: ["e", "en", "eng", "en", "e", ""], prepare: { $0.handle("change", [.string("data")]) }),
    Doc(id: "root", folder: settings, file: "settings.root", state: ["data": root]),
    Doc(id: "sessions", folder: settings, file: "settings.sessions", grow: [("data/sessions", 20)]),
    Doc(id: "websites", folder: settings, file: "sessions.websites", grow: [("data/items", 20)]),
    Doc(id: "blocked", folder: settings, file: "settings.blocked", grow: [("data/peers", 200), ("data/ids", 200)]),
    Doc(id: "proxies", folder: settings, file: "proxy.list", grow: [("proxy.servers/saved", 20)]),
    Doc(id: "privacy-exceptions", folder: settings, file: "settings.privacy.exceptions", grow: [("data/items", 100)]),
    Doc(id: "notifications", folder: settings, file: "settings.notifications", state: [:]),
    Doc(id: "stickers", folder: settings, file: "stickers.installed", grow: [("packs", 60), ("emojiPacks", 20), ("featured", 20)]),
    Doc(id: "stickers-archived", folder: settings, file: "stickers.archived", grow: [("data/items", 100)]),
    Doc(id: "shortcuts-picker", folder: settings, file: "settings.shortcuts", scenario: "picker", grow: [("stored/commands", 120)], queries: ["c", "ch", "cha", "ch", "c", ""]),
    Doc(id: "channels", folder: settings, file: "settings.personalchannel"),
    Doc(id: "storage-chats", folder: data, file: "storage.chats", grow: [("chats/peers", 300)]),
    Doc(id: "storage-chats-editing", folder: data, file: "storage.chats", scenario: "editing", grow: [("chats/peers", 300)]),
    Doc(id: "storage-exceptions", folder: data, file: "storage.exceptions", grow: [("storage.exceptions/items", 50)]),
    Doc(id: "storage-revealed", folder: data, file: "storage.usage", scenario: "revealed"),
    Doc(id: "peers", folder: feature, file: "app.peer_picker", scenario: "multiple", size: CGSize(width: 360, height: 600), grow: [("list/items", 300)]),
    Doc(id: "group-members", folder: feature, file: "create.group.members", scenario: "selected", grow: [("list/items", 300)]),
    Doc(id: "share", folder: feature, file: "share.modal", size: CGSize(width: 360, height: 600), grow: [("items/rows", 200)]),
    Doc(id: "folders", folder: feature, file: "settings.folders", grow: [("data/filters", 10)]),
    Doc(id: "folder", folder: feature, file: "settings.folders.folder", scenario: "manyExpanded"),
    Doc(id: "date", folder: feature, file: "app.date_picker", size: CGSize(width: 330, height: 220), answers: ["peers.peer": ["id": "1", "isSelf": false, "presence": ["status": "online"]]], prepare: { $0.set("started", .bool(true)); $0.handle("applyDay", [1_798_003_600]) }),
    Doc(id: "media", folder: data, file: "storage.medialist", size: CGSize(width: 600, height: 700), state: ["tab": "files", "width": 600, "data": ["ready": true, "editing": true, "items": list(300) { medium($0, "file") }]]),
    Doc(id: "media-grid", folder: data, file: "storage.medialist", size: CGSize(width: 600, height: 700), state: ["tab": "media", "width": 600, "data": ["ready": true, "editing": true, "items": list(300) { medium($0, $0 % 5 == 0 ? "video" : "photo") }]]),
]

func smalls() -> [Doc] {
    var result: [Doc] = []
    for folder in [settings, auth, data, feature, "InputDataUI"] {
        let mocks = ((try? FileManager.default.contentsOfDirectory(atPath: file(folder + "/Loom").path)) ?? []).filter { $0.hasSuffix(".mock.json") }.sorted()
        for mock in mocks {
            let name = String(mock.dropLast(10))
            if ["audio.", "boost", "channel.a", "channel.e", "community", "recorder", "location", "widget", "calendar"].contains(where: { name.hasPrefix($0) }) { continue }
            result.append(Doc(id: name, folder: folder, file: name))
        }
    }
    return result
}

func all() throws -> [Doc] {
    var docs = big + smalls()
    if CommandLine.arguments.count == 2 || CommandLine.arguments[2].hasPrefix("root-search") {
        docs.append(Doc(id: "root-search", folder: settings, file: "settings.root", state: ["data": root, "searching": true], answers: ["account.settingsCatalog": try catalog()], queries: ["p", "pr", "pri", "priv", "pr", "a"]))
    }
    return docs
}

func operations(_ page: Page) -> [String] {
    var result: [String] = []
    var seen: Set<String> = []
    page.all { element in
        let id = element.style.id
        if !id.isEmpty, seen.insert(id).inserted {
            if (element.kind == .textField || element.kind == .searchField), page.field(id) != nil { result.append("type " + id) }
            else if result.count < 14, page.tapTarget(id) != nil { result.append("tap " + id) }
        }
    }
    if page.field("any") != nil, !result.contains(where: { $0.hasPrefix("type") }) { result.append("type any") }
    for source in page.document.sources { result.append("push " + page.document.state[Int(source.slot)].name) }
    result.append("scroll page")
    return result
}

func digest(_ page: Page) -> UInt64 { var result = Digest(); scan(page.session.runtime.root, &result); return result.state }

/// Tries every page and interaction once without counting and writes what happened next to the result of `count.py`.
func survey(_ docs: [Doc]) throws {
    try? FileManager.default.createDirectory(at: file("compiled"), withIntermediateDirectories: true)
    let clock = ContinuousClock()
    func milliseconds(_ times: Int, _ body: (Int) -> Void) -> Double {
        var least = Double.infinity
        for index in 0..<times {
            let taken = clock.measure { body(index) }.components
            least = min(least, Double(taken.seconds) * 1_000 + Double(taken.attoseconds) / 1e15)
        }
        return least
    }
    let out = file("../../out/survey.tsv")
    _ = FileManager.default.createFile(atPath: out.path, contents: nil)
    let writer = try FileHandle(forWritingTo: out)
    func log(_ parts: Any...) { writer.write(Data((parts.map { "\($0)" }.joined(separator: "\t") + "\n").utf8)) }
    for doc in docs {
        log("begin", doc.id)
        do {
            let ready = try prepared(doc)
            let page = ready.show()
            var elements = 0, words = 0
            page.all { elements += 1; words += $0.style.text.isEmpty ? 0 : 1 }
            log("open", doc.id, "", milliseconds(4) { _ in _ = ready.show() }, elements, words)
            for operation in operations(page) {
                let parts = operation.split(separator: " ", maxSplits: 1)
                let fresh = ready.show()
                var states: Set<UInt64> = [digest(fresh)]
                var works = true
                for index in 0..<3 where works { works = fresh.step(parts[0], String(parts[1]), index); states.insert(digest(fresh)) }
                guard works else { log("no", doc.id, operation); continue }
                log(states.count > 1 ? "changes" : "still", doc.id, operation, milliseconds(6) { _ = fresh.step(parts[0], String(parts[1]), $0) })
            }
        } catch { log("failed", doc.id, error) }
    }
    writer.closeFile()
}

/// `hash` runs come after all counting: keep the profiles of the base for a closer look.
func keepProfiles() {
    let folder = file("..").path, out = file("../../out").path
    for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasPrefix("callgrind.base") && !name.hasSuffix(".0") {
        try? FileManager.default.copyItem(atPath: folder + "/" + name, toPath: out + "/" + name)
    }
}

let arguments = CommandLine.arguments
let docs = try all()
if arguments.count == 2, !FileManager.default.fileExists(atPath: file("compiled/ready").path) {
    try survey(docs)
    FileManager.default.createFile(atPath: file("compiled/ready").path, contents: nil)
}
if arguments.count == 4, arguments[1] == "hash" { keepProfiles() }

try count(try text("operations.txt").split(separator: "\n").map { line in
    let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
    let doc = docs.first { $0.id == parts[0] }
    let label = line.map { $0.isLetter || $0.isNumber ? $0 : "-" }.map(String.init).joined()
    if parts[1] == "open" {
        return Workload(label, iterations: 4) {
            let ready = try prepared(doc!)
            for _ in 0..<2 { _ = ready.show() }
            return { _ in ready.show() }
        } digest: { scan($0.session.runtime.root, &$1) }
    }
    return Workload(label, iterations: 6) {
        let page = try prepared(doc!).show()
        for index in 0..<12 { _ = page.step(Substring(parts[1]), parts[2], index) }
        return { index in _ = page.step(Substring(parts[1]), parts[2], index); return page }
    } digest: { scan($0.session.runtime.root, &$1) }
})
