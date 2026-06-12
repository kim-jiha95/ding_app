import ComposableArchitecture

@Reducer
struct AppReducer {
    @ObservableState
    struct State: Equatable {
        var hasCompletedOnboarding = false
        var session: AuthSession?
        var profile: UserProfile?
        var isLaunching = true
        var isBootstrapping = false
        var globalMessage: String?
        var auth = AuthFeature.State()
        var onboarding = OnboardingFeature.State()
        var mainTab = MainTabFeature.State()
    }

    enum Action: Equatable {
        case auth(AuthFeature.Action)
        case onboarding(OnboardingFeature.Action)
        case mainTab(MainTabFeature.Action)
        case appLaunched
        case dismissGlobalMessage
        case sessionExpired
        case bootstrapLoaded(AuthSession, UserProfile)
        case bootstrapFailed(String)
    }

    @Dependency(\.sessionStorage) var sessionStorage
    @Dependency(\.appRepository) var appRepository
    @Dependency(\.healthKitClient) var healthKitClient

    var body: some ReducerOf<Self> {
        Scope(state: \.auth, action: \.auth) {
            AuthFeature()
        }
        Scope(state: \.onboarding, action: \.onboarding) {
            OnboardingFeature()
        }
        Scope(state: \.mainTab, action: \.mainTab) {
            MainTabFeature()
        }
        Reduce { state, action in
            switch action {
            case .appLaunched:
                state.hasCompletedOnboarding = sessionStorage.hasCompletedOnboarding()
                state.auth.keepLoggedIn = sessionStorage.shouldKeepLoggedIn()
                guard sessionStorage.shouldKeepLoggedIn() else {
                    state.isLaunching = false
                    sessionStorage.clearSession()
                    return .none
                }
                guard let saved = sessionStorage.loadSession() else {
                    state.isLaunching = false
                    return .none
                }
                state.session = saved
                state.isBootstrapping = true
                return .run { send in
                    _ = await healthKitClient.requestAuthorization()
                    do {
                        let (session, profile) = try await appRepository.bootstrap()
                        await send(.bootstrapLoaded(session, profile))
                    } catch {
                        await send(.bootstrapFailed(error.localizedDescription))
                    }
                }

            case let .bootstrapLoaded(session, profile):
                state.isLaunching = false
                state.isBootstrapping = false
                state.globalMessage = nil
                state.session = session
                state.profile = profile
                state.hasCompletedOnboarding = session.hasCompletedOnboarding || state.hasCompletedOnboarding
                state.onboarding.interest = session.preference
                state.onboarding.step = 0
                sessionStorage.setCompletedOnboarding(state.hasCompletedOnboarding)
                sessionStorage.saveSession(session)
                return .run { _ in
                    await PushNotificationManager.shared.uploadStoredTokenIfPossible()
                }

            case let .bootstrapFailed(message):
                state.isLaunching = false
                state.isBootstrapping = false
                state.globalMessage = nil
                state.session = nil
                state.profile = nil
                state.hasCompletedOnboarding = false
                state.auth.isSignup = false
                state.auth.errorMessage = message.isEmpty ? "세션을 불러오지 못했어요. 다시 로그인해주세요." : message
                sessionStorage.clearSession()
                sessionStorage.setCompletedOnboarding(false)
                return .none

            case let .auth(.delegate(.authenticated(session, profile, keepLoggedIn))):
                state.isLaunching = false
                state.isBootstrapping = false
                state.globalMessage = nil
                state.session = session
                state.profile = profile
                state.hasCompletedOnboarding = session.hasCompletedOnboarding
                state.onboarding.interest = session.preference
                state.onboarding.step = 0
                state.auth.errorMessage = nil
                state.auth.keepLoggedIn = keepLoggedIn
                sessionStorage.setShouldKeepLoggedIn(keepLoggedIn)
                sessionStorage.setCompletedOnboarding(session.hasCompletedOnboarding)
                sessionStorage.saveSession(session)
                return .run { _ in
                    await PushNotificationManager.shared.uploadStoredTokenIfPossible()
                }

            case .sessionExpired:
                state.isLaunching = false
                state.isBootstrapping = false
                state.session = nil
                state.profile = nil
                state.hasCompletedOnboarding = false
                state.onboarding.step = 0
                state.globalMessage = "로그인 세션이 만료되었어요"
                state.auth.isSignup = false
                state.auth.errorMessage = "다시 로그인해주세요."
                sessionStorage.clearSession()
                sessionStorage.setCompletedOnboarding(false)
                return .none

            case .mainTab(.delegate(.logout)):
                state.isLaunching = false
                state.isBootstrapping = false
                state.globalMessage = nil
                state.session = nil
                state.profile = nil
                state.hasCompletedOnboarding = false
                state.onboarding.step = 0
                state.auth.isSignup = false
                state.auth.errorMessage = nil
                sessionStorage.clearSession()
                sessionStorage.setCompletedOnboarding(false)
                return .none

            case .onboarding(.delegate(.finished(let preference))):
                state.hasCompletedOnboarding = true
                return .run { [session = state.session, profile = state.profile] send in
                    let updatedSession = try? await appRepository.updatePreference(preference)
                    sessionStorage.setCompletedOnboarding(true)
                    if var session = updatedSession ?? session {
                        session.hasCompletedOnboarding = true
                        session.preference = preference
                        sessionStorage.saveSession(session)
                        await send(.bootstrapLoaded(session, profile ?? UserProfile(id: session.userID, name: session.username, level: 1, bio: "", totalDistance: 0, longestRun: 0, averagePace: "--'--/km", currentStreak: 0)))
                    }
                }

            case .dismissGlobalMessage:
                state.globalMessage = nil
                return .none

            case .auth, .onboarding, .mainTab:
                return .none
            }
        }
    }
}
