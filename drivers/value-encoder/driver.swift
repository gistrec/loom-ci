import Foundation
import LoomCore
import LoomTelegram

struct Source: RandomNumberGenerator {
    var seeded: Seeded
    let damaged: Bool
    mutating func next() -> UInt64 { seeded.next() }
    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    mutating func pick<T>(_ items: [T]) -> T { items[below(items.count)] }
    mutating func wide(_ n: UInt64) -> UInt64 { damaged && below(4) == 0 ? n | 1 << 63 : n >> 1 }
}

var trace = ""

struct AnyKey: CodingKey {
    let stringValue: String
    let intValue: Int?
    init(_ name: String, _ index: Int? = nil) { (stringValue, intValue) = (name, index) }
    init?(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { self.init("\(intValue)", intValue) }
}

struct Damage: Error { let id: Int }

func describe(_ path: [any CodingKey]) -> String { path.map { "\($0.stringValue)/\($0.intValue.map { String($0) } ?? "-")" }.joined(separator: ">") }

struct Erased: Encodable {
    let value: any Encodable
    func encode(to encoder: any Encoder) throws { try value.encode(to: encoder) }
}

struct Step { let kind: Int, key: AnyKey, value: any Encodable, children: [Step] }

func put<T: Encodable>(_ value: T, _ c: inout KeyedEncodingContainer<AnyKey>, _ key: AnyKey) throws { try c.encode(value, forKey: key) }
func put<T: Encodable>(_ value: T, _ c: inout any UnkeyedEncodingContainer) throws { try c.encode(value) }
func put<T: Encodable>(_ value: T, _ c: inout any SingleValueEncodingContainer) throws { try c.encode(value) }

func fill(_ c: inout KeyedEncodingContainer<AnyKey>, _ steps: [Step]) throws {
    var late: [(any Encoder, any Encodable)] = []
    for s in steps {
        trace += "k" + describe(c.codingPath) + ";"
        switch s.kind {
        case 1: try c.encodeNil(forKey: s.key)
        case 2:
            var inner = c.nestedContainer(keyedBy: AnyKey.self, forKey: s.key)
            try fill(&inner, s.children)
        case 3:
            var inner = c.nestedUnkeyedContainer(forKey: s.key)
            try fill(&inner, s.children)
        case 4:
            let encoder = c.superEncoder()
            trace += "s" + describe(encoder.codingPath) + ";"
            try s.value.encode(to: encoder)
        case 5: late.append((c.superEncoder(forKey: s.key), s.value))
        case 6:
            try c.encode(Int32(s.key.stringValue.utf8.count), forKey: s.key)
            try c.encodeIfPresent(Optional<Int64>.none, forKey: s.key)
            try c.encodeIfPresent(Optional(Float(0.1)), forKey: AnyKey(s.key.stringValue + "f"))
        default: try put(s.value, &c, s.key)
        }
    }
    for (encoder, value) in late { try value.encode(to: encoder) }
}

func fill(_ c: inout any UnkeyedEncodingContainer, _ steps: [Step]) throws {
    var late: [(any Encoder, any Encodable)] = []
    for s in steps {
        trace += "u\(c.count)" + describe(c.codingPath) + ";"
        switch s.kind {
        case 1: try c.encodeNil()
        case 2:
            var inner = c.nestedContainer(keyedBy: AnyKey.self)
            try fill(&inner, s.children)
        case 3:
            var inner = c.nestedUnkeyedContainer()
            try fill(&inner, s.children)
        case 4:
            let encoder = c.superEncoder()
            trace += "s" + describe(encoder.codingPath) + ";"
            try s.value.encode(to: encoder)
        case 5: late.append((c.superEncoder(), s.value))
        case 6:
            try c.encode(true)
            try c.encode(UInt16(9))
            try c.encode(contentsOf: [1.5, -0.0] as [Double])
        default: try put(s.value, &c)
        }
    }
    for (encoder, value) in late { try value.encode(to: encoder) }
}

struct Tree: Encodable {
    let shape: Int, id: Int, steps: [Step]
    func encode(to encoder: any Encoder) throws {
        trace += "e" + describe(encoder.codingPath) + "\(encoder.userInfo.count);"
        switch shape {
        case 0, 1, 2:
            var c = encoder.container(keyedBy: AnyKey.self)
            try fill(&c, steps)
        case 3, 4:
            var c = encoder.unkeyedContainer()
            try fill(&c, steps)
        case 5:
            var c = encoder.singleValueContainer()
            trace += "v" + describe(c.codingPath) + ";"
            for s in steps { if s.kind == 1 { try c.encodeNil() } else { try put(s.value, &c) } }
        case 6:
            var c = encoder.container(keyedBy: AnyKey.self)
            try fill(&c, steps)
            var d = encoder.container(keyedBy: AnyKey.self)
            try fill(&d, steps.reversed())
        case 7:
            var single = encoder.singleValueContainer()
            try single.encode(id)
            var list = encoder.unkeyedContainer()
            for s in steps { try put(s.value, &list) }
            if id % 2 == 0 {
                var c = encoder.container(keyedBy: AnyKey.self)
                for s in steps { try put(s.value, &c, s.key) }
            }
        case 8: break
        default:
            var c = encoder.container(keyedBy: AnyKey.self)
            try fill(&c, steps)
            throw Damage(id: id)
        }
    }
}

struct Form: Encodable {
    static let names = ["id", "title", "a", "w"]
    static let orders = [[0, 1, 2, 3], [0, 1, 3, 2], [0, 2, 1, 3], [0, 2, 3, 1], [0, 3, 1, 2], [0, 3, 2, 1], [1, 0, 2, 3], [1, 0, 3, 2], [1, 2, 0, 3], [1, 2, 3, 0],
                         [1, 3, 0, 2], [1, 3, 2, 0], [0], [0, 1], [0, 1, 2], [1, 0], []]
    let kind: Int, late: Bool, values: [any Encodable]

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        for place in Form.orders[kind] {
            let key = AnyKey(Form.names[place])
            guard late, place == 2 else {
                try put(values[place], &container, key)
                continue
            }
            var single = container.superEncoder(forKey: key).singleValueContainer()
            try single.encode(kind)
        }
    }
}

enum Name: String, Encodable, CaseIterable { case one, two = "второй", three = "" }
enum Code: Int16, Encodable, CaseIterable { case low = -5, high = 900 }
enum Choice: Encodable { case empty, pair(Int, String), named(value: UInt64) }

struct Everything: Encodable {
    let u: CGFloat, v: Rect, w: Value, x: [Int?], y: [String: Int32], z: [Float]
    var a: Int8?, b: Int16?, c: Int32?, d: Int64?, e: UInt8?, f: UInt16?, g: UInt32?, h: UInt64?, i: UInt?
    var j: Float?, k: Double?, l: Bool?, m: String?, n: Value?, o: [Value]?, p: CGFloat?, q: Name?, r: Code?, s: [String]?, t: Choice?
}

class Base: Encodable {
    let id: Int
    init(_ id: Int) { self.id = id }
}

final class Derived: Base {
    let name: String
    enum Keys: String, CodingKey { case name }
    init(_ id: Int, _ name: String) { self.name = name; super.init(id) }
    override func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(name, forKey: .name)
        try super.encode(to: c.superEncoder())
    }
}

struct Packed: BinaryInteger, Encodable {
    static var isSigned: Bool { true }
    var number: Int
    var words: Int.Words { number.words }
    var magnitude: UInt { number.magnitude }
    var bitWidth: Int { number.bitWidth }
    var trailingZeroBitCount: Int { number.trailingZeroBitCount }

    init(number: Int) { self.number = number }
    init(integerLiteral value: Int) { number = value }
    init?<T: BinaryInteger>(exactly source: T) {
        guard let number = Int(exactly: source) else { return nil }
        self.number = number
    }
    init?<T: BinaryFloatingPoint>(exactly source: T) {
        guard let number = Int(exactly: source) else { return nil }
        self.number = number
    }
    init<T: BinaryInteger>(_ source: T) { number = Int(source) }
    init<T: BinaryFloatingPoint>(_ source: T) { number = Int(source) }
    init<T: BinaryInteger>(truncatingIfNeeded source: T) { number = Int(truncatingIfNeeded: source) }
    init<T: BinaryInteger>(clamping source: T) { number = Int(clamping: source) }

    static func == (lhs: Packed, rhs: Packed) -> Bool { lhs.number == rhs.number }
    static func < (lhs: Packed, rhs: Packed) -> Bool { lhs.number < rhs.number }
    static func + (lhs: Packed, rhs: Packed) -> Packed { Packed(number: lhs.number + rhs.number) }
    static func - (lhs: Packed, rhs: Packed) -> Packed { Packed(number: lhs.number - rhs.number) }
    static func * (lhs: Packed, rhs: Packed) -> Packed { Packed(number: lhs.number * rhs.number) }
    static func / (lhs: Packed, rhs: Packed) -> Packed { Packed(number: lhs.number / rhs.number) }
    static func % (lhs: Packed, rhs: Packed) -> Packed { Packed(number: lhs.number % rhs.number) }
    static func *= (lhs: inout Packed, rhs: Packed) { lhs.number *= rhs.number }
    static func /= (lhs: inout Packed, rhs: Packed) { lhs.number /= rhs.number }
    static func %= (lhs: inout Packed, rhs: Packed) { lhs.number %= rhs.number }
    static func &= (lhs: inout Packed, rhs: Packed) { lhs.number &= rhs.number }
    static func |= (lhs: inout Packed, rhs: Packed) { lhs.number |= rhs.number }
    static func ^= (lhs: inout Packed, rhs: Packed) { lhs.number ^= rhs.number }
    static func <<= <RHS: BinaryInteger>(lhs: inout Packed, rhs: RHS) { lhs.number <<= rhs }
    static func >>= <RHS: BinaryInteger>(lhs: inout Packed, rhs: RHS) { lhs.number >>= rhs }
    static prefix func ~ (value: Packed) -> Packed { Packed(number: ~value.number) }

    func encode(to encoder: any Encoder) throws {
        var list = encoder.unkeyedContainer()
        try list.encode(number < 0)
        try list.encode(number.magnitude)
    }
}

final class Chain: Encodable {
    let id: Int, next: Chain?
    init(id: Int, next: Chain?) { (self.id, self.next) = (id, next) }
}

let texts = ["", "a", "id", "title", "x", "w", "é", "e\u{301}", "👋🏽", "Index 1", "super", "a longer string that is stored on the heap", "\u{0}", "\n\"", "ключ", "10", "9", "K", "\u{212A}", ";", "\u{37E}"]

extension Source {
    mutating func maybe<T>(_ value: T) -> T? { below(3) == 0 ? nil : value }

    mutating func bits() -> UInt64 {
        switch below(6) {
        case 0: return next()
        case 1: return UInt64(Int.max) &+ UInt64(below(3)) &- 1
        case 2: return .max
        case 3: return UInt64(below(256))
        default: return next() >> UInt64(below(64))
        }
    }

    mutating func double() -> Double {
        pick([0, -0.0, 1, .nan, .infinity, -.infinity, .leastNonzeroMagnitude, .greatestFiniteMagnitude, Double(bitPattern: next()), Double(below(1000)) / 8])
    }

    mutating func text() -> String { pick(texts) }

    mutating func value(_ depth: Int) -> Value {
        switch below(depth > 0 ? 7 : 5) {
        case 0: return .null
        case 1: return .bool(below(2) == 0)
        case 2: return .int(Int(bitPattern: UInt(truncatingIfNeeded: next())))
        case 3: return .double(double())
        case 4: return .string(text())
        case 5: return .list((0..<below(4)).map { _ in value(depth - 1) })
        default: return .record(LoomRecord(pairs: (0..<below(4)).map { _ in (text(), value(depth - 1)) }))
        }
    }

    mutating func list<T>(_ make: (inout Source) -> T) -> [T] {
        var out: [T] = []
        for _ in 0..<below(5) { out.append(make(&self)) }
        return out
    }

    mutating func everything() -> Everything {
        let n = bits()
        let frame = Rect(x: 1, y: double(), width: 3, height: 4), counts = [text(): Int32(truncatingIfNeeded: n)]
        let numbers: [Int?] = list { $0.maybe(3) }, floats: [Float] = list { Float($0.double()) }
        let choices: [Choice] = [.empty, .pair(3, "x"), .named(value: wide(n))]
        var out = Everything(u: CGFloat(double()), v: frame, w: value(2), x: numbers, y: counts, z: floats)
        out.a = maybe(Int8(truncatingIfNeeded: n))
        out.b = maybe(Int16(truncatingIfNeeded: n))
        out.c = maybe(Int32(truncatingIfNeeded: n))
        out.d = maybe(Int64(truncatingIfNeeded: n))
        out.e = maybe(UInt8(truncatingIfNeeded: n))
        out.f = maybe(UInt16(truncatingIfNeeded: n))
        out.g = maybe(UInt32(truncatingIfNeeded: n))
        out.h = maybe(wide(n))
        out.i = maybe(UInt(n >> 1))
        out.j = maybe(Float(double()))
        out.k = maybe(double())
        out.l = maybe(below(2) == 0)
        out.m = maybe(text())
        out.n = maybe(value(2))
        out.o = maybe(list { $0.value(1) })
        out.p = maybe(CGFloat(double()))
        out.q = maybe(pick(Name.allCases))
        out.r = maybe(pick(Code.allCases))
        out.s = maybe(list { $0.text() })
        out.t = maybe(pick(choices))
        return out
    }

    mutating func steps(_ depth: Int) -> [Step] {
        var out: [Step] = []
        for _ in 0..<below(below(12) == 0 ? 40 : 6) {
            let kind = below(12), index = below(3) == 0 ? below(9) : nil
            out.append(Step(kind: kind, key: AnyKey(index.map { "\($0)" } ?? text(), index), value: item(depth - 1), children: depth > 0 && (kind == 2 || kind == 3) ? steps(depth - 1) : []))
        }
        return out
    }

    mutating func item(_ depth: Int) -> any Encodable {
        let n = bits()
        if depth > 0, below(2) == 0 {
            switch below(9) {
            case 0, 1, 2: return Tree(shape: damaged && below(10) == 0 ? 9 : below(9), id: below(100), steps: steps(depth))
            case 3: return Erased(value: item(depth - 1))
            case 4: return list { Erased(value: $0.item(depth - 1)) }
            case 5: return [text(): Erased(value: item(depth - 1)), text() + "2": Erased(value: item(depth - 1))] as [String: Erased]
            case 6: return Optional(Erased(value: item(depth - 1)))
            case 7: return Form(kind: below(Form.orders.count), late: below(3) == 0, values: (0..<4).map { _ in item(depth - 1) })
            default: return everything()
            }
        }
        switch below(48) {
        case 0: return Int(truncatingIfNeeded: n)
        case 1: return Int8(truncatingIfNeeded: n)
        case 2: return Int16(truncatingIfNeeded: n)
        case 3: return Int32(truncatingIfNeeded: n)
        case 4: return Int64(truncatingIfNeeded: n)
        case 5: return UInt(truncatingIfNeeded: n >> 1)
        case 6: return UInt8(truncatingIfNeeded: n)
        case 7: return UInt16(truncatingIfNeeded: n)
        case 8: return UInt32(truncatingIfNeeded: n)
        case 9: return wide(n)
        case 10: return Int128(Int64(bitPattern: n)) * (damaged && below(5) == 0 ? 3 : 1)
        case 11: return UInt128(n >> 1)
        case 12: return double()
        case 13: return Float(double())
        case 14: return CGFloat(double())
        case 15: return Float16(double())
        case 16: return below(2) == 0
        case 17: return text()
        case 18: return value(3)
        case 19: return list { $0.value(1) }
        case 20: return list { $0.text() }
        case 21: return list { $0.maybe($0.text()) }
        case 22: return list { $0.maybe($0.double()) }
        case 23: return list { $0.maybe(Int32($0.below(9))) }
        case 24: return list { $0.maybe($0.value(1)) }
        case 25: return list { $0.maybe(CGFloat($0.double())) }
        case 26: return list { $0.maybe($0.wide($0.bits())) }
        case 27: return list { rng in rng.list { $0.below(100) } }
        case 28: return list { rng in rng.maybe(rng.list { $0.value(1) }) }
        case 29: return Optional<Optional<String>>.some(maybe(text()))
        case 30: return Optional<Optional<Int>>.some(maybe(below(9)))
        case 31: return maybe(value(1))
        case 32: return maybe(below(2) == 0)
        case 33: return maybe(Float(double()))
        case 34: return [below(9): text(), below(9) + 20: text()] as [Int: String]
        case 35: return [.one: below(4), .two: 2] as [Name: Int]
        case 36: return pick(Name.allCases)
        case 37: return pick(Code.allCases)
        case 38: return Date(timeIntervalSinceReferenceDate: Double(below(100_000)) / 4)
        case 39: return URL(string: "https://telegram.org/\(below(50))")!
        case 40: return Data((0..<below(6)).map { UInt8($0) })
        case 41: return Decimal(below(1000)) / 8
        case 42: return [[CGFloat(double()), 2]]
        case 43: return below(9)..<20
        case 44: return Derived(below(9), text()) as Base
        case 45: return Packed(number: Int(truncatingIfNeeded: n))
        case 46: return [Packed(number: below(9)), nil] as [Packed?]
        default: return Set([below(5), 7])
        }
    }
}

func dump(_ value: Value, _ out: inout String) {
    switch value {
    case .null: out += "null"
    case let .bool(b): out += b ? "true" : "false"
    case let .int(i): out += "i\(i)"
    case let .double(d): out += "d\(d.bitPattern)"
    case let .string(s): out += "s\(s.utf8.count):" + s
    case let .list(l):
        out += "["
        for item in l { dump(item, &out); out += "," }
        out += "]"
    case let .record(r):
        out += "{"
        let isASCII = r.allSatisfy { field in field.key.utf8.allSatisfy { $0 < 0x80 } }
        let fields = isASCII ? Array(r) : r.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }
        for (key, item) in fields { out += "\(key.utf8.count):" + key + "="; dump(item, &out); out += "," }
        out += "}"
    case .spans: out += "spans"
    }
}

struct Failure: Error { let text: String }

func outcome(_ value: Tree) throws -> String {
    trace = ""
    do {
        var out = ""
        dump(try LoomValueEncoder.encode(value), &out)
        return out + "|" + trace
    } catch let EncodingError.invalidValue(input, context) {
        throw Failure(text: "\(type(of: input)) \(input) at \(describe(context.codingPath)): \(context.debugDescription)|" + trace)
    } catch { throw Failure(text: "\(error)|" + trace) }
}

struct Rect: Encodable {
    let x, y, width, height: CGFloat
    var minX: CGFloat { x }
    var minY: CGFloat { y }
}

struct Frame: LoomEncodableRecord {
    let x, y, w, h: Double
    init(_ f: Rect) { (x, y, w, h) = (f.minX, f.minY, f.width, f.height) }
}

struct Placed<Facts: Encodable>: LoomEncodableRecord {
    let frame: Rect
    let facts: Facts
    func encode(to encoder: any Encoder) throws {
        try Frame(frame).encode(to: encoder)
        try facts.encode(to: encoder)
    }
}

func placed(_ frame: Rect, _ facts: some Encodable) -> Value { Placed(frame: frame, facts: facts).loomValue }

struct Mark: Encodable { let n: String; let flipY: Bool? }
struct Box: Encodable { let c: String; let r: Double; let bar: Value? }
struct AvatarFacts: Encodable { let n, p: String; var bw = 0.0 }
struct ButtonFacts: Encodable { let blur, fill: String?; let i: String; let hide: Bool; let ix, iy, iw, ih, r: Double }
struct LineFacts: Encodable { let c: String; let tl, tr, bl, br: Double }
struct Flags: LoomEncodableRecord { var sm, immediate: Bool?; var mf: String? }
struct PartFacts: LoomEncodableRecord { let f, s: Value; let x, y: Double }

struct BubbleFacts: Encodable {
    struct Checks: Encodable { let state, read: Bool }
    let assetScale: Double
    let fm, slice: String
    let fill, mask, state, read: String?
    let direct, list, out: Bool
    let boxes, marks, media, parts: [Value]
    let chrome, text, tf, time: Value
    let lead: [Value]?
    let tx, ty, dx, dy, ex, ey, rx, ry, rw, rh, sx, sy, sw, sh: Double
    var previousChecks: Checks?
    var x5, x6, shimmer, au: Value?
    var hb: Bool?
    var blocks, x5t: [Value]?
}

struct ChromeFacts: LoomEncodableRecord {
    let k: Int
    let av, boxes, lines, marks, media, op, parts: [Value]
    let clock, fc, ospin, overlay, share, visibility: Value?
    let um, badges: [Value]?
    let cmf: Value?
}

let span: Value = .list([.record(["text": .string("Good morning, are we still meeting today?"), "size": .double(13), "color": .string("#ff000000")])])

func chatRow(_ i: Int, fields: Int) -> Value {
    let f = Rect(x: 12.5, y: 3, width: 254 + Double(i % 7), height: 48.5), plain = Flags(sm: true).loomValue
    let marks = (0..<(1 + i % 2)).map { placed(Rect(x: Double($0) * 9, y: 4, width: 9, height: 9), Mark(n: "mark:\($0)", flipY: nil)) }
    let boxes = i % 3 == 0 ? [placed(f, Box(c: "#ff3390ec", r: 4, bar: nil))] : []
    let parts = (0..<(1 + i % 3)).map { PartFacts(f: plain, s: span, x: 11, y: Double($0) * 17).loomValue }
    let avatar = i % 4 == 0 ? [placed(Rect(x: 0, y: 12, width: 36, height: 36), AvatarFacts(n: "avatar", p: "77700\(i)"))] : []
    let share = i % 5 == 0 ? placed(Rect(x: 280, y: 8, width: 29, height: 29), ButtonFacts(blur: "#33000000", fill: nil, i: "share", hide: false, ix: 7, iy: 7, iw: 15, ih: 15, r: 14.5)) : nil
    let lines = i % 6 == 0 ? [placed(f, LineFacts(c: "#22000000", tl: 1, tr: 1, bl: 1, br: 1))] : []
    let chrome: Value = avatar.isEmpty && share == nil && lines.isEmpty ? .null : ChromeFacts(
        k: i, av: avatar, boxes: [], lines: lines, marks: [], media: [], op: [], parts: [], clock: nil, fc: nil, ospin: nil,
        overlay: nil, share: share, visibility: nil, um: nil, badges: nil, cmf: nil).loomValue
    var bubble = BubbleFacts(
        assetScale: 2, fm: "stretch", slice: "10 10 10 10", fill: "image:1", mask: "image:2", state: i % 2 == 0 ? "image:3" : nil, read: fields & 1 == 0 ? nil : "image:4",
        direct: false, list: false, out: i % 2 == 0, boxes: boxes, marks: marks, media: [], parts: parts, chrome: chrome, text: span, tf: plain, time: span,
        lead: fields & 2 == 0 ? nil : [span], tx: 11, ty: 6, dx: 220, dy: 30, ex: 0, ey: 0, rx: 0, ry: 0, rw: 0, rh: 0, sx: 240, sy: 32, sw: 11, sh: 9)
    if fields & 4 != 0 { bubble.previousChecks = BubbleFacts.Checks(state: true, read: false) }
    if fields & 8 != 0 { bubble.shimmer = .double(0.5) }
    if fields & 16 != 0 { bubble.hb = true }
    if fields & 32 != 0 { bubble.x5 = span }
    return placed(f, bubble)
}

struct Emoji: Encodable { let offset: Int, length: Int, fileId: String }
struct Folder: Encodable {
    let id: String, icon: String, title: String, hasUnmutedUnread: Bool
    let entities: [Emoji], animated: Bool, all: Bool, shared: Bool, plain: Bool
    let unread: Int, iw: Double, ih: Double
}

func folder(_ i: Int) -> Folder {
    Folder(id: "\(i)", icon: "folder_icon_\(i)", title: "Folder number \(i)", hasUnmutedUnread: i % 2 == 0,
           entities: i % 3 == 0 ? [Emoji(offset: 0, length: 2, fileId: "5368324170671202286")] : [],
           animated: true, all: i == 0, shared: false, plain: i % 2 == 1, unread: i * 7, iw: 24, ih: 24)
}

struct Conversation: Encodable {
    let id: Int32, title: String, updated: Int32, main: Bool, disposable: Bool, temporary: Bool, pinned: Bool
    let unread: Int, blank: Bool, busy: Bool, project: String?, listed: Bool?, agent: Int?, group: Int?
    let peerImage: String?, agentImage: String?, groupImage: String?, groupAvatar: String?, preview: String?
}
struct Agent: Encodable { let id: Int, name: String, listed: Bool?, image: String?, avatar: String? }
struct TaskRow: Encodable { let id: Int, title: String, status: String, seconds: Int }
struct Automation: Encodable { let id: Int, title: String, kind: String, everyMinutes: Int, paused: Bool, nextRun: Double? }
struct Hook: Encodable { let id: Int, title: String, event: String, paused: Bool, chatIds: [String] }

func conversation(_ i: Int) -> Conversation {
    Conversation(id: Int32(i), title: "Conversation about topic \(i)", updated: 1_790_000_000 + Int32(i), main: i == 0, disposable: false, temporary: false,
                 pinned: i < 3, unread: i % 4, blank: false, busy: i % 11 == 0, project: i % 5 == 0 ? "Project" : nil, listed: nil,
                 agent: i % 6 == 0 ? i : nil, group: nil, peerImage: i % 3 == 0 ? "peer:\(i)" : nil, agentImage: nil, groupImage: nil, groupAvatar: nil,
                 preview: "The last answer in this conversation, shortened")
}

struct Track: Encodable {
    let trackId, title, artist: String, cover, saveId: String?
    let profileCover, voice, roundVideo, music, hasList, canOpen: Bool, sentAt: Int
    let stopped, canPause, paused, previous, next, canRepeat: Bool
    let order, `repeat`: String, rate, volume: Double
}
struct Timeline: Encodable {
    let phase: String, position, length, fraction: Double?
    let songLength, begin, offset, speed: Double?, seek: Int, running: Bool, loaded: [[Int]], size: Int
}
struct Playback: LoomEncodableRecord { let track: Track, timeline: Timeline, animated: Bool }

struct Screen: LoomEncodableRecord {
    var w, h, windowHeight, shadowX, shadowWidth: CGFloat
    var overflow, barHeight, inset, border: CGFloat
    var panels: Value
    var animated: Bool
    var inputHeight: CGFloat
    var hasHistory: Bool
    var selecting, assistant, recording, blur, serviceBlur: Bool
}

struct Attachment: Encodable {
    var kind = "photo", width: CGFloat = 320, pixelWidth: Int32? = 1280, pixelHeight: Int32? = 960, maxHeight: CGFloat? = 400
    var interactive = false, probablySticker = false, sticker = false, image = true, video = false, videoFile = false, voice = false, music = false
    var fileName: String? = "IMG_2041.jpg", documentBytes: Int64? = 184_320, preview: String? = "preview:1", deletable = true
}
struct PreviewRow: Encodable { let id: String, key: String, height: CGFloat?, album: Bool, canHaveCaption: Bool, attachment: Attachment? }
struct Preview: Encodable {
    struct Spoiler: Encodable { let id: String, spoiler: Bool }
    var ready = true, isAppFile = false, acceptsMoreMedia = false
    var mode = "media", isCollage = false, captionAbove = false, payAmount: Int64?
    var canMedia = true, mediaOnlyOptions = true, urlsCanCollage = true, spoilerAttachments: [Spoiler]
    var totalCount = 10, mediaCount = 10, firstCanHaveCaption = true, firstIsVideo = false, firstHasVideoCover = false, firstIsImage = true
    var chatComposer = false, hasPeer = true, isSecretChat = false, isChannel = false, isUserPeer = true, paidMediaAllowed = false
    var isPreparing = false, canCancelRender = false, pendingRenderSend = false
    var captionLength = 12, captionDirty = true, composerHeight = 40.0, hasEmojiPicker = true
    var peerTitle = "Weekend plans", paidMessageStarsPerItem = 0, effectOrigin = false, effectId = "", sendMode = "normal"
    var slowModeLocked = false, slowModeActive = false, isNormalState = true, isSelfChat = false, canScheduleWhenOnline = true, historyOrThread = true
    var rows: [PreviewRow], empty = false
}

enum Kind: String, Encodable { case photo, video, file }

func encoded<T: Encodable>(_ value: T) -> Value { (try? LoomValueEncoder.encode(value)) ?? .null }

func write(_ value: Value, _ digest: inout Digest) {
    var text = ""
    dump(value, &text)
    digest.add(text)
}

func write(input value: Any, _ out: inout String) {
    out += "\(type(of: value))"
    switch value {
    case let value as Value: dump(value, &out)
    case let number as CGFloat: out += "\(Double(number).bitPattern)"
    case let number as Double: out += "\(number.bitPattern)"
    case let number as Float: out += "\(number.bitPattern)"
    case let data as Data: out += "\(Array(data))"
    case let date as Date: out += "\(date.timeIntervalSinceReferenceDate.bitPattern)"
    default:
        let mirror = Mirror(reflecting: value), children = Array(mirror.superclassMirror?.children ?? Mirror.Children([])) + Array(mirror.children)
        guard !children.isEmpty else { return out += String(reflecting: value) }
        out += "("
        for child in children {
            out += (child.label ?? "") + ":"
            write(input: child.value, &out)
            out += ","
        }
        out += ")"
    }
}

struct Shuffled: Encodable {
    let order: [Int], count: Int
    enum Key: String, CodingKey, CaseIterable { case delta, alpha, charlie, bravo }
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        for index in order.prefix(count) { try container.encode(index, forKey: Key.allCases[index]) }
    }
}

let permutations: [[Int]] = (0..<4).flatMap { a in (0..<4).flatMap { b in (0..<4).flatMap { c in (0..<4).compactMap { d in Set([a, b, c, d]).count == 4 ? [a, b, c, d] : nil } } } }

struct Reading: Encodable {
    let order: [Int]
    enum Key: String, CodingKey, CaseIterable { case title, count, width, visible, id }
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        for index in order {
            switch index {
            case 0: try container.encode("a title", forKey: .title)
            case 1: try container.encode(12, forKey: .count)
            case 2: try container.encode(254.5, forKey: .width)
            case 3: try container.encode(true, forKey: .visible)
            default: try container.encode(77, forKey: .id)
            }
        }
    }
}

struct Large: Encodable {
    static let keys = (0..<65).map { AnyKey("field \($0)") }
    let id: Int
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        for (index, key) in Large.keys.enumerated() {
            if index % 2 == 0 { try container.encode(id, forKey: key) } else { try container.encode("text", forKey: key) }
        }
    }
}

let readings: [[Int]] = permutations.flatMap { order in (0...4).map { place in Array(order.prefix(place)) + [4] + Array(order.suffix(4 - place)) } }

func tired<Output>(_ operation: @escaping (Int) -> Output) -> (Int) -> Output {
    for order in readings.prefix(40) { _ = encoded(Reading(order: order)) }
    _ = encoded(["ключ": "text"])
    return operation
}

func workloads() -> [Workload] {
    let folders = (0..<12).map(folder)
    let conversations = (0..<60).map(conversation), agents = (0..<8).map { Agent(id: $0, name: "Agent \($0)", listed: true, image: "peer:\($0)", avatar: nil) }
    let tasks = (0..<50).map { TaskRow(id: $0, title: "Task number \($0)", status: "done", seconds: $0 * 9) }
    let automations = (0..<6).map { Automation(id: $0, title: "Automation \($0)", kind: "interval", everyMinutes: 30, paused: false, nextRun: $0 % 2 == 0 ? 1_790_000_000.5 : nil) }
    let hooks = (0..<6).map { Hook(id: $0, title: "Hook \($0)", event: "message", paused: false, chatIds: (0..<5).map { "-100123456\($0)" }) }
    let track = Track(trackId: "0_1_77", title: "Song", artist: "Artist", cover: "cover:1", saveId: "991", profileCover: false, voice: false, roundVideo: false, music: true,
                      hasList: true, canOpen: true, sentAt: 1_790_000_000, stopped: false, canPause: true, paused: false, previous: true, next: true, canRepeat: true,
                      order: "normal", repeat: "none", rate: 1, volume: 0.8)
    let playback = Playback(track: track, timeline: Timeline(phase: "playing", position: 12.5, length: 201, fraction: 0.06, songLength: 201, begin: 90210.5, offset: 12, speed: 1,
                                                             seek: 3, running: true, loaded: [[0, 1_048_576], [4_194_304, 5_242_880]], size: 8_388_608), animated: true)
    let screen = Screen(w: 800, h: 700, windowHeight: 760, shadowX: -280, shadowWidth: 1080, overflow: 0, barHeight: 62, inset: 10, border: 1, panels: .record(["left": .double(280)]),
                        animated: false, inputHeight: 52, hasHistory: true, selecting: false, assistant: false, recording: false, blur: true, serviceBlur: false)
    let preview = Preview(spoilerAttachments: (0..<10).map { Preview.Spoiler(id: "row:\($0)", spoiler: false) },
                          rows: (0..<10).map { PreviewRow(id: "row:\($0)", key: "row:\($0)", height: nil, album: false, canHaveCaption: true, attachment: Attachment()) })
    let slugs = Dictionary(uniqueKeysWithValues: (0..<20).map { ("cloud:\($0)", "slug-\($0)") })
    let levels = Dictionary(uniqueKeysWithValues: (0..<20).map { ("\($0)", Int32($0)) })
    let texts: [String?] = (0..<50).map { $0 % 4 == 0 ? nil : "text \($0)" }, numbers: [Int?] = (0..<50).map { $0 % 4 == 0 ? nil : $0 }
    let doubles: [Double?] = (0..<50).map { $0 % 4 == 0 ? nil : Double($0) }, flags: [Bool?] = (0..<50).map { $0 % 4 == 0 ? nil : true }
    let wide: [UInt64] = (0..<50).map { UInt64($0) }, small: [UInt8] = (0..<50).map { UInt8($0) }, kinds: [Kind] = (0..<50).map { $0 % 2 == 0 ? .photo : .file }
    let maybeValues: [Value?] = (0..<50).map { $0 % 4 == 0 ? nil : Value.int($0) }, maybeFloats: [Float?] = (0..<50).map { $0 % 4 == 0 ? nil : Float($0) }
    let floats: [Float] = (0..<50).map { Float($0) }
    let large: [Int128] = (0..<50).map { Int128($0) }, chain = (0..<20).reduce(Chain(id: -1, next: nil)) { Chain(id: $1, next: $0) }
    let values = (0..<50).map { Value.int($0) }, strings = (0..<50).map { "text \($0)" }
    return [
        Workload("chat rows", iterations: 3) { { _ in Value.list((0..<20).map { chatRow($0, fields: 0) }) } } digest: { write($0, &$1) },
        Workload("chat rows with sixty-four combinations of fields", iterations: 3) { { _ in Value.list((0..<64).map { chatRow($0, fields: $0) }) } } digest: { write($0, &$1) },
        Workload("assistant sidebar", iterations: 3) { { _ in Value.list([encoded(conversations), encoded(agents), encoded(tasks), encoded(automations), encoded(hooks)]) } } digest: { write($0, &$1) },
        Workload("folder sidebar", iterations: 3) { { _ in Value.list(folders.map(encoded)) } } digest: { write($0, &$1) },
        Workload("audio player state", iterations: 3) { { _ in playback.loomValue } } digest: { write($0, &$1) },
        Workload("chat screen layout", iterations: 3) { { _ in screen.loomValue } } digest: { write($0, &$1) },
        Workload("attachment preview", iterations: 3) { { _ in encoded(preview) } } digest: { write($0, &$1) },
        Workload("dictionary of strings", iterations: 3) { { _ in encoded(slugs) } } digest: { write($0, &$1) },
        Workload("dictionary of Int32", iterations: 3) { { _ in encoded(levels) } } digest: { write($0, &$1) },
        Workload("optional strings", iterations: 3) { { _ in encoded(texts) } } digest: { write($0, &$1) },
        Workload("optional integers", iterations: 3) { { _ in encoded(numbers) } } digest: { write($0, &$1) },
        Workload("optional doubles", iterations: 3) { { _ in encoded(doubles) } } digest: { write($0, &$1) },
        Workload("optional flags", iterations: 3) { { _ in encoded(flags) } } digest: { write($0, &$1) },
        Workload("optional values", iterations: 3) { { _ in encoded(maybeValues) } } digest: { write($0, &$1) },
        Workload("optional floats", iterations: 3) { { _ in encoded(maybeFloats) } } digest: { write($0, &$1) },
        Workload("floats", iterations: 3) { { _ in encoded(floats) } } digest: { write($0, &$1) },
        Workload("empty values", iterations: 3) { { _ in Value.list([encoded([Int]()), encoded([String: Int]()), encoded(Optional<Int>.none), encoded("")]) } } digest: { write($0, &$1) },
        Workload("more key orders than are remembered", iterations: 3) { { _ in Value.list(permutations.map { encoded(Shuffled(order: $0, count: 4)) }) } } digest: { write($0, &$1) },
        Workload("a new key in each dictionary", iterations: 3) { { index in Value.list((0..<40).map { encoded(["key \(index) \($0)": $0]) }) } } digest: { write($0, &$1) },
        Workload("twenty new keys in each dictionary", iterations: 3) { { index in
            Value.list((0..<40).map { part in encoded(Dictionary(uniqueKeysWithValues: (0..<20).map { ("key \(index) \(part) \($0)", $0) })) })
        } } digest: { write($0, &$1) },
        Workload("a key that is not ASCII", iterations: 3) { { _ in Value.list((0..<40).map { encoded(["ключ": $0]) }) } } digest: { write($0, &$1) },
        Workload("plain fields, more than sixteen orders, never the same", iterations: 3) {
            tired { _ in Value.list(readings[40..<80].map { encoded(Reading(order: $0)) }) }
        } digest: { write($0, &$1) },
        Workload("plain fields, more than sixteen orders, then always one", iterations: 3) {
            tired { _ in Value.list((0..<40).map { _ in encoded(Reading(order: readings[40])) }) }
        } digest: { write($0, &$1) },
        Workload("plain fields, nine of forty records not remembered", iterations: 3) { { _ in
            Value.list((0..<40).map { encoded(Reading(order: readings[$0 < 31 ? $0 % 16 : $0])) })
        } } digest: { write($0, &$1) },
        Workload("sixty-five plain fields", iterations: 3) { { _ in Value.list((0..<10).map { encoded(Large(id: $0)) }) } } digest: { write($0, &$1) },
        Workload("one text with a new key each time", iterations: 3) { { index in
            Value.list((0..<40).map { encoded(["key \(index) \($0)": "text"]) })
        } } digest: { write($0, &$1) },
        Workload("one text with a key that is not ASCII", iterations: 3) { { _ in Value.list((0..<40).map { _ in encoded(["ключ": "text"]) }) } } digest: { write($0, &$1) },
        Workload("one text with the same key, after one that is not ASCII", iterations: 3) {
            tired { _ in Value.list((0..<40).map { _ in encoded(["title": "text"]) }) }
        } digest: { write($0, &$1) },
        Workload("short lists of integers", iterations: 3) { { _ in Value.list((0..<40).map { encoded([$0, 1, 2]) }) } } digest: { write($0, &$1) },
        Workload("Int128", iterations: 3) { { _ in encoded(large) } } digest: { write($0, &$1) },
        Workload("chain of objects", iterations: 3) { { _ in encoded(chain) } } digest: { write($0, &$1) },
        Workload("UInt64", iterations: 3) { { _ in encoded(wide) } } digest: { write($0, &$1) },
        Workload("UInt8", iterations: 3) { { _ in encoded(small) } } digest: { write($0, &$1) },
        Workload("enums", iterations: 3) { { _ in encoded(kinds) } } digest: { write($0, &$1) },
        Workload("ready values", iterations: 3) { { _ in encoded(values) } } digest: { write($0, &$1) },
        Workload("strings", iterations: 3) { { _ in encoded(strings) } } digest: { write($0, &$1) },
    ]
}

try compare(workloads(), random: RandomInputs { seeded in
    let damaged = seeded.next() % 4 == 0
    var source = Source(seeded: seeded, damaged: damaged)
    var steps = (0..<3).map { _ in Step(kind: 0, key: AnyKey(source.text() + "\(source.below(1000))"), value: source.item(3), children: []) }
    if damaged {
        let broken: any Encodable = source.below(2) == 0 ? UInt64.max - UInt64(source.below(1000)) : Tree(shape: 9, id: source.below(1000), steps: [])
        steps.insert(Step(kind: 0, key: AnyKey("broken"), value: broken, children: []), at: source.below(4))
    }
    return (Tree(shape: source.below(5), id: source.below(1000), steps: steps), damaged)
} describe: { input, digest in
    var text = ""
    write(input: input, &text)
    digest.add(text)
} run: { input in
    try outcome(input)
} digest: { output, digest in
    digest.add(output)
})
