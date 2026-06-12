import SwiftUI
import ComposableArchitecture
import SwiftData
import UIKit
import UserNotifications

final class PushNotificationManager: NSObject {
    static let shared = PushNotificationManager()

    private let tokenKey = "ding.push.deviceToken"
    private var isConfigured = false

    var deviceToken: String? {
        UserDefaults.standard.string(forKey: tokenKey)
    }

    func configure() {
        guard !isConfigured else { return }
        isConfigured = true
        UNUserNotificationCenter.current().delegate = self
    }

    func requestAuthorizationAndRegister() async {
        configure()

        do {
            let center = UNUserNotificationCenter.current()
            let granted = try await center.requestAuthorization(options: [.alert, .badge, .sound])
            let settings = await center.notificationSettings()
            print("[Push] authorization granted=\(granted) status=\(settings.authorizationStatus.rawValue)")
            guard granted else {
                print("[Push] notification permission denied")
                return
            }
            await MainActor.run {
                UIApplication.shared.registerForRemoteNotifications()
            }
        } catch {
            print("[Push] authorization failed: \(error.localizedDescription)")
        }
    }

    func didRegisterForRemoteNotifications(deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02.2hhx", $0) }.joined()
        UserDefaults.standard.set(token, forKey: tokenKey)
        print("[Push] APNs device token: \(token)")
        Task {
            await uploadDeviceTokenIfPossible(token)
        }
    }

    func didFailToRegisterForRemoteNotifications(error: Error) {
        print("[Push] APNs registration failed: \(error.localizedDescription)")
    }

    func uploadStoredTokenIfPossible() async {
        guard let token = deviceToken else { return }
        await uploadDeviceTokenIfPossible(token)
    }

    private func uploadDeviceTokenIfPossible(_ token: String) async {
        guard SessionStorage.liveValue.loadSession() != nil else {
            print("[Push] skip token upload: no session")
            return
        }

        struct BodyToken: Encodable {
            let token: String
            let platform: String
            let environment: String
        }

        struct BodyDeviceToken: Encodable {
            let deviceToken: String
            let platform: String
            let environment: String
        }

        let environment: String = {
#if DEBUG
            return "sandbox"
#else
            return "production"
#endif
        }()

        do {
            print("[Push] uploading device token with key=token")
            let _: EmptyResponse = try await Network.performAuthorized(
                url: Endpoints.Profile.deviceTokens,
                method: "POST",
                body: BodyToken(token: token, platform: "ios", environment: environment),
                sessionStorage: .liveValue
            )
            print("[Push] token upload success key=token")
        } catch let error as Network.RequestError where [400, 404, 422].contains(error.statusCode ?? -1) {
            print("[Push] token upload retry key=deviceToken after status=\(error.statusCode ?? -1) message=\(error.message)")
            do {
                let _: EmptyResponse = try await Network.performAuthorized(
                    url: Endpoints.Profile.deviceTokens,
                    method: "POST",
                    body: BodyDeviceToken(deviceToken: token, platform: "ios", environment: environment),
                    sessionStorage: .liveValue
                )
                print("[Push] token upload success key=deviceToken")
            } catch {
                print("[Push] token upload failed after fallback: \(error.localizedDescription)")
            }
        } catch {
            print("[Push] token upload failed: \(error.localizedDescription)")
        }
    }
}

extension PushNotificationManager: UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .badge, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        print("[Push] notification tapped: \(userInfo)")
        // TODO: payload type에 따라 매칭/DING/채팅 화면 라우팅
    }
}

final class PushAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil
    ) -> Bool {
        PushNotificationManager.shared.configure()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushNotificationManager.shared.didRegisterForRemoteNotifications(deviceToken: deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushNotificationManager.shared.didFailToRegisterForRemoteNotifications(error: error)
    }
}

@main
struct DINGApp: App {
    @UIApplicationDelegateAdaptor(PushAppDelegate.self) var appDelegate

    let store = Store(initialState: AppReducer.State()) {
        AppReducer()
            ._printChanges()
    }

    var body: some Scene {
        WindowGroup {
            if let modelContainer = SwiftDataStack.shared.modelContainer() {
                RootView(store: store)
                    .modelContainer(modelContainer)
                    .task {
                        await PushNotificationManager.shared.requestAuthorizationAndRegister()
                    }
            } else {
                RootView(store: store)
                    .task {
                        await PushNotificationManager.shared.requestAuthorizationAndRegister()
                    }
            }
        }
    }
}
