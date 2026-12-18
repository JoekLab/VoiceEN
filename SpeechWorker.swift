import Foundation
import AVFoundation
import Speech

// A single short-lived local process per request. No AppKit, preferences,
// network client, microphone access or transcript logging in this executable.
@main struct SpeechWorker {
    static func main() async {
        guard CommandLine.arguments.count == 2, let job = SpeechJob(rawValue:CommandLine.arguments[1])
        else { exit(SpeechFailure.helper.rawValue) }
        do {
            let audio = try FileHandle.standardInput.readToEnd() ?? Data()
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo:Locale(identifier:"zh-CN"))
            else { throw SpeechFailure.unavailable }
            let module = SpeechTranscriber(locale:locale, preset:.transcription)
            var status = await AssetInventory.status(forModules:[module])
            if job == .prepare, status == .supported,
               let request = try await AssetInventory.assetInstallationRequest(supporting:[module]) {
                try await request.downloadAndInstall()
                status = await AssetInventory.status(forModules:[module])
            }
            switch status {
            case .installed: break
            case .downloading: throw SpeechFailure.downloading
            case .supported: throw SpeechFailure.missing
            case .unsupported: throw SpeechFailure.unavailable
            @unknown default: throw SpeechFailure.disconnected
            }
            if job == .recognize {
                let result = try await recognize(audio, with:module)
                try FileHandle.standardOutput.write(contentsOf:Data(result.utf8))
            }
        } catch let failure as SpeechFailure {
            exit(failure.rawValue)
        } catch {
            let failure = SpeechFailure.classify(error, during:job)
            exit(failure.rawValue)
        }
    }

    static func recognize(_ data:Data, with module:SpeechTranscriber) async throws -> String {
        let count = data.count / MemoryLayout<Int16>.size
        guard count > 0, count <= 16_000 * 90, data.count == count * 2,
              let frame = AVAudioPCMBuffer(pcmFormat:OnDevice.speechFormat, frameCapacity:AVAudioFrameCount(count)),
              let samples = frame.int16ChannelData?[0] else { throw SpeechFailure.audio }
        frame.frameLength = AVAudioFrameCount(count)
        data.copyBytes(to:UnsafeMutableRawBufferPointer(start:samples, count:data.count))
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[module])
        else { throw SpeechFailure.disconnected }
        let buffers = format == frame.format ? [frame] : try OnDevice.convert([frame], to:format)
        let analyzer = SpeechAnalyzer(modules:[module])
        let stream = AsyncStream<AnalyzerInput> { continuation in
            for buffer in buffers { continuation.yield(AnalyzerInput(buffer:buffer)) }
            continuation.finish()
        }
        let collect = Task<String,Error> {
            var text = ""
            for try await result in module.results where result.isFinal { text += String(result.text.characters) }
            return text.trimmingCharacters(in:.whitespacesAndNewlines)
        }
        do {
            if let endTime = try await analyzer.analyzeSequence(stream) {
                try await analyzer.finalizeAndFinish(through:endTime)
            } else { await analyzer.cancelAndFinishNow() }
            let text = try await collect.value
            guard !text.isEmpty else { throw SpeechFailure.noSpeech }
            return text
        } catch {
            collect.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }
}
