import Foundation
import LoomCore

struct Random: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return (state ^ (state >> 33)) &* 0xff51_afd7_ed55_8ccd
    }
}

let russian = "Привет! Встречаемся завтра в 18:30 у входа, возьми с собой билеты и зарядку. Если опоздаешь, напиши мне. "
let english = "Hello! Let's meet tomorrow at 18:30 by the entrance, bring the tickets and a charger. If you are late, write me. "
let emoji = "Ура 🎉🎉 едем 👨‍👩‍👧 на море 🇪🇸 ❤️ возьми 👍🏽 крем и очки 😎! "

func message(_ source: String, _ length: Int) -> String {
    String(String(repeating: source, count: length / source.count + 1).prefix(length))
}

struct Result {
    var text: String
    var numbers: [Int]
}

func stop(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(5)
}

func isLow(_ place: UnsafeMutableRawPointer?) -> Bool {
    guard let place, place != MAP_FAILED else { stop("no memory") }
    return UInt(bitPattern: place) < 1 << 32
}

func leaveLowMemory() {
    var pages = 64 << 20
    while pages >= 64 << 10 {
        while isLow(mmap(nil, pages, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0)) {}
        pages /= 32
    }
    while isLow(malloc(100_000)) {}
    var size = 24
    while size < 8_192 {
        while isLow(malloc(size)) {}
        size += 16
    }
}

func utf16Length(_ text: some StringProtocol) -> Int { text.unicodeScalars.reduce(0) { $0 + UTF16.width($1) } }

func editing(_ name: String, _ text: String, iterations: Int = 40, limit: Int = 0, _ change: @escaping (inout LoomFieldEditor, Int) -> [Int]) -> Workload {
    Workload(name, iterations: iterations) {
        leaveLowMemory()
        let text = String(decoding: Array(text.utf8), as: UTF8.self)
        var editor = LoomFieldEditor(text: text, multiline: true, limit: limit, sessionID: 1)
        let caret = utf16Length(text.prefix(text.count * 3 / 4))
        editor.edit.select(caret..<caret)
        var rehearsal = editor
        for index in 0..<8 { _ = change(&rehearsal, index) }
        rehearsal = editor
        leaveLowMemory()
        return { index in
            let numbers = change(&editor, index)
            guard editor.edit.caret < 10_000, editor.edit.anchor < 10_000 else { stop("\(name): step \(index) caret \(editor.edit.caret) anchor \(editor.edit.anchor) length \(editor.edit.length) of \(utf16Length(editor.text))") }
            return Result(text: editor.text, numbers: numbers + [editor.edit.anchor, editor.edit.caret, editor.edit.undoDepth])
        }
    } digest: { result, digest in
        digest.add(result.text)
        for number in result.numbers { digest.add(number) }
    }
}

func operations(_ name: String, _ text: String, letter: String) -> [Workload] {
    let bytes = text.utf8.count * 3 / 4, units = utf16Length(text.prefix(text.count * 3 / 4))
    func byte(_ index: Int) -> Int { bytes - 1 - index * 7 % max(1, bytes / 4) }
    return [
        editing("type-\(name)", text) { editor, _ in
            editor.edit.replace(with: letter, as: .typing)
            return [editor.edit.bytes(before: editor.edit.caret)]
        },
        editing("type-limit-\(name)", text, limit: 4_096) { editor, _ in
            editor.edit.replace(with: letter, as: .typing)
            return [editor.edit.bytes(before: editor.edit.caret)]
        },
        editing("erase-\(name)", text, iterations: max(1, min(40, units / 2))) { editor, _ in
            editor.edit.replace(editor.edit.before(editor.edit.caret)..<editor.edit.caret, with: "", as: .deleting)
            return [editor.edit.bytes(before: editor.edit.caret)]
        },
        editing("drag-\(name)", text) { editor, index in
            editor.edit.place(editor.edit.character(at: editor.edit.offset(byte: byte(index))), extending: index > 0)
            let selection = editor.edit.selection
            return [editor.edit.bytes(before: selection.lowerBound), editor.edit.bytes(before: selection.upperBound)]
        },
        editing("arrow-\(name)", text) { editor, index in
            editor.edit.place(index % 4 == 3 ? editor.edit.after(editor.edit.caret) : editor.edit.before(editor.edit.caret))
            return [editor.edit.bytes(before: editor.edit.caret)]
        },
        editing("word-jump-\(name)", text) { editor, index in
            editor.edit.place(editor.edit.word(from: editor.edit.caret, forward: index % 4 == 3))
            return []
        },
        editing("double-click-\(name)", text) { editor, index in
            editor.edit.select(editor.edit.word(at: editor.edit.character(at: editor.edit.offset(byte: byte(index)))))
            return []
        },
        editing("compose-\(name)", text) { editor, index in
            editor.setComposingText(String(repeating: letter, count: 1 + index % 8), newCursorPosition: 1, session: 1)
            return [editor.edit.marked?.lowerBound ?? -1, editor.edit.marked?.upperBound ?? -1]
        },
        editing("ime-commit-\(name)", text) { editor, _ in
            let result = editor.commitText(letter, newCursorPosition: 1, session: 1)
            let around = editor.surroundingText(beforeUTF16: 64, afterUTF16: 64)
            return [result.textChanged ? 1 : 0, around.offset, around.selectionStart]
        },
        editing("ime-select-\(name)", text) { editor, index in
            let result = editor.setSelection(utf16Start: max(0, units - 2 - index % 9), utf16End: units, session: 1)
            return [result.selectionChanged ? 1 : 0]
        },
    ]
}

let pieces = ["", "a", "Z9", " ", ".", "'", "\n", "\r\n", "я", "é", "e\u{301}", "\u{301}", "\u{200d}", "日本語", "か\u{3099}", "한", "\u{1112}\u{1161}", "क\u{94d}ष", "\u{94d}", "\u{600}", "😀", "👍🏽", "👨‍👩‍👧", "❤️", "🇯🇵", "\u{1f1f7}", "עברית"]

func randomEdits(_ index: Int) -> [Result] {
        var random = Random(state: UInt64(index) * 977 + 5)
        var results: [Result] = []
        var editor = LoomFieldEditor(text: "", multiline: index % 3 != 0, limit: [0, 40, 12][index % 3], sessionID: 1)
        for step in 0..<4_000 {
            if step % 400 == 399 { editor = LoomFieldEditor(text: (0..<30).map { _ in pieces.randomElement(using: &random)! }.joined(), multiline: index % 3 != 0, limit: [0, 40, 12][index % 3], sessionID: 1) }
            let length = editor.edit.length, a = Int.random(in: -2...length + 2, using: &random), b = Int.random(in: -2...length + 2, using: &random)
            let range = min(a, b)..<max(a, b), piece = pieces.randomElement(using: &random)!, cursor = Int.random(in: -3...4, using: &random)
            var result = LoomFieldEditResult()
            switch Int.random(in: 0..<18, using: &random) {
            case 0, 1: editor.edit.replace(range, with: piece)
            case 2, 3: editor.edit.replace(with: piece, as: .typing)
            case 4: editor.edit.mark(range, with: piece)
            case 5: editor.edit.place(a, extending: step % 2 == 0)
            case 6: editor.edit.select(range, reversed: step % 2 == 0)
            case 7: result = editor.setSelection(utf16Start: a, utf16End: b)
            case 8: result = editor.setComposingRegion(utf16Start: a, utf16End: b)
            case 9, 10: result = editor.setComposingText(piece, newCursorPosition: cursor)
            case 11, 12: result = editor.commitText(piece, newCursorPosition: cursor)
            case 13: result = editor.replaceText(utf16Start: a, utf16End: b, text: piece, newCursorPosition: cursor)
            case 14: result = editor.deleteSurroundingText(beforeUTF16: Int.random(in: 0...6, using: &random), afterUTF16: Int.random(in: 0...6, using: &random))
            case 15: result = editor.finishComposingText()
            case 16: result = editor.revert()
            default: result = editor.redo()
            }
            let edit = editor.edit, words = edit.word(at: a), around = editor.surroundingText(beforeUTF16: 9, afterUTF16: 9)
            results.append(Result(text: editor.text + "|" + around.text, numbers: [
                edit.anchor, edit.caret, edit.marked?.lowerBound ?? -1, edit.marked?.upperBound ?? -1, edit.undoDepth, edit.canRedo ? 1 : 0, editor.commitCount,
                result.textChanged ? 1 : 0, result.selectionChanged ? 1 : 0, result.markedChanged ? 1 : 0, result.committed ? 1 : 0, around.selectionStart, around.selectionEnd, around.offset,
                edit.characters(before: a), edit.character(at: a), edit.before(a), edit.after(a), edit.offset(byte: a), edit.bytes(before: a), edit.snapped(a), edit.offset(character: a),
                editor.characterIndex(forUTF16: a, rounding: .up), editor.characterIndex(forUTF16: a, rounding: .nearest), words.lowerBound, words.upperBound,
                edit.word(from: a, forward: true), edit.word(from: a, forward: false),
            ]))
        }
        return results
}

let identity = Workload("identity", iterations: 11) {
    { index in index }
} digest: { index, digest in
    for result in randomEdits(index) {
        digest.add(result.text)
        for number in result.numbers { digest.add(number) }
    }
}

leaveLowMemory()
let text = message(russian, 301) + String(CommandLine.arguments.count)
_ = text.utf16.index(text.startIndex, offsetBy: 200)
guard text.utf16.count == utf16Length(text) else { stop("wrong length \(text.utf16.count)") }
var workloads = [identity]
workloads += operations("empty", "", letter: "я")
workloads += operations("ru12", message(russian, 12), letter: "я")
workloads += operations("en12", message(english, 12), letter: "a")
workloads += operations("ru300", message(russian, 300), letter: "я")
workloads += operations("en300", message(english, 300), letter: "a")
workloads += operations("emoji300", message(emoji, 300), letter: "я")
workloads += operations("ru4000", message(russian, 4_000), letter: "я")
workloads += operations("en4000", message(english, 4_000), letter: "a")
do { try count(workloads) } catch { stop("\(error)") }
