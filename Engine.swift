import Foundation
import AVFoundation
import Speech
import Translation

struct VoiceError: LocalizedError {
    var message: String
    init(_ text: String) { message = text }
    var errorDescription: String? { message }
}

final class AudioCapture: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var frames: [AVAudioPCMBuffer] = []
    private var running = false
    func start() throws {
        let input = engine.inputNode
        let f = input.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { throw VoiceError("没有可用的麦克风") }
        lock.lock(); running = true; lock.unlock()
        input.installTap(onBus: 0, bufferSize: 4096, format: f) { [weak self] source,_ in
            guard let self, source.frameLength > 0,
                  let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity:source.frameLength) else { return }
            copy.frameLength = source.frameLength
            let src = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
            let dst = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
            for i in 0..<src.count {
                if let to = dst[i].mData, let from = src[i].mData {
                    memcpy(to, from, min(Int(src[i].mDataByteSize),Int(dst[i].mDataByteSize)))
                }
            }
            self.lock.lock()
            if self.running { self.frames.append(copy) }
            self.lock.unlock()
        }
        engine.prepare()
        do { try engine.start() } catch { _ = stop(); throw error }
    }
    func stop() -> [AVAudioPCMBuffer] {
        lock.lock()
        let was = running
        running = false
        let list = frames
        frames.removeAll()
        lock.unlock()
        if was { engine.inputNode.removeTap(onBus: 0); engine.stop() }
        return list
    }
}

enum OnDevice {
    static let zh = Locale.Language(identifier:"zh-Hans")
    static let en = Locale.Language(identifier:"en-US")
    static func transcriber() async throws -> SpeechTranscriber {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier:"zh-CN")) else { throw VoiceError("这台 Mac 暂不支持本地普通话识别") }
        return SpeechTranscriber(locale:locale,preset:.transcription)
    }
    static func check(install:Bool, requireTranslation:Bool=true) async throws {
        let t = try await transcriber()
        if install, let request = try await AssetInventory.assetInstallationRequest(supporting:[t]) {
            try await request.downloadAndInstall()
        }
        guard await AssetInventory.status(forModules:[t]) == .installed else { throw VoiceError("中文语音包未就绪，请在菜单里点「检查离线语言包」") }
        if requireTranslation {try await checkLanguages()}
    }
    private static func checkLanguages() async throws {
        guard await LanguageAvailability().status(from: zh,to:en) == .installed else {
            throw VoiceError("请在系统设置的「通用 → 语言与地区 → 翻译语言」下载简体中文和美式英语")
        }
    }
    static func translate(_ text:String) async throws -> String {
        try await checkLanguages()
        let s = TranslationSession(installedSource:zh,target:en)
        let result = try await s.translate(text).targetText.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !result.isEmpty else {throw VoiceError("没有收到英文译文，请重试")}
        return result
    }
    static func inputs(_ raw:[AVAudioPCMBuffer], to target:AVAudioFormat) throws -> [AnalyzerInput] {
        guard let original = raw.first?.format, let converter = AVAudioConverter(from:original,to:target) else {throw VoiceError("没有录到声音，请检查麦克风")}
        converter.primeMethod = .none
        var inputs = [AnalyzerInput]()
        for frame in raw {
            guard frame.format == original else {throw VoiceError("麦克风格式已变更，请重试")}
            let cap = AVAudioFrameCount(ceil(Double(frame.frameLength)*target.sampleRate/original.sampleRate))+128
            guard let out = AVAudioPCMBuffer(pcmFormat:target,frameCapacity:cap) else {throw VoiceError("无法处理音频")}
            var sent = false
            var err:NSError?
            let status = converter.convert(to:out,error:&err) { _,state in
                if sent { state.pointee = .noDataNow; return nil }
                sent = true
                state.pointee = .haveData
                return frame
            }
            if let err {throw err}
            guard status != .error else {throw VoiceError("音频转换失败")}
            if out.frameLength > 0 {inputs.append(AnalyzerInput(buffer:out))}
        }
        return inputs
    }
    static func recognize(_ raw:[AVAudioPCMBuffer]) async throws -> String {
        let t = try await transcriber()
        let analyzer = SpeechAnalyzer(modules:[t])
        guard let f = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[t]) else { throw VoiceError("没有可用的语音格式") }
        let audio = try inputs(raw,to:f)
        guard !audio.isEmpty else {throw VoiceError("没听清，请再试一次")}
        let stream = AsyncStream<AnalyzerInput> { continuation in
            for x in audio { continuation.yield(x) }
            continuation.finish()
        }
        let collect = Task<String,Error> {
            var text = ""
            for try await res in t.results where res.isFinal { text += String(res.text.characters) }
            return text.trimmingCharacters(in:.whitespacesAndNewlines)
        }
        do {
            if let endTime = try await analyzer.analyzeSequence(stream) {try await analyzer.finalizeAndFinish(through:endTime)}
            else {await analyzer.cancelAndFinishNow()}
            let result = try await collect.value
            guard !result.isEmpty else { throw VoiceError("没有识别到普通话，请重试") }
            return result
        } catch {collect.cancel();await analyzer.cancelAndFinishNow();throw error}
    }
    static func audioFile(_ url:URL) throws -> [AVAudioPCMBuffer] {
        let file = try AVAudioFile(forReading:url)
        var buffers:[AVAudioPCMBuffer] = []
        while file.framePosition < file.length {
            guard let buf = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:4096) else {break}
            try file.read(into:buf)
            if buf.frameLength == 0 {break}
            buffers.append(buf)
        }
        return buffers
    }
}
