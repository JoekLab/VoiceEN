import Foundation

enum VocabularyKind: String, Codable, CaseIterable, Sendable {
    case term, correction, shortcut
    var title: String {
        switch self {
        case .term: return "固定译名"
        case .correction: return "纠正误听"
        case .shortcut: return "快捷短语"
        }
    }
}

struct VocabularyEntry: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var kind: VocabularyKind
    var source: String
    var target: String
    var enabled = true
}

struct VocabularyError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Vocabulary: Codable, Equatable, Sendable {
    static let preference = "vocabulary.v1"
    var entries: [VocabularyEntry] = []

    /// No saved rules is a valid empty vocabulary. Unreadable data must
    /// never be treated as an empty list that can be saved over.
    static func read(_ defaults: UserDefaults = .standard) -> Vocabulary? {
        guard let stored = defaults.object(forKey: preference) else { return Self() }
        guard let data = stored as? Data,
              let rules = try? JSONDecoder().decode(Self.self, from: data),
              let checked = try? rules.checked() else { return nil }
        return checked
    }

    func persist(_ defaults: UserDefaults = .standard) throws {
        let data = try JSONEncoder().encode(checked())
        guard data.count <= 1_500_000 else { throw VocabularyError("词库过大，请缩短部分短语。") }
        guard Self.read(defaults) != nil else {
            throw VocabularyError("无法读取已存词库，已保留原数据。请检查备份后重试。")
        }
        defaults.set(data, forKey: Self.preference)
    }

    func checked() throws -> Vocabulary {
        guard entries.count <= 500 else { throw VocabularyError("词库最多保存 500 条。") }
        var result = Self()
        var ids = Set<UUID>(), active = Set<String>()
        let forbidden = CharacterSet.controlCharacters.union(.newlines)
        for var entry in entries {
            guard ids.insert(entry.id).inserted else { throw VocabularyError("词条编号重复，请重新添加。") }
            for value in [entry.source, entry.target] {
                guard value.rangeOfCharacter(from: forbidden) == nil else {
                    throw VocabularyError("词条请用单行文字，不能包含换行或控制字符。")
                }
            }
            entry.source = entry.source.trimmingCharacters(in: .whitespaces)
            entry.target = entry.target.trimmingCharacters(in: .whitespaces)
            let limit = entry.kind == .shortcut ? 2000 : 160
            guard !entry.source.isEmpty, !entry.target.isEmpty else { throw VocabularyError("请填写原词和对应内容。") }
            guard entry.source.count <= 80, entry.target.count <= limit else {
                throw VocabularyError("原词最多 80 个字符，\(entry.kind.title)的内容最多 \(limit) 个字符。")
            }
            let key = entry.kind == .shortcut ? Self.trigger(entry.source) : MatchText(entry.source[...]).key
            guard key.contains(where: { $0.isLetter || $0.isNumber }) else {
                throw VocabularyError("原词或口令至少需要一个汉字、字母或数字。")
            }
            if entry.enabled && !active.insert(entry.kind.rawValue + "/" + key).inserted {
                throw VocabularyError("「\(entry.kind.title)」已有相同原词。请编辑原词条或先停用它。")
            }
            result.entries.append(entry)
        }
        return result
    }

    private static func trigger(_ speech: String) -> String {
        var text = speech[...]
        while let last = text.last, last.isWhitespace || "。.!！?？,，".contains(last) {
            text = text.dropLast()
        }
        return MatchText(text).key
    }

    func prepare(_ speech: String) -> VocabularyInput {
        let rules = entries.filter(\.enabled)
        guard !rules.isEmpty else { return VocabularyInput(text: speech) }
        let trigger = Self.trigger(speech)
        // Only the original utterance can invoke a shortcut. Never let a
        // correction or an occurrence inside another sentence trigger expansion.
        if !trigger.isEmpty, let phrase = rules.first(where: {
            $0.kind == .shortcut && Self.trigger($0.source) == trigger
        }) {
            return VocabularyInput(text: "", shortcut: phrase.target)
        }
        var input = VocabularyInput(text: speech)
        let corrected = Matcher(rules, kind: .correction).replace(speech) { replacement in
            input.correctionCount += 1
            return replacement
        }
        let terms = Matcher(rules, kind: .term)
        let masked = terms.replace(corrected) { target in
            input.protect(target, in: corrected)
        }
        input.text = masked
        return input
    }

    /// Local preview only. Never call a translator or persist the example.
    func preview(_ text: String) -> String {
        guard text.utf16.count <= 2048 else { return "请用较短的句子试一试。" }
        let input = prepare(text)
        if let phrase = input.shortcut { return "快捷短语 → " + phrase }
        if let name = input.singleTerm { return name }
        guard input.termCount + input.correctionCount > 0 else { return "没有匹配的词条" }
        do { return try input.restore(input.text) }
        catch { return error.localizedDescription }
    }
}

/// Keep original indices for replacements. Ignore speech recognition spaces
/// next to Han characters, but retain the distinction between "a b" and "ab".
private struct MatchText {
    var units: [String] = []
    var ranges: [Range<String.Index>] = []
    var key: String { units.joined() }

    init(_ text: Substring) {
        var prevHan = false
        var space: String.Index?
        for index in text.indices {
            let ch = text[index]
            if ch.isWhitespace {
                if space == nil { space = index }
                continue
            }
            let han = ch.unicodeScalars.first.map { scalar in
                (0x3400...0x9fff).contains(scalar.value) || (0x20000...0x323af).contains(scalar.value)
            } ?? false
            if let start = space, !prevHan, !han, !units.isEmpty {
                units.append(" ")
                ranges.append(start..<index)
            }
            space = nil
            prevHan = han
            let value = String(ch).folding(options: [.widthInsensitive, .caseInsensitive],
                                           locale: Locale(identifier: "en_US_POSIX"))
            units.append(value)
            ranges.append(index..<text.index(after: index))
        }
    }

    func isWord(_ index: Int) -> Bool {
        guard units.indices.contains(index), let c = units[index].first else { return false }
        return c.isASCII && (c.isLetter || c.isNumber || c == "_")
    }
}

private struct Matcher {
    struct Rule {
        let units: [String]
        let target: String
    }
    private var groups: [String: [Rule]] = [:]
    // Only fixed patterns are regular expressions. User vocabulary is literal.
    private static let protected = try! NSRegularExpression(pattern: #"(?i)"# + [
        #"(?:https?://|www\.)[^\s，。！？；、（）【】<>"]+"#,
        #"[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}"#,
        #"(?:[a-z0-9][a-z0-9-]{0,62}\.)+[a-z]{2,63}(?![a-z0-9-])(?::[0-9]+)?(?:[/?#][^\s，。！？；、（）【】<>"]*)?"#,
        #"[@#][a-z0-9_]+"#
    ].joined(separator: "|"))

    init(_ entries: [VocabularyEntry], kind: VocabularyKind) {
        let rules = entries.filter { $0.kind == kind }.map {
            Rule(units: MatchText($0.source[...]).units, target: $0.target)
        }.sorted { $0.units.count > $1.units.count }
        for rule in rules {
            if let first = rule.units.first { groups[first, default: []].append(rule) }
        }
    }

    func replace(_ original: String, transform: (String) -> String) -> String {
        guard !groups.isEmpty else { return original }
        var output = ""
        func append(_ part: Substring) {
            let normalized = MatchText(part)
            let units = normalized.units
            var cursor = part.startIndex
            var i = 0
            while i < units.count {
                guard let rules = groups[units[i]],
                      !(normalized.isWord(i) && normalized.isWord(i - 1)),
                      let match = rules.first(where: { rule in
                          let end = i + rule.units.count
                          return end <= units.count && !(normalized.isWord(end - 1) && normalized.isWord(end)) &&
                              units[i..<end].elementsEqual(rule.units)
                      }) else { i += 1; continue }
                output += part[cursor..<normalized.ranges[i].lowerBound]
                output += transform(match.target)
                i += match.units.count
                cursor = normalized.ranges[i - 1].upperBound
            }
            output += part[cursor...]
        }
        var start = original.startIndex
        for match in Self.protected.matches(in: original, range: NSRange(original.startIndex..., in: original)) {
            guard let range = Range(match.range, in: original) else { continue }
            append(original[start..<range.lowerBound])
            output += original[range]
            start = range.upperBound
        }
        append(original[start...])
        return output
    }
}

/// One token per occurrence, so a translator can change word order but cannot
/// silently omit a term, duplicate one or substitute a different term.
struct VocabularyInput: Sendable {
    var text: String
    var shortcut: String?
    var correctionCount = 0
    fileprivate var replacements: [String: String] = [:]
    fileprivate var prefix = ""
    var termCount: Int { replacements.count }
    var summary: String {
        var parts = [String]()
        if correctionCount > 0 { parts.append("纠错 \(correctionCount)") }
        if termCount > 0 { parts.append("译名 \(termCount)") }
        return parts.isEmpty ? "" : " · " + parts.joined(separator: " · ")
    }

    fileprivate mutating func protect(_ value: String, in original: String) -> String {
        if prefix.isEmpty {
            repeat { prefix = "VQ\(Int.random(in: 100000...999999))X" }
            while original.range(of: prefix, options: .caseInsensitive) != nil
        }
        let token = prefix + String(termCount + 1) + "Z"
        replacements[token] = value
        return token
    }

    /// Speak just the name and get exactly that spelling without a translator.
    var singleTerm: String? {
        guard termCount == 1 else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var key = trimmed[...]
        while let last = key.last, last.isWhitespace || "。.!！?？,，".contains(last) { key = key.dropLast() }
        return replacements[String(key)]
    }

    private static let marker = try! NSRegularExpression(pattern: #"(?i)VQ[0-9]{6}X[0-9]+Z"#)
    func restore(_ translation: String) throws -> String {
        guard !replacements.isEmpty else { return translation }
        let error = VocabularyError("译文未完整保留指定词语，请尝试分句口述")
        var remaining = replacements
        var result = ""
        var start = translation.startIndex
        for match in Self.marker.matches(in: translation, range: NSRange(start..., in: translation)) {
            guard let range = Range(match.range, in: translation),
                  let target = remaining.removeValue(forKey: translation[range].uppercased()) else { throw error }
            result += translation[start..<range.lowerBound]
            result += target
            start = range.upperBound
        }
        result += translation[start...]
        guard remaining.isEmpty, result.range(of: prefix, options: .caseInsensitive) == nil else { throw error }
        guard result.utf16.count <= 4096 else { throw VocabularyError("替换译名后文字过长，请分段口述。") }
        return result
    }
}
