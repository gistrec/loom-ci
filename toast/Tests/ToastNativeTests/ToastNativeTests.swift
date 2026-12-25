#if os(Windows)
import Foundation
import PlatformWindowsToastNative
import ToastClient
import WinSDK
import XCTest

private let arrivals = DispatchSemaphore(value: 0)

final class ToastNativeTests: XCTestCase {
    private var id = "", log = URL(fileURLWithPath: "/")

    override func setUp() {
        id = "{\(UUID().uuidString)}"
        log = FileManager.default.temporaryDirectory.appendingPathComponent("toast-\(UUID().uuidString).log")
    }

    override func tearDown() {
        platform_windows_toast_answers_stop()
        RegDeleteTreeW(root, wide("Software\\Classes\\CLSID\\" + id))
        try? FileManager.default.removeItem(at: log)
    }

    private func wide(_ text: String) -> [UInt16] { Array(text.utf16) + [0] }
    private var server: String { ProcessInfo.processInfo.environment["TOAST_SERVER"] ?? "" }
    private var root: HKEY { ProcessInfo.processInfo.environment["TOAST_ROOT"] == "user" ? HKEY_CURRENT_USER : HKEY_LOCAL_MACHINE }
    private var lines: [[String]] { ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map { $0.components(separatedBy: "\t") } }
    private func lines(_ kind: String) -> [[String]] { lines.filter { $0[0] == kind } }

    private func register() {
        let command = wide("\"\(server)\" \"\(log.path)\" \(id) --")
        let status = RegSetKeyValueW(root, wide("Software\\Classes\\CLSID\\\(id)\\LocalServer32"), nil, DWORD(REG_SZ), command, DWORD(command.count * 2))
        XCTAssertEqual(status, ERROR_SUCCESS)
    }

    private func answer(_ arguments: String, _ typed: String? = nil, key: String = "text") -> UInt32 {
        let result = typed.map { toast_client_answer(wide(id), wide(arguments), wide(key), wide($0)) } ?? toast_client_answer(wide(id), wide(arguments), nil, nil)
        return UInt32(bitPattern: result)
    }

    private func start() -> UInt32 {
        let id = Array(id.utf16), input = Array("text".utf16)
        return UInt32(bitPattern: platform_windows_toast_answers_start(id, Int32(id.count), input, Int32(input.count)) { arrivals.signal() })
    }

    private func take() -> [String]? {
        var answer = platform_windows_toast_answer(), text = [UInt16](repeating: 0, count: 1_024), typed = [UInt16](repeating: 0, count: 16_384)
        guard platform_windows_toast_answers_take(&answer, &text, 1_024, &typed, 16_384) == 1 else { return nil }
        return [String(decoding: text.prefix(Int(answer.arguments)), as: UTF16.self), String(decoding: typed.prefix(Int(answer.typed)), as: UTF16.self)]
    }

    private func wait(_ what: String, _ isDone: () -> Bool) {
        let end = Date().addingTimeInterval(15)
        while !isDone(), Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        XCTAssertTrue(isDone(), what + ": \(lines)")
    }

    func testWithoutARegistrationNoProgramCanBeStarted() {
        XCTAssertEqual(answer("group.1.open"), 0x8004_0154)
    }

    func testAnAnswerStartsTheProgramWithItsArgumentsAndText() {
        register()
        XCTAssertEqual(answer("group.7.reply", "да 👋 <&> \"quoted\"\nsecond line"), 0)
        wait("the answer") { lines("answer").count == 1 && lines("ready").count == 1 }
        XCTAssertEqual(lines("start").count, 1)
        XCTAssertEqual(lines("start").first?.last, "-Embedding")
        XCTAssertNotEqual(lines("start").first?[1], "\(ProcessInfo.processInfo.processIdentifier)")
        XCTAssertEqual(lines("answer").first?.suffix(2).first, "group.7.reply")
        XCTAssertTrue((try? String(contentsOf: log, encoding: .utf8))?.contains("\tда 👋 <&> \"quoted\"\nsecond line\n") == true)
    }

    func testARunningProgramGetsTheAnswerAndNoSecondOneStarts() throws {
        register()
        let program = Process()
        program.executableURL = URL(fileURLWithPath: server)
        program.arguments = [log.path, id]
        try program.run()
        defer { program.terminate() }
        wait("the server") { lines("ready").count == 1 }
        for number in 1 ... 3 { XCTAssertEqual(answer("group.\(number).open"), 0) }
        wait("three answers") { lines("answer").count == 3 }
        XCTAssertEqual(lines("start").count, 1)
        XCTAssertEqual(lines("answer").map { $0[2] }, ["group.1.open", "group.2.open", "group.3.open"])
        XCTAssertEqual(Set(lines("answer").map { $0[1] }), ["\(program.processIdentifier)"])
    }

    func testAnswersAreBoundedAndOnlyTheOwnFieldIsRead() {
        XCTAssertEqual(start(), 0)
        XCTAssertNotEqual(start(), 0)
        XCTAssertNil(take())
        XCTAssertEqual(answer("a", "text", key: "other"), 0)
        XCTAssertEqual(take(), ["a", ""])
        XCTAssertEqual(answer(String(repeating: "a", count: 1_024), String(repeating: "b", count: 16_384)), 0)
        XCTAssertEqual(take()?.map(\.count), [1_024, 16_384])
        XCTAssertEqual(answer(String(repeating: "a", count: 1_025)), 0x8007_0057)
        XCTAssertEqual(answer("a", String(repeating: "b", count: 16_385)), 0x8007_0057)
        XCTAssertEqual(answer(""), 0x8007_0057)
        for number in 0 ..< 16 { XCTAssertEqual(answer("\(number)"), 0) }
        XCTAssertNotEqual(answer("one too many"), 0)
        XCTAssertEqual((0 ..< 17).map { _ in take()?[0] }, (0 ..< 16).map { "\($0)" } + [nil])
    }

    func testAfterTheEndNothingAnswersAndANewStartWorks() {
        XCTAssertEqual(start(), 0)
        platform_windows_toast_answers_stop()
        XCTAssertEqual(answer("late"), 0x8004_0154)
        XCTAssertEqual(start(), 0)
        XCTAssertEqual(answer("again"), 0)
        XCTAssertEqual(take(), ["again", ""])
    }

    func testABadClassIsRefused() {
        let input = Array("text".utf16)
        for name in ["", "{no}", String(repeating: "x", count: 38)] {
            let text = Array(name.utf16) + [0]
            XCTAssertLessThan(platform_windows_toast_answers_start(text, Int32(text.count - 1), input, 4) {}, 0)
        }
    }
}
#endif
