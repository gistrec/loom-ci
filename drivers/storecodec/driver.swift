import Foundation
import LoomCore
@testable import LoomStore

func varint(_ number: Int) -> Data { varint(UInt64(number)) }

func frame(_ message: String, _ fields: [String: Value]) -> Value {
    .record(["m": .string(message), "f": .record(LoomRecord(fields))])
}

func peer(_ i: Int, _ title: String) -> Value {
    .record(["id": .string("peer:0:\(700_000_000 + i * 7919)"), "kind": "user", "title": .string(title), "username": .string("user_name_\(i)"), "avatars": .list([])])
}

func chats(_ count: Int) -> Value {
    let titles = ["Семья", "Design review", "Мама", "Swift Developers Chat", "Иван Петров", "🌿 Garden club"]
    let items = (0..<count).map { i -> Value in
        let title = titles[i % titles.count]
        let id = "peer:0:\(700_000_000 + i * 7919)", time = 1_766_600_000 - i * 311, isUnread = i % 7 == 0
        let fields: [String: Value] = [
            "id": .string(id), "peerId": .string(id), "peer": peer(i, title), "title": .string(title), "lastMessageTimestamp": .int(time),
            "unreadCount": .int(isUnread ? i : 0), "isUnread": .bool(isUnread), "isMuted": .bool(i % 3 == 0), "isPinned": .bool(i < 4), "isForum": .bool(false),
            "unreadMentionCount": .int(0), "unreadReactionCount": .int(0), "unreadPollVoteCount": .int(0), "cursor": .string("c:\(time):\(i)"),
        ]
        return .record(LoomRecord(fields))
    }
    return frame("emit", ["sub": 4, "value": .record(["items": .list(items), "hasMore": true, "nextCursor": "c:1766584450:50"])])
}

func messages(_ count: Int, _ texts: [String]) -> Value {
    let items = (0..<count).map { i -> Value in
        var fields: [String: Value] = [
            "id": .string("message:0:777000:0:\(51_200 - i)"), "peerId": "peer:0:777000", "author": peer(i % 9, texts[i % 3]), "text": .string(texts[i % texts.count]),
            "timestamp": .int(1_766_600_000 - i * 97), "isIncoming": .bool(i % 3 != 0), "isRead": true, "isEdited": false, "isPinned": false, "replyCount": 0,
            "reactions": .list(i % 4 == 0 ? [.record(["key": "👍", "count": .int(i % 11), "isMine": false])] : []), "hasTranslation": false, "hasSummary": false,
            "entities": .list(i % 5 == 0 ? [.record(["kind": "url", "offset": 4, "length": 21])] : []), "media": .list([]),
        ]
        if i % 6 == 0 { fields["replyToMessageId"] = .string("message:0:777000:0:\(51_100 - i)") }
        return .record(LoomRecord(fields))
    }
    return frame("emit", ["sub": 7, "value": .record(["items": .list(items), "hasMore": true])])
}

let mixed = ["Анна", "Dmitry K.", "Ольга Сергеевна", "ok", "Привет! Ты сегодня придёшь на встречу? Мы начинаем в семь, адрес тот же.",
             "Sure, I will send the updated file tonight and we can look at it together tomorrow morning.", "👍", "Спасибо 🙏 всё получилось",
             "Ссылка: https://telegram.org/blog — почитай, там про новую версию и про то, что поменялось в настройках."]
let japanese = ["田中", "佐藤 花子", "鈴木", "はい", "今日の会議は七時から始まります。場所はいつもと同じです。", "了解しました、後でファイルを送りますね。明日の朝に一緒に確認しましょう。", "ありがとう 🙏"]
let config = Value.record(["enabled": true, "startHour": 9, "startMin": 0, "endHour": 18, "endMin": 30, "volume": 0.75, "mutedPeers": .list(["peer:0:7001", "peer:2:42"]), "label": "Рабочее время"])
let recents = Value.list((0..<8).map { .record(["kind": "query", "id": .string("query:moon \($0)"), "name": .string("Moon \($0)")]) })

func add(_ value: Value, _ digest: inout Digest) {
    switch value {
    case .null: digest.add(0 as UInt8)
    case let .bool(flag): digest.add(1 as UInt8); digest.add(flag)
    case let .int(number): digest.add(3 as UInt8); digest.add(number)
    case let .double(number): digest.add(4 as UInt8); digest.add(number)
    case let .string(text): digest.add(5 as UInt8); digest.add(text)
    case let .list(items):
        digest.add(6 as UInt8)
        digest.add(items.count)
        for item in items { add(item, &digest) }
    case let .record(record):
        digest.add(7 as UInt8)
        digest.add(record.count)
        for (key, item) in record { digest.add(key); add(item, &digest) }
    case let .spans(spans): digest.add(8 as UInt8); digest.add(spans.string)
    }
}

func add(_ data: Data, _ digest: inout Digest) {
    digest.add(data.count)
    for byte in data { digest.add(byte) }
}

func write(_ text: String, to out: inout Data) {
    out.append(varint(text.utf8.count))
    out.append(contentsOf: Array(text.utf8))
}

func write(_ value: Value, to out: inout Data) {
    switch value {
    case .null: out.append(0)
    case let .bool(flag): out.append(flag ? 2 : 1)
    case let .int(number):
        out.append(3)
        out.append(varint(UInt64(bitPattern: Int64((number << 1) ^ (number >> 63)))))
    case let .double(number):
        out.append(4)
        for shift in stride(from: 0, to: 64, by: 8) { out.append(UInt8(truncatingIfNeeded: number.bitPattern >> UInt64(shift))) }
    case let .string(text):
        out.append(5)
        write(text, to: &out)
    case let .spans(spans):
        out.append(5)
        write(spans.string, to: &out)
    case let .list(items):
        out.append(6)
        out.append(varint(items.count))
        for item in items { write(item, to: &out) }
    case let .record(record):
        out.append(7)
        out.append(varint(record.count))
        for (key, item) in record {
            write(key, to: &out)
            write(item, to: &out)
        }
    }
}

func written(_ value: Value) -> Data {
    var out = Data()
    write(value, to: &out)
    return out
}

func namespace(_ entries: [(String, Data)]) -> Data {
    var out = Data("LST1".utf8)
    out.append(varint(entries.count))
    for (key, data) in entries {
        write(key, to: &out)
        out.append(data)
    }
    return out
}

func varint(_ number: UInt64) -> Data {
    var number = number, out = Data()
    while number >= 128 { out.append(UInt8(number & 127) | 128); number >>= 7 }
    out.append(UInt8(number))
    return out
}

let words = ["", "id", "peer:2:42", "\u{feff}", "\u{feff}hello", "e\u{301}", "é", "\u{0}", "Привет, как дела?", "日本語のテキスト", "🔑", "\u{fffd}", "A longer line of plain text that never fits into a small string"]
let names = ["author", "count", "id", "isMuted", "language of the text", "title", "é", "語", "🔑"]
let marks: [UInt8] = [0, 1, 2, 5, 6, 7, 8, 0x61, 0x7f, 0x80, 0x9f, 0xa0, 0xbb, 0xbf, 0xc0, 0xd0, 0xe0, 0xed, 0xef, 0xf0, 0xf4, 0xff]

func value(_ depth: Int, _ random: inout Seeded) -> Value {
    switch Int.random(in: 0..<(depth > 5 ? 7 : 10), using: &random) {
    case 0: return .null
    case 1: return .bool(Bool.random(using: &random))
    case 2: return .int(Int.random(in: -200...200, using: &random))
    case 3: return .int(Int(truncatingIfNeeded: random.next()))
    case 4:
        let number = Double(bitPattern: random.next())
        return .double(number.isFinite ? number : -0.0)
    case 5, 6: return .string(words.randomElement(using: &random)!)
    case 7: return .list((0..<Int.random(in: 0...3, using: &random)).map { _ in value(depth + 1, &random) })
    case 8: return .record(record(keys(&random), depth, &random))
    default:
        let shared = keys(&random), other = keys(&random)
        return .list((0..<Int.random(in: 0...5, using: &random)).map { _ in .record(record(Int.random(in: 0..<4, using: &random) == 0 ? other : shared, depth + 1, &random)) })
    }
}

func keys(_ random: inout Seeded) -> [String] {
    var out: [String] = []
    for name in names where Int.random(in: 0..<3, using: &random) == 0 { out.append(name) }
    return out
}

func record(_ keys: [String], _ depth: Int, _ random: inout Seeded) -> LoomRecord {
    LoomRecord(shape: .of(sorted: keys), values: keys.map { _ in value(depth + 1, &random) })
}

func damage(_ data: Data, _ random: inout Seeded) -> Data {
    var bytes = [UInt8](data)
    for _ in 0..<Int.random(in: 1...3, using: &random) where !bytes.isEmpty {
        let at = Int.random(in: 0..<bytes.count, using: &random), byte = marks.randomElement(using: &random)!
        switch Int.random(in: 0..<5, using: &random) {
        case 0: bytes.remove(at: at)
        case 1: bytes.insert(byte, at: at)
        case 2: bytes.removeLast(bytes.count - at)
        default: bytes[at] = byte
        }
    }
    return Data(bytes)
}

enum Input {
    case decode(Data)
    case blob(Data)
    case encode(Value, limit: Int)
}

enum Output {
    case value(Value?)
    case blob([String: (Value, Data)]?)
    case data(Result<Data, LoomStoreError>)
}

func make(_ random: inout Seeded) -> (input: Input, damaged: Bool) {
    let item = value(0, &random), number = Value.int(Int.random(in: 0...1_000_000, using: &random)), isLone = Int.random(in: 0..<6, using: &random) == 0
    let whole = isLone ? item : .list([number, item]), isDamaged = Bool.random(using: &random)
    switch Int.random(in: 0..<4, using: &random) {
    case 0:
        return (.encode(whole, limit: Int.random(in: 0...(written(whole).count + 20), using: &random)), false)
    case 1:
        var entries = [("a", written(number))]
        for key in keys(&random) { entries.append((key, written(value(3, &random)))) }
        let blob = namespace(entries)
        return (.blob(isDamaged ? damage(blob, &random) : blob), isDamaged)
    default:
        let data = written(whole)
        return (.decode(isDamaged ? damage(data, &random) : data), isDamaged)
    }
}

func describe(_ input: Input, _ digest: inout Digest) {
    switch input {
    case let .decode(data): digest.add(0 as UInt8); add(data, &digest)
    case let .blob(data): digest.add(1 as UInt8); add(data, &digest)
    case let .encode(value, limit): digest.add(2 as UInt8); digest.add(limit); add(value, &digest)
    }
}

func run(_ input: Input) -> Output {
    switch input {
    case let .decode(data): return .value(LoomStoreCodec.decode(data))
    case let .blob(data): return .blob(LoomStoreCodec.decodeBlob(data, limits: LoomStoreLimits()))
    case let .encode(value, limit): return .data(LoomStoreCodec.encodeChecked(value, limit: limit))
    }
}

func add(_ output: Output, _ digest: inout Digest) {
    switch output {
    case let .value(value):
        digest.add(value != nil)
        if let value { add(value, &digest) }
    case let .blob(entries):
        digest.add(entries?.count ?? -1)
        for (key, entry) in (entries ?? [:]).sorted(by: { $0.key < $1.key }) {
            digest.add(key)
            add(entry.0, &digest)
            digest.add(entry.1.startIndex)
            add(entry.1, &digest)
        }
    case let .data(.success(data)): digest.add(true); add(data, &digest)
    case let .data(.failure(error)): digest.add(false); digest.add(error.rawValue)
    }
}

func reading(_ name: String, _ iterations: Int, _ make: @escaping () -> Value) -> Workload {
    Workload(name, iterations: iterations) {
        let data = written(make())
        return { _ in LoomStoreCodec.decode(data) }
    } digest: { add(.value($0), &$1) }
}

func writing(_ name: String, _ iterations: Int, _ make: @escaping () -> Value) -> Workload {
    Workload(name, iterations: iterations) {
        let value = make()
        return { _ in LoomStoreCodec.encodeChecked(value, limit: 4 << 20) }
    } digest: { add(.data($0), &$1) }
}

let call = { () -> Value in frame("call", ["call": 9, "name": "plugin.openChat", "args": .list(["peer:0:700007919"])]) }

let samples: [Value] = [config, recents, .double(1.5), .string("Buy milk"), .bool(true)]
let entries = (0..<60).map { index -> (String, Data) in ("item.\(100 + index)", written(samples[index % samples.count])) }
let rows = (0..<40).map { index -> LoomStoreRow in
    LoomStoreRow(id: Data((0..<32).map { UInt8(truncatingIfNeeded: index * 31 + $0 * 7) }), kind: .app, label: "screen.\(index)", bytes: index * 97, keys: index % 9, updated: 1_766_600_000 + index)
}

try compare([
    reading("read 12 chats", 50) { chats(12) },
    reading("read 50 chats", 20) { chats(50) },
    reading("read 100 messages", 10) { messages(100, mixed) },
    reading("read 100 Japanese messages", 10) { messages(100, japanese) },
    reading("read a call", 200) { call() },
    reading("read a completion", 200) { frame("complete", ["sub": 4]) },
    reading("read a config", 200) { config },
    reading("read an empty list", 200) { .list([]) },
    reading("read an empty record", 200) { .record(LoomRecord()) },
    reading("read a flag", 200) { .bool(true) },
    reading("read a decimal", 200) { 1.5 },
    reading("read a short string", 200) { "Buy milk" },
    reading("read a long string", 200) { .string(mixed[8]) },
    Workload("read a namespace", iterations: 20) {
        let blob = namespace(entries)
        return { _ in LoomStoreCodec.decodeBlob(blob, limits: LoomStoreLimits()) }
    } digest: { add(.blob($0), &$1) },
    writing("write 12 chats", 50) { chats(12) },
    writing("write 50 chats", 20) { chats(50) },
    writing("write 100 messages", 10) { messages(100, mixed) },
    writing("write 100 Japanese messages", 10) { messages(100, japanese) },
    writing("write a call", 200) { call() },
    writing("write a completion", 200) { frame("complete", ["sub": 4]) },
    writing("write a config", 200) { config },
    writing("write recent searches", 200) { recents },
    writing("write an empty list", 200) { .list([]) },
    writing("write an empty record", 200) { .record(LoomRecord()) },
    writing("write a flag", 200) { .bool(true) },
    writing("write a decimal", 200) { 1.5 },
    writing("write a short string", 200) { "Buy milk" },
    writing("write a long string", 200) { .string(mixed[8]) },
    Workload("write a namespace", iterations: 20) {
        return { _ in LoomStoreCodec.encodeBlob(entries, capacity: 8000) }
    } digest: { add($0, &$1) },
    Workload("write the registry", iterations: 20) {
        return { _ in LoomStore.encodeRegistry(rows) }
    } digest: { add($0, &$1) },
], random: RandomInputs(make, describe: describe, run: run, digest: { add($0, &$1) }))
