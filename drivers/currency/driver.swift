import CurrencyFormat
import Foundation

func prices(_ name: String, _ amounts: [Int64], _ currency: String, iterations: Int = 20) -> Workload {
    Workload(name, iterations: iterations) {
        return { _ in amounts.map { formatCurrencyAmount($0, currency: currency) } }
    } digest: { result, digest in
        for text in result { digest.add(text) }
    }
}

let stars: [Int64] = [99, 149, 199, 499, 999, 1_499, 1_999, 4_999, 9_999, 14_999, 49_999, 199_999]

let workloads = [
    prices("star packs in dollars", stars, "USD"),
    prices("star packs in euros", stars, "EUR"),
    prices("star packs in roubles", stars.map { $0 * 90 }, "RUB"),
    prices("star packs in yen", stars, "JPY"),
    prices("TON transactions", [1_000_000_000, 2_500_000_000, 123_456_789, 20_000_000, 1_234_567_890_123, -5_000_000_000], "TON"),
    prices("star balance", [0, 50, 2_500, 1_000_000], "XTR"),
    prices("one digit", [5], "XTR"),
    prices("nothing to pay", [0], "USD"),
    prices("dinars", [1_234, 10], "KWD"),
    prices("unknown currency", [123_456], "ZzZ"),
    prices("largest amount", [.min, .max], "USD"),
]

let codes = "USD EUR RUB JPY KWD TON XTR GBP INR IDR UZS CHF UAH CLP VND BRL IRR MRO SEK KZT AED BHD TRY CNY".components(separatedBy: " ")
let unknown = ["", "ZzZ", "\u{20AC}", "usdt", "eu", "US D", "\u{1F4B0}", "ZZZZZZZZZZ"]

struct Price {
    let amount: Int64
    let currency: String
}

func price(_ random: inout Seeded) -> (input: Price, damaged: Bool) {
    let isDamaged = Int.random(in: 0..<4, using: &random) == 0
    let size = Int.random(in: 14...63, using: &random)
    let amount = Int64.random(in: .min ... .max, using: &random) >> Int64(63 - size)
    let known = codes.randomElement(using: &random)!
    return (Price(amount: amount, currency: isDamaged ? unknown.randomElement(using: &random)! : Bool.random(using: &random) ? known : known.lowercased()), isDamaged)
}

try compare(workloads, random: RandomInputs(price) { input, digest in
    digest.add(Int(input.amount))
    digest.add(input.currency)
} run: { input in
    formatCurrencyAmount(input.amount, currency: input.currency)
} digest: { text, digest in
    digest.add(text)
})
