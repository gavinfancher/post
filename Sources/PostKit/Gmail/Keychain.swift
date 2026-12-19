import Foundation
import Security

/// Secrets live in the login keychain, never in files or UserDefaults: your Google client secret, each
/// account's sign-in (refresh token), and the key the local cache is encrypted with.
///
/// post never makes macOS ask for your password. An item an app with a different signature saved (an
/// older or differently built post) can't be read without that prompt, so post treats it as missing:
/// the cache makes a new key, an account asks you to sign in again. Saving replaces the item outright,
/// so the new one belongs to this build and is read silently from then on.
public enum Keychain {
    /// Where post keeps its items now. Earlier builds used `legacyService`.
    public static let service = "com.gavinfancher.post.secrets"
    static let legacyService = "com.gavinfancher.post"
    /// Slots per key. An item another build of post saved (a different signature) can't be read, changed
    /// or deleted without a password prompt, so post leaves it and saves in the next free slot.
    static let slots = 4

    public enum KeychainError: LocalizedError {
        case status(OSStatus)
        public var errorDescription: String? {
            if case .status(let s) = self {
                return (SecCopyErrorMessageString(s, nil) as String?) ?? "Keychain error \(s)"
            }
            return nil
        }
    }

    /// Turns keychain prompts off for this process, once. Without this, touching an item an older build
    /// saved makes macOS ask for your login password (kSecUseAuthenticationUISkip doesn't stop that
    /// prompt). Looked up at run time because the call is deprecated, though still the only switch.
    private static let promptsOff: Void = {
        typealias Fn = @convention(c) (DarwinBoolean) -> OSStatus
        if let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SecKeychainSetUserInteractionAllowed") { // RTLD_DEFAULT
            _ = unsafeBitCast(sym, to: Fn.self)(false)
        }
    }()

    private static func query(_ account: String, service: String = service) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func slot(_ key: String, _ i: Int) -> String { i == 0 ? key : "\(key)~\(i)" }

    private static func read(_ q: [String: Any]) -> Data? {
        var q = q
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    public static func set(_ data: Data, for key: String) throws {
        _ = promptsOff
        // Clear the ones this build can (it can always delete its own), then add in the first free slot.
        for i in 0..<slots { SecItemDelete(query(slot(key, i)) as CFDictionary) }
        var last: OSStatus = errSecSuccess
        for i in 0..<slots {
            var add = query(slot(key, i))
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            add[kSecAttrLabel as String] = "post: \(key)"
            last = SecItemAdd(add as CFDictionary, nil)
            if last == errSecSuccess { return }
            if last != errSecDuplicateItem { break } // a stuck item from another build: try the next slot
        }
        throw KeychainError.status(last)
    }

    public static func get(_ key: String) -> Data? {
        _ = promptsOff
        for i in 0..<slots { if let d = read(query(slot(key, i))) { return d } }
        // Saved by an earlier build under the old name, and readable by this one: move it over.
        if let d = read(query(key, service: legacyService)) {
            if (try? set(d, for: key)) != nil { SecItemDelete(query(key, service: legacyService) as CFDictionary) }
            return d
        }
        return nil
    }

    /// Whether an item is stored under `key` at all, readable or not (attributes need no permission).
    public static func exists(_ key: String) -> Bool {
        _ = promptsOff
        let qs = (0..<slots).map { query(slot(key, $0)) } + [query(key, service: legacyService)]
        return qs.contains { q in
            var q = q
            q[kSecReturnAttributes as String] = true
            var out: CFTypeRef?
            return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess
        }
    }

    public static func delete(_ key: String) {
        _ = promptsOff
        for i in 0..<slots { SecItemDelete(query(slot(key, i)) as CFDictionary) }
        SecItemDelete(query(key, service: legacyService) as CFDictionary)
    }

    /// Kept for the launch-time call; `get` now moves readable old items over by itself.
    public static func adopt(_ keys: [String]) { for k in keys { _ = get(k) } }

    public static func setCodable<T: Encodable>(_ value: T, for key: String) throws {
        try set(JSONEncoder().encode(value), for: key)
    }

    public static func getCodable<T: Decodable>(_ type: T.Type, for key: String) -> T? {
        get(key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
