import AppKit

@MainActor private final class TranslationPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor private final class PreviewButton: NSButton {
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor final class Preview: NSObject {
    var onCopy: (() -> Void)?
    var onRetry: (() -> Void)?
    var isVisible: Bool { panel.isVisible }

    private let panel = TranslationPanel(
        contentRect: NSRect(x: 0, y: 0, width: 560, height: 200),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let body = NSView()
    private let badge = NSTextField(labelWithString: "EN")
    private let state = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let scroll = NSScrollView()
    private let translation = NSTextView(frame: .zero)
    private let copyButton = PreviewButton()
    private let retryButton = PreviewButton()
    private let closeButton = PreviewButton()
    private var timeout: Timer?

    override init() {
        super.init()
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentView = body
        body.wantsLayer = true
        body.layer?.backgroundColor = NSColor(srgbRed: 0.065, green: 0.085, blue: 0.135, alpha: 0.985).cgColor
        body.layer?.cornerRadius = 19
        body.layer?.borderWidth = 1
        body.layer?.borderColor = NSColor(white: 1, alpha: 0.15).cgColor

        badge.font = .systemFont(ofSize: 12, weight: .bold)
        badge.textColor = NSColor(srgbRed: 0.45, green: 0.92, blue: 0.82, alpha: 1)
        state.font = .systemFont(ofSize: 13, weight: .semibold)
        state.textColor = NSColor(white: 0.88, alpha: 1)
        state.lineBreakMode = .byTruncatingTail
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = NSColor(white: 0.76, alpha: 1)
        detail.lineBreakMode = .byWordWrapping
        for label in [badge, state, detail] { body.addSubview(label) }

        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        translation.isEditable = false
        translation.isSelectable = false
        translation.drawsBackground = false
        translation.textContainerInset = .zero
        translation.textContainer?.lineFragmentPadding = 0
        translation.isHorizontallyResizable = false
        translation.isVerticallyResizable = true
        translation.autoresizingMask = [.width]
        translation.textContainer?.widthTracksTextView = true
        scroll.documentView = translation
        body.addSubview(scroll)

        for button in [copyButton, retryButton, closeButton] {
            button.target = self
            button.bezelStyle = .rounded
            button.controlSize = .large
            button.focusRingType = .none
            body.addSubview(button)
        }
        copyButton.title = "复制英文"
        copyButton.action = #selector(copyEnglish)
        copyButton.bezelColor = NSColor(srgbRed: 0.06, green: 0.45, blue: 0.43, alpha: 1)
        retryButton.title = "再试输入"
        retryButton.action = #selector(retryInput)
        retryButton.isHidden = true
        closeButton.title = "关闭"
        closeButton.action = #selector(closePreview)
    }

    func show(text: String, status: String, hint: String, canRetry: Bool = false, on display:NSScreen? = nil) {
        timeout?.invalidate()
        let screen = (display.flatMap { NSScreen.screens.contains($0) ? $0 : nil }
                      ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
        let width = min(560, screen.width - 32)
        let inset: CGFloat = 22
        let textWidth = width - 2 * inset
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.lineBreakMode = .byWordWrapping
        let content = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 20, weight: .medium),
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph
        ])
        let bounds = content.boundingRect(
            with: NSSize(width: textWidth - 12, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading])
        let fullHeight = max(32, ceil(bounds.height) + 6)
        let visibleHeight = min(fullHeight, 220, max(60, floor(screen.height * 0.32)))
        // Give the hint its own full-width row when both actions are available.
        let hintWidth = canRetry ? textWidth : textWidth - 111
        detail.maximumNumberOfLines = canRetry ? 3 : 2
        detail.stringValue = hint
        let measured = detail.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: hintWidth, height: 60))
        let hintHeight = max(22, ceil(measured?.height ?? 38) + 2)
        let footer = canRetry ? hintHeight + 62 : max(54, hintHeight + 26)
        let height = footer + visibleHeight + 58
        panel.setFrame(NSRect(x: floor(screen.midX - width / 2),
                              y: screen.maxY - height - 24,
                              width: width, height: height), display: false)
        badge.frame = NSRect(x: inset, y: height - 36, width: 26, height: 18)
        state.frame = NSRect(x: inset + 31, y: height - 36, width: textWidth - 112, height: 19)
        state.stringValue = status
        closeButton.frame = NSRect(x: width - inset - 67, y: height - 45, width: 72, height: 36)
        detail.frame = NSRect(x: inset, y: canRetry ? 54 : (footer - hintHeight) / 2,
                              width: hintWidth, height: hintHeight)
        copyButton.frame = NSRect(x: width - inset - 96, y: canRetry ? 10 : (footer - 38) / 2 + 2,
                                  width: 101, height: 38)
        retryButton.isHidden = !canRetry
        retryButton.frame = copyButton.frame.offsetBy(dx: -109, dy: 0)
        scroll.frame = NSRect(x: inset, y: footer, width: textWidth, height: visibleHeight)
        translation.minSize = NSSize(width: 0, height: visibleHeight)
        translation.maxSize = NSSize(width: textWidth, height: .greatestFiniteMagnitude)
        translation.frame = NSRect(x: 0, y: 0, width: textWidth, height: fullHeight)
        translation.textStorage?.setAttributedString(content)
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        panel.orderFrontRegardless()

        let timer = Timer(timeInterval: 24, target: self, selector: #selector(expire(_:)),
                          userInfo: nil, repeats: false)
        timeout = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func copyEnglish() { onCopy?() }
    @objc private func retryInput() {
        guard panel.isVisible, !retryButton.isHidden else { return }
        onRetry?()
    }
    @objc private func closePreview() { hide() }
    @objc private func expire(_ timer: Timer) { if timer === timeout { hide() } }

    func hide() {
        timeout?.invalidate()
        timeout = nil
        panel.orderOut(nil)
        retryButton.isHidden = true
        translation.string = ""
        state.stringValue = ""
        detail.stringValue = ""
    }
}
