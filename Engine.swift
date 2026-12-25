import Foundation
import AVFoundation
import Translation
import Accelerate

struct VoiceError: LocalizedError {
    var message: String
    init(_ text: String) { message = text }
    var errorDescription: String? { message }
}

/// Meter only. A quiet recording still goes to SpeechAnalyzer.
struct MicLevel {
    private(set) var duration: TimeInterval = 0
    private(set) var lastFrame: TimeInterval?
    private var lastSound: TimeInterval?
    private var level: Float?

    // AVAudioEngine normally supplies Float32. Use the loudest channel, including
    // on interleaved input. Unknown formats must not be reported as silence.
    mutating func append(_ buffer: AVAudioPCMBuffer, at now: TimeInterval) {
        let count = Int(buffer.frameLength)
        guard count > 0 else { return }
        duration += Double(count) / buffer.format.sampleRate
        lastFrame = now
        guard let channels = buffer.floatChannelData else { level = nil; return }
        var rms: Float = 0
        for i in 0..<Int(buffer.format.channelCount) {
            var value: Float = 0
            vDSP_rmsqv(channels[i], buffer.stride, &value, vDSP_Length(count))
            if value.isFinite { rms = max(rms, value) }
        }
        if rms > 0.003 { lastSound = now }
        level = min(1, max(0, (20 * log10(max(0.00001, rms)) + 60) / 54))
    }

    func reading(at now: TimeInterval, elapsed: TimeInterval) -> (level: Float, warning: String?) {
        let stale = lastFrame.map { now - $0 > 1 } ?? true
        if stale { return (0, elapsed >= 1.5 ? "未收到音频，请检查麦克风" : nil) }
        guard let level else { return (0, nil) }
        let quiet = elapsed >= 2.5 && (lastSound.map { now - $0 >= 2.5 } ?? true)
        return (level, quiet ? "声音很轻，请靠近麦克风" : nil)
    }

    var noSpeechMessage: (title: String, hint: String) {
        if lastFrame == nil { return ("没有收到录音", "请检查麦克风。短按 Ctrl 松开，等「请说普通话」再开口。") }
        if duration < 0.6 { return ("录音太短了", "短按 Ctrl 后松手说话，说完再短按一次。不要连按。") }
        if level != nil && lastSound == nil {
            return ("录音声音太轻", "请检查麦克风或靠近些。短按 Ctrl 松开后再说。")
        }
        return ("没识别出普通话", "短按 Ctrl 后松手，等「请说普通话」再说，说完再短按。")
    }
}

final class AudioCapture: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var frames: [AVAudioPCMBuffer] = []
    private var level = MicLevel()
    var meter: MicLevel {
        lock.lock(); defer { lock.unlock() }
        return level
    }
    private var running = false
    func start() throws {
        let input = engine.inputNode
        let f = input.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { throw VoiceError("没有可用的麦克风") }
        lock.lock(); level = MicLevel(); running = true; lock.unlock()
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
            if self.running {
                self.frames.append(copy)
                self.level.append(copy, at: ProcessInfo.processInfo.systemUptime)
            }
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
    static func checkLanguages(installed: () async -> Bool = {
        await LanguageAvailability().status(from: zh, to: en) == .installed
    }) async throws {
        // A cold translation service may still report missing packs after 300 ms.
        // Retry only the status lookup, never the translation or input itself.
        for delay in [0, 300_000_000, 900_000_000] as [UInt64] {
            if delay > 0 { try await Task.sleep(nanoseconds: delay) }
            try Task.checkCancellation()
            let ready = await installed()
            try Task.checkCancellation()
            if ready { return }
        }
        throw VoiceError("请在系统设置的「通用 → 语言与地区 → 翻译语言」下载简体中文和美式英语")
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
