import Foundation
import Glibc

package enum Stages {
    package static let names = ["history", "message", "text", "writer", "file", "dates"]
    package nonisolated(unsafe) static var isOn = true
    package nonisolated(unsafe) static var time = [Int](repeating: 0, count: 6)
    package nonisolated(unsafe) static var calls = [Int](repeating: 0, count: 6)
    package nonisolated(unsafe) static var bytes = [Int](repeating: 0, count: 6)
    private typealias Counter = @convention(c) () -> Int
    private static func counter(_ name: String) -> Counter? { dlsym(dlopen(nil, RTLD_NOW), name).map { unsafeBitCast($0, to: Counter.self) } }
    private nonisolated(unsafe) static let callCounter = counter("share_calls")
    private nonisolated(unsafe) static let byteCounter = counter("share_bytes")
    package static var counts: Bool { callCounter != nil }

    package static func now() -> (Int, Int, Int) {
        var time = timespec()
        clock_gettime(CLOCK_MONOTONIC, &time)
        return (time.tv_sec * 1_000_000_000 + time.tv_nsec, callCounter?() ?? 0, byteCounter?() ?? 0)
    }

    package static func reset() { (time, calls, bytes) = ([Int](repeating: 0, count: 6), [Int](repeating: 0, count: 6), [Int](repeating: 0, count: 6)) }

    package static func of<T>(_ stage: Int, _ body: () throws -> T) rethrows -> T {
        guard isOn else { return try body() }
        let start = now()
        defer {
            let end = now()
            time[stage] += end.0 - start.0
            calls[stage] += end.1 - start.1
            bytes[stage] += end.2 - start.2
        }
        return try body()
    }
}
