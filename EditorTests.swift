import AppKit

/// Standalone AppKit test. Every AX lookup targets this process, even if the
/// user switches apps. directOnly disables the paste and key event paths.
@main @MainActor
struct EditorTests {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static func require(_ actual: Bool, _ label: String) throws {
        if !actual { throw Failure(description: label) }
    }

    private static func wait(_ milliseconds: UInt64) async throws {
        try await Task.sleep(nanoseconds: milliseconds * 1_000_000)
    }

    private static func target(_ editor: NSTextView) async throws -> Destination {
        // Give the AppKit accessibility hierarchy time to publish a focus or
        // selection change. Never fall back to another app's active window.
        for _ in 0..<30 {
            let dest = Destination.inspect(.current)
            let selection = editor.selectedRange()
            if editor.window?.isKeyWindow == true, editor.window?.firstResponder === editor,
               dest.pid == getpid(), dest.isInput, !dest.forbidden,
               let range = dest.range, range.location == selection.location,
               range.length == selection.length,
               dest.count == nil || dest.count == editor.string.utf16.count {
                return dest
            }
            try await wait(40)
        }
        throw Failure(description: "Cannot confirm our own editor focus and selection")
    }

    private static func deliver(_ sample: String, to dest: Destination) async throws -> Delivery {
        // Simulate a translation arriving after the destination was captured.
        try await wait(120)
        try require(dest.pid == getpid(), "Refusing a destination outside the test process")
        return await dest.insert(sample, current: { Destination.inspect(.current) }, directOnly: true)
    }

    private static func write(_ sample: String, into editor: NSTextView,
                              expecting expected: String, label: String) async throws {
        let dest = try await target(editor)
        let status = try await deliver(sample, to: dest)
        try require(status == .confirmed, "\(label) returned \(status)")
        try require(editor.string == expected, "\(label) changed the wrong text")
        try require(editor.window?.firstResponder === editor, "\(label) displaced focus")
        print("PASS", label)
    }

    private static func views(in root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap { views(in: $0) }
    }

    private static func checkPreview(_ preview: Preview, editor: NSTextView,
                                     window: NSWindow) async throws {
        let before = try await target(editor)
        let original = editor.string
        let sample = "The meeting starts at three."
        let status = "未写入 · 测试输入框"
        let hint = "请确认光标位置，再试输入。"
        var callbacks = 0
        var focusedInCallback = false
        let focused = {
            window.isKeyWindow && window.firstResponder === editor &&
                before.matches(Destination.inspect(.current))
        }
        preview.onRetry = {
            callbacks += 1
            focusedInCallback = focused()
        }
        defer {
            preview.onRetry = nil
            preview.hide()
        }
        preview.show(text: sample, status: status, hint: hint, canRetry: true)
        try await wait(180)
        try require(preview.isVisible && focused(), "Preview stole editor focus")
        let fields = NSApp.windows.filter { $0.isVisible && $0 !== window }
            .compactMap { $0.contentView }.flatMap { views(in: $0) }
        let labels = fields.compactMap { ($0 as? NSTextField)?.stringValue }
        try require(labels.contains(status) && labels.contains(hint), "Preview feedback missing")
        try require(fields.compactMap { $0 as? NSTextView }.contains {
            $0.string == sample && $0.visibleRect.height > 0
        }, "Preview text not visible")
        let buttons = fields.compactMap { $0 as? NSButton }.filter {
            $0.title == "再试输入" && !$0.isHiddenOrHasHiddenAncestor
        }
        guard buttons.count == 1, let retry = buttons.first,
              retry.isEnabled, !retry.visibleRect.isEmpty else {
            throw Failure(description: "Expected one visible, enabled 再试输入 button")
        }
        try require(retry.window?.canBecomeKey == false, "Retry panel can become key")
        try require(callbacks == 0, "Preview retried without an explicit click")
        retry.performClick(nil)
        try await wait(120)
        try require(callbacks == 1 && focusedInCallback && focused(), "Retry callback or focus failed")
        try require(editor.string == original, "A callback-only retry changed the document")
        print("PASS preview, retry button, callback and retained focus")
    }

    private static func run(_ app: NSApplication) async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 220),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "口述中译英 · 本机编辑器自测"
        window.isReleasedWhenClosed = false
        let preview = Preview()
        defer {
            preview.hide()
            window.orderOut(nil)
        }
        let first = NSTextView(frame: NSRect(x: 16, y: 118, width: 548, height: 86))
        let second = NSTextView(frame: NSRect(x: 16, y: 16, width: 548, height: 86))
        for view in [first, second] {
            view.isRichText = false
            view.isAutomaticSpellingCorrectionEnabled = false
            view.isAutomaticTextReplacementEnabled = false
            view.font = .systemFont(ofSize: 16)
            window.contentView?.addSubview(view)
        }
        window.center()
        app.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        try require(window.makeFirstResponder(first), "First editor did not accept focus")
        try await wait(350)
        try require(first.string.isEmpty && second.string.isEmpty, "Test must start with blank editors")

        // Do not reposition the caret or reset the editor between rounds.
        let sentence = "The meeting starts at three."
        let followUp = " Does that work for you?"
        try await write(sentence, into: first, expecting: sentence, label: "first round")
        try await write(followUp, into: first, expecting: sentence + followUp, label: "second round")

        // A non-BMP prefix makes Swift character counts diverge from AX UTF-16 offsets.
        let prefix = "📅 Today: "
        let suffix = " See you there."
        first.string = prefix + suffix
        first.setSelectedRange(NSRange(location: prefix.utf16.count, length: 0))
        try await write(sentence, into: first, expecting: prefix + sentence + suffix, label: "middle insertion")
        first.setSelectedRange(NSRange(location: prefix.utf16.count, length: sentence.utf16.count))
        let replacement = "Let's meet at four."
        let expected = prefix + replacement + suffix
        try await write(replacement, into: first, expecting: expected, label: "selection replacement")

        first.setSelectedRange(NSRange(location: 0, length: 0))
        let oldCaret = try await target(first)
        first.setSelectedRange(NSRange(location: prefix.utf16.count, length: 0))
        let moved = try await deliver("DO NOT WRITE", to: oldCaret)
        try require(moved == .changed && first.string == expected && second.string.isEmpty,
                    "Stale caret was not rejected")
        print("PASS moved caret blocked")

        // Give both controls the same text and selection. Only the AX field
        // identity changes, with the same process, window and character count.
        second.string = expected
        let oldField = try await target(first)
        let selection = first.selectedRange()
        try require(window.makeFirstResponder(second), "Second editor did not accept focus")
        second.setSelectedRange(selection)
        let newField = try await target(second)
        try require(!oldField.sameField(newField), "AX did not distinguish the editors")
        let switched = try await deliver("DO NOT WRITE", to: oldField)
        try require(switched == .changed && first.string == expected && second.string == expected,
                    "Stale field was not rejected")
        print("PASS switched editor blocked")

        try await checkPreview(preview, editor: second, window: window)
        try require(!preview.isVisible && first.string == expected && second.string == expected,
                    "Preview cleanup changed an editor or left the panel open")
    }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await run(app)
                print("EditorTests passed")
                exit(0)
            } catch {
                print("EditorTests failed —", error)
                exit(1)
            }
        }
        app.run()
    }
}
