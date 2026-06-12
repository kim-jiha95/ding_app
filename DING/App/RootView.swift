import SwiftUI
import ComposableArchitecture

struct RootView: View {
    let store: StoreOf<AppReducer>

    var body: some View {
        Group {
            if store.isLaunching || store.isBootstrapping {
                LaunchSplashView(isLoading: store.isBootstrapping)
            } else if store.session == nil {
                AuthView(store: store.scope(state: \.auth, action: \.auth))
            } else if store.hasCompletedOnboarding {
                MainTabView(store: store.scope(state: \.mainTab, action: \.mainTab))
            } else {
                OnboardingView(store: store.scope(state: \.onboarding, action: \.onboarding))
            }
        }
        .overlay {
            if let message = store.globalMessage {
                SessionExpiredPopup(message: message) {
                    store.send(.dismissGlobalMessage)
                }
            }
        }
        .task { store.send(.appLaunched) }
        .onReceive(NotificationCenter.default.publisher(for: .dingSessionExpired)) { _ in
            store.send(.sessionExpired)
        }
    }
}

private struct LaunchSplashView: View {
    let isLoading: Bool

    var body: some View {
        ZStack {
            LinearGradient(colors: [.black, Color(red: 0.12, green: 0.04, blue: 0.09)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 16) {
                Text("DING")
                    .font(.system(size: 44, weight: .heavy))
                    .foregroundStyle(DingTheme.primary)

                Text(isLoading ? "자동 로그인 중..." : "앱 준비 중...")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(DingTheme.subtext)

                ProgressView()
                    .tint(DingTheme.primary)
            }
        }
    }
}

private struct SessionExpiredPopup: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                Image(systemName: "lock.slash.fill")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(DingTheme.primary)

                Text(message)
                    .font(.headline)
                    .foregroundStyle(.white)

                Text("보안을 위해 다시 로그인해주세요.")
                    .font(.footnote)
                    .foregroundStyle(DingTheme.subtext)
                    .multilineTextAlignment(.center)

                Button("확인") {
                    onDismiss()
                }
                .buttonStyle(PrimaryCTAButtonStyle())
            }
            .padding(24)
            .frame(maxWidth: 300)
            .background(
                RoundedRectangle(cornerRadius: 24)
                    .fill(Color(red: 0.10, green: 0.06, blue: 0.09))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
            .padding(24)
        }
    }
}
