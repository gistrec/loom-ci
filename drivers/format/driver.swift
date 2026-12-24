import Foundation
import LoomCompiler
import LoomCore

final class HostEnvironment: LoomEnvironment {
    let loomLocale: Locale
    let loomTimeZone: TimeZone

    init(_ locale: String, zone: String = "Europe/Moscow") {
        loomLocale = Locale(identifier: locale)
        loomTimeZone = TimeZone(identifier: zone)!
    }

    func localized(_ key: String) -> String {
        switch key {
        case "Peer.Status.Subscribers_other": return "%d subscribers"
        case "Peer.Status.Subscribers_one": return "%d subscriber"
        default: return key
        }
    }
}

final class SystemEnvironment: LoomEnvironment {
    func localized(_ key: String) -> String { key }
}

func add(_ value: Value, _ digest: inout Digest) {
    switch value {
    case .null: digest.add("null")
    case let .bool(flag): digest.add("bool"); digest.add(flag)
    case let .int(number): digest.add("int"); digest.add(number)
    case let .double(number): digest.add("double"); digest.add(number)
    case let .string(text): digest.add("string"); digest.add(text)
    case let .list(items):
        digest.add("list")
        digest.add(items.count)
        for item in items { add(item, &digest) }
    case let .record(record):
        digest.add("record")
        digest.add(record.count)
        for (key, item) in zip(record.keys, record.values) {
            digest.add(key)
            add(item, &digest)
        }
    case .spans: fatalError("no spans expected")
    }
}

let counts = (0..<100).map { index -> Int in
    let sizes = [87, 940, 1_234, 9_999, 15_420, 238_900, 1_204_551, 48_730_112]
    return sizes[index % sizes.count] + index * 7
}

func call(_ name: String, _ expression: String, environment: @escaping () -> LoomEnvironment, inputs: [Value]) -> Workload {
    Workload(name, iterations: 20) {
        let document = try LoomCompiler.compile("state values = []\nstate out = []\non run(list) { out = map(list, v => \(expression)) }\nText(\"\")")
        let runtime = LoomRuntime(document: document, environment: environment())
        let lists = [Value.list(inputs), Value.list(inputs.reversed())]
        return { index -> Value in
            _ = runtime.handle("run", [lists[index % 2]])
            return runtime.value(of: "out")!
        }
    } digest: { add($0, &$1) }
}

func channels(_ offset: Int) -> Value {
    [
        "mode": "directoryChannels",
        "accountPeerId": "1",
        "localChannels": .list((0..<100).map { index in
            [
                "id": .string("\(5_000 + index)"),
                "title": .string("Channel number \(index)"),
                "isChannel": true,
                "isVerified": .bool(index % 9 == 0),
                "unread": .int(index % 4),
                "subscribers": .int(counts[index] + offset),
            ]
        }),
    ]
}

func directory(_ name: String, _ locale: String, draws: Bool) -> Workload {
    Workload(name, iterations: 10) {
        let logic = try String(contentsOf: URL(fileURLWithPath: "chatlist.search-logic.loom"), encoding: .utf8)
        let rows = draws ? "List(spacing: 0) { for row in results key row.id { HStack(spacing: 8) { Circle().frame(width: 36, height: 36)\nVStack(alignment: .leading) { Text(row.title ?? \"\").lineLimit(1)\nText(row.status ?? \"\").lineLimit(1) } } } }" : "Text(\"\")"
        let document = try LoomCompiler.compile("""
        import logic from "./chatlist.search-logic.loom"
        state results = []
        on applyRaw(snapshot) { results = logic.buildRows(snapshot, false, true, [], false) }
        \(rows)
        """, modules: { path, _ in LoomModuleSource(id: path, text: logic) })
        let runtime = LoomRuntime(document: document, environment: HostEnvironment(locale))
        _ = runtime.flush()
        let snapshots = [channels(0), channels(1)]
        return { index -> Value in
            _ = runtime.handle("applyRaw", [snapshots[index % 2]])
            _ = runtime.flush()
            return runtime.value(of: "results")!
        }
    } digest: { add($0, &$1) }
}

let whole = counts.map(Value.int)
let negative = counts.map { Value.int(-$0) }
let fractions = counts.map { Value.double(Double($0) + 0.5) }
let dates = counts.indices.map { Value.int(1_766_500_000 - $0 * 40_111) }
let english = { HostEnvironment("en_US") }

try count([
    call("control-empty", "v", environment: english, inputs: whole),
    call("number-en", "formatNumber(v)", environment: english, inputs: whole),
    call("number-ru", "formatNumber(v)", environment: { HostEnvironment("ru_RU") }, inputs: whole),
    call("number-hi", "formatNumber(v)", environment: { HostEnvironment("hi_IN") }, inputs: whole),
    call("number-ar", "formatNumber(v)", environment: { HostEnvironment("ar") }, inputs: whole),
    call("number-negative-en", "formatNumber(v)", environment: english, inputs: negative),
    call("number-system-locale", "formatNumber(v)", environment: { SystemEnvironment() }, inputs: whole),
    call("library-number", "format.number(v)", environment: english, inputs: whole),
    call("control-fraction", "formatNumber(v, 1)", environment: english, inputs: fractions),
    call("control-currency", "formatCurrency(v, \"USD\")", environment: english, inputs: whole),
    call("control-date", "formatDate(v)", environment: english, inputs: dates),
    call("date-parts", "dateParts(v).day", environment: english, inputs: dates),
    directory("directory-rows-en", "en_US", draws: false),
    directory("directory-screen-en", "en_US", draws: true),
    directory("directory-screen-ru", "ru_RU", draws: true),
])
