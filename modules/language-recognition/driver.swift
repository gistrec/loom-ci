import Foundation

public protocol PlatformServicing {}

private let samples: [(language: String, text: String)] = [
    ("en", "Hi, how are you today? See you tomorrow evening. I can't come to work today because I am ill. "),
    ("ru", "Привет, как у тебя дела сегодня? Увидимся завтра вечером. Я не могу прийти на работу, потому что заболел. "),
    ("de", "Hallo, wie geht es dir heute? Wir sehen uns morgen Abend. Das Meeting ist leider cancelled worden. "),
    ("tr", "Merhaba, bugün nasılsın? Yarın akşam görüşürüz. Akşam eve gelince beni arar mısın, çok önemli. "),
    ("vi", "Chào bạn, hôm nay bạn thế nào? Hẹn gặp lại tối mai. Hôm nay tôi không thể đi làm vì tôi bị ốm. "),
    ("ar", "مرحبا، كيف حالك اليوم؟ هل يمكننا أن نلتقي غدا؟ لا أستطيع الحضور إلى العمل اليوم لأنني مريض. "),
    ("fa", "سلام، امروز حالت چطور است؟ فردا می‌بینمت. "),
    ("hi", "नमस्ते, आज आप कैसे हैं? हम कल मिलेंगे। "),
    ("zh-Hans", "你好，今天过得怎么样？我们明天见。今天天气很好。我们走吧，请问这个多少钱？"),
    ("ja", "こんにちは、今日は元気ですか？明日会いましょう。新しいiPhoneをAmazonで買いました。"),
    ("ko", "안녕하세요, 오늘 어떻게 지내세요? 내일 만나요. "),
    ("th", "สวัสดี วันนี้เป็นอย่างไรบ้าง เจอกันพรุ่งนี้ "),
    ("links", "Вот статья: https://example.com/the-weather-is-nice-today?q=1 от @the_weather, пиши на me@example.com или example.org/a. ")
]

private func text(_ sample: Int, _ letters: Int) -> String {
    let part = samples[sample].text
    return String(String(repeating: part, count: letters / part.count + 1).prefix(letters))
}

/// numbers: what to do, the most answers.
enum Driver: Module {
    struct Prepared {
        var task: Int, maximum: Int, texts: [String]
    }

    static func input(_ name: String, _ task: Int, most maximum: Int = 4, _ texts: [String]) -> Input {
        Input(name, [task, maximum], Array(texts.joined(separator: "\0").utf8))
    }

    static func fixed(_ put: (Kind, Input) -> Void) {
        for index in samples.indices {
            for letters in [0, 1, 2, 5, 20, 140, 700] {
                for task in 0 ..< 3 { put(.ordinary, input("\(samples[index].language) \(letters)", task, [text(index, letters)])) }
            }
        }
        for maximum in [-1, 0, 1, 2, 100] { put(.extreme, input("maximum \(maximum)", 1, most: maximum, ["Internet problem"])) }
        for part in ["a", "-", "a.", "A1.", "@", "!б?a", "e\u{301}"] {
            for task in 0 ..< 3 { put(.extreme, input("16,000 of \(part)", task, [String(repeating: part, count: 16_000 / part.count)])) }
        }
    }

    static func random(_ random: inout Random) -> Input {
        var text = ""
        for _ in 0 ... random.below(6) {
            let letters = Array(samples[random.below(samples.count)].text), start = random.below(letters.count)
            text += String(letters[start ..< min(letters.count, start + 1 + random.below(60))])
        }
        return input("random", random.below(3), most: 1 + random.below(4), [text])
    }

    static func large(_ put: (Input) -> Void) {
        put(input("First use, Latin alphabet: the tables of the model", 3, [""]))
        put(input("First use, all four alphabets", 4, [""]))
        for letters in [50, 200, 512] {
            for index in [0, 1, 8] { put(input("Message of \(letters) letters, \(samples[index].language): languages", 1, [text(index, letters)])) }
        }
        put(input("Message of 200 letters with links: languages", 1, [text(12, 200)]))
        for index in [0, 1, 5, 8, 12] { put(input("Message of 4,096 letters, \(samples[index].language): sentences and languages", 2, [text(index, 4_096)])) }
        put(input("Message of 4,096 letters with separate accents: sentences and languages", 2, [String(text(4, 4_096)).decomposedStringWithCanonicalMapping]))
        put(input("Chat of 1,000 messages of 140 letters in 13 kinds: sentences and languages", 2, (0 ..< 1_000).map { text($0 % samples.count, 140) }))
        put(input("Article of 100,000 letters, en: sentences", 0, [text(0, 100_000)]))
        put(input("Article of 100,000 letters, en: sentences and languages", 2, [text(0, 100_000)]))
        put(input("Article of 100,000 letters, zh: sentences and languages", 2, [text(8, 100_000)]))
    }

    static func prepare(_ input: Input) -> Prepared {
        let numbers = input.numbers + [0, 0]
        if numbers[0] < 3 { _ = [LanguageModel.latin, .cyrillic, .arabic, .devanagari].map { $0.lists("a") } }
        return Prepared(task: numbers[0], maximum: numbers[1], texts: String(decoding: input.bytes, as: UTF8.self).components(separatedBy: "\0"))
    }

    /// The loop of `chatTranslationNeedsTranslation`, with a target that no text has, so that it reads everything.
    private static func pieces(_ text: String) -> [String] {
        PortableLanguageRecognition.shared.sentences(in: text).flatMap { sentence -> [String] in
            var remaining = sentence[...], result: [String] = []
            while !remaining.isEmpty {
                let sample = String(remaining.prefix(256))
                remaining = remaining.dropFirst(sample.count)
                result.append(sample)
            }
            return result
        }
    }

    static func run(_ prepared: Prepared) -> [(String, Double)]? {
        let recognition = PortableLanguageRecognition.shared
        switch prepared.task {
        case 0: return prepared.texts.flatMap { recognition.sentences(in: $0).map { ($0, 0) } }
        case 1: return prepared.texts.flatMap { recognition.hypotheses(for: $0, maximum: prepared.maximum).map { ($0.key.rawValue, $0.value) }.sorted { $0.0 < $1.0 } }
        case 2: return prepared.texts.flatMap { pieces($0).map { ($0, recognition.probabilityOfAnotherLanguage(in: $0, than: { $0.rawValue == "xx" })) } }
        case 3: return LanguageModel(LanguageWords.latin).lists("the") ? [] : nil
        default: return [LanguageWords.latin, LanguageWords.cyrillic, LanguageWords.arabic, LanguageWords.devanagari].map { LanguageModel($0).lists("the") }.contains(true) ? [] : nil
        }
    }

    /// The probabilities are rounded: Swift adds them in the order of a dictionary, which is another one in every process.
    static func digest(_ output: [(String, Double)], _ digest: inout Digest) {
        digest.add(output.count)
        for (text, value) in output {
            digest.add(text)
            digest.add(Int((value * 1e7).rounded()))
        }
    }
}
