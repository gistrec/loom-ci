import Foundation
import LoomCore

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
    case .spans: fatalError("JSON has no spans")
    }
}

struct Random: RandomNumberGenerator {
    var state: UInt64 = 1

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return (state ^ (state >> 33)) &* 0xff51_afd7_ed55_8ccd
    }
}

func plugin(_ name: String, iterations: Int = 5, _ text: @escaping () -> String) -> Workload {
    Workload(name, iterations: iterations) {
        let text = text()
        guard LoomJSON.parse(text) != nil else { fatalError("\(name): rejected, \(text.utf8.count) bytes") }
        return { _ in LoomJSON.parse(text)! }
    } digest: { add($0, &$1) }
}

try count([
    Workload("libraries", iterations: 3) {
        let data = try Data(contentsOf: URL(fileURLWithPath: "TelegramLibraries.json"))
        return { _ in LoomJSON.decodeUTF8(data, maxBytes: 4 << 20, maxNodes: 2_000_000, maxDepth: 48, strict: true)! }
    } digest: { add($0, &$1) },

    plugin("records") {
        let rows = (0..<260).map { index in
            #"{"id":\#(100_000 + index),"title":"Conversation number \#(index)","unread":\#(index % 7),"pinned":\#(index % 5 == 0),"date":\#(1_790_000_000 + index * 61),"author":{"id":\#(index * 17),"name":"Person \#(index)","online":\#(index % 2 == 0)},"score":\#(index).25,"photo":null}"#
        }
        return "[" + rows.joined(separator: ",") + "]"
    },

    plugin("two-kinds") {
        let rows = (0..<1_000).map { index in
            index % 2 == 0 ? #"{"id":\#(index),"kind":"text","body":"Message \#(index)"}"# : #"{"id":\#(index),"kind":"photo","w":640,"h":480}"#
        }
        return "[" + rows.joined(separator: ",") + "]"
    },

    plugin("coordinates") {
        var random = Random()
        let pairs = (0..<2_500).map { _ in "[\(Int.random(in: 0..<900, using: &random)).\(Int.random(in: 1_000..<9_999, using: &random)),\(Int.random(in: 0..<900, using: &random)).\(Int.random(in: 1_000..<9_999, using: &random))]" }
        return "[" + pairs.joined(separator: ",") + "]"
    },

    plugin("random-keys") {
        var random = Random()
        let rows = (0..<550).map { _ in
            "{" + (0..<6).map { index in "\"\(String(UInt32.random(in: 1_000_000...UInt32.max, using: &random), radix: 36))\(index)\":\(index)" }.joined(separator: ",") + "}"
        }
        return "[" + rows.joined(separator: ",") + "]"
    },

    plugin("strings") {
        "[" + (0..<1_800).map { "\"A plain string number \($0)\"" }.joined(separator: ",") + "]"
    },

    plugin("wide-record") {
        "{" + (0..<1_200).map { "\"field_number_\($0)\":\"value number \($0)\"" }.joined(separator: ",") + "}"
    },

    Workload("cyrillic", iterations: 5) {
        let messages = (0..<150).map { "Сообщение \($0): встречаемся завтра в половине седьмого у входа, возьми с собой билеты и зарядку" }
        let lengths = messages.map(\.unicodeScalars.count)
        let text = "[" + messages.map { "\"\($0)\"" }.joined(separator: ",") + "]"
        return { _ -> Value in
            guard let value = LoomJSON.parse(text), case let .list(items) = value, items.count == lengths.count else { fatalError("cyrillic: rejected") }
            for (item, length) in zip(items, lengths) {
                guard case let .string(message) = item, message.utf16.index(message.startIndex, offsetBy: 70) < message.endIndex, message.utf16.count == length else {
                    fatalError("cyrillic: wrong UTF-16 length")
                }
            }
            return value
        }
    } digest: { add($0, &$1) },
])
