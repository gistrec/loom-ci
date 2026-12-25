import Foundation
import FoundationUtils

func codes(_ name: String, _ texts: [String], iterations: Int = 5) -> Workload {
    Workload(name, iterations: iterations) {
        return { _ in texts.map { loginCodeRanges(in: $0) } }
    } digest: { result, digest in
        for ranges in result {
            digest.add(ranges.count)
            for range in ranges {
                digest.add(range.location)
                digest.add(range.length)
            }
        }
    }
}

let english = "Login code: 12345. Do not give this code to anyone, even if they say they are from Telegram!\n\nThis code can be used to log in to your Telegram account. We never ask it for anything else.\n\nIf you didn't request this code by trying to log in on another device, simply ignore this message."
let russian = "Код для входа в Telegram: 54321. Не давайте код никому, даже если его требуют от имени Telegram!\n\nЭтот код используется для входа в Ваш аккаунт в Telegram. Он никогда не нужен для чего-либо ещё.\n\nЕсли Вы не запрашивали код для входа, проигнорируйте это сообщение."
let device = "New login. Dear Alexandra, we detected a login into your account from a new device on 25/12/2026 at 12:04:31 UTC.\n\nDevice: Telegram Desktop 5.12.3, Windows 11 x64\nLocation: Moscow, Russia (IP = 203.0.113.17)\n\nIf this wasn't you, you can terminate that session in Settings > Devices."
let web = "Web login code. Dear Alexandra, we received a request from your account to log in on my.telegram.org. This is your login code:\nJ9cK2Lp_aXq\n\nDo not give this code to anyone, even if they say they're from Telegram!"

let workloads = [
    codes("login code in English", [english]),
    codes("login code in Russian", [russian]),
    codes("new device", [device]),
    codes("web login", [web]),
    codes("verification code", ["123-456 is your verification code."], iterations: 20),
    codes("only a code", ["12345"], iterations: 20),
    codes("empty text", [""], iterations: 20),
    codes("one word", ["Hello"], iterations: 20),
    codes("Arabic digits", ["رمز تسجيل الدخول: \u{661}\u{662}\u{663}\u{664}\u{665}. لا تعطِ هذا الرمز لأي شخص."], iterations: 20),
    codes("4,096 letters", [String(repeating: "ожидание ", count: 455)]),
    codes("4,096 Hindi letters", [String(repeating: "प्रतीक्षा ", count: 409)]),
    codes("4,096 Japanese letters", [String(repeating: "お待ちください。", count: 512)]),
    codes("4,096 Arabic letters", [String(repeating: "الانتظار ", count: 455)]),
    codes("4,096 digits", [String(repeating: "1", count: 4096)]),
    codes("a long list of numbers", [(100..<900).map(String.init).joined(separator: " ")]),
]

let words = ["code", "Code:", ": ", "код: ", "Telegram", "QWERT", "aB3dE", "XBzykWpTs", "J9cK2Lp_aXq", "123", "12", "12345", "123-456", "-", "--", "_", "1-", " ", " ", "\n", ".", ":", "login", "Qwerty", "qwErty", "A", "z", "5.12"]
let rare = ["\u{661}\u{662}\u{663}", "\u{966}", "𝟏𝟐𝟑", "\u{FF11}", "👩🏽‍💻", "1\u{301}2", "\u{200B}", "\u{0}", "\u{B2}", "½", "Ⅻ", "e\u{301}", "\r\n", "\u{1E950}\u{1E951}\u{1E952}", "٪", "－", "\u{10D30}\u{10D31}\u{10D32}", "\u{1E140}", "\u{11950}", "\u{1E4F0}", "\u{1FBF0}\u{1FBF1}\u{1FBF2}", "\u{A620}\u{A621}\u{A622}", "\u{ABF0}", "\u{1D7CE}", "\u{FF19}", "\u{1099}\u{1091}\u{1092}"]

func message(_ random: inout Seeded) -> (input: String, damaged: Bool) {
    let isDamaged = Int.random(in: 0..<3, using: &random) == 0
    var result = ""
    for _ in 0..<Int.random(in: 5...24, using: &random) {
        result += isDamaged && Int.random(in: 0..<3, using: &random) == 0 ? rare.randomElement(using: &random)! : words.randomElement(using: &random)!
        if Int.random(in: 0..<3, using: &random) == 0 { result += " " }
    }
    if isDamaged { result += rare.randomElement(using: &random)! }
    if Int.random(in: 0..<20, using: &random) == 0 { result += String(repeating: "a1", count: Int.random(in: 28...36, using: &random)) }
    return (result, isDamaged)
}

try compare(workloads, random: RandomInputs(message) { input, digest in
    digest.add(input)
} run: { input in
    loginCodeRanges(in: input)
} digest: { ranges, digest in
    digest.add(ranges.count)
    for range in ranges {
        digest.add(range.location)
        digest.add(range.length)
    }
})
