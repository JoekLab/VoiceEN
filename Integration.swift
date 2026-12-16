import AppKit
import AVFoundation

@main @MainActor struct CheckPreview {
    static func main() {
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await OnDevice.check(install:true)
                let speech=try await OnDevice.recognize(OnDevice.audioFile(URL(fileURLWithPath:CommandLine.arguments[1])))
                let text=try await OnDevice.translate(speech)
                print("Synthetic:",text)
                let box=NSWindow(contentRect:NSRect(x:0,y:0,width:550,height:155),styleMask:[.titled],backing:.buffered,defer:false)
                box.title="口述中译英 · 合成语音写入测试"
                let editor=NSTextView(frame:box.contentView!.bounds.insetBy(dx:20,dy:20))
                editor.font = .systemFont(ofSize:18)
                box.contentView!.addSubview(editor)
                box.center()
                app.activate(ignoringOtherApps:true)
                box.makeKeyAndOrderFront(nil)
                box.makeFirstResponder(editor)
                try await Task.sleep(nanoseconds:400_000_000)
                let origin=Destination.inspect(.current)
                let status=await origin.insert(text,current:{Destination.inspect(.current)},directOnly:true)
                let feedback=status.report(text,app:"测试输入框")
                let p=Preview()
                p.show(text:feedback.text,status:feedback.status,hint:feedback.hint)
                try await Task.sleep(nanoseconds:300_000_000)
                let fields=app.windows.filter{$0.isVisible && $0 != box}.flatMap{all($0.contentView!)}
                let label=fields.compactMap{$0 as? NSTextField}.map{$0.stringValue}
                let body=fields.compactMap{$0 as? NSTextView}.first(where:{$0.string==text})
                let copy=fields.compactMap{$0 as? NSButton}.first(where:{$0.title=="复制英文"})
                var signalled=false
                p.onCopy={signalled=true}
                copy?.performClick(nil)
                let confirmed=editor.string == text
                let canSee=(body?.visibleRect.height ?? 0)>12 && label.contains(feedback.status)
                let focused=box.isKeyWindow && box.firstResponder===editor
                print("delivery",status,"field",origin.isInput,"range",origin.range != nil,"written",confirmed,"display",canSee,"copy",signalled,"focus",focused)
                let hold=Destination.inspect(.current)
                editor.setSelectedRange(NSRange(location:0,length:0))
                let skip=await hold.insert("skip",current:{Destination.inspect(.current)},directOnly:true)
                print("moved caret",skip,"unchanged",editor.string==text)
                let wrap=String(repeating:text+" ",count:20)
                p.show(text:wrap,status:"未写入 · 测试输入框",hint:"窗口或光标已改变。请复制后到目标位置按 ⌘V 粘贴。")
                try await Task.sleep(nanoseconds:120_000_000)
                let scrollable=(body?.frame.height ?? 0) > (body?.visibleRect.height ?? 0)
                print("long scroll",scrollable)
                p.hide()
                box.orderOut(nil)
                print("hidden",!p.isVisible,"cleared",body?.string.isEmpty == true)
                exit((confirmed && canSee && signalled && focused && scrollable && skip == .changed && editor.string==text && !p.isVisible && body?.string.isEmpty == true) ? 0:1)
            } catch {print(error); exit(2)}
        }
        app.run()
    }
    static func all(_ v:NSView)->[NSView] {[v] + v.subviews.flatMap{all($0)}}
}
