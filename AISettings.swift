import AppKit

@MainActor final class AISettings: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private unowned let owner: SpeakApp
    private let window = NSWindow(contentRect: NSRect(x:0,y:0,width:584,height:604),
                                  styleMask:[.titled,.closable],backing:.buffered,defer:false)
    private let current = NSTextField(labelWithString:"")
    private let styles = NSSegmentedControl(labels:VoiceStyle.allCases.map{$0.title},
                                            trackingMode:.selectOne,target:nil,action:nil)
    private let example = NSTextField(labelWithString:"")
    private let provider = NSPopUpButton()
    private let address = NSTextField()
    private let model = NSTextField()
    private let secret = NSSecureTextField()
    private let forgetKey = NSButton()
    private let fallback = NSButton(checkboxWithTitle:"AI 翻译失败时自动改用本机翻译",target:nil,action:nil)
    private let info = NSTextField(wrappingLabelWithString:"")
    private let test = NSButton(), save = NSButton(), local = NSButton()
    private var pending: Task<Void,Never>?
    private var style: VoiceStyle {styles.selectedSegment == 1 ? .business : .chat}
    private var official: Bool {provider.indexOfSelectedItem == 0}
    var visible: Bool {window.isVisible}

    init(owner:SpeakApp) {
        self.owner=owner
        super.init()
        window.title="口述中译英 · AI 翻译设置"
        window.isReleasedWhenClosed=false
        window.isRestorable=false
        window.delegate=self
        let view=window.contentView!
        func place(_ v:NSView,_ x:CGFloat,_ top:CGFloat,_ width:CGFloat,_ height:CGFloat) {
            v.frame=NSRect(x:x,y:view.bounds.height-top-height,width:width,height:height)
            view.addSubview(v)
        }
        func label(_ text:String,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat=22,
                   _ size:CGFloat=13,_ weight:NSFont.Weight = .medium,_ color:NSColor = .labelColor) {
            let field=NSTextField(wrappingLabelWithString:text)
            field.font = .systemFont(ofSize:size,weight:weight)
            field.textColor=color
            place(field,x,y,w,h)
        }
        func rule(_ top:CGFloat) {
            let line=NSBox()
            line.boxType = .separator
            place(line,26,top,532,1)
        }
        func button(_ b:NSButton,_ title:String,_ action:Selector,_ x:CGFloat,_ top:CGFloat,_ width:CGFloat) {
            b.bezelStyle = .rounded
            b.title=title
            b.target=self
            b.action=action
            b.controlSize = b === forgetKey ? .regular : .large
            place(b,x,top,width,b === forgetKey ? 32 : 40)
        }
        label("翻译风格",26,22,210,32,21,.semibold)
        current.alignment = .right
        current.textColor = .secondaryLabelColor
        place(current,250,29,306,24)
        styles.target=self
        styles.action=#selector(styleChanged)
        styles.controlSize = .large
        styles.segmentDistribution = .fillEqually
        place(styles,23,62,538,35)
        label("例句    "+TranslationPlan.example,27,112,530,21,13,.regular,.secondaryLabelColor)
        example.font = .systemFont(ofSize:16,weight:.medium)
        place(example,27,137,530,26)
        rule(178)
        label("翻译服务",26,198,92)
        provider.addItems(withTitles:["OpenAI 官方","OpenAI 兼容接口"])
        provider.target=self
        provider.action=#selector(providerChanged)
        place(provider,119,191,442,32)
        for (field,title,y) in [(address,"接口地址",235),(model,"模型 ID",278),(secret,"API Key",321)] {
            label(title,26,CGFloat(y+5),90)
            field.font = .systemFont(ofSize:14)
            field.delegate=self
            field.usesSingleLineMode=true
            field.lineBreakMode = .byClipping
            field.cell?.isScrollable=true
            field.isAutomaticTextCompletionEnabled=false
            field.setAccessibilityLabel(title)
            place(field,122,CGFloat(y),field === secret ? 329 : 435,28)
        }
        address.placeholderString="https://api.example.com/v1"
        model.placeholderString="填写服务商提供的模型名称"
        secret.placeholderString="粘贴密钥，保存到本机钥匙串"
        button(forgetKey,"删除密钥",#selector(removeKey),455,319,107)
        label("使用 HTTPS Chat Completions。密钥按接口地址保存。\n钥匙串弹窗中，信任本应用可选「始终允许」以免每次确认。",122,353,438,37,12,.regular,.secondaryLabelColor)
        place(fallback,24,391,530,25)
        label("语音在本机识别。启用后，所选服务会收到识别出的文字和翻译指令。\n测试连接只翻译上方例句。测试和口述翻译都可能产生 API 费用。",26,426,533,45,13,.regular,.secondaryLabelColor)
        rule(480)
        info.font = .systemFont(ofSize:13,weight:.medium)
        info.maximumNumberOfLines=2
        info.lineBreakMode = .byTruncatingTail
        place(info,27,495,528,42)
        button(local,"改用本机翻译",#selector(useLocal),20,545,140)
        button(test,"测试连接",#selector(checkConnection),280,545,120)
        button(save,"保存并启用",#selector(enableAI),412,545,151)
        save.bezelColor = .controlAccentColor
        window.center()
    }

    private func message(_ text:String,_ color:NSColor = .secondaryLabelColor) {
        info.textColor=color
        info.stringValue=text
    }
    private func fillExample() {
        example.stringValue=style.example
    }
    private func resetMessage() {
        message("点「保存并启用」后，短按 Ctrl 松开说话，说完再短按一次。无需按住。")
    }
    private func updateAccess() {
        let available = pending == nil
        for field in [styles,provider,model,secret,fallback,save,local] as [NSControl] {field.isEnabled=available}
        address.isEnabled=available && !official
        test.title=available ? "测试连接" : "取消测试"
        forgetKey.isEnabled=false
        guard available else{return}
        var saved=false
        if let url=try? TranslationPlan.endpoint(address.stringValue) {
            do {saved=try APIKeyStore.contains(for:url)}
            catch {message(error.localizedDescription,.systemOrange)}
        }
        secret.placeholderString=saved ? "已保存 · 留空沿用，填写可替换" : "粘贴密钥，保存到本机钥匙串"
        forgetKey.isEnabled=saved
    }

    func show(style preferred: VoiceStyle?=nil) {
        if !visible {
            let saved=owner.plan
            current.stringValue="当前使用  ·  "+saved.label
            styles.selectedSegment=(preferred ?? saved.style) == .business ? 1 : 0
            let standard=(try? TranslationPlan.endpoint(saved.address)) == (try? TranslationPlan.endpoint(TranslationPlan.openAI))
            provider.selectItem(at:standard ? 0 : 1)
            address.stringValue=standard ? TranslationPlan.openAI : saved.address
            model.stringValue=saved.model
            secret.stringValue=""
            fallback.state=saved.fallback ? .on : .off
            fillExample()
            resetMessage()
            updateAccess()
            window.initialFirstResponder=secret
        }
        if NSApp.activationPolicy() != .regular {NSApp.setActivationPolicy(.regular)}
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }

    @objc private func styleChanged() {
        fillExample()
        resetMessage()
    }
    @objc private func providerChanged() {
        window.makeFirstResponder(nil)
        secret.stringValue=""
        let saved=owner.plan
        let useSaved = !official && (try? TranslationPlan.endpoint(saved.address)) != (try? TranslationPlan.endpoint(TranslationPlan.openAI))
        address.stringValue=official ? TranslationPlan.openAI : useSaved ? saved.address : ""
        model.stringValue=official ? TranslationPlan.defaultModel : useSaved ? saved.model : ""
        resetMessage()
        updateAccess()
        window.makeFirstResponder(official ? secret : address)
    }
    func controlTextDidChange(_ obj:Notification) {
        resetMessage()
        if (obj.object as? NSTextField) === address {
            secret.stringValue=""
            forgetKey.isEnabled=false
            secret.placeholderString="填写该接口的密钥"
        }
    }
    func controlTextDidEndEditing(_ obj:Notification) {
        if (obj.object as? NSTextField) === address {updateAccess()}
    }
    private func draft() throws -> TranslationPlan {
        let value=TranslationPlan(enabled:true,style:style,address:official ? TranslationPlan.openAI : address.stringValue,
                                  model:model.stringValue,fallback:fallback.state == .on)
        return try value.checked()
    }
    private func validatedInput(_ plan:TranslationPlan) throws -> String {
        let endpoint=try TranslationPlan.endpoint(plan.address)
        if !secret.stringValue.isEmpty {return try TranslationPlan.validatedKey(secret.stringValue)}
        guard try APIKeyStore.contains(for:endpoint) else {throw PlanError("请在 API Key 一栏填写此服务的密钥。")}
        return ""
    }

    @objc private func checkConnection() {
        if pending != nil {
            stopTest()
            message("已取消本次测试。")
            return
        }
        window.makeFirstResponder(nil)
        do {
            let selected=try draft()
            let input=try validatedInput(selected)
            message("正在用「"+selected.style.title+"」翻译上方例句…")
            pending=Task { @MainActor [weak self] in
                do {
                    let result=try await Translator.viaAI(TranslationPlan.example,plan:selected,unsavedKey:input,
                        progress:{ [weak self] stage in
                            guard !Task.isCancelled else { return }
                            self?.message(stage == .keychain
                                ? "正在读取钥匙串。若系统询问，信任本应用可选「始终允许」(Always Allow)。"
                                : "正在翻译上方例句…")
                        })
                    guard !Task.isCancelled,let self else{return}
                    self.message("连接成功  ·  "+result,.labelColor)
                } catch {
                    guard !Task.isCancelled,let self else{return}
                    self.message(error.localizedDescription,.systemRed)
                }
                self?.pending=nil
                self?.updateAccess()
            }
            updateAccess()
        } catch {message(error.localizedDescription,.systemRed)}
    }
    private func stopTest() {
        pending?.cancel()
        pending=nil
        updateAccess()
    }
    @objc private func removeKey() {
        guard pending==nil,let url=try? TranslationPlan.endpoint(address.stringValue) else{return}
        let alert=NSAlert()
        alert.messageText="删除这个接口的 API Key？"
        alert.informativeText=url.absoluteString+"\n仅从本机钥匙串移除。若正在用它翻译，将切回本机翻译。"
        alert.addButton(withTitle:"取消")
        alert.addButton(withTitle:"删除密钥")
        guard alert.runModal() == .alertSecondButtonReturn else{return}
        do {
            try APIKeyStore.delete(for:url)
            if owner.plan.enabled,try TranslationPlan.endpoint(owner.plan.address)==url {
                var offline=owner.plan
                offline.enabled=false
                try owner.applyPlan(offline)
                current.stringValue="当前使用  ·  "+offline.label
            }
            window.makeFirstResponder(nil)
            secret.stringValue=""
            updateAccess()
            message("已从本机钥匙串删除该接口的密钥。")
        } catch {message(error.localizedDescription,.systemRed)}
    }
    @objc private func enableAI() {
        guard pending==nil else{return}
        window.makeFirstResponder(nil)
        do {
            let selected=try draft()
            let key=try validatedInput(selected)
            if !key.isEmpty {try APIKeyStore.store(key,for:TranslationPlan.endpoint(selected.address))}
            try owner.applyPlan(selected)
            window.close()
            owner.banner.show("已启用 "+selected.label,"短按 Ctrl 并松开，等「请说普通话」再开口。",seconds:3)
        } catch {message(error.localizedDescription,.systemRed)}
    }
    @objc private func useLocal() {
        guard pending==nil else{return}
        var selected=owner.plan
        selected.enabled=false
        do {
            try owner.applyPlan(selected)
            window.close()
            owner.banner.show("已切换到本机翻译","口述文字仅在本机处理",seconds:3)
        } catch {message(error.localizedDescription,.systemRed)}
    }
    func windowWillClose(_ notification:Notification) {
        pending?.cancel()
        pending=nil
        window.makeFirstResponder(nil)
        secret.stringValue=""
        info.stringValue=""
        if !owner.setup.visible && !owner.vocabularyEditor.visible {NSApp.setActivationPolicy(.accessory)}
    }
}
