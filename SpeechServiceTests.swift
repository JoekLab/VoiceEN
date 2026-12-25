import Foundation
import Speech

// Test-only helpers are spawned from this executable. Production workers
// have no simulation commands, network access or dependency on the tests.
@main struct SpeechServiceTests {
    static func main() async throws {
        let args = CommandLine.arguments
        if args.count == 2, let job = SpeechJob(rawValue:args[1]) {
            switch job {
            case .recognize: exit(SpeechFailure.disconnected.rawValue) // early exit during write
            case .check: try await Task.sleep(nanoseconds:30_000_000_000)
            case .prepare: exit(SpeechFailure.install.rawValue)
            }
            return
        }
        let simulated = Bundle.main.executableURL!
        for code in [4097,4099] {
            let error = NSError(domain:NSCocoaErrorDomain,code:code)
            let wrapped = NSError(domain:"wrapper",code:1,userInfo:[NSUnderlyingErrorKey:error])
            precondition(SpeechFailure.classify(wrapped,during:.prepare) == .disconnected)
        }
        let timeout = NSError(domain:SFSpeechErrorDomain,code:SFSpeechError.Code.timeout.rawValue)
        precondition(SpeechFailure.classify(timeout,during:.recognize) == .disconnected)

        for first in [SpeechFailure.disconnected,.unavailable,.missing] {
            var calls = 0
            let value = try await SpeechService.recover {
                calls += 1
                if calls == 1 { throw first }
                return "reconnected"
            }
            precondition(value == "reconnected" && calls == 2)
        }
        for failure in [SpeechFailure.disconnected,.missing,.downloading,.install,.noSpeech,.audio,.helper] {
            var calls = 0
            do {
                _ = try await SpeechService.recover {
                    calls += 1
                    throw failure
                }
                fatalError("A failure must not produce text")
            } catch let error as SpeechFailure {
                precondition(error == failure)
                precondition(calls == (failure == .disconnected ? 3 : failure == .missing ? 2 : 1))
            }
        }
        let cancelled = Task {
            var attempts = 0
            do {
                _ = try await SpeechService.recover(reconnect:{ _ in withUnsafeCurrentTask { $0?.cancel() } }) {
                    attempts += 1
                    throw SpeechFailure.disconnected
                }
                fatalError("cancelled retry continued")
            } catch is CancellationError { precondition(attempts == 1) }
        }
        try await cancelled.value
        print("PASS: connection codes, fresh status checks, retry limits, permanent errors and cancellation")

        var probes = 0
        try await OnDevice.checkLanguages { probes += 1; return probes == 3 }
        precondition(probes == 3)
        probes = 0
        do {
            try await OnDevice.checkLanguages { probes += 1; return false }
            fatalError("unavailable language pair accepted")
        } catch is VoiceError { precondition(probes == 3) }
        let stopped = Task {
            var calls = 0
            do {
                try await OnDevice.checkLanguages {
                    calls += 1
                    withUnsafeCurrentTask { $0?.cancel() }
                    return false
                }
                fatalError("cancelled language check continued")
            } catch is CancellationError { precondition(calls == 1) }
        }
        try await stopped.value
        print("PASS: translation pack cold start, missing pair and cancelled check")

        let start = ContinuousClock.now
        do {
            _ = try await SpeechService.request(.check,audio:Data(),executable:simulated,timeout:0.25)
            fatalError("hanging worker returned success")
        } catch SpeechFailure.disconnected {}
        let active = Task { try await SpeechService.request(.check,audio:Data(),executable:simulated,timeout:10) }
        try await Task.sleep(nanoseconds:100_000_000)
        active.cancel()
        do { _ = try await active.value; fatalError("cancelled worker returned success") }
        catch is CancellationError {}
        precondition(start.duration(to:.now) < .seconds(5))
        for _ in 0..<8 {
            do {
                _ = try await SpeechService.request(.recognize,audio:Data(count:2_000_000),executable:simulated)
                fatalError("broken pipe returned success")
            } catch SpeechFailure.disconnected {}
        }
        print("PASS: unresponsive child, active cancellation and broken audio pipe")

        // Opt-in integration exercise with a synthetic audio file. First lose
        // the connection, then reuse exactly the same input with Apple's service.
        if args.count == 2 {
            let data = try OnDevice.speechData(OnDevice.audioFile(URL(fileURLWithPath:args[1])))
            var checks = 0, recordings = 0
            _ = try await SpeechService.recover {
                checks += 1
                if checks == 1 { throw SpeechFailure.missing }
                return try await SpeechService.request(.check,audio:Data())
            }
            let result = try await SpeechService.recover {
                recordings += 1
                return try await SpeechService.request(.recognize,audio:data,
                    executable:recordings == 1 ? simulated : nil)
            }
            precondition(checks == 2 && recordings == 2 && !result.isEmpty)
            print("PASS: false negative and lost worker recovered with one input:",result)
        }
    }
}
