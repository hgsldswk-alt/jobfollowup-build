import Foundation
import Security

enum TrialAnchor {
    static func existingFirstOpen() -> Date? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "TrialKeychainAccessGroup") as? String,
              !group.isEmpty else { return nil }
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Launch.appID + ".trial",
            kSecAttrAccount as String: "first-open",
            kSecAttrAccessGroup as String: group
        ]
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data,
           let timestamp = Double(String(decoding: data, as: UTF8.self)), timestamp.isFinite,
           timestamp > 0 {
            return Date(timeIntervalSince1970: timestamp)
        }
        return nil
    }
}
