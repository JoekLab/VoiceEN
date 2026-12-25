import AppKit
import AVFoundation
import ServiceManagement

@MainActor final class Setup:NSObject,NSWindowDelegate {
    private unowned let owner:SpeakApp
    private let window=NSWindow(contentRect:NSRect(x:0,y:0,width:498,height:405),styleMask:[.titled,.closable],backing:.buffered,defer:false)
    private let mic=NSButton(),ax=NSButton(),test=NSButton(),finish=NSButton(),ai=NSButton()
    private let micState=NSTextField(labelWithString:"")
    private let axState=NSTextField(labelWithString:"")
    private let summary=NSTextField(labelWithString:"")
    private var pending=false
    var visible:Bool {window.isVisible}
    init(owner:SpeakApp){
        self.owner=owner
        super.init()
        window.title="口述中译英 · 设置与权限"
        window.isReleasedWhenClosed=false
        window.delegate=self
        let view=window.contentView!
        func label(_ text:String,_ y:CGFloat,_ size:CGFloat=14,_ bold:Bool=false){
            let field=NSTextField(wrappingLabelWithString:text)
            field.frame=NSRect(x:26,y:y,width:450,height:bold ? 34:44)
            field.font=NSFont.systemFont(ofSize:size,weight:bold ? .semibold:.regular)
            field.textColor=bold ? .labelColor:.secondaryLabelColor
            view.addSubview(field)
        }
        label("短按 Ctrl，松手说话，短按结束",346,21,true)
        label("点入输入框，短按 Ctrl 后立即松开。看到「请说普通话」再开口。说完再短按一次，自动填入英文，不会发送。Esc 取消。",297)
        for (l,y,w) in [(micState,254,287),(axState,202,287),(summary,147,448)] {
            l.font=NSFont.systemFont(ofSize:14,weight:.medium)
            l.frame=NSRect(x:27,y:y,width:w,height:26)
            view.addSubview(l)
        }
        label("语音在本机识别。开启 AI 后会将文字发给所选服务。自动粘贴时会暂用剪贴板并尽量恢复原内容。",81,13)
        for (b,x,y,w,title,action) in [
            (mic,312,248,162,"授权麦克风",#selector(authorizeMic)),
            (ax,312,196,162,"开启辅助功能",#selector(authorizeAX)),
            (test,21,23,170,"测试直接输入…",#selector(runCheck)),
            (ai,192,23,158,"AI 翻译设置…",#selector(openAISettings)),
            (finish,355,23,120,"完成",#selector(done))] {
            b.frame=NSRect(x:x,y:y,width:w,height:38)
            b.title=title;b.bezelStyle = .rounded;b.controlSize = .large
            b.target=self;b.action=action
            view.addSubview(b)
        }
        window.center()
    }
    func show(){
        if NSApp.activationPolicy() != .regular {NSApp.setActivationPolicy(.regular)}
        refresh()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        window.orderFrontRegardless()
    }
    func refresh(){
        let permission=AVCaptureDevice.authorizationStatus(for:.audio)
        let state:String
        switch permission {
        case .authorized:state="已开启"
        case .denied:state="请在系统设置开启"
        case .restricted:state="系统限制"
        case .notDetermined:state=pending ? "等待 macOS 确认" : "待授权"
        @unknown default: state="未知"
        }
        if permission != .notDetermined {pending=false}
        micState.stringValue="麦克风     "+state
        mic.title=owner.micOK ? "已允许" : pending ? "请在弹窗点允许" : permission == .notDetermined ? "授权麦克风":"打开麦克风设置"
        mic.isEnabled = !owner.micOK && !pending
        axState.stringValue="辅助功能与 Ctrl     "+(owner.registered ? "已开启":"待授权")
        ax.title=owner.registered ? "已允许":"开启辅助功能"
        ax.isEnabled = !owner.registered
        summary.stringValue="本机语音   "+(owner.hasAssets ? "已就绪":"待检查")+"     "+owner.plan.label+"     登录启动   "+owner.loginStatus()
        test.isEnabled=owner.registered && owner.speech==nil && owner.task==nil
        ai.isEnabled=owner.speech==nil && owner.task==nil
        finish.title=(owner.registered && owner.micOK) ? "完成":"稍后"
    }
    @objc private func authorizeMic(){
        guard !pending,AVCaptureDevice.authorizationStatus(for:.audio) == .notDetermined else{owner.openPane("Privacy_Microphone");return}
        pending=true
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        refresh()
        AVCaptureDevice.requestAccess(for:.audio){ [weak self] _ in
            Task { @MainActor in
                self?.pending=false
                self?.owner.saveReadiness()
                self?.refresh()
            }
        }
    }
    @objc private func authorizeAX(){
        let options=["AXTrustedCheckOptionPrompt":true] as CFDictionary
        _=AXIsProcessTrustedWithOptions(options)
        owner.openPane("Privacy_Accessibility")
    }
    @objc private func runCheck(){owner.checkTyping()}
    @objc private func openAISettings(){owner.showAI()}
    @objc private func done(){window.close()}
    func windowWillClose(_ notification:Notification){
        if !owner.aiSettings.visible && !owner.vocabularyEditor.visible {NSApp.setActivationPolicy(.accessory)}
        owner.saveReadiness()
    }
}
