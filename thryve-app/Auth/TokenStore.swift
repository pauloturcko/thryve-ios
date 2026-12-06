import Foundation
import Security

/// Guarda a sessão no Keychain: o token de acesso (vence em 1h) e o refresh token (vale 90 dias),
/// que renova o de acesso sem pedir a senha.
struct TokenStore: Sendable {
    private static let service = "com.pauloturcko.thryve-app"
    private static let accessAccount = "access-token"
    private static let refreshAccount = "refresh-token"

    func read() -> String? {
        Self.read(account: Self.accessAccount)
    }

    func readRefresh() -> String? {
        Self.read(account: Self.refreshAccount)
    }

    func save(_ token: String, refreshToken: String?) {
        Self.write(token, account: Self.accessAccount)
        if let refreshToken {
            Self.write(refreshToken, account: Self.refreshAccount)
        }
    }

    func delete() {
        Self.delete(account: Self.accessAccount)
        Self.delete(account: Self.refreshAccount)
    }

    private static func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private static func read(account: String) -> String? {
        var query = query(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func write(_ value: String, account: String) {
        delete(account: account)
        var query = query(account: account)
        query[kSecValueData as String] = Data(value.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func delete(account: String) {
        SecItemDelete(query(account: account) as CFDictionary)
    }
}
