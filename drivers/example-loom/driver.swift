import LoomCore

func add(_ value: Value?, _ digest: inout Digest) {
    digest.add(value.map { String(describing: $0) } ?? "nil")
}

func text(_ rows: Int, _ random: inout Seeded) -> String {
    "[" + (0..<rows).map { _ in #"{"id":\#(Int.random(in: 0...99_999, using: &random)),"name":"Row","on":\#(Bool.random(using: &random))}"# }.joined(separator: ",") + "]"
}

func parse(_ name: String, rows: Int) -> Workload {
    Workload(name, iterations: 3) {
        var random = Seeded(state: 7)
        let text = text(rows, &random)
        return { _ in LoomJSON.parse(text) }
    } digest: { add($0, &$1) }
}

try compare([parse("short", rows: 5), parse("page", rows: 60), parse("long", rows: 400)], random: RandomInputs { random in
    var bytes = Array(text(Int.random(in: 1...3, using: &random), &random).utf8)
    let damaged = Int.random(in: 0..<4, using: &random) == 0
    if damaged { bytes.removeLast(Int.random(in: 1...bytes.count, using: &random)) }
    return (String(decoding: bytes, as: UTF8.self), damaged)
} describe: { $1.add($0) } run: { LoomJSON.parse($0) } digest: { add($0, &$1) })
