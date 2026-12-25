import Foundation
import Strings

func texts(_ name: String, _ texts: [String], iterations: Int = 10) -> Workload {
    Workload(name, iterations: iterations) {
        return { _ in texts.map(\.trimmed) }
    } digest: { result, digest in
        for text in result { digest.add(text) }
    }
}

let russian = "Привет! Встречаемся завтра в шесть у метро, билеты я уже купил. Напиши, если задержишься. "

let workloads = [
    texts("short messages", ["Hello", "ok", "See you at six", "Привет, как дела?", "👍🏽", "https://telegram.org/faq"]),
    texts("a Russian message", [russian]),
    texts("an English message with quotes", ["He said \u{201C}six o\u{2019}clock\u{201D} \u{2014} and I\u{2019}ve already bought the tickets\u{2026} Write to me if you are late."]),
    texts("a message with spaces around it", ["\n  The tickets are in the mail. \n\n"]),
    texts("4,096 letters", [String(repeating: russian, count: 46)]),
    texts("400 quotes in a long text", [String(repeating: "“six” and more ", count: 200)]),
    texts("Japanese", ["明日の六時に駅で会いましょう。切符はもう買いました。"]),
    texts("empty", [""], iterations: 20),
    texts("only spaces", ["   \n"], iterations: 20),
    texts("one line separator", ["a\u{2028}b"], iterations: 20),
    texts("text with line separators", ["First line\u{2028}second line\u{2028}third line, a little longer than the others\u{2028}"]),
    texts("a separator after 4,000 letters", [String(repeating: russian, count: 45) + "\u{2028}end"]),
]

let words = ["Hello", "ok", " ", " ", "\n", "привет", "—", "“six”", "…", "42", "東京", "a", ".", "\t"]
let rare = ["\u{2028}", "\u{2029}", "\u{2028}\u{301}", " \u{301}", "\u{A0}", "\u{200B}", "\u{3000}", "\r\n", "\u{85}", "\u{600} ", "👩🏽‍💻", "\u{0}", "\u{FEFF}", "\u{2028}\u{2028}", "\u{1680}"]

func message(_ random: inout Seeded) -> (input: String, damaged: Bool) {
    let isDamaged = Int.random(in: 0..<2, using: &random) == 0
    var result = ""
    for _ in 0..<Int.random(in: 5...16, using: &random) {
        result += isDamaged && Int.random(in: 0..<3, using: &random) == 0 ? rare.randomElement(using: &random)! : words.randomElement(using: &random)!
    }
    if isDamaged { result += rare.randomElement(using: &random)! }
    return (result, isDamaged)
}

try compare(workloads, random: RandomInputs(message) { input, digest in
    digest.add(input)
} run: { input in
    input.trimmed
} digest: { text, digest in
    digest.add(text)
})
