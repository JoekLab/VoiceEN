import Foundation
import Speech
import AVFoundation
import Translation
@main struct Verify {
    static func main() async throws {
        print("Translation:",await LanguageAvailability().status(from:OnDevice.zh,to:OnDevice.en))
        let t = try await OnDevice.transcriber()
        print("Speech:",await AssetInventory.status(forModules:[t]))
        try await OnDevice.check(install:true)
        let spoken = try await OnDevice.recognize(OnDevice.audioFile(URL(fileURLWithPath:CommandLine.arguments[1])))
        print("Chinese:",spoken)
        print("English:",try await OnDevice.translate(spoken))
    }
}
