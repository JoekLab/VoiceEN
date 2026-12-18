import Foundation
import AVFoundation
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
    static func check(install:Bool, requireTranslation:Bool=true, reconnect:SpeechService.Progress?=nil) async throws {
        _ = try await SpeechService.run(install ? .prepare : .check, reconnect:reconnect)
        if requireTranslation {try await checkLanguages()}
    }
    static func checkLanguages() async throws {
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
    static func convert(_ raw:[AVAudioPCMBuffer], to target:AVAudioFormat) throws -> [AVAudioPCMBuffer] {
        guard let original = raw.first?.format, let converter = AVAudioConverter(from:original,to:target) else {throw VoiceError("没有录到声音，请检查麦克风")}
        converter.primeMethod = .none
        var inputs = [AVAudioPCMBuffer]()
        for frame in raw {
            try Task.checkCancellation()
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
            if out.frameLength > 0 {inputs.append(out)}
        }
        return inputs
    }
    // Fixed in-memory wire format. Convert once, then reuse these same bytes
    // across attempts without asking for another recording or writing a file.
    static let speechFormat = AVAudioFormat(commonFormat:.pcmFormatInt16, sampleRate:16_000,
                                            channels:1, interleaved:false)!
    static func speechData(_ raw:[AVAudioPCMBuffer]) throws -> Data {
        var data = Data()
        for frame in try convert(raw, to:speechFormat) {
            guard let samples = frame.int16ChannelData?[0] else { throw SpeechFailure.audio }
            data.append(UnsafeBufferPointer(start:samples, count:Int(frame.frameLength)))
        }
        guard !data.isEmpty else { throw SpeechFailure.noSpeech }
        return data
    }
    static func recognize(_ raw:[AVAudioPCMBuffer], reconnect:SpeechService.Progress?=nil) async throws -> String {
        try await SpeechService.run(.recognize, audio:speechData(raw), reconnect:reconnect)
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
