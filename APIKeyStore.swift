import Foundation
import CryptoKit
import Security
import LocalAuthentication

/// 只在用户的本机钥匙串中保存通用密码。无网络、剪贴板、日志或明文文件回退。
/// 调用方须先校验最终请求 URL，并在保存和取用时传入同一个完整地址。
enum APIKeyStore {
    private static let service = "local.qk.SpeakMandarinToEnglish.AI.provider"

    private enum Failure: LocalizedError {
        case invalidKey, invalidData, noKeychain
        case keychain(OSStatus)

        // 不展示系统返回的对象、地址或密钥内容。
        var errorDescription: String? {
            switch self {
            case .invalidKey:
                return "请输入有效的 API 密钥，不能包含换行或控制字符。"
            case .invalidData:
                return "无法读取已保存的 API 密钥，请重新保存。"
            case .noKeychain:
                return "无法打开登录钥匙串，请检查钥匙串是否可用。"
            case .keychain(let status):
                switch status {
                case errSecUserCanceled:
                    return "已取消钥匙串授权。"
                case errSecAuthFailed, errSecInteractionNotAllowed:
                    return "无法访问密钥，请解锁登录钥匙串并允许此应用访问。"
                default:
                    return "钥匙串操作失败（系统错误码 \(status)）。"
                }
            }
        }
    }

    /// 原生、非沙盒、临时签名的 macOS 应用使用文件型登录钥匙串和系统默认 ACL。
    /// 不需要团队或访问组。限定同一钥匙串，防止更新或删除其他钥匙串中的同名数据。
    private static func loginKeychain() throws -> SecKeychain {
        // 默认钥匙串可被用户改为其他文件，明确限定登录钥匙串，缺失时不另建。
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Keychains/login.keychain-db").path
        guard FileManager.default.fileExists(atPath: path) else { throw Failure.noKeychain }
        var keychain: SecKeychain?
        let status = path.withCString { SecKeychainOpen($0, &keychain) }
        guard status == errSecSuccess, let keychain = keychain else { throw Failure.noKeychain }
        return keychain
    }

    private static func query(for endpoint: URL, in keychain: SecKeychain) -> [String: Any] {
        // 完整地址包含路径和查询参数，只写入散列，不在物品名称中公开地址。
        let digest = SHA256.hash(data: Data(endpoint.absoluteString.utf8))
        let account = digest.map { String(format: "%02x", $0) }.joined()
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: false,
            kSecAttrSynchronizable as String: false,
            kSecMatchSearchList as String: [keychain]
        ]
    }

    /// 状态检查只匹配元数据，不要求返回密码，也不允许弹出认证界面。
    static func contains(for endpoint: URL) throws -> Bool {
        var fields = query(for: endpoint, in: try loginKeychain())
        let context = LAContext()
        context.interactionNotAllowed = true
        fields[kSecUseAuthenticationContext as String] = context
        fields[kSecMatchLimit as String] = kSecMatchLimitOne
        fields[kSecReturnAttributes as String] = true
        var metadata: CFTypeRef?
        let status = SecItemCopyMatching(fields as CFDictionary, &metadata)
        switch status {
        case errSecSuccess: return true
        case errSecItemNotFound: return false
        default: throw Failure.keychain(status)
        }
    }

    /// 只有实际使用密钥时才请求密码数据。权限错误不能当作没有保存过密钥。
    static func load(for endpoint: URL) throws -> String? {
        var fields = query(for: endpoint, in: try loginKeychain())
        fields[kSecMatchLimit as String] = kSecMatchLimitOne
        fields[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(fields as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        guard let bytes = result as? Data, let key = String(data: bytes, encoding: .utf8),
              isValid(key) else { throw Failure.invalidData }
        return key
    }

    private static func isValid(_ key: String) -> Bool {
        !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            key.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil
    }

    /// 先新增，重复时只原地更新密码。失败时不删除原密钥或重建其访问权限。
    static func store(_ key: String, for endpoint: URL) throws {
        guard isValid(key) else { throw Failure.invalidKey }
        let keychain = try loginKeychain()
        let match = query(for: endpoint, in: keychain)
        var fields = match
        fields.removeValue(forKey: kSecMatchSearchList as String)
        fields[kSecUseKeychain as String] = keychain
        let bytes = Data(key.utf8)
        fields[kSecValueData as String] = bytes
        var status = SecItemAdd(fields as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let changes: [String: Any] = [kSecValueData as String: bytes]
            status = SecItemUpdate(match as CFDictionary, changes as CFDictionary)
        }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
    }

    /// 删除仅针对该服务和该地址。重复删除已不存在的密钥也算完成。
    static func delete(for endpoint: URL) throws {
        let fields = query(for: endpoint, in: try loginKeychain())
        let status = SecItemDelete(fields as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure.keychain(status)
        }
    }
}
