import SwiftUI
import ComposableArchitecture

@Reducer
struct MainTabFeature {
    @ObservableState
    struct State: Equatable {
        var selectedTab: MainTab = .home
        var home = HomeFeature.State()
        var activity = ActivityFeature.State()
        var profile = ProfileFeature.State()
    }

    enum Action: Equatable {
        case selectTab(MainTab)
        case home(HomeFeature.Action)
        case activity(ActivityFeature.Action)
        case profile(ProfileFeature.Action)
        case delegate(Delegate)
    }

    enum Delegate: Equatable {
        case logout
    }

    var body: some ReducerOf<Self> {
        Scope(state: \.home, action: \.home) { HomeFeature() }
        Scope(state: \.activity, action: \.activity) { ActivityFeature() }
        Scope(state: \.profile, action: \.profile) { ProfileFeature() }
        Reduce { state, action in
            switch action {
            case .selectTab(let tab):
                state.selectedTab = tab
                return .none
            case .home(.delegate(.showActivity)):
                state.selectedTab = .activity
                return .none
            case .profile(.delegate(.logout)):
                return .send(.delegate(.logout))
            case .home, .activity, .profile, .delegate:
                return .none
            }
        }
    }
}

struct MainTabView: View {
    let store: StoreOf<MainTabFeature>

    var body: some View {
        TabView(selection: Binding(get: { store.selectedTab }, set: { store.send(.selectTab($0)) })) {
            HomeView(store: store.scope(state: \.home, action: \.home))
                .tabItem { Label("Home", systemImage: "house") }
                .tag(MainTab.home)

            ActivityView(store: store.scope(state: \.activity, action: \.activity))
                .tabItem { Label("Activity", systemImage: "chart.bar") }
                .tag(MainTab.activity)

            ProfileView(store: store.scope(state: \.profile, action: \.profile))
                .tabItem { Label("Profile", systemImage: "person") }
                .tag(MainTab.profile)
        }
        .tint(DingTheme.primary)
    }
}
