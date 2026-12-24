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

struct Screen {
    let document: Document
    let state: [String: Value]
    let size: CGSize
    let libraries: LoomLibraries
    let environment: Strings
    let ruler = Ruler()

    init(_ name: String, locale: String = "en_US", state extra: [String: Value] = [:], sources: [String: Value] = [:], weeks: Bool = false) throws {
        let path = name + ".loom"
        let source = try text(path)
        let url = file(path).standardizedFileURL.resolvingSymlinksInPath()
        let base = url.deletingLastPathComponent()
        let registry = try CountDriver.libraries()
        let mocked = try parsed(name + ".mock.json")
        var answers = fields(mocked["libraries"]).compactMapValues { fields($0)["value"] }
        for (key, value) in sources { answers[key] = value }
        for (name, answer) in answers {
            if registry.function(name, kind: .source) != nil {
                registry.implementSource(name) { _, _, emit in
                    emit(answer)
                    return {}
                }
            } else if registry.function(name, kind: .pure) != nil {
                registry.implement(name) { _ in answer }
            }
        }
        for action in ["ui.menu", "ui.toast"] { registry.implementAction(action) { _, _ in } }
        state = fields(mocked["state"]).merging(extra) { $1 }
        size = CGSize(width: mocked["width"]?.asDouble ?? 420, height: mocked["height"]?.asDouble ?? 720)
        libraries = registry
        environment = try Strings(locale)
        document = try LoomCompiler.compile(source, prelude: try LoomCompiler.PreparedPrelude(try preludeText().replacing("let chatDateCalendar = 0", with: "let chatDateCalendar = \(weeks ? 1 : 0)")), libraries: registry,
                                            resources: LoomSVG.fileResolver(base: base), modules: LoomScreenBuild.moduleFiles(root: base), sourceID: url.path)
    }

    func open() -> LoomLayoutSession {
        let session = LoomLayoutSession(document: document, state: state, measurer: ruler, environment: environment, libraries: libraries, trust: .app, visibleRowsOnly: true)
        _ = session.layout(in: size)
        if session.runAppearanceHandlers() { _ = session.layout(in: size) }
        return session
    }
}

func open(_ name: String, _ make: @escaping () throws -> Screen) -> Workload {
    Workload("open-" + name, iterations: 5) {
        let screen = try make()
        for _ in 0..<3 { _ = screen.open() }
        return { _ in screen.open() }
    } digest: { scan($0.runtime.root, &$1) }
}

func update(_ name: String, _ action: String, _ inputs: [[Value]], _ make: @escaping () throws -> Screen) -> Workload {
    Workload("update-" + name, iterations: 10) {
        let screen = try make()
        let session = screen.open()
        func run(_ index: Int) -> LoomLayoutSession {
            _ = session.runtime.handle(action, inputs[index % inputs.count])
            _ = session.layout(in: screen.size)
            return session
        }
        for index in 0..<20 { _ = run(index) }
        return run
    } digest: { scan($0.runtime.root, &$1) }
}

setenv("TZ", "Europe/Moscow", 1)

let currencies: Value = .list(["USD", "EUR", "RUB", "CNY", "AED", "JPY", "GBP", "KZT", "UAH", "BYN", "INR", "BRL", "TRY", "PLN", "CHF", "CAD", "AUD", "SGD", "HKD", "KRW", "THB", "VND", "IDR", "MYR", "PHP", "MXN", "ARS", "CLP", "COP", "ILS", "SAR", "EGP", "ZAR", "NGN", "KES", "SEK", "NOK", "DKK", "CZK", "HUF"].map { .string($0) })
let wallet = { () throws -> Screen in
    let home = fields(fields(try parsed("wallet.home.mock.json")["state"])["home"]).merging(["selectedCurrency": "USD", "currencies": currencies]) { $1 }
    return try Screen("wallet.home", state: ["home": .record(LoomRecord(home))], sources: ["payments.walletDashboard": .record(LoomRecord(home))])
}
let picker = { try Screen("calendar.picker") }
let history = { try Screen("calendar.modal") }
let weeks = { try Screen("calendar.modal", state: ["earliest": 1_700_000_000, "latest": 1_770_897_600], weeks: true) }
let ads = { try Screen("monetization.fragment_ads_info") }
let clause = "Отправляя сообщения, вы соглашаетесь не рассылать спам и не вводить людей в заблуждение. "
let terms = { () throws -> Screen in
    let marks: [Value] = (0..<6).map { ["start": .int($0 * 170 + 5), "end": .int($0 * 170 + 40), "kind": .string($0 % 2 == 0 ? "bold" : "url"), "url": "https://telegram.org"] }
    let data: Value = ["id": "1", "text": .string(String(repeating: clause, count: 12)), "entities": .list(marks), "active": true]
    return try Screen("auth.terms", state: ["data": data], sources: ["terms.state": data])
}
let stories = { () throws -> Screen in
    let items: [Value] = (0..<60).map { ["id": .string("s\($0)"), "storyId": .int($0), "art": "", "timestamp": .int(1_790_000_000 - $0 * 90_000), "own": true, "seenCount": .int(1_234 + $0 * 731)] }
    let data: Value = ["isMy": true, "standalone": true, "transparent": false, "items": .list(items)]
    return try Screen("stories.media.grid", state: ["data": data], sources: ["stories.mediaGrid": data])
}
func similar(_ offset: Int) -> Value {
    ["channels": .list((0..<30).map { ["id": .string("\(100 + $0)"), "title": .string("Mountain Weather \($0)"), "subscribers": .int(12_400 + $0 * 977 + offset), "verificationIcon": false] })]
}
func tabs(_ offset: Int) -> Value {
    .list((0..<8).map { ["id": .string("\($0)"), "title": .string("Folder \($0)"), "titleWidth": 50, "titleHeight": 16, "matchesSelection": .bool($0 == 0), "isAgents": false, "unreadCount": .int(1_200 * $0 + offset)] })
}
let folders = { try Screen("chatlist.folders", state: ["tabs": tabs(0)]) }

try count([
    open("calendar-picker", picker),
    update("calendar-picker-step", "step", [[false], [true]], picker),
    open("calendar-modal", history),
    update("calendar-modal-step", "step", [[false], [true]], history),
    open("calendar-weeks", weeks),
    update("calendar-weeks-wheel", "wheel", [[-1, false], [1, false]], weeks),
    open("ads-info", ads),
    open("terms", terms),
    update("wallet-menu", "rightButton", [[]], wallet),
    open("wallet-home", wallet),
    open("stories-grid", stories),
    open("similar-channels") { try Screen("channel.similar", state: ["data": similar(0)], sources: ["peers.recommendedChannels": similar(0)]) },
    update("folder-badges", "folders", [[tabs(0), true, true, "text"], [tabs(1), true, true, "text"]], folders),
    open("invite-links") {
        let data = fields(fields(try parsed("invite.links.mock.json")["libraries"])["peers.inviteLinks"])["value"] ?? .null
        return try Screen("invite.links", state: ["data": data, "now": 1_765_800_000])
    },
    open("poll-results") {
        let data = fields(fields(try parsed("poll.results.mock.json")["libraries"])["messages.pollVoters"])["value"] ?? .null
        return try Screen("poll.results", state: ["data": data])
    },
])
