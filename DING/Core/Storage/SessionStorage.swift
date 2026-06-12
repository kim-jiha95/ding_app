import Foundation
import ComposableArchitecture
import Security

struct SessionStorage {
    var hasCompletedOnboarding: @Sendable () -> Bool
    var setCompletedOnboarding: @Sendable (Bool) -> Void
    var shouldKeepLoggedIn: @Sendable () -> Bool
    var setShouldKeepLoggedIn: @Sendable (Bool) -> Void
    var loadSession: @Sendable () -> AuthSession?
    var saveSession: @Sendable (AuthSession) -> Void
    var clearSession: @Sendable () -> Void
    var loadActiveRun: @Sendable () -> LiveRunMetrics?
    var saveActiveRun: @Sendable (LiveRunMetrics) -> Void
    var clearActiveRun: @Sendable () -> Void
}

extension SessionStorage: DependencyKey {
    static let liveValue = SessionStorage(
        hasCompletedOnboarding: {
            UserDefaults.standard.bool(forKey: SessionStorageKeys.hasCompletedOnboarding)
        },
        setCompletedOnboarding: { value in
            UserDefaults.standard.set(value, forKey: SessionStorageKeys.hasCompletedOnboarding)
        },
        shouldKeepLoggedIn: {
            UserDefaults.standard.object(forKey: SessionStorageKeys.keepLoggedIn) as? Bool ?? true
        },
        setShouldKeepLoggedIn: { value in
            UserDefaults.standard.set(value, forKey: SessionStorageKeys.keepLoggedIn)
        },
        loadSession: {
            guard let data = KeychainManager.shared.read(service: SessionStorageKeys.sessionService, account: SessionStorageKeys.currentAccount) else { return nil }
            return try? JSONDecoder().decode(AuthSession.self, from: data)
        },
        saveSession: { session in
            guard let data = try? JSONEncoder().encode(session) else { return }
            KeychainManager.shared.save(service: SessionStorageKeys.sessionService, account: SessionStorageKeys.currentAccount, data: data)
        },
        clearSession: {
            KeychainManager.shared.delete(service: SessionStorageKeys.sessionService, account: SessionStorageKeys.currentAccount)
        },
        loadActiveRun: {
            guard let data = UserDefaults.standard.data(forKey: SessionStorageKeys.activeRun) else { return nil }
            return try? JSONDecoder().decode(LiveRunMetrics.self, from: data)
        },
        saveActiveRun: { metrics in
            guard let data = try? JSONEncoder().encode(metrics) else { return }
            UserDefaults.standard.set(data, forKey: SessionStorageKeys.activeRun)
        },
        clearActiveRun: {
            UserDefaults.standard.removeObject(forKey: SessionStorageKeys.activeRun)
        }
    )
}

private enum SessionStorageKeys {
    static let hasCompletedOnboarding = "ding.hasCompletedOnboarding"
    static let keepLoggedIn = "ding.keepLoggedIn"
    static let activeRun = "ding.activeRun"
    static let sessionService = "ding.session"
    static let currentAccount = "current"
}

extension DependencyValues {
    var sessionStorage: SessionStorage {
        get { self[SessionStorage.self] }
        set { self[SessionStorage.self] = newValue }
    }
}

final class KeychainManager {
    static let shared = KeychainManager()

    private init() {}

    func save(service: String, account: String, data: Data) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data
        ]
        SecItemDelete(query as CFDictionary)
        SecItemAdd(query as CFDictionary, nil)
    }

    func read(service: String, account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess else { return nil }
        return item as? Data
    }

    func delete(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
