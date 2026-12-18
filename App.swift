import AppKit
import Carbon.HIToolbox
import ServiceManagement
import AVFoundation

private let hkSignature: OSType = 0x514B454E
private func registeredKey(_ call:EventHandlerCallRef?, _ event:EventRef?, _ data:UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else {return OSStatus(eventNotHandledErr)}
    var key = EventHotKeyID(signature:0,id:0)
    let r = GetEventParameter(event,EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),nil,MemoryLayout<EventHotKeyID>.size,nil,&key)
    guard r==noErr,key.signature==hkSignature else{return OSStatus(eventNotHandledErr)}
    let id=key.id
    Task { @MainActor in
        guard let app=NSApp.delegate as? SpeakApp else {return}
        if id==2 {app.cancel()}
    }
    return noErr
}
@MainActor final class Banner {
    private let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:400,height:76),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    private let title = NSTextField(labelWithString:"")
    private let note = NSTextField(labelWithString:"")
    private let dot = NSView()
    private var dismiss:Timer?
    init() {
        panel.isOpaque=false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents=true
        panel.hidesOnDeactivate=false
        panel.level = .floating
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle]
        let body=NSView(frame:panel.contentView!.bounds)
        body.wantsLayer=true
        body.layer?.backgroundColor=NSColor(srgbRed:0.065,green:0.085,blue:0.135,alpha:0.97).cgColor
        body.layer?.cornerRadius=18
        panel.contentView=body
        dot.frame=NSRect(x:18,y:43,width:10,height:10)
        dot.wantsLayer=true; dot.layer?.cornerRadius=5
        body.addSubview(dot)
        for (v,y,size) in [(title,36,16),(note,13,13)] {
            v.frame=NSRect(x:38,y:y,width:345,height:23)
            v.font = .systemFont(ofSize:CGFloat(size),weight:v === title ? .semibold : .regular)
            v.textColor = v === title ? .white : NSColor(white:0.86,alpha:1)
            v.lineBreakMode = .byTruncatingTail
            body.addSubview(v)
        }
    }
    func hide() {
        dismiss?.invalidate()
        panel.orderOut(nil)
        title.stringValue=""
        note.stringValue=""
    }
    func show(_ text:String,_ hint:String,recording:Bool=false,seconds:Double=0) {
        dismiss?.invalidate()
        title.stringValue=text
        note.stringValue=hint
        dot.layer?.backgroundColor = (recording ? NSColor.systemRed : NSColor.systemMint).cgColor
        let rect=(NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        panel.setFrameOrigin(NSPoint(x:rect.midX-200,y:rect.minY+64))
        panel.orderFrontRegardless()
        if seconds>0 { dismiss=Timer.scheduledTimer(withTimeInterval:seconds,repeats:false){[weak self] _ in Task{@MainActor in self?.hide()}} }
    }
}

@main @MainActor final class SpeakApp:NSObject, NSApplicationDelegate, NSMenuDelegate {
    var item:NSStatusItem!
    let menu = NSMenu()
    lazy var banner=Banner()
    lazy var setup=Setup(owner:self)
    lazy var aiSettings=AISettings(owner:self)
    private(set) var plan=TranslationPlan.read()
    private var sessionPlan=TranslationPlan()
    lazy var preview:Preview = {
        let p=Preview()
        p.onCopy={ [weak self] in self?.copyLast() }
        p.onRetry={ [weak self] in self?.retryLast() }
        return p
    }()
    var modifierMonitor:Any?
    var ownMonitor:Any?
    var ctrl = CtrlTap()
    var observedTrust=false
    var registered:Bool {modifierMonitor != nil && ownMonitor != nil && observedTrust}
    func takeModifier(_ e:NSEvent) {
        guard e.type == .flagsChanged else{return}
        let active = ctrl.observe(code:e.keyCode,flags:e.modifierFlags,time:e.timestamp,counts:CtrlTap.counters(),mouse:NSEvent.pressedMouseButtons != 0)
        if active && NSApp.modalWindow == nil {toggle()}
    }
    func attachModifierMonitor(){
        if let m=modifierMonitor {NSEvent.removeMonitor(m);modifierMonitor=nil}
        if let m=ownMonitor {NSEvent.removeMonitor(m);ownMonitor=nil}
        ctrl = CtrlTap()
        observedTrust=AXIsProcessTrusted()
        guard observedTrust else {return}
        modifierMonitor=NSEvent.addGlobalMonitorForEvents(matching:[.flagsChanged]) { [weak self] event in
            self?.takeModifier(event)
        }
        ownMonitor=NSEvent.addLocalMonitorForEvents(matching:[.flagsChanged]) { [weak self] event in
            self?.takeModifier(event)
            return event
        }
    }
    var escapeKey: EventHotKeyRef?
    var handler: EventHandlerRef?
    let shortcut = "Ctrl"
    var speech:AudioCapture?
    var destination:Destination?
    var task:Task<Void,Never>?
    var timer:Timer?
    var lastTap=Date.distantPast
    var turn=UUID()
    var phase="就绪"
    var lastResult:EnglishResult?
    private var retryTarget:Destination?
    var resultTimer:Timer?
    var hasAssets=false
    var registrationError=""
    let name="口述中译英"
    static func main() {
        let a = NSApplication.shared
        if CommandLine.arguments.contains("--demo-field") { InputCheck.runWindow(a);return }
        if CommandLine.arguments.contains("--verify-chrome-flow") { InputCheck.verifyBrowser(a);return }
        let delegate = SpeakApp()
        a.delegate=delegate
        a.setActivationPolicy(AVCaptureDevice.authorizationStatus(for:.audio) == .authorized && AXIsProcessTrusted() ? .accessory : .regular)
        withExtendedLifetime(delegate) {a.run()}
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        if let id=Bundle.main.bundleIdentifier,NSRunningApplication.runningApplications(withBundleIdentifier:id).count > 1 {
            NSApp.terminate(nil);return
        }
        item=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        item.button?.title="译"
        item.button?.toolTip="口述中译英"
        item.menu=menu
        menu.delegate=self
        installEditMenu()
        var spec=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(),registeredKey,1,&spec,nil,&handler)
        attachModifierMonitor()
        item.button?.toolTip="口述中译英  "+shortcut
        rebuild()
        Task { await ready() }
        Timer.scheduledTimer(withTimeInterval:3,repeats:true) { [weak self] timer in
            Task { @MainActor in
                guard let self else {timer.invalidate();return}
                if self.setup.visible || !self.registered || !self.micOK || self.observedTrust != AXIsProcessTrusted() {self.saveReadiness()}
            }
        }
    }
    func applicationDidBecomeActive(_ notification:Notification) {saveReadiness()}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        if aiSettings.visible {showAI()}
        else if !preview.isVisible {showStatus()}
        return true
    }
    func applicationWillTerminate(_ notification:Notification) {
        task?.cancel()
        Destination.cleanUp()
        timer?.invalidate()
        _ = speech?.stop()
        if let m=modifierMonitor {NSEvent.removeMonitor(m)}
        if let m=ownMonitor {NSEvent.removeMonitor(m)}
        unhookCancel()
        if let handler {RemoveEventHandler(handler)}
    }
    func loginStatus()->String {
        switch SMAppService.mainApp.status {
        case .enabled:return "已开启"
        case .requiresApproval:return "等待系统允许"
        case .notRegistered:return registrationError.isEmpty ? "未开启":registrationError
        default:return "未登记"
        }
    }
    func ready() async {
        if !UserDefaults.standard.bool(forKey:"initializedLogin") {
            if SMAppService.mainApp.status != .enabled {
                do {try SMAppService.mainApp.register()}catch {registrationError=error.localizedDescription}
            }
            UserDefaults.standard.set(true,forKey:"initializedLogin")
        }
        let initialTurn = turn
        try? await ensureSpeech(install:true, requireTranslation:false, key:initialTurn, quiet:true)
        rebuild()
        let intro = !UserDefaults.standard.bool(forKey:"aiSetupShown")
        UserDefaults.standard.set(true,forKey:"aiSetupShown")
        if !micOK || !registered || !UserDefaults.standard.bool(forKey:"windowSetupShown") {
            UserDefaults.standard.set(true,forKey:"windowSetupShown")
            showStatus()
        } else if intro {showAI()}
    }
    var micOK:Bool {AVCaptureDevice.authorizationStatus(for:.audio) == .authorized}
    func add(_ label:String, _ action:Selector?=nil) {
        let m=NSMenuItem(title:label,action:action,keyEquivalent:"");m.target=self;menu.addItem(m)
    }
    func menuNeedsUpdate(_ menu:NSMenu) {rebuild()}
    func saveReadiness(){
        if observedTrust != AXIsProcessTrusted() {attachModifierMonitor()}
        if setup.visible {setup.refresh()}
        let permissionState:[String:Any] = ["version":Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "", "mode":plan.label,"microphoneStatus":AVCaptureDevice.authorizationStatus(for:.audio).rawValue,"hotKey":shortcut,"registered":registered,"microphone":micOK,"accessibility":AXIsProcessTrusted(),"models":hasAssets,"login":loginStatus()]
        if !NSDictionary(dictionary:permissionState).isEqual(to:UserDefaults.standard.dictionary(forKey:"readiness") ?? [:]) {
            UserDefaults.standard.set(permissionState,forKey:"readiness")
        }
    }
    func rebuild(){
        saveReadiness()
        menu.removeAllItems()
        item.button?.toolTip=name+"  ·  "+plan.label+"  ·  "+shortcut
        add("口述中译英  ·  "+phase)
        add((speech == nil ? "开始说中文" : "结束并输入英文")+"    "+shortcut,#selector(toggle))
        if speech != nil || task != nil { add("取消    Esc",#selector(cancel)) }
        if recent() != nil && speech == nil && task == nil {
            add("查看上次译文",#selector(showLast))
            add("复制上次译文",#selector(copyLast))
        }
        menu.addItem(.separator())
        add("AI 翻译设置…",#selector(showAI))
        for (i,title) in ["本机翻译","AI · 日常聊天","AI · 商务英语"].enumerated() {
            add(title,#selector(changeMode(_:)))
            menu.items.last?.tag=i
            menu.items.last?.state = title == plan.label ? .on : .off
        }
        menu.addItem(.separator())
        add("设置与权限…",#selector(showStatus))
        if registered && task==nil && speech==nil {add("测试直接输入…",#selector(checkTyping))}
        add("检查离线语言包",#selector(checkAssets))
        add("登录时启动    "+loginStatus(),#selector(toggleLogin))
        menu.addItem(.separator())
        add("退出口述中译英",#selector(quit))
    }
    func installEditMenu(){
        let main=NSMenu()
        let app=NSMenu(title:name),edit=NSMenu(title:"编辑")
        app.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        app.addItem(withTitle:"退出"+name,action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        edit.addItem(withTitle:"剪切",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edit.addItem(withTitle:"复制",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        edit.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        for group in [app,edit] {
            let entry=NSMenuItem()
            main.addItem(entry)
            entry.submenu=group
        }
        NSApp.mainMenu=main
    }
    func applyPlan(_ next:TranslationPlan) throws {
        let safe=try next.checked()
        try safe.persist()
        plan=safe
        rebuild()
    }
    @objc func showAI() {
        guard task==nil,speech==nil,NSApp.modalWindow==nil else{return}
        preview.hide()
        aiSettings.show()
    }
    @objc func changeMode(_ sender:NSMenuItem) {
        guard task==nil,speech==nil,NSApp.modalWindow==nil else{return}
        if aiSettings.visible {showAI();return}
        var next=plan
        next.enabled=sender.tag != 0
        if next.enabled {
            next.style=sender.tag == 1 ? .chat : .business
            guard let url=try? TranslationPlan.endpoint(next.address),
                  (try? APIKeyStore.contains(for:url)) == true else {
                aiSettings.show(style:next.style)
                return
            }
        }
        do {try applyPlan(next);banner.show("已切换到"+plan.label,"点入输入框后轻按 Ctrl",seconds:2.5)}
        catch {banner.show("设置未保存",error.localizedDescription,seconds:4)}
    }
    @objc func quit(){NSApp.terminate(nil)}
    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {try SMAppService.mainApp.unregister()}
            else if SMAppService.mainApp.status == .requiresApproval {SMAppService.openSystemSettingsLoginItems()}
            else {try SMAppService.mainApp.register()}
            registrationError=""
        }catch {registrationError=error.localizedDescription}
        rebuild()
    }
    @objc func showStatus() {
        saveReadiness()
        guard speech == nil, task == nil,NSApp.modalWindow == nil else{return}
        setup.show()
    }
    func openPane(_ section:String){
        if let u=URL(string:"x-apple.systempreferences:com.apple.preference.security?"+section){NSWorkspace.shared.open(u)}
    }
    private func reconnecting(_ attempt:Int, key:UUID, recorded:Bool) {
        guard key == turn, !Task.isCancelled else { return }
        phase="正在重连语音服务"
        banner.show(phase+" · 第 \(attempt) 次",recorded
            ? "正在用刚才的录音重试，无需重说。Esc 取消"
            : "请看到「请说普通话」后再开口。Esc 取消")
    }
    private func updateReadiness(_ ready:Bool) {
        guard hasAssets != ready else { return }
        hasAssets=ready
        saveReadiness()
    }
    private func ensureSpeech(install:Bool, requireTranslation:Bool, key:UUID, quiet:Bool=false) async throws {
        do {
            try await OnDevice.check(install:install, requireTranslation:false) { [weak self] attempt in
                if !quiet { self?.reconnecting(attempt,key:key,recorded:false) }
            }
        } catch {
            if turn == key && !Task.isCancelled { updateReadiness(false) }
            throw error
        }
        guard key == turn, !Task.isCancelled else { throw CancellationError() }
        updateReadiness(true)
        if requireTranslation { try await OnDevice.checkLanguages() }
    }
    @objc func checkAssets(){
        guard speech == nil, task == nil else{return}
        let key=UUID();turn=key
        hookCancel()
        phase="检查语言包";item.button?.title="译…"
        banner.show("正在检查离线语言包","首次下载可能需要一些时间。Esc 取消")
        task=Task { @MainActor in
            do {
                try await ensureSpeech(install:true,requireTranslation:true,key:key,quiet:true)
                guard key==turn else{return}
                reset()
                banner.show("本地语音和翻译已就绪",shortcut+"   开始和结束",seconds:3)
            } catch {
                guard key==turn else{return}
                reset()
                banner.show("检查未完成",error.localizedDescription,seconds:6)
            }
        }
    }
    func forget(){
        resultTimer?.invalidate()
        resultTimer=nil
        lastResult=nil
        retryTarget=nil
        preview.hide()
    }
    func recent()->EnglishResult? {
        guard let r=lastResult else{return nil}
        guard r.expires>Date() else{forget();return nil}
        return r
    }
    func present(_ result:EnglishResult,retry:Destination?=nil) {
        forget()
        lastResult=result
        retryTarget=retry
        let t=Timer(timeInterval:max(0,result.expires.timeIntervalSinceNow),repeats:false){[weak self] _ in
            Task { @MainActor in
                if self?.lastResult?.expires == result.expires {self?.forget()}
            }
        }
        resultTimer=t
        RunLoop.main.add(t,forMode:.common)
        showLast()
    }
    @objc func showLast(){
        guard let r=recent(),speech==nil,task==nil else{return}
        banner.hide()
        preview.show(text:r.text,status:r.status,hint:r.hint,canRetry:retryTarget != nil)
    }
    private func retryLast() {
        guard let r=recent(),let original=retryTarget,task==nil,speech==nil else{return}
        retryTarget=nil
        preview.hide()
        let token=UUID()
        turn=token
        phase="正在输入"
        item.button?.title="译…"
        task=Task { @MainActor in
            try? await Task.sleep(nanoseconds:150_000_000)
            guard turn==token,!Task.isCancelled else{return}
            var route=Destination.Route.none
            let outcome=await original.insert(r.text,preferTyping:true,onRoute:{route=$0})
            guard turn==token else{return}
            Destination.record(outcome,route:route,web:original.webBased)
            reset()
            present(outcome.report(r.text,app:original.appName))
        }
    }
    @objc func copyLast(){
        guard let r=recent(),speech==nil,task==nil else{return}
        if TemporaryPaste.copyEnglish(r.text) {
            preview.hide()
            banner.show("已复制英文","请在需要的位置按 ⌘V",seconds:3)
        } else {banner.show("复制失败","请再点一次「复制英文」",seconds:3)}
    }
    func hookCancel() {
        if escapeKey == nil { RegisterEventHotKey(UInt32(kVK_Escape),0,EventHotKeyID(signature:hkSignature,id:2),GetApplicationEventTarget(),0,&escapeKey) }
    }
    func unhookCancel(){if let e=escapeKey{UnregisterEventHotKey(e);escapeKey=nil}}
    func reset(){
        timer?.invalidate();timer=nil
        unhookCancel()
        _=speech?.stop();speech=nil
        item.button?.title="译"
        destination=nil;task=nil;phase="就绪";turn=UUID()
    }
    @objc func cancel(){
        guard task != nil || speech != nil else{return}
        task?.cancel();reset()
        banner.show("已取消","没有写入文字",seconds:1.5)
    }
    @objc func toggle() {
        let now=Date()
        guard now.timeIntervalSince(lastTap)>0.17 else{return}
        lastTap=now
        if speech != nil {finish();return}
        guard task == nil else{return}
        guard micOK && AXIsProcessTrusted() else {showStatus();return}
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() && (setup.visible || aiSettings.visible) {banner.show("请先点入目标输入框","点入其他应用的输入框后，再轻按 Ctrl。",seconds:3);return}
        sessionPlan=plan
        preview.hide()
        let key=UUID();turn=key
        hookCancel()
        phase="准备中";item.button?.title="译…"
        banner.show("正在准备口述","看到「请说普通话」后再开口     Esc  取消")
        task=Task { @MainActor in
            do {
                let dest=await Destination.start()
                guard key==turn else{return}
                if dest?.forbidden == true {reset();banner.show("此处不支持口述","请避开密码框或终端，点入普通输入框",seconds:4);return}
                destination=dest
                try await ensureSpeech(install:false,requireTranslation:!sessionPlan.enabled,key:key)
                guard key==turn else{return}
                let rec=AudioCapture()
                try rec.start()
                speech=rec;phase="听写中";task=nil
                item.button?.title="● 译"
                let target=dest?.isInput == true ? "目标应用 · "+(dest?.appName ?? "") : "未找到输入框，结束后可复制"
                banner.show("请说普通话    "+target,sessionPlan.label+"     "+shortcut+"  结束     Esc  取消",recording:true)
                timer=Timer.scheduledTimer(withTimeInterval:60,repeats:false){[weak self] _ in Task{@MainActor in self?.finish()}}
            }catch {guard key==turn else{return};reset();banner.show("暂时无法开始",error.localizedDescription,seconds:6)}
        }
    }
    func finish(){
        guard let rec=speech else{return}
        timer?.invalidate();timer=nil
        let raw=rec.stop();speech=nil
        let key=turn;let dest=destination;let selected=sessionPlan
        item.button?.title="译…";phase="处理中"
        banner.show("正在本机识别中文","请把光标留在原来的输入框     Esc  取消")
        task=Task { @MainActor in
            do{
                let spoken=try await OnDevice.recognize(raw) { [weak self] attempt in
                    self?.reconnecting(attempt,key:key,recorded:true)
                }
                guard turn==key else{return}
                try Task.checkCancellation()
                banner.show("正在翻译  ·  "+selected.label,"请把光标留在原来的输入框     Esc  取消")
                let result=try await Translator.translate(spoken,plan:selected,local:{try await OnDevice.translate($0)})
                let text=result.text
                guard turn==key else{return}
                phase="正在输入"
                unhookCancel()
                banner.show("正在输入英文","请保持原来的光标位置")
                var route=Destination.Route.none
                let outcome=await dest?.insert(text,onRoute:{route=$0}) ?? .noField
                guard turn==key else{return}
                Destination.record(outcome,route:route,web:dest?.webBased ?? false)
                // Offer one explicit fallback only while the original caret is
                // still identifiable and unchanged. Never repeat automatically.
                let retry:Destination?
                if let dest,route != .unicode, [.attempted,.unsupported].contains(outcome),
                   dest.range != nil, dest.matches(Destination.capture()) {retry=dest}
                else {retry=nil}
                reset()
                let report=outcome.report(text,app:dest?.appName)
                let next=retry != nil ? "如果原输入框里没有这句话，请保持光标不动，点「再试输入」。" : report.hint
                let hint=result.fallbackReason.map{$0+"。"+next} ?? next
                present(EnglishResult(text:text,status:report.status+" · "+result.source,hint:hint),retry:retry)
            }catch {
                guard turn==key else{return}
                if let error = error as? SpeechFailure, error != .noSpeech, error != .audio {
                    updateReadiness(false)
                }
                reset();banner.show("本次未生成英文",error.localizedDescription,seconds:6)
            }
        }
    }
}
