import Foundation
import Security

/// Lê a chave da API do Keychain (serviço "note-taker-anthropic"), criada com:
///   security add-generic-password -a "$USER" -s note-taker-anthropic -w
/// Se não achar, usa a variável de ambiente ANTHROPIC_API_KEY.
enum Keychain {
    static let service = "note-taker-anthropic"

    static func anthropicKey() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: NSUserName(),
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data,
           let key = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !key.isEmpty {
            return key
        }
        if let env = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"], !env.isEmpty {
            return env
        }
        return nil
    }
}
