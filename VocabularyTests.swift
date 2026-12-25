import Foundation

/// Exercises only in-memory rules. No preferences, microphone or translation service.
@main struct VocabularyTests {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static func check(_ ok: Bool, _ message: String, line: Int = #line) throws {
        if !ok { throw Failure(description: "VocabularyTests line \(line) — \(message)") }
    }

    private static func reject(_ label: String, _ operation: () throws -> Void) throws {
        do { try operation() } catch { return }
        throw Failure(description: "Unexpectedly accepted \(label)")
    }

    private static func entry(_ kind: VocabularyKind, _ source: String, _ target: String,
                              enabled: Bool = true) -> VocabularyEntry {
        VocabularyEntry(kind: kind, source: source, target: target, enabled: enabled)
    }

    private static func validation() throws {
        for (source, target) in [("", "Name"), ("词", "  "), ("两\n行", "Name"),
                                 ("词", "two\rlines"), ("词", "a\u{0000}b")] {
            try reject("invalid entry") {
                _ = try Vocabulary(entries: [entry(.term, source, target)]).checked()
            }
        }
        for kind in VocabularyKind.allCases {
            try reject("duplicate active rule in \(kind)") {
                _ = try Vocabulary(entries: [
                    entry(kind, "Demo", "One"), entry(kind, "dEMo", "Two")
                ]).checked()
            }
        }
        try reject("duplicate shortcut after speech formatting") {
            _ = try Vocabulary(entries: [entry(.shortcut, "会议 确认。", "A"),
                                         entry(.shortcut, "会议确认", "B")]).checked()
        }
        try reject("oversize shortcut") {
            _ = try Vocabulary(entries: [entry(.shortcut, "口令", String(repeating:"a",count:2001))]).checked()
        }
        try reject("too many entries") {
            _ = try Vocabulary(entries: (1...501).map { entry(.term, "词\($0)", "Term") }).checked()
        }
        let vocabulary = try Vocabulary(entries: [
            entry(.correction, "甲", "乙", enabled: false),
            entry(.term, "丙", "Third", enabled: false),
            entry(.shortcut, "签名", "Best regards.", enabled: false)
        ]).checked()
        let data = try JSONEncoder().encode(vocabulary)
        let decoded = try JSONDecoder().decode(Vocabulary.self, from: data)
        try check(decoded == vocabulary, "round trip changed identifiers or disabled flags")
        for rules in [Vocabulary(), decoded] {
            for original in ["甲和丙", "签名"] {
                let input = rules.prepare(original)
                try check(input.shortcut == nil && input.text == original, "unexpected substitution")
                try check(input.correctionCount == 0 && input.termCount == 0, "false match")
                try check(input.restore("Unchanged.") == "Unchanged.", "unmatched output changed")
            }
        }
    }

    private static func correctionsAndTerms() throws {
        let entries = [
            entry(.correction, "快考", "短词"),
            entry(.correction, "快考同", "快考通"),
            entry(.correction, "快考通", "不应再次纠正"),
            entry(.term, "快考", "Short"),
            entry(.term, "快考通", "Quick Pass Exam"),
            entry(.term, "Quick", "Unexpected"),
            entry(.term, "口述中译英", "VoiceEN")
        ]
        for order in [entries, Array(entries.reversed())] {
            let vocabulary = try Vocabulary(entries: order).checked()
            let input = vocabulary.prepare("我用快 考 同和口述中译英。")
            try check(input.correctionCount == 1 && input.termCount == 2, "longest rule or pass order")
            try check(!input.text.contains("Quick Pass Exam") && !input.text.contains("VoiceEN"),
                      "fixed names exposed in translation input")
            let output = try input.restore(input.text)
            try check(output.contains("Quick Pass Exam") && output.contains("VoiceEN"),
                      "fixed spelling lost or target recursively replaced")
            try check(!output.contains("Short") && !output.contains("Unexpected"), "shorter rule applied")
        }
    }

    private static func shortcuts() throws {
        let phrase = "Thank you for your time. Have a great day!"
        let vocabulary = try Vocabulary(entries: [
            entry(.shortcut, "我的签名", phrase),
            entry(.shortcut, "Closing", phrase),
            entry(.correction, "我的签明", "我的签名")
        ]).checked()
        for trigger in ["我的签名", "  我的签名。 ", " cLoSiNg! "] {
            try check(vocabulary.prepare(trigger).shortcut == phrase, "whole utterance missed")
        }
        for sentence in ["请修改我的签名", "我的签名是什么", "Closing time", "我的签明"] {
            try check(vocabulary.prepare(sentence).shortcut == nil, "partial or corrected trigger expanded")
        }
        let corrected = vocabulary.prepare("我的签明")
        try check(corrected.correctionCount == 1 && corrected.text.contains("我的签名"),
                  "correction was skipped to avoid a shortcut")
    }

    private static func boundariesAndRestoration() throws {
        let vocabulary = try Vocabulary(entries: [entry(.term, "Tool", "Project Atlas")]).checked()
        let protected = "toolbox tools https://demo.invalid/tool tool@example.invalid @tool tool.com mail.tool.org/tool"
        let input = vocabulary.prepare(protected + " 然后用 TOOL 和 Tool。")
        try check(input.termCount == 2, "English word boundaries or repeated matches")
        let restored = try input.restore(input.text)
        try check(restored.contains(protected), "URL, email, handle or longer word modified")
        let corrections = try Vocabulary(entries: [entry(.correction, "tool", "changed")]).checked()
        try check(corrections.prepare("访问tool.com，然后用tool。").text == "访问tool.com，然后用changed。",
                  "bare domain damaged or ordinary word skipped by corrections")
        try check(restored.components(separatedBy: "Project Atlas").count == 3, "repeated name lost")
        try reject("missing term") { _ = try input.restore("The names disappeared.") }
        try reject("duplicated terms") { _ = try input.restore(input.text + " " + input.text) }
        let names = try Vocabulary(entries: [entry(.term,"甲方","Alpha"),entry(.term,"乙方","Beta")]).checked()
        let original = names.prepare("甲方和乙方")
        let tokens = original.text.components(separatedBy: "和")
        try check(tokens.count == 2, "unexpected count of protected terms")
        let reversed = try original.restore(tokens[1].lowercased() + " with " + tokens[0])
        try check(reversed == "Beta with Alpha", "translated word order or capitalization lost")
        try reject("damaged marker") { _ = try original.restore(tokens[0] + " " + tokens[1].dropLast()) }
        try reject("one repeated, another missing") { _ = try original.restore(tokens[0] + " " + tokens[0]) }
    }

    static func main() throws {
        try validation()
        try correctionsAndTerms()
        try shortcuts()
        try boundariesAndRestoration()
        print("PASS: vocabulary validation, corrections, fixed terms, shortcuts, boundaries and restoration")
    }
}
