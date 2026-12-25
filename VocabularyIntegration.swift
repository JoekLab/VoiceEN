import Foundation

/// Optional integration check. Uses only installed Apple language packs and,
/// if supplied, a test audio file. No microphone, live provider or keychain.
@main struct VocabularyIntegration {
    static func main() async throws {
        let rules = try Vocabulary(entries: [
            VocabularyEntry(kind: .correction, source: "快考同", target: "快考通"),
            VocabularyEntry(kind: .term, source: "快考通", target: "Quick Pass Exam"),
            VocabularyEntry(kind: .term, source: "代码仓库", target: "GitHub"),
            VocabularyEntry(kind: .term, source: "口述中译英", target: "VoiceEN"),
            VocabularyEntry(kind: .shortcut, source: "会议确认", target: "Thanks, see you at the meeting!")
        ]).checked()
        let local: Translator.Local = { try await OnDevice.translate($0) }
        for (input, expected) in [
            ("我用快考同准备考试。", ["Quick Pass Exam"]),
            ("今天我在代码仓库发布了口述中译英的新版本。", ["GitHub", "VoiceEN"]),
            ("我想把口述中译英发给客户，口述中译英已经更新。", ["VoiceEN", "VoiceEN"])
        ] {
            let output = try await Translator.translate(input, plan: TranslationPlan(), vocabulary: rules, local: local)
            for name in Set(expected) {
                guard output.text.components(separatedBy: name).count - 1 == expected.filter({ $0 == name }).count
                else { throw VoiceError("本机译文中的固定译名有误") }
            }
            print(output.source, output.text)
        }
        let fallback = try await Translator.translate("请测试口述中译英。", plan: TranslationPlan(enabled:true, fallback:true),
            vocabulary: rules, local: local, remote: { _,_ in "Missing the name" })
        guard fallback.fallbackReason != nil, fallback.text.contains("VoiceEN") else {throw VoiceError("译名回退失败")}
        print(fallback.source, fallback.text)
        if CommandLine.arguments.count == 3 {
            let path = CommandLine.arguments[1]
            let spoken = try await OnDevice.recognize(OnDevice.audioFile(URL(fileURLWithPath: path)))
            let phrase = "Thanks, see you at the meeting!"
            let speechRules = try Vocabulary(entries: [
                VocabularyEntry(kind:.shortcut, source:CommandLine.arguments[2], target:phrase)
            ]).checked()
            let result = try await Translator.translate(spoken, plan:TranslationPlan(enabled:true), vocabulary:speechRules,
                local:{ _ in throw VoiceError("本机识别结果与口令不匹配") },
                remote:{ _,_ in throw VoiceError("本机识别结果与口令不匹配") })
            guard result.text == phrase else {throw VoiceError("本机语音快捷短语匹配失败")}
            print("PASS: audio file → local speech recognition → shortcut")
        }
        print("PASS: offline translation with correction, reordered names, repeated names and fallback")
    }
}
