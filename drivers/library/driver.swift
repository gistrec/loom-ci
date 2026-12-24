import Foundation
#if canImport(Glibc)
import Glibc
#endif
import LoomCompiler
import LoomCore

final class HostEnvironment: LoomEnvironment {
    let loomLocale: Locale
    let loomTimeZone = TimeZone(identifier: "Europe/Moscow")!

    init(_ locale: String = "ru_RU") { loomLocale = Locale(identifier: locale) }

    func localized(_ key: String) -> String {
        switch key {
        case "Many_other": return "%d подписчиков"
        case "Many_one": return "%d подписчик"
        case "Pair": return "%@ пригласил(а) %@"
        default: return key
        }
    }
}

nonisolated(unsafe) var outputs: [String: String] = [:]

func add(_ value: Value, _ digest: inout Digest) {
    switch value {
    case .null: digest.add("null")
    case let .bool(flag): digest.add("bool"); digest.add(flag)
    case let .int(number): digest.add("int"); digest.add(number)
    case let .double(number): digest.add("double"); digest.add(number)
    case let .string(text): digest.add("string"); digest.add(text)
    case let .list(items):
        digest.add("list")
        digest.add(items.count)
        for item in items { add(item, &digest) }
    case let .record(record):
        digest.add("record")
        digest.add(record.count)
        for (key, item) in zip(record.keys, record.values) {
            digest.add(key)
            add(item, &digest)
        }
    case .spans: fatalError("no spans expected")
    }
}

func text(_ path: String) throws -> String { try String(contentsOf: URL(fileURLWithPath: path), encoding: .utf8) }

/// The named top level functions and constants of a document, without its state and views.
func excerpt(_ path: String, _ names: [String]) throws -> String {
    var parts: [(name: String, lines: [Substring])] = []
    for line in try text(path).split(separator: "\n", omittingEmptySubsequences: false) {
        if let first = line.first, first.isLetter {
            let words = line.split(whereSeparator: { " (=".contains($0) }).filter { $0 != "export" }
            let named = words.count > 1 && (words[0] == "func" || words[0] == "let")
            parts.append((named ? String(words[1]) : "", [line]))
        } else if !parts.isEmpty {
            parts[parts.count - 1].lines.append(line)
        }
    }
    return try names.map { name in
        guard let part = parts.first(where: { $0.name == name }) else { throw CocoaError(.fileNoSuchFile, userInfo: ["name": name, "path": path]) }
        return part.lines.joined(separator: "\n").replacingOccurrences(of: "export ", with: "")
    }.joined(separator: "\n") + "\n"
}

func document(_ name: String, iterations: Int = 10, locale: String = "ru_RU", _ expression: String, code: @escaping () throws -> String, inputs: [Value]) -> Workload {
    Workload(name, iterations: iterations) {
        let source = try "import format\nimport text\nimport time\nimport motion\n" + code() + "\nstate out = nil\non run(v) { out = \(expression) }\nText(\"\")"
        let document = try LoomCompiler.compile(source)
        let runtime = LoomRuntime(document: document, environment: HostEnvironment(locale), libraries: .standard, trust: .app)
        func run(_ index: Int) -> Value {
            _ = runtime.handle("run", [inputs[index % inputs.count]])
            return runtime.value(of: "out") ?? .null
        }
        for index in 0..<20 { _ = run(index) }
        if isEmpty(run(0)) { outputs[name] = "nil" }
        return run
    } digest: { add($0, &$1) }
}

func call(_ name: String, _ expression: String, _ inputs: [Value], locale: String = "ru_RU") -> Workload {
    document(name, locale: locale, "map(v, v => \(expression))", code: { "" }, inputs: [.list(inputs), .list(inputs.reversed())])
}

func hundred(_ make: (Int) -> Value) -> [Value] { (0..<100).map(make) }

setenv("TZ", "Europe/Moscow", 1)

let sentence = "Привет! Завтра встречаемся в шесть вечера у входа, возьми документы и не забудь про билеты. "
let latin = "Hello! We are meeting tomorrow at six in the evening at the entrance, please bring the documents. "
let first = ["Алексей", "Мария", "Екатерина", "Дмитрий", "Ольга", "Константин", "Юлия", "Владислав"]
let last = ["Иванов", "Смирнова", "Кузнецов", "Васильева", "Новиков", "Морозова", "Преображенский"]
let names = hundred { .string("\(first[$0 % 8]) \(last[$0 % 7]) \($0)") }
let latinNames = hundred { .string("Channel number \($0)") }
let words = hundred { .string("\(first[$0 % 8])\($0)") }
let longTexts = hundred { .string(String(String(repeating: sentence, count: 5).dropFirst($0 % 17).prefix(400))) }
let longLatin = hundred { .string(String(String(repeating: latin, count: 5).dropFirst($0 % 17).prefix(400))) }
let sizes = [87, 940, 1_234, 9_999, 15_420, 238_900, 1_204_551, 48_730_112]
let counts = hundred { .int(sizes[$0 % 8] + $0 * 7) }
let small = hundred { .int($0) }
let nano = hundred { .int(sizes[$0 % 8] * 1_000_000 + $0 * 7_000) }
let fractions = hundred { .double(Double(sizes[$0 % 8]) * 0.013 + Double($0) / 7) }
let ratios = hundred { .double(Double($0) / 99) }
let dates = hundred { .int(1_766_500_000 - $0 * 40_111) }
let instants = hundred { ["seconds": .int(1_766_500_000 - $0 * 40_111)] }
let emoji = ["😀", "❤️", "👩🏽‍💻", "👍🏿", "🇷🇺", "☎️", "🏳️‍🌈", "🎉"]
let emojis = hundred { .string(emoji[$0 % 8]) }
let codes = hundred { .string(["USD", "EUR", "RUB", "CNY", "AED", "JPY", "GBP", "KZT"][$0 % 8]) }
let regions = hundred { .string(["US", "RU", "DE", "FR", "KZ", "JP", "GB", "CN"][$0 % 8]) }
let digits = hundred { .string("1 234 \($0)") }
let numbers = hundred { .string("\(sizes[$0 % 8]).\($0)") }
let lists = hundred { index in .list((0..<30).map { .int(($0 * 7 + index) % 23) }) }
let textLists = hundred { index in .list((0..<30).map { .string("\(first[($0 + index) % 8]) \($0 % 23)") }) }
let records = hundred { ["title": .string("Имя \($0)"), "unread": .int($0), "muted": false, "id": .string("\($0)")] }
let encoded = hundred { .string(Data("Текст номер \($0)".utf8).base64EncodedString()) }
let colors = hundred { .string(["#3390ec", "accent", "#ff0000|#00ff00", "text"][$0 % 4]) }

let functions = [
    call("00-control-int", "v", small),
    call("00-control-text", "v", names),
    call("count-names-ru", "count(v)", names),
    call("count-names-en", "count(v)", latinNames),
    call("count-400-ru", "count(v)", longTexts),
    call("count-400-en", "count(v)", longLatin),
    call("utf16-400-ru", "utf16(v)", longTexts),
    call("substring-initial-ru", "substring(v, 0, 1)", names),
    call("substring-initial-en", "substring(v, 0, 1)", latinNames),
    call("substring-rest-ru", "substring(v, 1)", names),
    call("substring-27-ru", "substring(v, 0, 27)", longTexts),
    call("substring-27-en", "substring(v, 0, 27)", longLatin),
    call("substring-297-ru", "substring(v, 0, 297)", longTexts),
    call("substring-one-at-300-ru", "substring(v, 300, 301)", longTexts),
    call("indexOf-ru", "indexOf(v, \"билеты\")", longTexts),
    call("indexOf-from-ru", "indexOf(v, \"билеты\", 90)", longTexts),
    call("indexOf-from-en", "indexOf(v, \"documents\", 90)", longLatin),
    call("indexOf-missing-ru", "indexOf(v, \"[\")", longTexts),
    call("startsWith-ru", "startsWith(v, \"Мария\")", names),
    call("endsWith-ru", "endsWith(v, \"9\")", names),
    call("trim-ru", "trim(v)", names),
    call("lower-ru", "lower(v)", names),
    call("upper-ru", "upper(v)", names),
    call("capitalize", "capitalize(v)", names),
    call("capitalize-en", "capitalize(v)", latinNames),
    call("padStart-2", "padStart(str(v), 2, \"0\")", small),
    call("padStart-6-hex", "padStart(hex(v), 6, \"0\")", counts),
    call("str-int", "str(v)", counts),
    call("str-double", "str(v)", fractions),
    call("fixed-2", "fixed(v, 2)", fractions),
    call("compact", "compact(v)", counts),
    call("reverse-text-ru", "reverse(v)", names),
    call("join-30", "join(v, \", \")", textLists),
    call("sum-30", "sum(v)", lists),
    call("unique-30-ints", "unique(v)", lists),
    call("unique-30-texts", "unique(v)", textLists),
    call("sort-30-texts", "sort(v)", textLists),
    call("reverse-30", "reverse(v)", lists),
    call("chunk-30", "chunk(v, 7)", lists),
    call("zip-30", "zip(v, v)", lists),
    call("max-30", "max(v)", lists),
    call("contains-30-texts", "contains(v, \"нет\")", textLists),
    call("indexOf-30-texts", "indexOf(v, \"нет\")", textLists),
    call("mergeRecord-one", "mergeRecord(v, [\"unread\": 5])", records),
    call("mergeRecord-new", "mergeRecord(v, [\"badge\": 5, \"ring\": 1])", records),
    call("keys", "keys(v)", records),
    call("l10n-plain", "l10n(\"Pair\")", small),
    call("l10n-two", "l10n(\"Pair\", v, v)", names),
    call("l10nPlural", "l10nPlural(\"Many\", v)", counts),
    call("plural", "plural(v, \"# день\", \"# дня\", \"# дней\")", counts),
    call("format-two", "format(\"%@: %@\", v, v)", names),
    call("formatCompactNumber", "formatCompactNumber(v)", counts),
    call("formatCompactNumber-named", "formatCompactNumber(v, \"en_US\")", counts),
    call("formatUnits-ton", "formatUnits(v, 9, 2, 0, \".\", \",\")", nano),
    call("formatUnits-grouped", "formatUnits(v, 0, 0, 0, \".\", \" \")", counts),
    call("formatUnits-locale", "formatUnits(v, 0)", counts),
    call("formatPercent", "formatPercent(v, 1)", ratios),
    call("formatDate-medium", "formatDate(v)", dates),
    call("formatDate-time", "formatDate(v, \"time\")", dates),
    call("formatDate-dateTimeSeconds", "formatDate(v, \"dateTimeSeconds\")", dates),
    call("formatDate-full", "formatDate(v, \"full\")", dates),
    call("formatDate-pattern", "formatDate(v, [\"pattern\": \"yyyyMMdd\"])", dates),
    call("formatDate-pattern-gregorian", "formatDate(v, [\"pattern\": \"LLLL\", \"calendar\": \"gregorian\"], \"ru\")", dates),
    call("formatDate-template-locale", "formatDate(v, \"d MMM yyyy\", \"ru\")", dates),
    call("formatDate-long-locale", "formatDate(v, \"long\", \"ru\")", dates),
    call("formatDatePattern-current", "formatDatePattern(v, \"MMM d, yyyy\", nil, nil, \"current\")", dates),
    call("datePattern", "datePattern(\"MdY\", \"ru\")", small),
    call("uses12HourClock", "uses12HourClock(\"en_US\")", small),
    call("shortTime", "shortTime(v % 24, v % 60)", small),
    call("relativeDate", "relativeDate(v, 1766500000)", dates),
    call("dateFormat", "dateFormat(v, \"Asia/Dubai\")", instants),
    call("dateDayRange", "dateDayRange(v, \"Asia/Dubai\")", instants),
    call("currencyName", "currencyName(v)", codes),
    call("format.languageName", "format.languageName(\"de\", \"ru\")", small),
    call("format.regionName", "format.regionName(v, \"ru\")", regions),
    call("format.time", "format.time(v)", dates),
    call("format.dateTime", "format.dateTime(v)", dates),
    call("format.currency", "format.currency(v, \"USD\")", counts),
    call("format.bytes", "format.bytes(v)", counts),
    call("format.duration", "format.duration(v)", counts),
    call("format.percent", "format.percent(v, 1)", ratios),
    call("format.double", "format.double(v)", fractions),
    call("time.tzOffset", "time.tzOffset(v)", dates),
    call("time.dayStart", "time.dayStart(2026, 1 + v % 12, 1 + v % 28)", small),
    call("text.digits", "text.digits(v)", digits),
    call("text.number", "text.number(v)", digits),
    call("text.withoutEmoji-ru", "text.withoutEmoji(v)", names),
    call("text.glyphCount", "text.glyphCount(v)", emojis),
    call("text.trimCharacters-ru", "text.trimCharacters(v)", names),
    call("text.find-ru", "text.find(v, \"билеты\")", longTexts),
    call("text.replacing-ru", "text.replacing(v, \"билеты\", \"вещи\")", longTexts),
    call("text.double", "text.double(v)", numbers),
    call("parseInt", "parseInt(v)", hundred { .string("\($0 * 991)") }),
    call("parseDouble", "parseDouble(v)", numbers),
    call("motion.springSamples-121", "motion.springSamples(0.1, 1, 13.4164, 0.6559, 121, 0.856)", Array(small.prefix(10))),
    call("motion.springSettle", "motion.springSettle(100, 0.2, 21, 0.84, 120, 2)", Array(small.prefix(10))),
    call("motion.ease", "motion.ease(v, \"easeInOut\")", ratios),
    call("percentEncode-ru", "percentEncode(v, \"unreserved\")", names),
    call("percentEncode-en", "percentEncode(v, \"segment\")", latinNames),
    call("regexMatches-anchored", "regexMatches(v, \"^[0-9]+$\")", digits),
    call("regexMatches-class-400-ru", "regexMatches(v, \"[֐-ࣿ]\")", longTexts),
    call("regexExtract-name", "regexExtract(v, \"[\\\\p{L}\\\\p{M}\\\\p{N}_]((.|\\\\n|\\\\r)*[\\\\p{L}\\\\p{M}\\\\p{N}_])?\")", words),
    call("regexFindAll-400-ru", "regexFindAll(v, \"(@[a-zA-Z0-9_]+|#[\\\\p{L}\\\\p{M}\\\\p{N}_]+)\", 128)", longTexts),
    call("splitWhitespace-400-ru", "splitWhitespace(v)", longTexts),
    call("codepoints-emoji", "codepoints(v)", emojis),
    call("emojiStripSkinTone", "emojiStripSkinTone(v)", emojis),
    call("emojiWithSkinTone", "emojiWithSkinTone(v, \"🏿\")", emojis),
    call("emojiNormalize", "emojiNormalize(v)", emojis),
    call("base64", "base64(v)", names),
    call("base64Decode", "base64Decode(v)", encoded),
    call("sha256", "sha256(v)", names),
    call("uuid", "uuid(v)", names),
    call("color-opacity", "color(v, opacity: 0.5)", colors),
    call("darker", "darker(v)", colors),
    call("mix", "mix(v, \"#000000\", 0.3)", colors),
    call("mixColors", "mixColors(v, \"black\", 0.3)", colors),
    call("mixColors-hsb", "mixColors(v, \"#e53935\", 0.3, \"hsb\")", colors),
    call("hsl", "hsl(v, 0.5, 0.5)", small),
    call("oklch", "oklch([v, 0.4, 0.2])", ratios),
    call("oklchToRGB", "oklchToRGB([0.7, 0.2, v])", ratios),
    call("textRuns", "textRuns(v, [[\"start\": 3, \"end\": 9, \"weight\": \"bold\"], [\"start\": 20, \"end\": 44, \"italic\": true]])", longTexts),
]

let calendar = { try text("calendar.month.loom").replacingOccurrences(of: "import time\n", with: "") }
let months = { try calendar() + "func months(year, language) = map(range(1, 13), m => [\"value\": m, \"title\": capitalizedName(formatDate(time.dayStart(year, m, 1) + 43200, [\"pattern\": \"LLLL\", \"calendar\": \"gregorian\"], language))])\n" }
let history = { try calendar() + "func shifted(day, delta) = dayParts(day + 43200 + 86400 * delta)\n" }
let options = "[\"lowYear\": 2013, \"canBeNoYear\": false, \"onlyFuture\": false]"
let bold: (String) -> Value = { .string($0) }
let caption = "**Мария Смирнова** и ещё 5 друзей празднуют день рождения сегодня! Подарите им [Telegram Premium](premium) — **скидка 20 %** действует до конца недели."
let ads = "Anyone can create an ad to display in this channel — with minimal budgets. Check out the Telegram Ad Platform for details. [Learn More >](https://ads.telegram.org)"
let terms = String(repeating: sentence, count: 30) + "📌"
let marks: Value = .list((0..<12).map { ["start": .int($0 * 200 + 5), "end": .int($0 * 200 + 60), "kind": .string($0 % 2 == 0 ? "bold" : "url"), "url": "https://telegram.org"] })
let currencies: Value = .list(["USD", "EUR", "RUB", "CNY", "AED", "JPY", "GBP", "KZT", "UAH", "BYN", "INR", "BRL", "TRY", "PLN", "CHF", "CAD", "AUD", "SGD", "HKD", "KRW", "THB", "VND", "IDR", "MYR", "PHP", "MXN", "ARS", "CLP", "COP", "ILS", "SAR", "EGP", "ZAR", "NGN", "KES", "SEK", "NOK", "DKK", "CZK", "HUF"].map { .string($0) })
let options2: [Value] = (0..<10).map { index in
    ["text": .string(String(sentence.dropFirst(index)) + "😀 " + sentence), "entities": [["offset": .int(92 - index), "length": 2, "fileId": "5368324170671202286"]]]
}

let callers = [
    document("doc-calendar-grid", "weeks(grid(v.year, v.month, 1766534400, \"ru\"), v.year, v.month, \(options), nil, true)", code: calendar, inputs: [["year": 2026, "month": 12], ["year": 2026, "month": 11]]),
    document("doc-calendar-history", "map(range(42), i => shifted(v, i))", code: history, inputs: [1_764_536_400, 1_761_944_400]),
    document("doc-calendar-months", "months(v, \"ru\")", code: months, inputs: [2025, 2026]),
    document("doc-search-variants", "[queryVariants(v), isSavedMessagesQuery(v)]", code: { try excerpt("chatlist.search-logic.loom", ["ruQwerty", "enQwerty", "mapRuChar", "transformKeyboard", "queryVariants", "isSavedMessagesQuery"]) }, inputs: ["мария смирно", "мария смирнов"]),
    document("doc-banner-markdown-ru", "spans(v, [\"bold\": [\"weight\": \"medium\"], \"link\": [\"color\": \"accent\"]])", code: { try text("markdown.loom") }, inputs: [bold(caption), bold(caption + " ")]),
    document("doc-poll-emoji-parts", "map(v, o => emojiParts(o.text, o.entities))", code: { try excerpt("poll.results.loom", ["validEmojiEntities", "nonOverlapping", "emojiPartStep", "emojiParts"]) }, inputs: [.list(options2), .list(options2.reversed())]),
    document("doc-poll-newline", "filterText(\"question\", v, [])", code: { try text("poll.text.loom") }, inputs: [.string(sentence + "\n" + sentence), .string(sentence + "\n\n" + sentence)]),
    document("doc-terms", iterations: 3, "termsSpans(v, \(literal(marks)))", code: { try excerpt("auth.terms.loom", ["utf16Boundary", "utf16ToChar", "normalizedEntity", "applyMark", "applyMarks", "termsSpans"]) }, inputs: [.string(terms), .string(terms + " ")]),
    document("doc-call-caption", "captionTail(v)", code: { try excerpt("call.peer.loom", ["captionTail"]) }, inputs: Array(longTexts.prefix(4))),
    document("doc-currency-menu", "currencyMenu(v)", code: { try excerpt("wallet.home.loom", ["currencyItem", "currencyMenu"]) }, inputs: [["selectedCurrency": "USD", "currencies": currencies], ["selectedCurrency": "KZT", "currencies": currencies]]),
    document("doc-header-motion", "headerGlyphs(v)", code: { try excerpt("chat.screen.loom", ["headerGlyphs"]) }, inputs: Array(names.prefix(4))),
    document("doc-instant-rtl", "map(v, s => containsRTL(s))", code: { try excerpt("instantPage.content.loom", ["containsRTL"]) }, inputs: [.list(Array(longTexts.prefix(30))), .list(Array(longTexts.suffix(30)))]),
    document("doc-instant-rtl-long", iterations: 3, "containsRTL(v)", code: { try excerpt("instantPage.content.loom", ["containsRTL"]) }, inputs: [.string(terms), .string(terms + " ")]),
    document("doc-emoji-records", "map(v, s => glyphRecord(s))", code: { try excerpt("entertainment.emoji.glyphs.loom", ["isGlyphModifier", "glyphKey", "glyphFirst", "glyphRecord"]) }, inputs: [.list(emojis), .list(emojis.reversed())]),
    document("doc-ads-info-en", "adInfoSpans(parseAdInfoRuns(v))", code: { try excerpt("monetization.fragment_ads_info.loom", ["findUnescaped", "unescapeStep", "unescapeMarkdown", "appendAdRun", "parseAdLink", "adInfoStep", "parseAdInfoRuns", "adInfoSpans"]) }, inputs: [.string(ads), .string(ads + " ")]),
    document("doc-ads-info-ascii", "adInfoSpans(parseAdInfoRuns(v))", code: { try excerpt("monetization.fragment_ads_info.loom", ["findUnescaped", "unescapeStep", "unescapeMarkdown", "appendAdRun", "parseAdLink", "adInfoStep", "parseAdInfoRuns", "adInfoSpans"]) }, inputs: [.string(ads.replacingOccurrences(of: "—", with: "-")), .string(ads.replacingOccurrences(of: "—", with: "-") + " ")]),
    document("doc-wallet-paragraph", "hashAt(v)", code: { try excerpt("wallet.info.paragraph.loom", ["hashAt"]) }, inputs: Array(longTexts.prefix(4))),
    document("doc-settings-date-pattern", "map([v, v + 1], x => datePattern(\"MdY\", \"ru\"))", code: { "" }, inputs: [1, 2]),
    document("doc-initials", "map(v, s => upper(substring(s, 0, 1)))", code: { "" }, inputs: [.list(names), .list(names.reversed())]),
    document("doc-clip-names", "map(v, s => count(s) > 13 ? substring(s, 0, 10) + \"...\" : s)", code: { "" }, inputs: [.list(names), .list(names.reversed())]),
]

func literal(_ value: Value) -> String {
    switch value {
    case let .int(number): return "\(number)"
    case let .string(text): return "\"\(text)\""
    case let .list(items): return "[" + items.map(literal).joined(separator: ", ") + "]"
    case let .record(record): return "[" + zip(record.keys, record.values).map { "\"\($0)\": \(literal($1))" }.joined(separator: ", ") + "]"
    default: return "nil"
    }
}

func isEmpty(_ value: Value) -> Bool {
    switch value {
    case .null: return true
    case let .list(items): return !items.isEmpty && items.allSatisfy(isEmpty)
    default: return false
    }
}

/// `list` tries every workload once. One that fails is replaced by a cheap workload whose name tells why.
func broken(_ name: String) -> Workload {
    Workload(name, iterations: 1) { { _ in 0 } } digest: { $1.add($0) }
}

let all = functions + callers
let arguments = CommandLine.arguments
if arguments.count == 2 {
    try count(all.map { workload in
        do {
            _ = try workload.hash(1)
            return outputs[workload.name] == nil ? workload : broken("broken nil \(workload.name)")
        } catch {
            return broken("broken \(workload.name) " + "\(error)".replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ").prefix(300))
        }
    })
} else {
    try count(all + (arguments[2].hasPrefix("broken") ? [broken(arguments[2])] : []))
}
