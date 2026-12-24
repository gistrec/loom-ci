import Foundation

struct Digest {
    private(set) var state: UInt64 = 0xcbf2_9ce4_8422_2325
    private(set) var bytes = 0

    mutating func add(_ byte: UInt8) {
        state = (state ^ UInt64(byte)) &* 0x100_0000_01b3
        bytes += 1
    }

    mutating func add(_ number: UInt64) {
        for shift in stride(from: 0, to: 64, by: 8) { add(UInt8(truncatingIfNeeded: number >> UInt64(shift))) }
    }

    mutating func add(_ number: Int) { add(UInt64(bitPattern: Int64(number))) }
    mutating func add(_ number: Double) { add(number.bitPattern) }
    mutating func add(_ flag: Bool) { add(flag ? 1 as UInt8 : 0) }

    mutating func add(_ text: String) {
        add(text.utf8.count)
        for byte in text.utf8 { add(byte) }
    }
}

struct Workload {
    let name: String
    let iterations: Int
    let run: (Int) throws -> Void
    let hash: (Int) throws -> Digest

    /// `setup` prepares the input and returns the operation to count. `digest` sees each result in a separate run that is not counted.
    init<Output>(_ name: String, iterations: Int, _ setup: @escaping () throws -> (Int) throws -> Output, digest: @escaping (Output, inout Digest) -> Void) {
        self.name = name
        self.iterations = iterations
        run = { times in
            let operation = try setup()
            for index in 0..<times { consume(try operation(index)) }
        }
        hash = { times in
            let operation = try setup()
            var result = Digest()
            for index in 0..<times { digest(try operation(index), &result) }
            return result
        }
    }
}

@inline(never)
@_optimize(none)
private func consume<Output>(_ output: Output) {}

func count(_ workloads: [Workload]) throws {
    let arguments = CommandLine.arguments
    if arguments.count == 2, arguments[1] == "list" {
        for workload in workloads { print("\(workload.name)\t\(workload.iterations)") }
        return
    }
    guard arguments.count == 4, let times = Int(arguments[3]), let workload = workloads.first(where: { $0.name == arguments[2] }) else {
        fatalError("usage: list | run NAME TIMES | hash NAME TIMES")
    }
    if arguments[1] == "hash" {
        let result = try workload.hash(times)
        guard result.bytes > 0 else { fatalError("\(workload.name): the digest added nothing") }
        print(String(result.state, radix: 16))
    } else {
        try workload.run(times)
    }
}
