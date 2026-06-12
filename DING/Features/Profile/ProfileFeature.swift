import SwiftUI
import ComposableArchitecture

@Reducer
struct ProfileFeature {
    @ObservableState
    struct State: Equatable {
        var profile = UserProfile(id: UUID(), name: "", level: 0, bio: "", totalDistance: 0, longestRun: 0, averagePace: "", currentStreak: 0)
        var editingName = ""
        var editingBio = ""
        var isSaving = false
        var errorMessage: String?

        var trimmedName: String { editingName.trimmingCharacters(in: .whitespacesAndNewlines) }
        var trimmedBio: String { editingBio.trimmingCharacters(in: .whitespacesAndNewlines) }
        var hasChanges: Bool { trimmedName != profile.name || trimmedBio != profile.bio }
        var canSave: Bool { !isSaving && !trimmedName.isEmpty && hasChanges }
    }

    enum Action: Equatable, BindableAction {
        case binding(BindingAction<State>)
        case task
        case loaded(UserProfile)
        case loadFailed(String)
        case saveTapped
        case saveResponse(UserProfile)
        case saveFailed(String)
        case logoutTapped
        case delegate(Delegate)
    }

    enum Delegate: Equatable {
        case logout
    }

    @Dependency(\.appRepository) var appRepository

    var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                state.errorMessage = nil
                return .none
            case .task:
                state.errorMessage = nil
                return .run { send in
                    do {
                        await send(.loaded(try await appRepository.profile()))
                    } catch {
                        await send(.loadFailed(error.localizedDescription))
                    }
                }
            case .loaded(let profile):
                state.profile = profile
                state.editingName = profile.name
                state.editingBio = profile.bio
                state.errorMessage = nil
                return .none
            case .loadFailed(let message):
                state.errorMessage = message.isEmpty ? "프로필을 불러오지 못했어요." : message
                return .none
            case .saveTapped:
                guard state.canSave else {
                    if state.trimmedName.isEmpty {
                        state.errorMessage = "이름을 입력해주세요."
                    }
                    return .none
                }
                state.isSaving = true
                state.errorMessage = nil
                return .run { [name = state.trimmedName, bio = state.trimmedBio] send in
                    do {
                        let profile = try await appRepository.updateProfile(name, bio)
                        await send(.saveResponse(profile))
                    } catch {
                        await send(.saveFailed(error.localizedDescription))
                    }
                }
            case .saveResponse(let profile):
                state.isSaving = false
                state.profile = profile
                state.editingName = profile.name
                state.editingBio = profile.bio
                state.errorMessage = nil
                return .none
            case .saveFailed(let message):
                state.isSaving = false
                state.errorMessage = message.isEmpty ? "프로필 저장에 실패했어요. 다시 시도해주세요." : message
                return .none
            case .logoutTapped:
                return .send(.delegate(.logout))
            case .delegate:
                return .none
            }
        }
    }
}

struct ProfileView: View {
    @Bindable var store: StoreOf<ProfileFeature>
    private let rows = ["Account", "DING Preferences", "Discover Settings", "Notifications", "Privacy & Safety", "Help Center", "About DING"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        Circle().fill(Color.gray.opacity(0.3)).frame(width: 68, height: 68)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(store.profile.name)
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(DingTheme.text)
                            Text("Level \(store.profile.level)").foregroundStyle(DingTheme.subtext)
                            Text(store.profile.bio)
                                .font(.footnote)
                                .foregroundStyle(DingTheme.subtext)
                        }
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                        profileStat(String(format: "%.0f km", store.profile.totalDistance), "Total Distance")
                        profileStat(String(format: "%.1f km", store.profile.longestRun), "Longest Run")
                        profileStat(store.profile.averagePace, "Avg Pace")
                        profileStat("\(store.profile.currentStreak) days", "Current Streak")
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Edit Profile")
                            .font(.title3.bold())
                            .foregroundStyle(DingTheme.text)
                        TextField("Name", text: $store.editingName)
                            .foregroundStyle(DingTheme.text)
                            .padding()
                            .background(DingTheme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        TextField("Bio", text: $store.editingBio)
                            .foregroundStyle(DingTheme.text)
                            .padding()
                            .background(DingTheme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        if let errorMessage = store.errorMessage {
                            Text(errorMessage)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.red)
                        }
                        Button(store.isSaving ? "Saving..." : "Save Profile") { store.send(.saveTapped) }
                            .buttonStyle(PrimaryCTAButtonStyle())
                            .disabled(!store.canSave)
                            .opacity(store.canSave ? 1 : 0.6)
                    }

                    NavigationLink {
                        DingPlusView()
                    } label: {
                        HStack {
                            Text("DING Plus").fontWeight(.bold)
                            Spacer()
                            Text("Unlock more").font(.footnote.weight(.semibold))
                            Image(systemName: "chevron.right")
                        }
                        .foregroundStyle(.white)
                        .padding()
                        .background(LinearGradient(colors: [DingTheme.dark, DingTheme.primary], startPoint: .leading, endPoint: .trailing))
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                    }

                    VStack(spacing: 12) {
                        ForEach(rows, id: \.self) { row in
                            HStack {
                                Text(row)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(DingTheme.text)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(DingTheme.subtext)
                            }
                            .padding()
                            .background(DingTheme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                        }
                    }

                    Button("Log Out") { store.send(.logoutTapped) }
                        .buttonStyle(DarkCTAButtonStyle())
                }
                .padding(24)
            }
            .task { store.send(.task) }
        }
    }

    private func profileStat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 8) {
            Text(value)
                .font(.headline)
                .foregroundStyle(DingTheme.text)
            Text(label).font(.footnote).foregroundStyle(DingTheme.subtext)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
        .background(DingTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }
}

struct DingPlusView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text("DING PLUS").font(.system(size: 34, weight: .heavy)).foregroundStyle(DingTheme.primary)
                Text("Unlock more meaningful connections").foregroundStyle(DingTheme.subtext)
                feature("Unlimited DINGs", "Send more DINGs after every run")
                feature("See who liked you", "Preview runners before you match")
                feature("Profile Boost", "Get discovered more often")
                feature("Super DING", "1 premium DING every week")
                VStack(spacing: 12) {
                    planCard("$6.99 / month", "Most Popular")
                    planCard("$49.99 / year", "Save 40%")
                }
                Button("Subscribe") {}.buttonStyle(PrimaryCTAButtonStyle())
            }
            .padding(24)
        }
        .navigationTitle("DING Plus")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func feature(_ title: String, _ subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "sparkles").foregroundStyle(DingTheme.primary)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.bold)
                Text(subtitle).font(.footnote).foregroundStyle(DingTheme.subtext)
            }
            Spacer()
        }
        .padding().background(DingTheme.card).clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func planCard(_ title: String, _ badge: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.bold)
                Text(badge).font(.footnote).foregroundStyle(DingTheme.subtext)
            }
            Spacer()
        }
        .padding().background(DingTheme.card).clipShape(RoundedRectangle(cornerRadius: 18))
    }
}
