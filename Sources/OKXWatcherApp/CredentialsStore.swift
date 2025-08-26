import Foundation
import Security

struct OKXCredentials: Equatable {
    let apiKey: String
    let secretKey: String
    let passphrase: String
}

enum CredentialsStoreError: Error, LocalizedError {
    case notFound
    case encodingFailed
    case decodingFailed
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .notFound: return "未找到凭证"
        case .encodingFailed: return "凭证编码失败"
        case .decodingFailed: return "凭证解码失败"
        case .keychain(let status): return "Keychain错误: \(status)"
        }
    }
}

final class CredentialsStore {
    static let shared = CredentialsStore()
    private init() {}

    private let service = "com.okxwatcher.credentials"
    private let account = "default"

    func load() throws -> OKXCredentials {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status != errSecItemNotFound else { throw CredentialsStoreError.notFound }
        guard status == errSecSuccess else { throw CredentialsStoreError.keychain(status) }
        guard let data = item as? Data else { throw CredentialsStoreError.decodingFailed }
        do {
            let obj = try JSONDecoder().decode(OKXCredentials.self, from: data)
            return obj
        } catch { throw CredentialsStoreError.decodingFailed }
    }

    func save(_ credentials: OKXCredentials) throws {
        let data: Data
        do { data = try JSONEncoder().encode(credentials) } catch {
            throw CredentialsStoreError.encodingFailed
        }

        // Try update first
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return }
        if status == errSecItemNotFound {
            query[kSecValueData as String] = data
            let addStatus = SecItemAdd(query as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw CredentialsStoreError.keychain(addStatus)
            }
        } else {
            throw CredentialsStoreError.keychain(status)
        }
    }

    func delete() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialsStoreError.keychain(status)
        }
    }
}

// Codable conformance
extension OKXCredentials: Codable {}
