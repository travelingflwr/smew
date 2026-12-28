import Foundation
import Security
import SmewCore

/// The Mac's key, in this device's keychain: not in backups, and not on other devices.
enum Kept {
    private static var which: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.travelingflwr.smew.mac", kSecAttrAccount: "mac"] }
    /// The last page the Mac told, for when it can't be reached.
    static let last = URL.applicationSupportDirectory.appending(path: "last")

    static func mac() -> Mac? {
        var found: CFTypeRef?
        guard SecItemCopyMatching(which.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(Mac.self, from: data)
    }
    static func keep(_ mac: Mac) -> Bool {
        forget()
        guard let data = try? JSONEncoder().encode(mac) else { return false }
        return SecItemAdd(which.merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
    static func forget() {
        SecItemDelete(which as CFDictionary)
        MacHelper.forget(last)
    }
}
