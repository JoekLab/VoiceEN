import AppKit

/// A visible diagnostic. Only the two dedicated sample fields can receive a
/// fixed sentence. It never targets the user's chat window or starts the mic.
@MainActor enum InputCheck {
    static let marker="VoiceEN-Check"
    static let sample="The meeting starts at three."
    static func report(_ result:String,chrome:Bool) {
        UserDefaults.standard.set(result,forKey:chrome ? "webTest" : "desktopTest")
    }
    static func runWindow(_ app:NSApplication) {
        app.setActivationPolicy(.regular)
        let menu=NSMenu()
        let appItem=NSMenuItem()
        appItem.submenu=NSMenu(title:"口述中译英")
        appItem.submenu?.addItem(withTitle:"退出测试",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        menu.addItem(appItem)
        let edit=NSMenuItem()
        edit.submenu=NSMenu(title:"编辑")
        edit.submenu?.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        menu.addItem(edit)
        app.mainMenu=menu
        let box=NSWindow(contentRect:NSRect(x:0,y:0,width:560,height:246),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        box.title=marker+" · 桌面输入自测"
        box.isReleasedWhenClosed=false
        let title=NSTextField(labelWithString:"自动输入测试")
        title.font = .systemFont(ofSize:20,weight:.semibold)
        title.frame=NSRect(x:24,y:190,width:510,height:30)
        let label=NSTextField(labelWithString:"此处只填写示例英文，不会发送。")
        label.frame=NSRect(x:24,y:162,width:520,height:24)
        label.textColor = .secondaryLabelColor
        let field=NSTextView(frame:NSRect(x:24,y:66,width:512,height:90))
        field.isRichText=false
        field.isAutomaticTextReplacementEnabled=false
        field.setAccessibilityIdentifier(marker)
        field.setAccessibilityLabel(marker)
        field.font = .systemFont(ofSize:17)
        field.textContainerInset=NSSize(width:10,height:12)
        let state=NSTextField(labelWithString:"等待自动输入…")
        state.frame=NSRect(x:24,y:22,width:510,height:26)
        state.font = .systemFont(ofSize:14,weight:.medium)
        [title,label,field,state].forEach{box.contentView!.addSubview($0)}
        box.center()
        box.makeKeyAndOrderFront(nil)
        box.makeFirstResponder(field)
        app.activate(ignoringOtherApps:true)
        let end=Date().addingTimeInterval(50)
        Timer.scheduledTimer(withTimeInterval:0.18,repeats:true){_ in
            Task { @MainActor in
                if !box.isVisible || Date()>=end {app.terminate(nil);return}
                if field.string==sample {
                    state.textColor = .systemGreen;state.stringValue="英文与样例完全一致，可以关闭窗口。"
                    if UserDefaults.standard.string(forKey:"desktopResult") != "exact" {
                        UserDefaults.standard.set("exact",forKey:"desktopResult")
                    }
                }
                else if !field.string.isEmpty {state.textColor = .systemOrange;state.stringValue="与预期英文不一致。"}
            }
        }
        app.run()
    }
    static func open(_ chrome:Bool) async throws -> NSRunningApplication {
        let config=NSWorkspace.OpenConfiguration()
        config.activates=true
        if chrome {
            guard let url=Bundle.main.url(forResource:"FieldCheck",withExtension:"html"),
                  let browser=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.google.Chrome") else{throw VoiceError("未找到 Chrome 或本地测试页")}
            return try await NSWorkspace.shared.open([url],withApplicationAt:browser,configuration:config)
        }
        config.createsNewApplicationInstance=true
        config.arguments=["--demo-field"]
        return try await NSWorkspace.shared.openApplication(at:Bundle.main.bundleURL,configuration:config)
    }
    static func whyNot(_ d:Destination?,_ app:NSRunningApplication) -> String? {
        guard let d,d.pid==app.processIdentifier,!d.forbidden else{return "differentApp"}
        guard d.isInput,let f=d.field else{return "noInput"}
        guard let w=d.window,let title=Destination.attr(w,kAXTitleAttribute) as? String,
              title.contains(marker) else{return "notTestWindow"}
        let labeled=["AXDOMIdentifier",kAXIdentifierAttribute,kAXDescriptionAttribute,kAXTitleAttribute].contains {
            (Destination.attr(f,$0) as? String) == marker
        }
        guard labeled else{return "notTestField"}
        guard (d.count ?? 0)==0,(d.range?.location ?? 0)==0,(d.range?.length ?? 0)==0 else{return "notEmpty"}
        return nil
    }
}

extension SpeakApp {
    @objc func checkTyping() {
        guard registered,speech==nil,task==nil,NSApp.modalWindow==nil else{return}
        preview.hide();banner.hide()
        let alert=NSAlert()
        alert.messageText="测试直接输入"
        alert.informativeText="选择一个专用空白测试框。工具会自动输入一次示例英文，不开麦克风、不发送消息。测试会临时使用剪贴板并尽量恢复原内容。\n\n"+InputCheck.sample
        alert.addButton(withTitle:"Chrome 网页")
        alert.addButton(withTitle:"桌面输入框")
        alert.addButton(withTitle:"取消")
        let answer=alert.runModal()
        guard answer == .alertFirstButtonReturn || answer == .alertSecondButtonReturn else{return}
        let chrome=answer == .alertFirstButtonReturn
        InputCheck.report("starting",chrome:chrome)
        if !chrome {UserDefaults.standard.set("waiting",forKey:"desktopResult")}
        let key=UUID();turn=key
        phase="测试输入";item.button?.title="译…"
        hookCancel()
        task=Task { @MainActor in
            do {
                let app=try await InputCheck.open(chrome)
                var reason="notForeground"
                for _ in 0..<55 {
                    try await Task.sleep(nanoseconds:200_000_000)
                    guard key==turn else{return}
                    guard NSWorkspace.shared.frontmostApplication?.processIdentifier==app.processIdentifier else{continue}
                    let capture=await Destination.start()
                    if let problem=InputCheck.whyNot(capture,app) {reason=problem;continue}
                    guard let dest=capture else{continue}
                    try await Task.sleep(nanoseconds:350_000_000)
                    guard key==turn else{return}
                    guard let stable=Destination.capture(), InputCheck.whyNot(stable,app)==nil, dest.matches(stable) else {
                        reason="focusChanged";continue
                    }
                    unhookCancel()
                    let result=await stable.insert(InputCheck.sample,current:{
                        let live=Destination.capture()
                        // For a receipt, the blank test field will now contain the sentence.
                        if let live,live.pid==app.processIdentifier,stable.sameField(live) {return live}
                        return nil
                    })
                    guard key==turn else{return}
                    InputCheck.report(String(describing:result),chrome:chrome)
                    reset()
                    banner.show(result == .confirmed ? "测试框已收到英文" : "请查看测试框的实际内容","仅测试输入，没有发送消息。",seconds:4)
                    return
                }
                InputCheck.report(reason,chrome:chrome)
                throw VoiceError("未检测到空白测试框，请先关闭自测页重试。")
            }catch{
                guard key==turn else{return}
                reset();banner.show("测试已停止",error.localizedDescription,seconds:5)
            }
        }
    }
}

// An opt-in local regression check for Chrome. No microphone or AI. The page
// itself compares the exact text. Only a round number leaves the test page.
extension InputCheck {
    static func verifyBrowser(_ app:NSApplication) {
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            var outcomes=[String]()
            func finish(_ state:String) -> Never {
                let summary=(outcomes+[state]).joined(separator:" ")
                print(summary)
                if Bundle.main.bundleIdentifier=="local.qk.SpeakMandarinToEnglish" {
                    UserDefaults.standard.set(summary,forKey:"webFlow141")
                    UserDefaults.standard.synchronize()
                }
                exit(state=="passed" ? 0:1)
            }
            guard AXIsProcessTrusted() else{finish("requiresAccessibility")}
            do {
                let browser=try await InputCheck.open(true)
                var start:Destination?
                for _ in 0..<38 {
                    try await Task.sleep(nanoseconds:200_000_000)
                    guard NSWorkspace.shared.frontmostApplication?.processIdentifier==browser.processIdentifier else{continue}
                    let d=await Destination.start()
                    if InputCheck.whyNot(d,browser)==nil {start=d;break}
                }
                guard let origin=start,let window=origin.window else{finish("noDedicatedBlankField")}
                @MainActor func lookup()->Destination? {
                    guard let now=Destination.capture(),origin.sameField(now),
                          let title=Destination.attr(window,kAXTitleAttribute) as? String,
                          title.contains(InputCheck.marker) else{return nil}
                    return now
                }
                for round in 1...3 {
                    guard let anchor=lookup() else{finish("focusChanged")}
                    // Simulate the recognition and translation delay.
                    try await Task.sleep(nanoseconds:round==1 ? 2_000_000_000:450_000_000)
                    guard anchor.matches(lookup()) else{finish("selectionChanged")}
                    if round==1 && InputCheck.whyNot(lookup(),browser) != nil {finish("notEmpty")}
                    var route=Destination.Route.none
                    let report=await anchor.insert(InputCheck.sample,current:lookup,preferTyping:round==3,onRoute:{route=$0})
                    outcomes.append(route.rawValue+"-"+String(describing:report))
                    var exact=false
                    for _ in 0..<15 {
                        try await Task.sleep(nanoseconds:100_000_000)
                        guard lookup() != nil else{finish("testFieldLost")}
                        if let title=Destination.attr(window,kAXTitleAttribute) as? String,
                           title.contains(InputCheck.marker+" ["+String(round)+"]") {exact=true;break}
                    }
                    guard exact else{finish("notVerified")}
                    outcomes.append("exact"+String(round))
                }
                finish("passed")
            } catch {finish("cannotOpenLocalCheck")}
        }
        app.run()
    }
}
