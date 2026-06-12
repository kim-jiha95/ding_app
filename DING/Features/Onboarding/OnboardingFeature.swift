import SwiftUI
import ComposableArchitecture
import CoreLocation

@Reducer
struct OnboardingFeature {
    @ObservableState
    struct State: Equatable {
        var step = 0
        var interest: GenderPreference = .women
        var locationStatus: CLAuthorizationStatus = .notDetermined
    }

    enum Action: Equatable {
        case continueTapped
        case interestSelected(GenderPreference)
        case locationStatusChanged(CLAuthorizationStatus)
        case delegate(Delegate)
    }

    enum Delegate: Equatable {
        case finished(GenderPreference)
    }

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .continueTapped:
                if state.step < 2 {
                    state.step += 1
                    return .none
                }
                switch state.locationStatus {
                case .authorizedAlways, .authorizedWhenInUse, .denied, .restricted:
                    return .send(.delegate(.finished(state.interest)))
                case .notDetermined:
                    return .none
                @unknown default:
                    return .none
                }

            case .interestSelected(let value):
                state.interest = value
                return .none

            case .locationStatusChanged(let status):
                state.locationStatus = status
                return .none

            case .delegate:
                return .none
            }
        }
    }
}

struct OnboardingView: View {
    let store: StoreOf<OnboardingFeature>
    @StateObject private var permissionManager = OnboardingLocationPermissionManager()

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Spacer()
                switch store.step {
                case 0:
                    VStack(spacing: 18) {
                        Text("DING")
                            .font(.system(size: 42, weight: .heavy))
                            .foregroundStyle(DingTheme.primary)
                        Text("Run. Connect.\nBeyond the finish line.")
                            .font(.system(size: 26, weight: .bold))
                            .multilineTextAlignment(.center)
                        Text("러닝이 메인이고, 호감 표현은 오직 러닝이 끝난 뒤에만 가능합니다.")
                            .font(.footnote)
                            .foregroundStyle(DingTheme.subtext)
                            .multilineTextAlignment(.center)
                        HStack(spacing: 20) {
                            Image(systemName: "figure.run")
                            Image(systemName: "heart.circle.fill")
                            Image(systemName: "figure.run.circle")
                        }
                        .font(.system(size: 42))
                        .foregroundStyle(DingTheme.primary)
                    }
                case 1:
                    Text("Who are you interested in?")
                        .font(.system(size: 28, weight: .bold))
                    VStack(spacing: 12) {
                        ForEach(GenderPreference.allCases, id: \.self) { option in
                            Button {
                                store.send(.interestSelected(option))
                            } label: {
                                HStack {
                                    Text(option.rawValue).fontWeight(.semibold)
                                    Spacer()
                                    if store.interest == option {
                                        Image(systemName: "checkmark.circle.fill")
                                    }
                                }
                                .foregroundStyle(store.interest == option ? DingTheme.primary : DingTheme.text)
                                .padding()
                                .frame(maxWidth: .infinity)
                                .background(store.interest == option ? DingTheme.primary.opacity(0.08) : DingTheme.card)
                                .overlay(RoundedRectangle(cornerRadius: 16).stroke(store.interest == option ? DingTheme.primary : DingTheme.line, lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                            }
                        }
                    }
                default:
                    Text(locationTitle)
                        .font(.system(size: 28, weight: .bold))
                    Text(locationDescription)
                        .foregroundStyle(DingTheme.subtext)
                        .multilineTextAlignment(.center)
                    ZStack {
                        RoundedRectangle(cornerRadius: 24)
                            .fill(Color.gray.opacity(0.08))
                            .frame(height: 320)
                        Circle().fill(DingTheme.primary.opacity(0.22)).frame(width: 120, height: 120)
                        Circle().fill(DingTheme.primary).frame(width: 22, height: 22)
                    }
                }
                Spacer()
                Button(continueTitle) {
                    if store.step == 2, store.locationStatus == .notDetermined {
                        permissionManager.requestPermission()
                    } else {
                        store.send(.continueTapped)
                    }
                }
                .buttonStyle(PrimaryCTAButtonStyle())
            }
            .padding(24)
            .onAppear {
                permissionManager.refreshAuthorizationStatus()
                store.send(.locationStatusChanged(permissionManager.authorizationStatus))
            }
            .onReceive(permissionManager.$authorizationStatus) { status in
                store.send(.locationStatusChanged(status))
            }
        }
    }

    private var continueTitle: String {
        switch store.step {
        case 0: return "Get Started"
        case 1: return "Continue"
        default:
            switch store.locationStatus {
            case .authorizedAlways, .authorizedWhenInUse:
                return "Finish"
            case .denied, .restricted:
                return "Continue"
            case .notDetermined:
                return "Allow Location"
            @unknown default:
                return "Continue"
            }
        }
    }

    private var locationTitle: String {
        switch store.locationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            return "Location Access Granted"
        case .denied:
            return "Location Access is Off"
        case .restricted:
            return "Location Access is Restricted"
        case .notDetermined:
            return "Location Access is required"
        @unknown default:
            return "Location Access"
        }
    }

    private var locationDescription: String {
        switch store.locationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            return "러닝 경로 기록과 DING 탐색 준비가 끝났어요. 계속해서 시작해볼까요?"
        case .denied:
            return "지금은 권한이 꺼져 있어요. 나중에 설정에서 허용하면 실제 경로와 주변 러너 탐색 정확도가 높아져요."
        case .restricted:
            return "이 기기에서는 위치 권한이 제한되어 있어요. 위치 없이도 계속 진행할 수 있어요."
        case .notDetermined:
            return "DING ON일 때는 스쳐간 러너를 러닝이 끝난 뒤 결과 화면에서 확인할 수 있어요."
        @unknown default:
            return "위치 권한 상태를 확인해주세요."
        }
    }
}

final class OnboardingLocationPermissionManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var authorizationStatus: CLAuthorizationStatus = .notDetermined

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        authorizationStatus = manager.authorizationStatus
    }

    func refreshAuthorizationStatus() {
        authorizationStatus = manager.authorizationStatus
    }

    func requestPermission() {
        authorizationStatus = manager.authorizationStatus
        guard authorizationStatus == .notDetermined else { return }
        manager.requestWhenInUseAuthorization()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
    }
}
