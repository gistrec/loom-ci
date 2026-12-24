/// SplitMix64. The same seed gives the same inputs on every commit.
struct Seeded: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xbf58_476d_1ce4_e5b9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94d0_49bb_1331_11eb
        return mixed ^ (mixed >> 31)
    }
}

/// Random inputs for the function that got faster. `count.py` and `compare.py` run this program on every commit and compare its lines.
struct RandomInputs {
    let line: (inout Seeded) throws -> String

    /// `make` returns one input and whether it is damaged. `describe` digests the whole input, `digest` the whole result. An error that `run` throws is compared too.
    init<Input, Output>(_ make: @escaping (inout Seeded) -> (input: Input, damaged: Bool), describe: @escaping (Input, inout Digest) -> Void,
                        run: @escaping (Input) throws -> Output, digest: @escaping (Output, inout Digest) -> Void) {
        line = { random in
            let (input, damaged) = make(&random)
            var before = Digest(), after = Digest(), word = "ok"
            describe(input, &before)
            do {
                digest(try run(input), &after)
            } catch {
                word = "error"
                after.add(String(reflecting: error))
            }
            guard before.bytes > 0, after.bytes > 0 else { fatalError("a digest added nothing") }
            return "\(String(before.state, radix: 16)) \(word) \(String(after.state, radix: 16)) \(damaged ? 1 : 0)"
        }
    }
}

func compare(_ workloads: [Workload], random: RandomInputs) throws {
    let arguments = CommandLine.arguments
    guard arguments.count == 4, arguments[1] == "random" else { return try count(workloads) }
    guard let seed = UInt64(arguments[2]), let inputs = Int(arguments[3]) else { fatalError("usage: random SEED INPUTS") }
    var seeds = Seeded(state: seed)
    for _ in 0..<inputs {
        var own = Seeded(state: seeds.next())
        print(try random.line(&own))
    }
}
