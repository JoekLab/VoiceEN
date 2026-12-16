import Foundation
@main struct KeychainTests {
    static func main() throws {
        let id=UUID().uuidString.lowercased()
        let u=URL(string:"https://test-\(id).invalid/v1/chat/completions")!
        let other=URL(string:"https://test-\(id).invalid/other/chat/completions")!
        guard try !APIKeyStore.contains(for:u),try APIKeyStore.load(for:u)==nil else{exit(2)}
        let key="local-test-"+UUID().uuidString
        try APIKeyStore.store(key,for:u)
        defer {try? APIKeyStore.delete(for:u)}
        guard try APIKeyStore.contains(for:u),try APIKeyStore.load(for:u)==key,
              try !APIKeyStore.contains(for:other),try APIKeyStore.load(for:other)==nil else{exit(3)}
        try APIKeyStore.store(key+"-changed",for:u)
        guard try APIKeyStore.load(for:u)==key+"-changed" else{exit(4)}
        do {try APIKeyStore.store("invalid\nkey",for:u); exit(5)}catch{}
        try APIKeyStore.delete(for:u)
        guard try APIKeyStore.load(for:u)==nil else{exit(6)}
        print("PASS temporary keychain entry · create, metadata, read, isolation by endpoint, update, delete")
    }
}
