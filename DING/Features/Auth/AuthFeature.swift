import SwiftUI
import ComposableArchitecture

@Reducer
struct AuthFeature {
    @ObservableState
    struct State: Equatable {
        var isSignup = true
        var username = ""
        var email = ""
        var password = ""
        var isPasswordVisible = false
        var keepLoggedIn = true
        var isLoading = false
        var errorMessage: String?

        var screenTitle: String { isSignup ? "러너 계정을 만들어보세요" : "다시 오신 걸 환영해요" }
        var submitTitle: String { isLoading ? "불러오는 중..." : (isSignup ? "회원가입" : "로그인") }
        var switchTitle: String { isSignup ? "이미 계정이 있나요? 로그인" : "계정이 없나요? 회원가입" }
        var helperText: String {
            isSignup
            ? "닉네임, 이메일, 4자 이상 비밀번호를 입력해주세요"
            : "가입한 이메일과 비밀번호로 로그인하세요"
        }
        var normalizedUsername: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }
        var normalizedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        var canSubmit: Bool {
            guard !isLoading else { return false }
            guard Self.isValidEmail(normalizedEmail), password.count >= 4 else { return false }
            return !isSignup || !normalizedUsername.isEmpty
        }

        static func isValidEmail(_ email: String) -> Bool {
            let parts = email.split(separator: "@")
            guard parts.count == 2 else { return false }
            return parts[1].contains(".")
        }
    }

    enum Action: Equatable, BindableAction {
        case binding(BindingAction<State>)
        case toggleMode
        case submitTapped
        case passwordVisibilityTapped
        case authSucceeded(AuthSession, UserProfile)
        case authFailed(String)
        case delegate(Delegate)
    }

    enum Delegate: Equatable {
        case authenticated(AuthSession, UserProfile, Bool)
    }

    @Dependency(\.appRepository) var appRepository

    var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                state.errorMessage = nil
                return .none
            case .toggleMode:
                state.isSignup.toggle()
                state.username = ""
                state.password = ""
                state.isPasswordVisible = false
                state.errorMessage = nil
                return .none
            case .passwordVisibilityTapped:
                state.isPasswordVisible.toggle()
                return .none
            case .submitTapped:
                if state.isSignup && state.normalizedUsername.isEmpty {
                    state.errorMessage = "닉네임을 입력해주세요."
                    return .none
                }
                guard State.isValidEmail(state.normalizedEmail) else {
                    state.errorMessage = "올바른 이메일 주소를 입력해주세요."
                    return .none
                }
                guard state.password.count >= 4 else {
                    state.errorMessage = "비밀번호는 4자 이상이어야 해요."
                    return .none
                }

                state.isLoading = true
                state.errorMessage = nil
                return .run { [state] send in
                    do {
                        let result = try await (state.isSignup
                            ? appRepository.signup(state.normalizedEmail, state.password, state.normalizedUsername)
                            : appRepository.login(state.normalizedEmail, state.password))
                        await send(.authSucceeded(result.0, result.1))
                    } catch {
                        await send(.authFailed(error.localizedDescription))
                    }
                }
            case let .authSucceeded(session, profile):
                state.isLoading = false
                return .send(.delegate(.authenticated(session, profile, state.keepLoggedIn)))
            case let .authFailed(message):
                state.isLoading = false
                state.errorMessage = message
                return .none
            case .delegate:
                return .none
            }
        }
    }
}

struct AuthView: View {
    @Bindable var store: StoreOf<AuthFeature>
    @FocusState private var focusedField: Field?

    private enum Field {
        case username
        case email
        case password
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(colors: [.black, Color(red: 0.12, green: 0.04, blue: 0.09)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 20) {
                        Spacer(minLength: 40)

                        Text("DING")
                            .font(.system(size: 44, weight: .heavy))
                            .foregroundStyle(DingTheme.primary)

                        VStack(spacing: 10) {
                            modePicker
                            Text(store.screenTitle)
                                .font(.title2.bold())
                                .multilineTextAlignment(.center)
                            Text(store.helperText)
                                .font(.footnote)
                                .foregroundStyle(DingTheme.subtext)
                                .multilineTextAlignment(.center)
                        }

                        VStack(spacing: 14) {
                            if store.isSignup {
                                authField(title: "닉네임") {
                                    TextField("runner name", text: $store.username)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .focused($focusedField, equals: .username)
                                        .submitLabel(.next)
                                        .onSubmit { focusedField = .email }
                                }
                            }

                            authField(title: "이메일") {
                                TextField("you@example.com", text: $store.email)
                                    .textInputAutocapitalization(.never)
                                    .keyboardType(.emailAddress)
                                    .autocorrectionDisabled()
                                    .focused($focusedField, equals: .email)
                                    .submitLabel(.next)
                                    .onSubmit { focusedField = .password }
                            }

                            authField(title: "비밀번호") {
                                HStack {
                                    Group {
                                        if store.isPasswordVisible {
                                            TextField("4자 이상 입력", text: $store.password)
                                        } else {
                                            SecureField("4자 이상 입력", text: $store.password)
                                        }
                                    }
                                    .focused($focusedField, equals: .password)
                                    .submitLabel(.go)
                                    .onSubmit {
                                        if store.canSubmit {
                                            focusedField = nil
                                            store.send(.submitTapped)
                                        }
                                    }

                                    Button(store.isPasswordVisible ? "숨기기" : "보기") {
                                        store.send(.passwordVisibilityTapped)
                                    }
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(DingTheme.primary)
                                }
                            }
                        }

                        Toggle(isOn: $store.keepLoggedIn) {
                            Text("로그인 유지")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                        .toggleStyle(.switch)
                        .tint(DingTheme.primary)

                        if let error = store.errorMessage {
                            Text(error)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        Button(store.submitTitle) {
                            focusedField = nil
                            store.send(.submitTapped)
                        }
                        .buttonStyle(PrimaryCTAButtonStyle())
                        .disabled(!store.canSubmit)
                        .opacity(store.canSubmit ? 1 : 0.6)

                        Button(store.switchTitle) {
                            store.send(.toggleMode)
                            focusedField = store.isSignup ? .email : .username
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(DingTheme.subtext)

                        Spacer(minLength: 30)
                    }
                    .padding(24)
                }
            }
            .onAppear {
                focusedField = store.isSignup ? .username : .email
            }
            .onChange(of: store.isSignup) { _, isSignup in
                focusedField = isSignup ? .username : .email
            }
        }
    }

    private var modePicker: some View {
        HStack(spacing: 8) {
            modeButton(title: "회원가입", isSelected: store.isSignup) {
                if !store.isSignup { store.send(.toggleMode) }
            }
            modeButton(title: "로그인", isSelected: !store.isSignup) {
                if store.isSignup { store.send(.toggleMode) }
            }
        }
        .padding(6)
        .background(Color.white.opacity(0.08))
        .clipShape(Capsule())
    }

    private func modeButton(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.bold))
                .foregroundStyle(isSelected ? .black : .white.opacity(0.75))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(isSelected ? Color.white : .clear)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func authField<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white.opacity(0.8))
            content()
                .padding()
                .background(Color.white)
                .foregroundStyle(.black)
                .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }
}
