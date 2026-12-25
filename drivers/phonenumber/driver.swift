import Foundation
@testable import PhoneNumbers

func formatted(_ name: String, _ texts: [String], iterations: Int = 5) -> Workload {
    Workload(name, iterations: iterations) {
        return { _ in texts.map { PhoneNumber($0)?.international ?? $0 } }
    } digest: { result, digest in
        for text in result { digest.add(text) }
    }
}

func read(_ name: String, _ texts: [String], iterations: Int = 5) -> Workload {
    Workload(name, iterations: iterations) {
        return { _ in texts.map { DialledText("+" + $0) } }
    } digest: { result, digest in
        for number in result {
            digest.add(number?.digits ?? "-")
            digest.add(number?.extensionDigits ?? "-")
        }
    }
}

let stored = [
    "79991234567", "14155552671", "380501234567", "442079460958", "4915123456789", "971501234567",
    "919876543210", "5511987654321", "77012345678", "989123456789", "33612345678", "905321234567",
]
let written = [
    "+7 (999) 123-45-67", "+1 (415) 555-2671", "+380 50 123 45 67", "+44 20 7946 0958", "+49 1512 3456789", "+971 50 123 4567",
    "+91 98765-43210", "+55 11 98765-4321", "+7 701 234 5678", "+98 912 345 6789", "+33 6 12 34 56 78", "+90 532 123 45 67",
]
let extended = ["14155552671 ext. 55", "442079460958 x55", "14155552671,,55", "tel:+14155552671;phone-context=example.com"]
let foreign = ["\u{669}\u{667}\u{661}\u{665}\u{660}\u{661}\u{662}\u{663}\u{664}\u{665}\u{666}\u{667}", "7\u{A0}999\u{A0}123\u{A0}45\u{A0}67", "1 800 FLOWERS"]
let long = ["1234567" + String(repeating: " ", count: 240), "14155552671" + String(repeating: "-", count: 230) + "x1"]

let workloads = [
    read("only the digits of 12 stored numbers", stored),
    read("only the digits of 12 written numbers", written),
    read("only the digits of numbers with extensions", extended),
    formatted("12 stored numbers", stored),
    formatted("12 written numbers", written),
    formatted("one Russian number", ["79991234567"], iterations: 20),
    formatted("one American number", ["14155552671"], iterations: 20),
    formatted("one German number", ["4915123456789"], iterations: 20),
    formatted("anonymous numbers", ["88804567890", "88801234567"], iterations: 20),
    formatted("extensions and links", extended),
    formatted("other digits and letters", foreign),
    formatted("240 characters", long),
    formatted("too short", ["12", "+", "7"], iterations: 20),
]

let codes = ["1", "7", "20", "33", "39", "44", "49", "52", "54", "55", "62", "81", "86", "91", "98", "380", "888", "971", "999", "0"]
let marks = [" ", "-", "(", ")", ".", " (", ") ", "+", ",", "/", "\u{A0}", "x", "#", ";", "~", "\u{2011}", "\n", "\t"]
let tails = [" ext. 55", "x55", ",,55", " #55", " - 55#", ";ext=55", ";isub=12", ";phone-context=+1", " ", "...", " FLOWERS", "\u{1F4DE}"]

func text(_ random: inout Seeded) -> (input: String, damaged: Bool) {
    let isDamaged = Int.random(in: 0..<3, using: &random) == 0
    var result = Int.random(in: 0..<4, using: &random) == 0 ? "+" : ""
    result += codes.randomElement(using: &random)!
    for _ in 0..<Int.random(in: 0...13, using: &random) {
        if Int.random(in: 0..<4, using: &random) == 0 { result += marks[Int.random(in: 0..<(isDamaged ? marks.count : 7), using: &random)] }
        result += isDamaged && Int.random(in: 0..<12, using: &random) == 0 ? "\u{FF17}" : String(Int.random(in: 0...9, using: &random))
    }
    if isDamaged { result += tails.randomElement(using: &random)! }
    return (result, isDamaged)
}

try compare(workloads, random: RandomInputs(text) { input, digest in
    digest.add(input)
} run: { input in
    (DialledText("+" + input), PhoneNumber(input))
} digest: { result, digest in
    digest.add(result.0?.digits ?? "-")
    digest.add(result.0?.extensionDigits ?? "-")
    guard let number = result.1 else { return }
    digest.add(number.callingCode)
    digest.add(number.international)
    digest.add(number.regionCode ?? "-")
})
