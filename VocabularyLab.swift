import AppKit

/// Standalone local playground. Only the editor and matching engine are linked.
@main @MainActor final class VocabularyLab: NSObject, NSApplicationDelegate, VocabularyOwner {
    private lazy var editor = VocabularyEditor(owner: self, demo: true)
    private(set) var vocabulary = Vocabulary(entries: [
        VocabularyEntry(kind: .term, source: "快考通", target: "Quick Pass Exam"),
        VocabularyEntry(kind: .correction, source: "快考同", target: "快考通"),
        VocabularyEntry(kind: .shortcut, source: "会议确认", target: "Thanks, see you at the meeting!")
    ])

    static func main() {
        let app = NSApplication.shared
        let delegate = VocabularyLab()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installEditMenu(name: "词库试用")
        editor.show()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        editor.show()
        return true
    }

    func applyVocabulary(_ next: Vocabulary) throws { vocabulary = try next.checked() }
    func vocabularyEditorDidClose() { NSApp.terminate(nil) }
}
