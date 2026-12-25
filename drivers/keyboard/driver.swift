import Foundation
@testable import Strings

func keys(_ name: String, _ queries: [String], iterations: Int = 20) -> Workload {
    Workload(name, iterations: iterations) {
        return { _ in queries.map(\.transformKeyboard) }
    } digest: { result, digest in
        for texts in result {
            digest.add(texts.count)
            for text in texts { digest.add(text) }
        }
    }
}

func typed(_ text: String) -> [String] { text.indices.map { String(text[...$0]) } }

let workloads = [
    keys("typing a Russian name", typed("Александра Иванова")),
    keys("typing a Latin name", typed("alexandra smith")),
    keys("typing with the wrong layout", typed("руддщ цщкдв")),
    keys("one letter", ["ф"]),
    keys("one Latin letter", ["a"]),
    keys("empty", [""]),
    keys("Japanese", ["東京タワーの写真"]),
    keys("emoji", ["👩🏽‍🔧🏳️‍🌈👍🏾"]),
    keys("240 characters", [String(repeating: "поиск chat, ", count: 20)]),
]

let pool = Array("йцукенгшщзфывапролдячсмитьхъжэбюёЙЦУКЕНqwertyuiopQWERTY0123456789 .,-_@#").map(String.init)
let rare = ["и\u{306}", "е\u{308}", "\u{306}", "\u{200D}", "\u{FE0F}", "İ", "ß", "Σ", "ﬁ", "👩🏽‍🔧", "🇦🇪", "\r\n", "\u{0}", "東", "ا"]

func query(_ random: inout Seeded) -> (input: String, damaged: Bool) {
    let isDamaged = Int.random(in: 0..<3, using: &random) == 0
    var result = ""
    for _ in 0..<Int.random(in: 4...18, using: &random) {
        result += isDamaged && Int.random(in: 0..<3, using: &random) == 0 ? rare.randomElement(using: &random)! : pool.randomElement(using: &random)!
    }
    if isDamaged { result += rare.randomElement(using: &random)! }
    return (result, isDamaged)
}

try compare(workloads, random: RandomInputs(query) { input, digest in
    digest.add(input)
} run: { input in
    input.transformKeyboard
} digest: { texts, digest in
    digest.add(texts.count)
    for text in texts { digest.add(text) }
})
