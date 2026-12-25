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
@main @MainActor final class SpeakApp:NSObject, NSApplicationDelegate, NSMenuDelegate, VocabularyOwner {
    var item:NSStatusItem!
    let menu = NSMenu()
    lazy var banner=Banner()
    lazy var setup=Setup(owner:self)
    lazy var aiSettings=AISettings(owner:self)
    lazy var vocabularyEditor=VocabularyEditor(owner:self)
    private(set) var plan=TranslationPlan.read()
    private(set) var vocabulary=Vocabulary.read() ?? Vocabulary()
    private var sessionPlan=TranslationPlan()
    private var sessionVocabulary=Vocabulary()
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
        guard NSApp.modalWindow == nil else { return }
        if active { toggle() }
        else if ctrl.heldTooLong && task == nil {
            if speech == nil { banner.screen = Banner.pointerScreen }
            banner.explainHold(at:ProcessInfo.processInfo.systemUptime)
        }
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
    private var keychainNotice:Task<Void,Never>?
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
        installEditMenu(name:name)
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
        if vocabularyEditor.visible {showVocabulary()}
        else if aiSettings.visible {showAI()}
        else if !preview.isVisible {showStatus()}
        return true
    }
    func applicationWillTerminate(_ notification:Notification) {
        keychainNotice?.cancel()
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
        item.button?.toolTip=name+"  ·  "+plan.label+"  ·  短按 Ctrl，松手说话，再短按结束"
        add("口述中译英  ·  "+phase)
        if speech != nil || task == nil {
            add((speech == nil ? "开始口述" : "结束并输入英文")+"    短按 "+shortcut,#selector(toggle))
        }
        if speech != nil || task != nil { add("取消    Esc",#selector(cancel)) }
        if recent() != nil && speech == nil && task == nil {
            add("查看上次译文",#selector(showLast))
            add("复制上次译文",#selector(copyLast))
        }
        menu.addItem(.separator())
        add("自定义词库…",#selector(showVocabulary))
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
    func applyPlan(_ next:TranslationPlan) throws {
        let safe=try next.checked()
        try safe.persist()
        plan=safe
        rebuild()
    }
    func applyVocabulary(_ next:Vocabulary) throws {
        let checked = try next.checked()
        try checked.persist()
        vocabulary = checked
    }
    func vocabularyEditorDidClose() {
        if !setup.visible && !aiSettings.visible {NSApp.setActivationPolicy(.accessory)}
    }
    @objc func showVocabulary() {
        guard task==nil,speech==nil,NSApp.modalWindow==nil else{return}
        preview.hide()
        guard let saved=Vocabulary.read() else {
            banner.show("无法读取词库","已保留原数据。请检查词库备份后重试。",seconds:6,warning:true)
            return
        }
        if !vocabularyEditor.visible {vocabulary=saved}
        vocabularyEditor.show()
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
        do {try applyPlan(next);banner.show("已切换到"+plan.label,"短按 Ctrl 松开说话，说完再短按一次。",seconds:3)}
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
    private func progress(_ label:String, _ title:String, _ hint:String) {
        keychainNotice?.cancel()
        keychainNotice=nil
        phase=title
        item.button?.title=label
        banner.show(title,hint,working:true)
    }
    private func translating(_ stage:Translator.Stage, key:UUID) {
        guard key == turn, !Task.isCancelled else { return }
        let hint="请保持原来的光标位置    ·    Esc 取消"
        switch stage {
        case .keychain:
            // Do not flash an authorization hint for a normal, instantaneous read.
            keychainNotice=Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds:350_000_000)
                guard let self, key == self.turn, !Task.isCancelled else { return }
                self.progress("钥匙串",Banner.keyTitle,Banner.keyHint)
            }
        case .provider: progress("翻译","正在翻译 · "+sessionPlan.label,hint)
        case .local: progress("翻译","正在本机翻译",hint)
        case .fallback: progress("翻译","AI 暂不可用，正在改用本机翻译",hint)
        }
    }
    private func reconnecting(_ attempt:Int, key:UUID, recorded:Bool) {
        guard key == turn, !Task.isCancelled else { return }
        progress("重连","正在重连语音服务 · 第 \(attempt) 次",recorded
            ? "正在用刚才的录音重试，无需重说。Esc 取消"
            : "等红点和计时出现再开口    ·    Esc 取消")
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
                banner.show("本地语音和翻译已就绪","短按 Ctrl 松开说话，说完再短按一次。",seconds:3)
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
        preview.show(text:r.text,status:r.status,hint:r.hint,canRetry:retryTarget != nil,on:banner.screen)
    }
    private func retryLast() {
        guard let r=recent(),let original=retryTarget,task==nil,speech==nil else{return}
        retryTarget=nil
        preview.hide()
        let token=UUID()
        turn=token
        progress("写入","正在重新输入英文","请保持原来的光标位置")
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
        keychainNotice?.cancel();keychainNotice=nil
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
        banner.screen=Banner.pointerScreen
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() && (setup.visible || aiSettings.visible || vocabularyEditor.visible) {banner.show("请先点入目标输入框","点入其他应用的输入框后，短按 Ctrl 并松开。",seconds:3);return}
        sessionPlan=plan
        sessionVocabulary=vocabulary
        preview.hide()
        let key=UUID();turn=key
        hookCancel()
        progress("准备","正在准备口述","请松开 Ctrl，等红点和计时出现再说话    ·    Esc 取消")
        task=Task { @MainActor in
            do {
                let dest=await Destination.start()
                guard key==turn else{return}
                if dest?.forbidden == true {reset();banner.show("此处不支持口述","请避开密码框或终端，点入普通输入框",seconds:4);return}
                destination=dest
                if let display=dest?.display { banner.screen=display }
                // A complete shortcut or name needs only local speech recognition.
                // For other utterances OnDevice.translate verifies languages before use.
                let hasDirectInput=sessionVocabulary.entries.contains { $0.enabled && $0.kind != .correction }
                try await ensureSpeech(install:false,requireTranslation:!sessionPlan.enabled && !hasDirectInput,key:key)
                guard key==turn else{return}
                let rec=AudioCapture()
                try rec.start()
                speech=rec;phase="正在录音";task=nil
                item.button?.title="● 录音"
                let target=dest?.isInput == true ? "目标应用 · "+(dest?.appName ?? "") : "未找到输入框，结束后可复制"
                banner.beginRecording(target:target,mode:sessionPlan.label)
                startMeter(key:key)
            }catch {guard key==turn else{return};reset();banner.show("暂时无法开始",error.localizedDescription,seconds:6)}
        }
    }
    private func startMeter(key:UUID) {
        let start=ProcessInfo.processInfo.systemUptime
        let tick=Timer(timeInterval:0.1,repeats:true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.turn==key, let rec=self.speech else { timer.invalidate();return }
                let now=ProcessInfo.processInfo.systemUptime
                if now-start >= 60 { self.finish();return }
                self.banner.updateRecording(rec.meter,now:now,elapsed:now-start)
            }
        }
        timer=tick
        RunLoop.main.add(tick,forMode:.common)
    }
    func finish(){
        guard let rec=speech else{return}
        timer?.invalidate();timer=nil
        let raw=rec.stop();speech=nil
        let input=rec.meter
        let key=turn;let dest=destination;let selected=sessionPlan
        progress("识别","录音结束 · 正在识别中文","请保持原来的光标位置    ·    Esc 取消")
        task=Task { @MainActor in
            do{
                guard !raw.isEmpty else { throw SpeechFailure.noSpeech }
                let spoken=try await OnDevice.recognize(raw) { [weak self] attempt in
                    self?.reconnecting(attempt,key:key,recorded:true)
                }
                guard turn==key else{return}
                try Task.checkCancellation()
                let result=try await Translator.translate(spoken,plan:selected,vocabulary:sessionVocabulary,
                    local:{try await OnDevice.translate($0)},progress:{ [weak self] stage in
                        self?.translating(stage,key:key)
                    })
                let text=result.text
                guard turn==key else{return}
                unhookCancel()
                if let dest, dest.isInput {
                    progress("写入","正在输入英文 · "+dest.appName,"请保持原来的光标位置，暂时不要打字")
                }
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
                reset()
                if error as? SpeechFailure == .noSpeech {
                    let feedback=input.noSpeechMessage
                    banner.show(feedback.title,feedback.hint,seconds:6,warning:true)
                } else { banner.show("本次未生成英文",error.localizedDescription,seconds:6,warning:true) }
            }
        }
    }
}
