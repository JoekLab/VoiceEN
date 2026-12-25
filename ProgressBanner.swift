import AppKit

/// One non-activating window for the entire turn. Never take focus from the editor.
@MainActor final class Banner {
    static let keyTitle = "正在等待钥匙串响应"
    static let keyHint = "请核对弹窗中的「口述中译英」。信任当前版本可选\n「始终允许」（Always Allow），避免每次确认。"
    private let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:460,height:98),
                                styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    private let title = NSTextField(labelWithString:"")
    private let note = NSTextField(wrappingLabelWithString:"")
    private let context = NSTextField(labelWithString:"")
    private let clock = NSTextField(labelWithString:"")
    private let meter = VolumeBar()
    private let dot = NSView()
    private let spinner = NSProgressIndicator()
    private var dismiss:Timer?
    private var recording = false
    private var holdHintUntil:TimeInterval = 0
    var screen: NSScreen?
    static var pointerScreen: NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    }

    init() {
        panel.isOpaque=false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents=true
        panel.hidesOnDeactivate=false
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.appearance = NSAppearance(named:.darkAqua)
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle]
        let body=panel.contentView!
        body.wantsLayer=true
        body.layer?.backgroundColor=NSColor(srgbRed:0.055,green:0.075,blue:0.125,alpha:0.985).cgColor
        body.layer?.cornerRadius=18
        body.layer?.borderWidth=1
        body.layer?.borderColor=NSColor(white:1,alpha:0.15).cgColor
        dot.wantsLayer=true
        dot.layer?.cornerRadius=5
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped=false
        title.font = .systemFont(ofSize:17,weight:.semibold)
        note.font = .systemFont(ofSize:14,weight:.medium)
        context.font = .systemFont(ofSize:13)
        clock.font = .monospacedDigitSystemFont(ofSize:17,weight:.medium)
        clock.alignment = .right
        for field in [title,note,context,clock] {
            field.textColor = .white
            field.lineBreakMode = .byTruncatingTail
        }
        note.maximumNumberOfLines=2
        note.lineBreakMode = .byWordWrapping
        context.textColor=NSColor(white:0.76,alpha:1)
        for v in [dot,spinner,title,note,context,clock,meter] as [NSView] { body.addSubview(v) }
    }

    private func position() {
        let visible = (screen.flatMap { NSScreen.screens.contains($0) ? $0 : nil }
                       ?? Self.pointerScreen)?.visibleFrame ?? .zero
        panel.setFrameOrigin(NSPoint(x:floor(visible.midX-panel.frame.width/2),
                                     y:visible.maxY-panel.frame.height-24))
        panel.orderFrontRegardless()
    }

    func hide() {
        dismiss?.invalidate()
        dismiss=nil
        spinner.stopAnimation(nil)
        recording=false
        panel.orderOut(nil)
        title.stringValue=""
        note.stringValue=""
        context.stringValue=""
        clock.stringValue=""
    }

    func show(_ text:String,_ hint:String,seconds:Double=0,working:Bool=false,warning:Bool=false) {
        dismiss?.invalidate()
        dismiss=nil
        recording=false
        for view in [context,clock,meter] as [NSView] { view.isHidden=true }
        dot.isHidden=working
        dot.frame=NSRect(x:18,y:62,width:10,height:10)
        dot.layer?.backgroundColor = (warning ? NSColor.systemOrange : .systemMint).cgColor
        spinner.frame=NSRect(x:15,y:59,width:16,height:16)
        if working { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        title.frame=NSRect(x:40,y:55,width:400,height:24)
        title.stringValue=text
        note.textColor=NSColor(white:0.88,alpha:1)
        note.stringValue=hint
        let height=note.cell?.cellSize(forBounds:NSRect(x:0,y:0,width:400,height:100)).height ?? 22
        let twoLines=height>23
        note.frame=NSRect(x:40,y:twoLines ? 8 : 23,width:400,height:twoLines ? 43 : 23)
        position()
        if seconds>0 {
            let timer=Timer(timeInterval:seconds,repeats:false) { [weak self] timer in
                Task { @MainActor in
                    if self?.dismiss === timer { self?.hide() }
                }
            }
            dismiss=timer
            RunLoop.main.add(timer,forMode:.common)
        }
    }

    func beginRecording(target:String,mode:String) {
        dismiss?.invalidate()
        dismiss=nil
        spinner.stopAnimation(nil)
        recording=true
        holdHintUntil=0
        for view in [dot,context,clock,meter] as [NSView] { view.isHidden=false }
        dot.frame=NSRect(x:18,y:69,width:10,height:10)
        dot.layer?.backgroundColor=NSColor.systemRed.cgColor
        title.frame=NSRect(x:39,y:62,width:238,height:24)
        meter.frame=NSRect(x:281,y:67,width:91,height:14)
        clock.frame=NSRect(x:380,y:62,width:60,height:24)
        note.frame=NSRect(x:39,y:35,width:405,height:22)
        context.frame=NSRect(x:39,y:11,width:405,height:21)
        context.stringValue=target+"    ·    "+mode
        updateRecording(MicLevel(),now:0,elapsed:0)
        position()
    }

    func explainHold(at now:TimeInterval) {
        if recording { holdHintUntil=now+3 }
        else { show("长按不会开始录音","请短按 Ctrl 并松开，等「请说普通话」再开口。",seconds:4,warning:true) }
    }

    func updateRecording(_ input:MicLevel,now:TimeInterval,elapsed:TimeInterval) {
        guard recording else { return }
        let seconds = min(60,max(0,Int(elapsed)))
        let reading=input.reading(at:now,elapsed:elapsed)
        meter.level=reading.level
        clock.stringValue=String(format:"%02d:%02d",seconds/60,seconds%60)
        clock.textColor = seconds >= 50 ? .systemOrange : .white
        title.stringValue = seconds >= 50 ? "正在录音 · 还剩 \(60-seconds) 秒" : "正在录音 · 请说普通话"
        let hint = now < holdHintUntil ? "还在录音，长按不会结束" : reading.warning
        note.textColor = hint == nil ? .white : .systemOrange
        note.stringValue = (hint ?? "松手说话") + "    ·    短按 Ctrl 结束    ·    Esc 取消"
    }
}

/// Fixed segments show the measured level only, including zero while silent.
@MainActor private final class VolumeBar: NSView {
    var level:Float=0 { didSet { if oldValue != level { needsDisplay=true } } }
    override func draw(_ dirtyRect:NSRect) {
        let n=14
        let step=bounds.width / CGFloat(n)
        for i in 0..<n {
            let active=i<Int((level*Float(n)).rounded(.up))
            (active ? NSColor.systemMint : NSColor(white:1,alpha:0.18)).setFill()
            let bar=NSRect(x:CGFloat(i)*step,y:0,width:step-2,height:bounds.height)
            NSBezierPath(roundedRect:bar,xRadius:2,yRadius:2).fill()
        }
    }
}
