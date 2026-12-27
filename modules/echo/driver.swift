import Foundation

enum Driver: Module {
    static func fixed(_ put: (Kind, Input) -> Void) {
        for kind in Kind.allCases { put(kind, Input("echo", [], [1, 2, 3])) }
    }
    static func random(_ random: inout Random) -> Input { Input("echo", [], random.bytes(random.below(50))) }
    static func large(_ put: (Input) -> Void) { put(Input("echo", [], [UInt8](repeating: 7, count: 1 << 20))) }
    static func prepare(_ input: Input) -> [UInt8] { [UInt8](input.bytes) }
    static func run(_ bytes: [UInt8]) -> [UInt8]? { bytes.map { $0 ^ 1 } }
    static func digest(_ bytes: [UInt8], _ digest: inout Digest) { digest.add(bytes) }
}
