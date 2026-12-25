import AppKit
import ApplicationServices
import Carbon.HIToolbox

struct EnglishResult {
    let text:String
    let status:String
    let hint:String
    let expires=Date().addingTimeInterval(120)
}

enum Delivery {
    case confirmed, attempted, changed, unavailable, noField, unsupported
    func report(_ text:String, app:String?) -> EnglishResult {
        let title:String, detail:String
        switch self {
        case .confirmed: title="已输入英文"; detail="英文已填入原输入框，请核对后自行发送。"
        case .attempted: title="已尝试输入"; detail="请核对原输入框。如果没有英文，可复制后按 ⌘V。"
        case .changed: title="未写入"; detail="窗口或光标已改变。请复制后到目标位置按 ⌘V。"
        case .noField: title="未写入"; detail="未找到可编辑输入框。请先点入输入框，再短按 Ctrl 并松开。"
        case .unavailable: title="未写入"; detail="输入被中断。可复制后到目标位置按 ⌘V。"
        case .unsupported: title="未写入"; detail="当前输入框不支持直接输入。请复制后按 ⌘V。"
        }
        return EnglishResult(text:text,status:title+(app.map{" · "+$0} ?? ""),hint:detail)
    }
}

/// Check identity, selection and character counts without reading the document.
@MainActor struct Destination {
    let pid:pid_t
    let appName:String
    let field:AXUIElement?
    let window:AXUIElement?
    let forbidden:Bool
    let range:CFRange?
    let count:Int?
    let isInput:Bool
    let webBased:Bool
    // AX uses a top-left origin on the primary display. Resolve once per
    // dictation, so moving the pointer cannot move the status to another screen.
    var display:NSScreen? {
        let screens=NSScreen.screens
        guard screens.count>1, let window,
              let pos=Self.attr(window,kAXPositionAttribute), CFGetTypeID(pos)==AXValueGetTypeID(),
              let size=Self.attr(window,kAXSizeAttribute), CFGetTypeID(size)==AXValueGetTypeID() else {return nil}
        var origin=CGPoint.zero, dimensions=CGSize.zero
        guard AXValueGetValue(unsafeBitCast(pos,to:AXValue.self),.cgPoint,&origin),
              AXValueGetValue(unsafeBitCast(size,to:AXValue.self),.cgSize,&dimensions) else {return nil}
        let frame=CGRect(x:origin.x,y:screens[0].frame.maxY-origin.y-dimensions.height,
                         width:dimensions.width,height:dimensions.height)
        func overlap(_ screen:NSScreen)->CGFloat {
            let area=frame.intersection(screen.frame)
            return area.width*area.height
        }
        return screens.filter { overlap($0)>0 }.max { overlap($0)<overlap($1) }
    }
    static var pendingPaste:TemporaryPaste?
    static func cleanUp() { pendingPaste?.restore();pendingPaste=nil }
    static func attr(_ elem:AXUIElement,_ name:String) -> CFTypeRef? {
        var obj:CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem,name as CFString,&obj) == .success else{return nil}
        return obj
    }
    static func element(_ elem:AXUIElement,_ name:String) -> AXUIElement? {
        guard let ref=attr(elem,name), CFGetTypeID(ref)==AXUIElementGetTypeID() else{return nil}
        return unsafeBitCast(ref,to:AXUIElement.self)
    }
    static func selection(_ field:AXUIElement) -> CFRange? {
        guard let object=attr(field,kAXSelectedTextRangeAttribute),CFGetTypeID(object)==AXValueGetTypeID() else{return nil}
        let value=unsafeBitCast(object,to:AXValue.self)
        var r=CFRange()
        guard AXValueGetType(value) == .cfRange,AXValueGetValue(value,.cfRange,&r),r.location>=0,r.length>=0 else{return nil}
        return r
    }
    static func capture() -> Self? {
        guard AXIsProcessTrusted(),let active=NSWorkspace.shared.frontmostApplication,active.processIdentifier != getpid() else{return nil}
        return inspect(active)
    }
    static func start() async -> Self? {
        guard let s=capture() else{return nil}
        guard !s.forbidden,!s.isInput,s.webBased else{return s}
        // Chromium and Electron may initially expose only a window or a web area.
        // Request the accessibility tree for this application's current session.
        let root=AXUIElementCreateApplication(s.pid)
        AXUIElementSetMessagingTimeout(root,0.35)
        _=AXUIElementSetAttributeValue(root,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        for delay in [80,150,230] {
            try? await Task.sleep(nanoseconds:UInt64(delay)*1_000_000)
            guard !Task.isCancelled,let next=capture(),next.pid==s.pid else{return nil}
            if let window=s.window {guard let now=next.window,CFEqual(window,now) else{return nil}}
            if next.isInput || next.forbidden {return next}
        }
        return s
    }
    static func inspect(_ active:NSRunningApplication) -> Self {
        let root=AXUIElementCreateApplication(active.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.4)
        let id=(active.bundleIdentifier ?? "").lowercased()
        let electron=active.bundleURL.map{FileManager.default.fileExists(atPath:$0.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)} ?? false
        let web=electron || ["chrome","codex","chromium","brave","msedge","arc.browser","thebrowser.browser","doubao","firefox","safari","webview","vivaldi","opera"].contains{ id.contains($0) }
        let w=element(root,kAXFocusedWindowAttribute)
        let focus=element(root,kAXFocusedUIElementAttribute) ?? w.flatMap{element($0,kAXFocusedUIElementAttribute)}
        let blocked=["com.apple.terminal","com.googlecode.iterm2","com.mitchellh.ghostty","com.warp.warp-stable","com.termius-dmg.mac","net.kovidgoyal.kitty","org.alacritty"].contains(id)
        var secure=blocked
        var f=focus
        var input=false
        var r:CFRange?
        var n:Int?
        if let focus {
            AXUIElementSetMessagingTimeout(focus,0.35)
            var candidates=[focus]
            if let ancestor=element(focus,"AXEditableAncestor"),!CFEqual(focus,ancestor){candidates.append(ancestor)}
            for candidate in candidates {
                let role=attr(candidate,kAXRoleAttribute) as? String ?? ""
                let sub=attr(candidate,kAXSubroleAttribute) as? String ?? ""
                if sub==kAXSecureTextFieldSubrole || sub.lowercased().contains("password") || role=="AXSecureTextField" || (attr(candidate,"AXProtectedContent") as? Bool)==true {
                    secure=true;break
                }
                if secure || (attr(candidate,kAXEnabledAttribute) as? Bool)==false {break}
                if ["AXMenuItem","AXLink","AXButton","AXToolbar","AXCheckBox","AXWindow"].contains(role){break}
                let range=selection(candidate)
                let length=(attr(candidate,kAXNumberOfCharactersAttribute) as? NSNumber)?.intValue
                var settable:DarwinBoolean=false
                _=AXUIElementIsAttributeSettable(candidate,kAXSelectedTextAttribute as CFString,&settable)
                let standard=["AXTextField","AXTextArea","AXComboBox","AXSearchField"].contains(role)
                let editable=(attr(candidate,"AXEditable") as? Bool)==true
                let rich=(["AXGroup","AXWebArea","AXGenericContainer"].contains(role) && range != nil && (length != nil || editable))
                if standard || settable.boolValue || editable || rich {
                    f=candidate;input=true;r=range;n=length;break
                }
            }
        }
        let name=active.localizedName ?? active.bundleIdentifier ?? "当前应用"
        return Self(pid:active.processIdentifier,appName:name,field:f,window:w,forbidden:secure,
                    range:r,count:n,isInput:!secure && input,webBased:web)
    }
    func sameField(_ now:Self) -> Bool {
        guard now.pid==pid,!forbidden,!now.forbidden,isInput,now.isInput,let f=field,let other=now.field,CFEqual(f,other) else{return false}
        if let w=window {guard let active=now.window,CFEqual(w,active) else{return false}}
        return true
    }
    func matches(_ now:Self?) -> Bool {
        guard let now,sameField(now) else{return false}
        if let r=range {guard let live=now.range,live.location==r.location,live.length==r.length else{return false}}
        if let n=count,let len=now.count,n != len {return false}
        return true
    }
    func accepted(_ now:Self,_ units:Int) -> Bool {
        guard sameField(now) else{return false}
        if let old=range,let new=now.range,new.length==0,new.location==old.location+units{return true}
        if let n=count,let m=now.count,m != n,m-n==units-(range?.length ?? 0){return true}
        return false
    }
    static var keyboardClear:Bool {
        NSEvent.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty && NSEvent.pressedMouseButtons==0
    }
    func isFront() -> Bool {NSWorkspace.shared.frontmostApplication?.processIdentifier==pid}
    enum Route:String {
        case none, native, pasteMenu, pasteShortcut, unicode
        var label:String {
            switch self {
            case .none:return ""
            case .native:return "直接写入"
            case .pasteMenu:return "菜单粘贴"
            case .pasteShortcut:return "快捷键粘贴"
            case .unicode:return "逐字输入"
            }
        }
    }
    // Store only the route and outcome. Never persist the user's text, app,
    // window name, field contents, or pasteboard data for diagnostics.
    static func record(_ result:Delivery,route:Route,web:Bool,key:String="lastInsertion") {
        UserDefaults.standard.set(["result":String(describing:result),"route":route.rawValue,"web":web],forKey:key)
    }

    static func children(_ element:AXUIElement) -> [AXUIElement] {
        (attr(element,kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }
    // Obtain only the standard Edit > Paste command. Do not walk document,
    // browser history or clipboard menus. Never guess from a menu index.
    func pasteCommand() -> AXUIElement? {
        let root=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root,0.25)
        guard let bar=Self.element(root,kAXMenuBarAttribute) else{return nil}
        let editTitles:Set<String>=["Edit","编辑","編輯","編集","Bearbeiten","Édition","Editar","Modifica"]
        let pasteTitles:Set<String>=["Paste","粘贴","黏贴","貼上","粘貼","ペースト","Einfügen","Coller","Pegar","Incolla"]
        for edit in Self.children(bar).prefix(16) {
            guard let title=Self.attr(edit,kAXTitleAttribute) as? String,editTitles.contains(title),
                  let menu=Self.children(edit).first else{continue}
            for cmd in Self.children(menu).prefix(48) {
                guard let name=Self.attr(cmd,kAXTitleAttribute) as? String,pasteTitles.contains(name),
                      (Self.attr(cmd,kAXRoleAttribute) as? String)=="AXMenuItem",
                      (Self.attr(cmd,kAXMenuItemCmdCharAttribute) as? String)?.uppercased()=="V",
                      (Self.attr(cmd,kAXMenuItemCmdModifiersAttribute) as? NSNumber)?.intValue==0,
                      (Self.attr(cmd,kAXEnabledAttribute) as? Bool)==true else{continue}
                AXUIElementSetMessagingTimeout(cmd,0.8)
                return cmd
            }
        }
        return nil
    }
    func insert(_ english:String, current:@MainActor ()->Self? = {Destination.capture()},
                directOnly:Bool=false, preferTyping:Bool=false,
                onRoute:(Route)->Void={_ in}) async -> Delivery {
        guard !forbidden,isInput,let f=field else{return .noField}
        let safe=english.components(separatedBy:.newlines).joined(separator:" ")
        guard !safe.isEmpty,!Task.isCancelled else{return .unavailable}
        guard matches(current()) else{return .changed}
        if !directOnly {
            for _ in 0..<15 where !Self.keyboardClear {
                if Task.isCancelled {return .unavailable}
                try? await Task.sleep(nanoseconds:30_000_000)
            }
            guard !Task.isCancelled,Self.keyboardClear,isFront(),matches(current()) else{return .changed}
        }
        let length=safe.utf16.count
        // Chromium's AXSelectedText setter can return success even when the
        // editor never receives an input event. Use paste or typing there.
        let role=Self.attr(f,kAXRoleAttribute) as? String ?? ""
        if directOnly || (!preferTyping && !webBased && ["AXTextField","AXTextArea","AXSearchField"].contains(role) && range != nil) {
            var canSet:DarwinBoolean=false
            if directOnly || (AXUIElementIsAttributeSettable(f,kAXSelectedTextAttribute as CFString,&canSet) == .success && canSet.boolValue) {
                guard !Task.isCancelled,matches(current()),directOnly || (isFront() && Self.keyboardClear) else{return .changed}
                AXUIElementSetMessagingTimeout(f,0.7)
                let status=AXUIElementSetAttributeValue(f,kAXSelectedTextAttribute as CFString,safe as CFString)
                if status == .success || status == .cannotComplete {
                    onRoute(.native)
                    return await receipt(length,current:current)
                }
                if directOnly {return .unsupported}
            }
        }
        guard !directOnly,Self.pendingPaste==nil,isFront(),Self.keyboardClear,matches(current()) else{return .changed}
        if !preferTyping,let clip=TemporaryPaste.stage(safe) {
            Self.pendingPaste=clip
            defer {clip.restore();if Self.pendingPaste===clip {Self.pendingPaste=nil}}
            if webBased,let command=pasteCommand() {
                guard !Task.isCancelled,matches(current()),clip.isCurrent,Self.keyboardClear,isFront() else{return .changed}
                let status=AXUIElementPerformAction(command,kAXPressAction as CFString)
                if status == .success || status == .cannotComplete {
                    onRoute(.pasteMenu)
                    return await receipt(length,current:current)
                }
                // A timeout or an ambiguous failure may still have delivered a
                // paste. Only try another route when no action was dispatched.
                guard [.actionUnsupported,.notImplemented,.illegalArgument,.invalidUIElement].contains(status) else {
                    onRoute(.pasteMenu);return await receipt(length,current:current)
                }
            }
            if let src=CGEventSource(stateID:.privateState),
               let down=CGEvent(keyboardEventSource:src,virtualKey:CGKeyCode(kVK_ANSI_V),keyDown:true),
               let up=CGEvent(keyboardEventSource:src,virtualKey:CGKeyCode(kVK_ANSI_V),keyDown:false) {
                down.flags=[.maskCommand];up.flags=[.maskCommand]
                guard !Task.isCancelled,matches(current()),clip.isCurrent,Self.keyboardClear,isFront() else{return .changed}
                onRoute(.pasteShortcut)
                down.postToPid(pid)
                up.postToPid(pid)
                return await receipt(length,current:current)
            }
        }
        // No clipboard change is needed when the prior item is protected,
        // remote, oversized, promised, or unreadable. Never ask the browser
        // to set its AXValue (which could overwrite the whole draft).
        return await typeText(safe,current:current,onRoute:onRoute)
    }

    private func typeText(_ text:String,current:@MainActor ()->Self?,onRoute:(Route)->Void) async -> Delivery {
        guard let source=CGEventSource(stateID:.privateState),text.utf16.count<=4096 else{return .unsupported}
        guard !Task.isCancelled,isFront(),Self.keyboardClear,matches(current()) else{return .changed}
        var delivered=0
        // Send one character per key event for Chromium. Avoid surrogate
        // splits and never issue a tab, a physical Enter, or a send command.
        let chunks=text.map { Array($0.utf16) }
        guard chunks.allSatisfy({$0.count<=20 && !$0.contains(where:{$0<32 || $0==127})}) else{return .unsupported}
        for (index,units) in chunks.enumerated() {
            if index>0 && index.isMultiple(of:8) {
                try? await Task.sleep(nanoseconds:15_000_000)
                guard let live=current(),sameField(live) else{return .attempted}
                if let anchor=range,let caret=live.range {
                    guard caret.location>=anchor.location && caret.location<=anchor.location+delivered,
                          caret.length==0 || (caret.location==anchor.location && caret.length==anchor.length)
                    else{return .attempted}
                }
            }
            guard !Task.isCancelled,isFront(),Self.keyboardClear,
                  let down=CGEvent(keyboardEventSource:source,virtualKey:0,keyDown:true),
                  let up=CGEvent(keyboardEventSource:source,virtualKey:0,keyDown:false) else{return index==0 ? .changed : .attempted}
            if index==0 {onRoute(.unicode)}
            down.flags=[];up.flags=[]
            down.keyboardSetUnicodeString(stringLength:units.count,unicodeString:units)
            up.keyboardSetUnicodeString(stringLength:units.count,unicodeString:units)
            down.postToPid(pid);up.postToPid(pid)
            delivered+=units.count
        }
        return await receipt(delivered,current:current)
    }
    private func receipt(_ units:Int,current:@MainActor ()->Self?) async -> Delivery {
        for delay in [150,200,320,450,580] {
            try? await Task.sleep(nanoseconds:UInt64(delay)*1_000_000)
            if Task.isCancelled {break}
            if let now=current(),accepted(now,units) {return .confirmed}
        }
        return .attempted
    }
}
