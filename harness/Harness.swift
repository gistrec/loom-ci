import Foundation
#if canImport(Glibc)
import Glibc
#endif

enum Kind: String, CaseIterable { case ordinary, extreme, random, damaged }

struct Input {
    var name: String
    var numbers: [Int]
    var bytes: Data

    init(_ name: String, _ numbers: [Int] = [], _ bytes: [UInt8]) {
        self.init(name: name, numbers: numbers, bytes: Data(bytes))
    }

    init(name: String, numbers: [Int], bytes: Data) {
        (self.name, self.numbers, self.bytes) = (name, numbers, bytes)
    }
}

/// The inputs. This is all of a driver when the reference is the crate at the base.
protocol Inputs {
    /// The ordinary and extreme inputs, and the damaged ones that are worth writing down.
    static func fixed(_ put: (Kind, Input) -> Void)
    /// One valid or nearly valid input. The harness damages every third one.
    static func random(_ random: inout Random) -> Input
    /// The inputs that are measured.
    static func large(_ put: (Input) -> Void)
}

/// What a driver tells about the module. Only `run` is measured.
protocol Module: Inputs {
    associatedtype Prepared
    associatedtype Output
    static func prepare(_ input: Input) -> Prepared
    /// nil is a refusal.
    static func run(_ prepared: Prepared) throws -> Output?
    /// Adds every byte of the result, sizes included.
    static func digest(_ output: Output, _ digest: inout Digest)
}

struct Random {
    var state: UInt64

    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state &* 0x2545_F491_4F6C_DD1D
    }

    mutating func below(_ limit: Int) -> Int { Int(next() >> 33) % limit }
    mutating func of<Value>(_ values: [Value]) -> Value { values[below(values.count)] }
    mutating func bytes(_ count: Int) -> [UInt8] {
        [UInt8](unsafeUninitializedCapacity: count) { buffer, size in
            for index in 0 ..< count { buffer.initializeElement(at: index, to: UInt8(truncatingIfNeeded: next() >> 40)) }
            size = count
        }
    }
}

struct Digest {
    private(set) var state: UInt64 = 0xCBF2_9CE4_8422_2325

    mutating func add(_ value: UInt64) {
        state = (state ^ value) &* 0x9E37_79B9_7F4A_7C15
        state ^= state >> 32
    }

    mutating func add(_ value: Int) { add(UInt64(bitPattern: Int64(value))) }
    mutating func add(_ text: String) { add(Array(text.utf8)) }
    mutating func add(_ bytes: [UInt8]) { bytes.withUnsafeBytes { add($0) } }
    mutating func add(_ bytes: Data) { bytes.withUnsafeBytes { add($0) } }

    mutating func add(_ bytes: UnsafeRawBufferPointer) {
        add(bytes.count)
        let whole = bytes.count / 8 * 8
        for place in stride(from: 0, to: whole, by: 8) { add(UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: place, as: UInt64.self))) }
        if whole < bytes.count { add((whole ..< bytes.count).reversed().reduce(0) { $0 << 8 | UInt64(bytes[$1]) }) }
    }
}

final class Writer {
    private let file: UnsafeMutablePointer<FILE>
    init(_ path: String) { file = fopen(path, "wb")! }
    deinit { fclose(file) }

    private func add(_ value: Int) {
        var value = Int64(value).littleEndian
        fwrite(&value, 8, 1, file)
    }

    private func add(_ data: Data) {
        add(data.count)
        data.withUnsafeBytes { if $0.count > 0 { _ = fwrite($0.baseAddress!, 1, $0.count, file) } }
    }

    func add(_ kind: Kind, _ input: Input) {
        add(Data("\(kind.rawValue)/\(input.name)".utf8))
        add(input.numbers.count)
        input.numbers.forEach { add($0) }
        add(input.bytes)
    }
}

final class Reader {
    private let file: UnsafeMutablePointer<FILE>
    init(_ path: String) { file = fopen(path, "rb")! }
    deinit { fclose(file) }

    private func number() -> Int? {
        var value: Int64 = 0
        return fread(&value, 8, 1, file) == 1 ? Int(Int64(littleEndian: value)) : nil
    }

    private func data(_ count: Int) -> Data {
        var data = Data(count: count)
        if count > 0 { precondition(data.withUnsafeMutableBytes { fread($0.baseAddress!, 1, count, file) } == count) }
        return data
    }

    func next() -> Input? {
        guard let length = number() else { return nil }
        let name = String(decoding: data(length), as: UTF8.self)
        let numbers = (0 ..< number()!).map { _ in number()! }
        return Input(name: name, numbers: numbers, bytes: data(number()!))
    }
}

func damaged(_ input: Input, _ random: inout Random) -> Input {
    var bytes = [UInt8](input.bytes)
    for _ in 0 ... random.below(3) {
        let isHead = random.below(3) > 0
        switch random.below(6) {
        case 0: bytes.removeLast(min(bytes.count, random.below(9)))
        case 1: bytes.removeLast(random.below(bytes.count + 1))
        case 2: bytes += random.bytes(1 + random.below(40))
        default:
            if bytes.isEmpty { continue }
            let place = random.below(isHead ? min(bytes.count, 160) : bytes.count)
            bytes[place] = random.of([0, 1, 127, 128, 255, bytes[place] ^ 1, bytes[place] ^ 128, UInt8(random.below(256))])
        }
    }
    return Input(input.name, input.numbers, bytes)
}

func clock(_ kind: clockid_t) -> Int {
    var time = timespec()
    clock_gettime(kind, &time)
    return Int(time.tv_sec) * 1_000_000_000 + Int(time.tv_nsec)
}

@inline(never) @_optimize(none) func keep<Value>(_: Value) {}

func resetPeak() {
    #if os(Linux)
    let file = fopen("/proc/self/clear_refs", "w")!
    fputs("5", file)
    fclose(file)
    #endif
}

func peak() -> Int {
    let status = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
    return status.split(separator: "\n").first { $0.hasPrefix("VmHWM") }.flatMap { Int($0.split(whereSeparator: { $0 == " " || $0 == "\t" })[1]) } ?? 0
}

func answer<Driver: Module>(_: Driver.Type, _ prepared: Driver.Prepared) -> (UInt64, String) {
    var digest = Digest()
    do {
        guard let output = try Driver.run(prepared) else { return (0, "-") }
        Driver.digest(output, &digest)
        return (digest.state, "+")
    } catch {
        digest.add(String(describing: error))
        return (digest.state, "!")
    }
}

/// Writes the inputs, or says that the command is another one.
@discardableResult
func inputs<Driver: Inputs>(_: Driver.Type) -> Bool {
    let arguments = CommandLine.arguments, path = arguments[2]
    switch arguments[1] {
    case "make":
        let writer = Writer(path)
        var random = Random(UInt64(arguments[4])!)
        if arguments[5] == "fixed" { Driver.fixed { writer.add($0, $1) } }
        for index in 0 ..< Int(arguments[3])! {
            let input = Driver.random(&random)
            if index % 3 == 2 { writer.add(.damaged, damaged(input, &random)) } else { writer.add(.random, input) }
        }
    case "large":
        var index = 0
        Driver.large { input in
            Writer("\(path)/\(index < 10 ? "0" : "")\(index).bin").add(.ordinary, input)
            index += 1
        }
    default: return false
    }
    return true
}

func harness<Driver: Module>(_: Driver.Type) {
    let arguments = CommandLine.arguments, path = arguments[2]
    if inputs(Driver.self) { return }
    switch arguments[1] {
    case "answer":
        setvbuf(stdout, nil, _IOLBF, 1 << 16)
        let reader = Reader(path), first = Int(arguments[3])!
        var index = 0
        while let input = reader.next() {
            index += 1
            if index <= first { continue }
            let prepared = Driver.prepare(input), start = clock(CLOCK_MONOTONIC)
            let (digest, outcome) = answer(Driver.self, prepared)
            print(String(digest, radix: 16), outcome, (clock(CLOCK_MONOTONIC) - start) / 1000)
        }
    case "time":
        let prepared = Driver.prepare(Reader(path).next()!), samples = Int(arguments[3])!, least = Int(arguments[4])!
        let (digest, outcome) = answer(Driver.self, prepared)
        print("answer", String(digest, radix: 16), outcome)
        func measure(_ calls: Int) -> (wall: Int, cpu: Int) {
            let wall = clock(CLOCK_MONOTONIC), cpu = clock(CLOCK_PROCESS_CPUTIME_ID)
            for _ in 0 ..< calls { keep(try? Driver.run(prepared)) }
            return (clock(CLOCK_MONOTONIC) - wall, clock(CLOCK_PROCESS_CPUTIME_ID) - cpu)
        }
        var calls = 1
        while measure(calls).wall < least { calls *= 2 }
        for _ in 0 ..< samples {
            let time = measure(calls)
            print("sample", calls, time.wall, time.cpu)
        }
    case "peak":
        let prepared = Driver.prepare(Reader(path).next()!)
        resetPeak()
        if arguments[3] == "1" {
            let output = try? Driver.run(prepared)
            print("peak", peak())
            keep(output)
        } else {
            print("peak", peak())
        }
        keep(prepared)
    default: fatalError(arguments[1])
    }
}
