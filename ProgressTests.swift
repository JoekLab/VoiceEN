import AppKit
import AVFoundation

/// No microphone, real keychain, network, pasteboard or global hotkey.
@main @MainActor struct ProgressTests {
    static func buffer(_ value:Float,interleaved:Bool=false) -> AVAudioPCMBuffer {
        let format=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:16000,
                                 channels:2,interleaved:interleaved)!
        let block=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:1600)!
        block.frameLength=1600
        for i in 0..<1600 {
            block.floatChannelData![0][i*block.stride]=0
            block.floatChannelData![1][i*block.stride]=value
        }
        return block
    }

    static func levels() -> MicLevel {
        var meter=MicLevel()
        precondition(meter.noSpeechMessage.title=="没有收到录音")
        precondition(meter.reading(at:0.1,elapsed:0.1).warning == nil)
        precondition(meter.reading(at:2,elapsed:2).warning != nil)
        let quiet=buffer(0)
        meter.append(quiet,at:0)
        precondition(meter.noSpeechMessage.title=="录音太短了")
        for i in 1...30 { meter.append(quiet,at:Double(i)/10) }
        let silence=meter.reading(at:3,elapsed:3)
        precondition(silence.level==0 && silence.warning?.contains("很轻")==true)
        precondition(meter.noSpeechMessage.title=="录音声音太轻")
        meter.append(buffer(0.01),at:3.1)
        let soft=meter.reading(at:3.1,elapsed:3.1)
        precondition(soft.level>0 && soft.warning==nil)
        meter.append(buffer(0.15,interleaved:true),at:3.2)
        let strong=meter.reading(at:3.2,elapsed:3.2)
        precondition(strong.level>soft.level && strong.level<=1 && strong.warning==nil)
        precondition(meter.noSpeechMessage.title=="没识别出普通话")
        let stale=meter.reading(at:5,elapsed:5)
        precondition(stale.level==0 && stale.warning?.contains("未收到")==true)
        print("PASS: quiet, short, missing, stale and active input, stereo and interleaved levels")
        return meter
    }

    static func main() {
        let meter=levels()
        guard CommandLine.arguments.contains("--panels") else {return}
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let banner=Banner()
            let preview=Preview()
            let front=NSWorkspace.shared.frontmostApplication?.processIdentifier
            @MainActor func inspect(_ expected:[String],name:String) {
                let visible=app.windows.filter { $0.isVisible && $0 is NSPanel }
                precondition(visible.count==1,"One status at a time")
                let panel=visible[0]
                precondition(!panel.isKeyWindow && !panel.isMainWindow && panel.isOnActiveSpace)
                let view=panel.contentView!
                view.layoutSubtreeIfNeeded()
                let labels=view.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }
                for text in expected {
                    precondition(labels.contains { $0.stringValue.contains(text) },"Missing status: "+text)
                }
                if name != "result" {
                    precondition(panel.ignoresMouseEvents)
                    for label in labels {
                        if label.stringValue.contains("Always Allow") {
                            precondition(label.lineBreakMode == .byWordWrapping && label.bounds.height >= 40)
                        }
                        let size=label.cell!.cellSize(forBounds:NSRect(x:0,y:0,width:label.bounds.width,height:200))
                        precondition(ceil(size.height)<=label.bounds.height+1,"Clipped: "+label.stringValue)
                    }
                }
                if let folder=ProcessInfo.processInfo.environment["VOICEEN_TEST_RENDER"] {
                    let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                    view.cacheDisplay(in:view.bounds,to:rep)
                    try! rep.representation(using:.png,properties:[:])!.write(
                        to:URL(fileURLWithPath:folder).appendingPathComponent(name+".png"))
                }
            }
            banner.explainHold(at:0)
            inspect(["长按不会开始录音","短按 Ctrl"],name:"hold")
            banner.show("正在准备口述","请稍候",working:true)
            banner.beginRecording(target:"目标应用 · Google Chrome",mode:"AI · 日常聊天")
            banner.updateRecording(meter,now:3.2,elapsed:3.2)
            inspect(["正在录音","00:03","松手说话","短按 Ctrl 结束","Google Chrome"],name:"recording")
            banner.explainHold(at:3.2)
            banner.updateRecording(meter,now:3.3,elapsed:3.3)
            inspect(["长按不会结束","短按 Ctrl 结束"],name:"held")
            banner.updateRecording(meter,now:55,elapsed:55)
            inspect(["00:55","还剩 5 秒","未收到音频"],name:"warning")
            banner.show("录音结束 · 正在识别中文","请保持原来的光标位置",working:true)
            inspect(["正在识别中文"],name:"speech")
            banner.show(Banner.keyTitle,Banner.keyHint,working:true)
            inspect(["钥匙串","始终允许"],name:"keychain")
            banner.show("正在翻译 · AI · 日常聊天","Esc 取消",working:true)
            inspect(["正在翻译"],name:"translation")
            banner.show("正在输入英文 · Google Chrome","请保持原来的光标位置，暂时不要打字",working:true)
            inspect(["正在输入英文"],name:"input")
            let error=meter.noSpeechMessage
            banner.show(error.title,error.hint,seconds:6,warning:true)
            inspect(["没识别出普通话","松手","再短按"],name:"no-speech")
            banner.hide()
            preview.show(text:"The meeting starts at three.",status:"已输入英文 · Google Chrome",hint:"请核对后自行发送。")
            inspect(["已输入英文"],name:"result")
            preview.hide()
            banner.show("已取消","没有写入文字",seconds:0.1)
            try? await Task.sleep(nanoseconds:300_000_000)
            precondition(!app.windows.contains { $0 is NSPanel && $0.isVisible })
            precondition(front==NSWorkspace.shared.frontmostApplication?.processIdentifier,"Focus changed")
            print("PASS: nonactivating panels, hold guidance, meter, countdown, progress, preview and dismissal")
            exit(0)
        }
        app.run()
    }
}
