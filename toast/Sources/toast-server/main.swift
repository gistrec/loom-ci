import Foundation
#if os(Windows)
import PlatformWindowsToastNative

let arguments = Array(CommandLine.arguments.dropFirst())
let log = URL(fileURLWithPath: arguments[0])
let pid = ProcessInfo.processInfo.processIdentifier

func write(_ kind: String, _ fields: [String]) {
    let line = Data(([kind, "\(pid)"] + fields).joined(separator: "\t").utf8) + Data("\n".utf8)
    if !FileManager.default.fileExists(atPath: log.path) { try? Data().write(to: log) }
    guard let file = try? FileHandle(forWritingTo: log) else { return }
    _ = try? file.seekToEnd()
    try? file.write(contentsOf: line)
    try? file.close()
}

let arrived = DispatchSemaphore(value: 0)
write("start", Array(arguments.dropFirst()))
let id = Array(arguments[1].utf16), input = Array("text".utf16)
let status = platform_windows_toast_answers_start(id, Int32(id.count), input, Int32(input.count)) { arrived.signal() }
write("ready", [String(UInt32(bitPattern: status), radix: 16)])
var end = Date().addingTimeInterval(20)
while Date() < end {
    guard arrived.wait(timeout: .now() + 0.25) == .success else { continue }
    var answer = platform_windows_toast_answer(), text = [UInt16](repeating: 0, count: 1_024), typed = [UInt16](repeating: 0, count: 16_384)
    while platform_windows_toast_answers_take(&answer, &text, 1_024, &typed, 16_384) == 1 {
        write("answer", [String(decoding: text.prefix(Int(answer.arguments)), as: UTF16.self), String(decoding: typed.prefix(Int(answer.typed)), as: UTF16.self)])
    }
}
platform_windows_toast_answers_stop()
write("end", [])
#endif
