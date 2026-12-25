import Foundation
import Darwin
import Speech

// Only the speech stage is retried. The worker never sees a destination, an
// API key, a clipboard or a microphone. Its stdout contains only a final result.
enum SpeechJob: String {
    case check, prepare, recognize
    var timeout: TimeInterval {
        switch self {
        case .check: return 5
        case .prepare: return 300 // May include an initial language download.
        case .recognize: return 25
        }
    }
}

enum SpeechFailure: Int32, LocalizedError {
    case disconnected = 10, unavailable, missing, downloading, noSpeech, audio, install, helper
    static func classify(_ error: Error, during job: SpeechJob) -> Self {
        var cause = error as NSError
        for _ in 0..<6 {
            if cause.domain == NSCocoaErrorDomain,
               [NSXPCConnectionInterrupted, NSXPCConnectionInvalid].contains(cause.code) { return .disconnected }
            if cause.domain == SFSpeechErrorDomain {
                switch cause.code {
                case SFSpeechError.Code.internalServiceError.rawValue,
                     SFSpeechError.Code.timeout.rawValue: return .disconnected
                case SFSpeechError.Code.audioReadFailed.rawValue: return .audio
                default: break
                }
            }
            guard let nested = cause.userInfo[NSUnderlyingErrorKey] as? NSError else { break }
            cause = nested
        }
        return job == .prepare ? .install : .disconnected
    }
    var errorDescription: String? {
        switch self {
        case .disconnected: return "语音服务重连失败，请稍后短按 Ctrl 重试"
        case .unavailable: return "本机普通话识别暂不可用，请稍后重试"
        case .missing: return "请在「译」菜单中点「检查离线语言包」"
        case .downloading: return "中文语音包正在下载，请稍后重试"
        case .noSpeech: return "没有识别到普通话，请重试"
        case .audio: return "无法处理录音，请检查麦克风后重试"
        case .install: return "无法下载语音包，请检查网络后重试"
        case .helper: return "无法启动语音组件，请检查应用是否完整"
        }
    }
}

enum SpeechService {
    typealias Progress = @MainActor (Int) -> Void

    static func run(_ job: SpeechJob, audio: Data = Data(), reconnect: Progress? = nil) async throws -> String {
        try await recover(reconnect: reconnect) {
            // Each attempt has a fresh process and thus a fresh Speech.framework
            // connection, even if a previous process cached an invalid XPC proxy.
            try await request(job, audio: audio)
        }
    }

    static func recover(reconnect: Progress? = nil, attempt: () async throws -> String) async throws -> String {
        var retries = 0
        while true {
            try Task.checkCancellation()
            do {
                let result = try await attempt()
                try Task.checkCancellation()
                return result
            } catch let error as SpeechFailure {
                try Task.checkCancellation()
                switch error {
                case .disconnected: guard retries < 2 else { throw error }
                // A failed status lookup can masquerade as a missing asset or
                // locale. Confirm once in a new process before advising a download.
                case .unavailable, .missing: guard retries == 0 else { throw error }
                default: throw error
                }
                retries += 1
                await reconnect?(retries)
                try await Task.sleep(nanoseconds: retries == 1 ? 250_000_000 : 750_000_000)
            }
        }
    }

    static func request(_ job: SpeechJob, audio: Data, executable: URL? = nil,
                        timeout: TimeInterval? = nil) async throws -> String {
        let worker = Process()
        worker.executableURL = executable ?? Bundle.main.executableURL?
            .deletingLastPathComponent().appendingPathComponent("VoiceENSpeech")
        let input = Pipe(), output = Pipe()
        worker.arguments = [job.rawValue]
        worker.standardInput = input
        worker.standardOutput = output
        worker.standardError = FileHandle.nullDevice
        // A worker may disappear while audio is being written. Do not let a
        // broken pipe terminate the menu bar app or affect other descriptors.
        let writer = input.fileHandleForWriting
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { throw SpeechFailure.helper }
        // Register before launch: a very short-lived child can exit between
        // EOF and waitUntilExit(), leaving a dispatch thread in a run loop.
        let exited = DispatchSemaphore(value: 0)
        worker.terminationHandler = { _ in exited.signal() }
        try Task.checkCancellation()
        do { try worker.run() } catch { throw SpeechFailure.helper }

        return try await withTaskCancellationHandler {
            let deadline = DispatchWorkItem { if worker.isRunning { worker.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + (timeout ?? job.timeout), execute: deadline)
            defer { deadline.cancel() }
            // The worker consumes stdin to EOF before replying. Blocking pipe
            // I/O must never run on the main actor or a cooperative Swift thread.
            let result = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    var writeFailed = false
                    do { try writer.write(contentsOf: audio) } catch { writeFailed = true }
                    try? writer.close()
                    let data = try? output.fileHandleForReading.readToEnd()
                    let response: Result<String, SpeechFailure>
                    if exited.wait(timeout: .now() + 2) == .timedOut {
                        if worker.isRunning { worker.terminate() }
                        response = .failure(.disconnected)
                    } else if worker.terminationReason != .exit || writeFailed {
                        response = .failure(.disconnected)
                    } else if worker.terminationStatus != 0 {
                        response = .failure(SpeechFailure(rawValue: worker.terminationStatus) ?? .disconnected)
                    } else if job != .recognize {
                        response = .success("")
                    } else if let data, let text = String(data: data, encoding: .utf8), !text.isEmpty {
                        response = .success(text)
                    } else {
                        response = .failure(.disconnected)
                    }
                    continuation.resume(returning: response)
                }
            }
            try Task.checkCancellation()
            return try result.get()
        } onCancel: {
            if worker.isRunning { worker.terminate() }
        }
    }
}
