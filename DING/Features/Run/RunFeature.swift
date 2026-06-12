import SwiftUI
import ComposableArchitecture
import MapKit
import CoreLocation
import Combine
import UIKit

@Reducer
struct RunFeature {
    @ObservableState
    struct State: Equatable {
        var dingOn: Bool
        var userName = ""
        var phase: RunPhase = .running
        var liveMetrics: LiveRunMetrics = .empty
        var summary = RunRecord(id: UUID(), distanceKM: 0, duration: "00:00", averagePace: "--'--/km", calories: 0, dateLabel: AppFormatter.runDateLabel(from: .now))
        var dingSummary = DingSummary(encounters: 0, sentCount: 0, matchCount: 0, topLocations: 0, received: [], candidates: [], matches: [])
        var focusedEncounterID: UUID?
        var selectedEncounterIDs: Set<UUID> = []
        var lastSentEncounterIDs: Set<UUID> = []
        var currentMatch: MatchResult?
        var isFinishing = false
        var isLoadingDingSummary = false
        var isSendingDings = false
        var emptyDingSummaryRetryCount = 0
        var errorMessage: String?
        var noticeMessage: String?
        var locationStatus: CLAuthorizationStatus = .notDetermined
        var isAutoPaused = false
        @Presents var chat: ChatRoomFeature.State?
    }

    enum Action: Equatable {
        case onAppear
        case userNameLoaded(String)
        case metricsUpdated(LiveRunMetrics)
        case locationPermissionChanged(CLAuthorizationStatus)
        case autoPauseChanged(Bool)
        case pauseTapped
        case resumeTapped
        case discardTapped
        case finishTapped
        case finishResponse(RunRecord)
        case finishFailed(String)
        case viewDingResultsTapped
        case retryEmptyDingSummary
        case dingSummaryLoaded(DingSummary)
        case dingSummaryFailed(String)
        case sendDingTapped
        case focusEncounter(UUID)
        case chooseEncounter(UUID)
        case clearSelectedEncountersTapped
        case confirmSendTapped
        case dingSent(MatchResult?, [UUID])
        case dingSendFailed(String)
        case noticeDismissed
        case backTapped
        case startChatTapped
        case chat(PresentationAction<ChatRoomFeature.Action>)
    }

    @Dependency(\.appRepository) var appRepository
    @Dependency(\.sessionStorage) var sessionStorage
    @Dependency(\.socialStorage) var socialStorage
    @Dependency(\.healthKitClient) var healthKitClient

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                return .send(.userNameLoaded(sessionStorage.loadSession()?.username ?? ""))

            case .userNameLoaded(let userName):
                state.userName = userName.trimmingCharacters(in: .whitespacesAndNewlines)
                return .none

            case .metricsUpdated(let metrics):
                if state.phase == .running || state.phase == .paused {
                    state.liveMetrics = metrics
                    if metrics.distanceKM > 0 || metrics.elapsedTime > 0 {
                        sessionStorage.saveActiveRun(metrics)
                    }
                }
                return .none

            case .locationPermissionChanged(let status):
                state.locationStatus = status
                return .none

            case .autoPauseChanged(let paused):
                state.isAutoPaused = paused
                return .none

            case .pauseTapped:
                guard state.phase == .running else { return .none }
                state.phase = .paused
                state.errorMessage = nil
                state.noticeMessage = nil
                return .none

            case .resumeTapped:
                guard state.phase == .paused else { return .none }
                state.phase = .running
                state.errorMessage = nil
                state.noticeMessage = nil
                return .none

            case .discardTapped:
                sessionStorage.clearActiveRun()
                state.liveMetrics = .empty
                state.errorMessage = nil
                state.noticeMessage = nil
                return .none

            case .finishTapped:
                guard state.phase == .paused else { return .none }
                state.isFinishing = true
                state.errorMessage = nil
                return .run { [metrics = state.liveMetrics] send in
                    do {
                        let summary = try await appRepository.finishRun(metrics)
                        await send(.finishResponse(summary))
                    } catch {
                        await send(.finishFailed(error.localizedDescription))
                    }
                }

            case .finishResponse(let summary):
                state.isFinishing = false
                state.summary = summary
                state.phase = .summary
                state.selectedEncounterIDs = []
                state.lastSentEncounterIDs = []
                state.focusedEncounterID = nil
                state.currentMatch = nil
                state.noticeMessage = nil
                state.emptyDingSummaryRetryCount = 0
                sessionStorage.clearActiveRun()
                return .run { [metrics = state.liveMetrics, summary, dingOn = state.dingOn] send in
                    await healthKitClient.saveRunWorkout(metrics, summary)
                    guard dingOn else { return }
                    let filter = socialStorage.loadDingFilter()
                        ?? DingFilter(
                            maxDistanceKM: 0.6,
                            minimumEncounterMinutes: 0,
                            preference: sessionStorage.loadSession()?.preference ?? .everyone
                        )
                    do {
                        let dingSummary = try await appRepository.dingSummary(dingOn, true, filter)
                        await send(.dingSummaryLoaded(dingSummary))
                    } catch {
                        await send(.dingSummaryFailed(error.localizedDescription))
                    }
                }

            case .finishFailed(let message):
                state.isFinishing = false
                state.errorMessage = message.isEmpty ? "러닝 저장에 실패했어요. 다시 시도해주세요." : message
                return .none

            case .viewDingResultsTapped:
                guard state.phase == .summary, state.dingOn else { return .none }
                state.isLoadingDingSummary = true
                state.errorMessage = nil
                state.noticeMessage = nil
                return .run { [dingOn = state.dingOn] send in
                    let filter = socialStorage.loadDingFilter()
                        ?? DingFilter(
                            maxDistanceKM: 0.6,
                            minimumEncounterMinutes: 0,
                            preference: sessionStorage.loadSession()?.preference ?? .everyone
                        )
                    do {
                        let summary = try await appRepository.dingSummary(dingOn, true, filter)
                        await send(.dingSummaryLoaded(summary))
                    } catch {
                        await send(.dingSummaryFailed(error.localizedDescription))
                    }
                }

            case .dingSummaryLoaded(let summary):
                state.isLoadingDingSummary = false
                state.dingSummary = summary
                if state.phase != .summary {
                    state.phase = .dingResults
                }
                let isEmptySummary = summary.candidates.isEmpty
                    && summary.received.isEmpty
                    && summary.matches.isEmpty
                let maxRetryCount = 3
                if state.dingOn, isEmptySummary, state.emptyDingSummaryRetryCount < maxRetryCount {
                    state.emptyDingSummaryRetryCount += 1
                    state.noticeMessage = "상대 러너의 종료 반영을 기다리는 중이에요. 잠시 후 다시 확인할게요. (\(state.emptyDingSummaryRetryCount)/\(maxRetryCount))"
                    return .run { send in
                        try? await Task.sleep(for: .seconds(6))
                        await send(.retryEmptyDingSummary)
                    }
                }
                if isEmptySummary {
                    state.noticeMessage = state.emptyDingSummaryRetryCount >= maxRetryCount
                        ? "아직 상대 러너의 종료가 반영되지 않았어요. 잠시 후 DING 결과를 다시 확인해주세요."
                        : state.noticeMessage
                } else {
                    state.noticeMessage = nil
                }
                return .none

            case .retryEmptyDingSummary:
                guard (state.phase == .summary || state.phase == .dingResults), state.dingOn, !state.isLoadingDingSummary else { return .none }
                state.errorMessage = nil
                state.isLoadingDingSummary = true
                return .run { [dingOn = state.dingOn] send in
                    let filter = socialStorage.loadDingFilter()
                        ?? DingFilter(
                            maxDistanceKM: 0.6,
                            minimumEncounterMinutes: 0,
                            preference: sessionStorage.loadSession()?.preference ?? .everyone
                        )
                    do {
                        let summary = try await appRepository.dingSummary(dingOn, true, filter)
                        await send(.dingSummaryLoaded(summary))
                    } catch {
                        await send(.dingSummaryFailed(error.localizedDescription))
                    }
                }

            case .dingSummaryFailed(let message):
                state.isLoadingDingSummary = false
                state.errorMessage = message.isEmpty ? "DING 결과를 불러오지 못했어요." : message
                return .none

            case .sendDingTapped:
                guard state.phase == .dingResults else { return .none }
                state.errorMessage = nil
                state.noticeMessage = "관심 있는 러너를 최대 3명까지 선택해 DING을 보내보세요."
                state.phase = .sendDing
                return .none

            case .focusEncounter(let id):
                guard state.phase == .summary || state.phase == .dingResults || state.phase == .sendDing else { return .none }
                state.focusedEncounterID = id
                return .none

            case .chooseEncounter(let id):
                guard state.phase == .summary || state.phase == .sendDing else { return .none }
                state.focusedEncounterID = id
                if state.selectedEncounterIDs.contains(id) {
                    state.selectedEncounterIDs.remove(id)
                } else if state.selectedEncounterIDs.count < 3 {
                    state.selectedEncounterIDs.insert(id)
                } else {
                    state.noticeMessage = "최대 3명까지만 선택할 수 있어요."
                }
                return .none

            case .clearSelectedEncountersTapped:
                state.selectedEncounterIDs = []
                state.noticeMessage = "선택한 러너를 모두 해제했어요."
                return .none

            case .confirmSendTapped:
                guard state.phase == .summary || state.phase == .sendDing else { return .none }
                state.isSendingDings = true
                state.errorMessage = nil
                return .run { [ids = Array(state.selectedEncounterIDs), summary = state.dingSummary, dingOn = state.dingOn] send in
                    do {
                        _ = try await appRepository.sendDings(ids, summary)

                        let finalSummary: DingSummary
                        if dingOn {
                            let filter = socialStorage.loadDingFilter()
                                ?? DingFilter(
                                    maxDistanceKM: 0.6,
                                    minimumEncounterMinutes: 0,
                                    preference: sessionStorage.loadSession()?.preference ?? .everyone
                                )
                            finalSummary = try await appRepository.dingSummary(dingOn, true, filter)
                            await send(.dingSummaryLoaded(finalSummary))
                        } else {
                            finalSummary = summary
                        }

                        let match = latestMatchedResult(in: finalSummary, selectedIDs: ids)
                        await send(.dingSent(match, ids))
                    } catch {
                        await send(.dingSendFailed(error.localizedDescription))
                    }
                }

            case .dingSent(let match, let ids):
                state.isSendingDings = false
                state.currentMatch = match
                state.lastSentEncounterIDs = Set(ids)
                state.selectedEncounterIDs = Set(ids)
                if match == nil {
                    state.phase = .dingResults
                    state.errorMessage = "아직 매칭이 성사되지 않았어요. 다른 러너를 선택해볼까요?"
                    state.noticeMessage = "매칭은 바로 안 될 수도 있어요. 결과를 다시 보고 천천히 선택해보세요."
                } else {
                    state.phase = .match
                    state.noticeMessage = nil
                }
                return .none

            case .dingSendFailed(let message):
                state.isSendingDings = false
                state.errorMessage = message.isEmpty ? "DING 전송에 실패했어요. 다시 시도해주세요." : message
                return .none

            case .noticeDismissed:
                state.noticeMessage = nil
                return .none

            case .backTapped:
                state.errorMessage = nil
                state.noticeMessage = nil
                switch state.phase {
                case .dingResults:
                    state.phase = .summary
                case .sendDing:
                    state.phase = .dingResults
                case .match:
                    state.phase = .sendDing
                default:
                    break
                }
                return .none

            case .startChatTapped:
                guard state.phase == .match,
                      let session = sessionStorage.loadSession(),
                      let match = state.currentMatch ?? state.dingSummary.matches.first
                else { return .none }
                let existing = socialStorage.loadThreads().first(where: { $0.participant.id == match.runner.id })
                let thread = existing ?? ChatThread(
                    id: UUID(),
                    participant: ChatParticipant(id: match.runner.id, displayName: match.runner.displayName, isOnline: true),
                    preview: match.matchedAt,
                    messages: [],
                    unreadCount: 0
                )
                state.chat = ChatRoomFeature.State(currentUserID: session.userID, thread: thread, draft: "")
                return .run { [thread] _ in
                    _ = await appRepository.upsertChatThread(thread)
                }

            case .chat(.presented(.sendTapped)):
                guard let thread = state.chat?.thread else { return .none }
                return .run { [thread] _ in
                    _ = await appRepository.upsertChatThread(thread)
                }

            case .chat:
                return .none
            }
        }
        .ifLet(\.$chat, action: \.chat) {
            ChatRoomFeature()
        }
    }
}

struct RunFlowView: View {
    let store: StoreOf<RunFeature>
    @Environment(\.dismiss) private var dismiss
    @StateObject private var tracker = RunLocationTracker()
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var routeSnapshotURL: URL?
    @State private var isGeneratingSnapshot = false
    @State private var isScreenLocked = false
    @State private var isCapturingLiveSnapshot = false
    @State private var unlockDragOffset: CGFloat = 0

    var body: some View {
        rootView
    }

    private var rootView: some View {
        ZStack(alignment: .bottom) {
            phaseContent
            if let noticeMessage = store.noticeMessage {
                snackbar(message: noticeMessage)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: store.noticeMessage)
        .onAppear(perform: handleAppear)
        .onDisappear(perform: tracker.stopRun)
        .onReceive(tracker.$metrics, perform: handleMetrics)
        .onReceive(tracker.$authorizationStatus) { status in
            store.send(.locationPermissionChanged(status))
        }
        .onReceive(tracker.$isAutoPaused) { paused in
            store.send(.autoPauseChanged(paused))
        }
        .onChange(of: store.focusedEncounterID) { _, _ in
            focusCameraOnEncounterContext()
        }
        .onChange(of: store.phase) { _, phase in
            handlePhaseChange(phase)
        }
        .onChange(of: store.dingSummary.candidates.count) { _, _ in
            focusCameraOnRoutePreview()
        }
        .sheet(store: store.scope(state: \.$chat, action: \.chat)) { chatStore in
            NavigationStack { ChatRoomView(store: chatStore) }
        }
        .sheet(
            isPresented: Binding(
                get: { routeSnapshotURL != nil },
                set: { if !$0 { routeSnapshotURL = nil } }
            )
        ) {
            if let url = routeSnapshotURL {
                ShareSheet(items: [url])
            }
        }
    }

    private var resumableMetrics: LiveRunMetrics? {
        let metrics = store.liveMetrics
        return metrics.distanceKM > 0 || metrics.elapsedTime > 0 ? metrics : nil
    }

    private func handleAppear() {
        store.send(.onAppear)
        tracker.requestPermission()
        tracker.startRun(using: resumableMetrics)
    }

    private func handleMetrics(_ metrics: LiveRunMetrics) {
        store.send(.metricsUpdated(metrics))
        if let region = tracker.region {
            cameraPosition = .region(region)
        }
    }

    private func handlePhaseChange(_ phase: RunPhase) {
        if phase == .summary || phase == .sendDing || phase == .dingResults {
            focusCameraOnRoutePreview()
        }
    }

    private var runningScreen: some View {
        ZStack(alignment: .bottom) {
            Map(position: $cameraPosition) {
                if let userCoordinate = tracker.latestCoordinate {
                    Annotation("You", coordinate: userCoordinate) {
                        Circle().fill(DingTheme.primary).frame(width: 16, height: 16)
                    }
                }
                if !tracker.metrics.route.isEmpty {
                    MapPolyline(coordinates: tracker.metrics.route.map(\.coordinate))
                        .stroke(DingTheme.primary, lineWidth: 6)
                }
            }
            .mapStyle(.standard(elevation: .realistic))
            .ignoresSafeArea()

            LinearGradient(colors: [Color.black.opacity(0.05), Color.black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 18) {
                if store.locationStatus == .denied || store.locationStatus == .restricted {
                    permissionBanner
                } else if tracker.metrics.route.isEmpty {
                    waitingForGPSBanner
                }
                HStack {
                    Text(store.dingOn ? "DING ON" : "DING OFF")
                        .font(.caption.bold())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(store.dingOn ? DingTheme.primary : Color.gray)
                        .clipShape(Capsule())
                    if store.isAutoPaused {
                        Text("AUTO PAUSE")
                            .font(.caption.bold())
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.orange)
                            .clipShape(Capsule())
                    }
                    Spacer()
                    Image(systemName: "location.fill")
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 24)
                .padding(.top, 24)

                Spacer()

                VStack(spacing: 8) {
                    Text(String(format: "%.2f", max(store.liveMetrics.distanceKM, 0)))
                        .font(.system(size: 76, weight: .heavy))
                        .foregroundStyle(.white)
                    Text("Kilometers")
                        .foregroundStyle(.white.opacity(0.8))
                }

                HStack(spacing: 12) {
                    runMetricCard(AppFormatter.duration(store.liveMetrics.elapsedTime), "Time")
                    runMetricCard(AppFormatter.duration(store.liveMetrics.movingTime), "Moving")
                }
                .padding(.horizontal, 24)

                HStack(spacing: 12) {
                    runMetricCard(currentPaceDisplayText, "Current Pace")
                    runMetricCard(averagePaceDisplayText, "Avg Pace")
                }
                .padding(.horizontal, 24)

                HStack(spacing: 24) {
                    runButton(isScreenLocked ? "lock.fill" : "lock") {
                        withAnimation {
                            isScreenLocked.toggle()
                        }
                    }
                    runButton("pause.fill") {
                        guard !isScreenLocked else { return }
                        tracker.pauseRun()
                        store.send(.pauseTapped)
                    }
                    runButton(isCapturingLiveSnapshot ? "hourglass" : "camera") {
                        guard !isScreenLocked else { return }
                        Task { await generateLiveSnapshot() }
                    }
                }
                .padding(.bottom, 34)
            }

            if isScreenLocked {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                lockedRunOverlay
            }
        }
    }

    private var pausedScreen: some View {
        VStack(spacing: 18) {
            Spacer()
            Text("PAUSED")
                .foregroundStyle(DingTheme.subtext)
            Text(AppFormatter.duration(store.liveMetrics.elapsedTime))
                .font(.system(size: 68, weight: .heavy))
            Text(String(format: "%.2f km", store.liveMetrics.distanceKM))
                .font(.title3)
            Spacer()
            Button("Resume") {
                tracker.resumeRun()
                store.send(.resumeTapped)
            }
            .buttonStyle(PrimaryCTAButtonStyle())
            Button(store.isFinishing ? "Finishing..." : "Finish") {
                tracker.stopRun()
                store.send(.finishTapped)
            }
            .buttonStyle(DarkCTAButtonStyle())
            .disabled(store.isFinishing)
            if let errorMessage = store.errorMessage {
                Text(errorMessage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
            Button("Discard") {
                store.send(.discardTapped)
                dismiss()
            }
                .foregroundStyle(DingTheme.subtext)
            Spacer()
        }
        .padding(24)
    }

    private var summaryScreen: some View {
        ScrollView {
            VStack(spacing: 18) {
                postRunNavigationBar(title: "러닝 요약", showsBack: false, foregroundStyle: .white)
                Text(store.userName.isEmpty ? "수고했어요!" : "\(store.userName)님, 수고했어요!")
                    .foregroundStyle(DingTheme.subtext)
                Text(String(format: "%.2f", store.summary.distanceKM))
                    .font(.system(size: 72, weight: .heavy))
                Text("킬로미터")
                HStack(spacing: 24) {
                    summaryMetric(store.summary.duration, "시간")
                    summaryMetric(store.summary.averagePace, "평균 페이스")
                    summaryMetric("\(store.summary.calories)", "칼로리")
                }
                routePreview
                Button(isGeneratingSnapshot ? "지도를 준비하는 중..." : "지도 저장/공유") {
                    Task { await generateRouteSnapshot() }
                }
                .buttonStyle(DarkCTAButtonStyle())
                .disabled(displayRouteCoordinates.isEmpty || isGeneratingSnapshot)
                if store.dingOn {
                    if store.isLoadingDingSummary {
                        ProgressView("마주친 러너를 찾는 중...")
                    } else if !store.dingSummary.candidates.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("어디서 마주쳤는지 확인하고 DING을 보내보세요")
                                .font(.title3.bold())
                            Text("설정한 선호 기준에 맞는 러너만 보여줘요. 지도 위 포인트를 눌러 마주친 지점을 확인하고 바로 DING을 선택해보세요.")
                                .font(.footnote)
                                .foregroundStyle(DingTheme.subtext)
                            if let focusedEncounter = focusedEncounter {
                                focusedEncounterCard(focusedEncounter)
                            }
                            ForEach(summaryCandidates) { encounter in
                                Button {
                                    store.send(.chooseEncounter(encounter.id))
                                } label: {
                                    encounterRow(encounter, selected: store.selectedEncounterIDs.contains(encounter.id), readonly: false, focused: store.focusedEncounterID == encounter.id)
                                }
                                .buttonStyle(.plain)
                            }
                            Button(store.isSendingDings ? "보내는 중..." : "DING 보내기 (\(store.selectedEncounterIDs.count))") {
                                store.send(.confirmSendTapped)
                            }
                            .buttonStyle(PrimaryCTAButtonStyle())
                            .disabled(store.selectedEncounterIDs.isEmpty || store.isSendingDings)
                        }
                    } else if store.errorMessage == nil {
                        VStack(spacing: 12) {
                            Text("이번 러닝에서 조건에 맞는 마주침이 없었어요.")
                                .font(.footnote)
                                .foregroundStyle(DingTheme.subtext)
                            Text("위치 포인트가 충분하지 않거나 상대 러너의 종료 반영이 아직 끝나지 않았을 수 있어요.")
                                .font(.footnote)
                                .foregroundStyle(DingTheme.subtext)
                                .multilineTextAlignment(.center)
                            Button("러너 새로 탐색") {
                                store.send(.retryEmptyDingSummary)
                            }
                            .font(.headline)
                            .buttonStyle(PrimaryCTAButtonStyle())
                            Button("러닝 종료") {
                                dismiss()
                            }
                            .buttonStyle(DarkCTAButtonStyle())
                        }
                    }
                }
                if !store.liveMetrics.splits.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("구간 기록")
                            .font(.title3.bold())
                        ForEach(store.liveMetrics.splits) { split in
                            HStack {
                                Text("KM \(split.kilometer)")
                                    .fontWeight(.semibold)
                                Spacer()
                                Text(split.splitTime)
                                Text(split.paceText)
                                    .foregroundStyle(DingTheme.subtext)
                            }
                            .padding()
                            .background(DingTheme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        }
                    }
                }
                if let errorMessage = store.errorMessage {
                    Text(errorMessage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
                if !store.dingOn {
                    Text("DING OFF로 달렸기 때문에 이번 러닝에서는 호감 결과가 없어요.")
                        .font(.footnote)
                        .foregroundStyle(DingTheme.subtext)
                }
            }
            .padding(24)
        }
    }

    private var dingResultsScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                postRunNavigationBar(title: "오늘의 DING", showsBack: true)
                Text("오늘의 DING")
                    .font(.system(size: 30, weight: .bold))
                VStack(spacing: 10) {
                    Text("♥")
                        .font(.system(size: 56))
                        .foregroundStyle(DingTheme.primary)
                    Text("\(store.dingSummary.received.count)명의 러너가 호감을 보냈어요!")
                        .font(.title2.bold())
                    Text("'나를 좋아한 러너'와 '내가 보낸 DING'을 분리해서 보여드려요.")
                        .foregroundStyle(DingTheme.subtext)
                        .multilineTextAlignment(.center)
                }
                    .frame(maxWidth: .infinity)
                    .padding(24)
                    .background(DingTheme.primary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 24))

                VStack(alignment: .leading, spacing: 12) {
                    Text("나를 좋아한 러너")
                        .font(.title3.bold())
                        .foregroundStyle(DingTheme.text)

                    if store.dingSummary.received.isEmpty {
                        Text("아직 나에게 호감을 보낸 러너가 없어요.")
                            .font(.footnote)
                            .foregroundStyle(DingTheme.subtext)
                    } else {
                        ForEach(store.dingSummary.received) { encounter in
                            encounterRow(encounter, selected: true, readonly: true)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("내가 보낸 DING")
                        .font(.title3.bold())
                        .foregroundStyle(DingTheme.text)

                    if sentEncounters.isEmpty {
                        Text("아직 보낸 DING이 없어요.")
                            .font(.footnote)
                            .foregroundStyle(DingTheme.subtext)
                    } else {
                        ForEach(sentEncounters) { encounter in
                            encounterRow(encounter, selected: true, readonly: true)
                        }
                    }
                }

                if let errorMessage = store.errorMessage {
                    Text(errorMessage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.red)
                }

                Button("DING 보내러 가기") { store.send(.sendDingTapped) }
                    .buttonStyle(PrimaryCTAButtonStyle())
            }
            .padding(24)
        }
    }

    private var sendDingScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                postRunNavigationBar(title: "DING 보내기", showsBack: true)
                Text("마주친 러너 선택")
                    .font(.system(size: 30, weight: .bold))
                Text("최대 3명까지 선택할 수 있고, 러닝이 끝난 지금만 보낼 수 있어요.")
                    .foregroundStyle(DingTheme.subtext)
                HStack {
                    Text("선택 \(store.selectedEncounterIDs.count)/3")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(DingTheme.text)
                    Spacer()
                    Button("선택 초기화") {
                        store.send(.clearSelectedEncountersTapped)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(store.selectedEncounterIDs.isEmpty ? DingTheme.subtext : DingTheme.primary)
                    .disabled(store.selectedEncounterIDs.isEmpty)
                }
                    .foregroundStyle(DingTheme.subtext)
                ForEach(store.dingSummary.candidates) { encounter in
                    Button {
                        store.send(.chooseEncounter(encounter.id))
                    } label: {
                        encounterRow(encounter, selected: store.selectedEncounterIDs.contains(encounter.id), readonly: false)
                    }
                    .buttonStyle(.plain)
                }
                if let errorMessage = store.errorMessage {
                    Text(errorMessage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.red)
                }
                Button(store.isSendingDings ? "보내는 중..." : "DING 보내기 (\(store.selectedEncounterIDs.count))") { store.send(.confirmSendTapped) }
                    .buttonStyle(PrimaryCTAButtonStyle())
                    .disabled(store.selectedEncounterIDs.isEmpty || store.isSendingDings)
            }
            .padding(24)
        }
    }

    private var matchScreen: some View {
        LinearGradient(colors: [DingTheme.dark, .black], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
            .overlay {
                VStack(spacing: 24) {
                    postRunNavigationBar(title: "매칭", showsBack: true, foregroundStyle: .white)
                    Spacer()
                    Text("DING 매칭!")
                        .font(.system(size: 34, weight: .heavy))
                        .foregroundStyle(.white)
                    HStack(spacing: 18) {
                        Circle().fill(Color.white.opacity(0.4)).frame(width: 108, height: 108)
                        Text("♥").font(.system(size: 42)).foregroundStyle(DingTheme.primary)
                        Circle().fill(DingTheme.primarySoft).frame(width: 108, height: 108)
                    }
                    Text(store.currentMatch?.runner.displayName ?? store.dingSummary.matches.first?.runner.displayName ?? "새 매칭")
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                    Text("서로 호감을 보냈어요. 지금 바로 대화를 시작하거나, 결과를 다시 보고 천천히 결정할 수 있어요.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.8))
                    Button("대화 시작하기") { store.send(.startChatTapped) }
                        .buttonStyle(PrimaryCTAButtonStyle())
                    Button("결과 다시 보기") { store.send(.backTapped) }
                        .foregroundStyle(.white)
                    Button("러닝 종료") { dismiss() }
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                }
                .padding(24)
            }
    }

    private var permissionBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Location access is off")
                .font(.headline)
                .foregroundStyle(.white)
            Text("Settings에서 위치 권한을 허용하면 실제 경로와 주변 러너 탐색이 더 정확해져요.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.82))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.black.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 24)
    }

    private var waitingForGPSBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Waiting for GPS")
                .font(.headline)
                .foregroundStyle(.white)
            Text("실외에서 잠시 기다리면 실제 위치가 잡히고 거리 측정이 시작돼요.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.82))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.black.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 24)
    }

    private var routePreview: some View {
        ZStack(alignment: .topLeading) {
            Map(position: .constant(cameraPosition)) {
                if !displayRouteCoordinates.isEmpty {
                    MapPolyline(coordinates: displayRouteCoordinates)
                        .stroke(Color.white.opacity(0.28), lineWidth: 10)
                    MapPolyline(coordinates: displayRouteCoordinates)
                        .stroke(DingTheme.primary, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                }
                if let startCoordinate = displayRouteCoordinates.first {
                    Annotation("Start", coordinate: startCoordinate) {
                        mapEdgeMarker(title: "START", systemImage: "flag.fill", color: DingTheme.success)
                    }
                }
                if let endCoordinate = displayRouteCoordinates.last {
                    Annotation("Finish", coordinate: endCoordinate) {
                        mapEdgeMarker(title: "FINISH", systemImage: "flag.checkered", color: DingTheme.primary)
                    }
                }
                ForEach(positionedEncounters) { item in
                    Annotation(item.encounter.runner.displayName, coordinate: item.coordinate) {
                        Button {
                            store.send(.focusEncounter(item.encounter.id))
                        } label: {
                            VStack(spacing: 4) {
                                ZStack {
                                    Circle()
                                        .fill(store.selectedEncounterIDs.contains(item.encounter.id) ? DingTheme.primary : Color.white)
                                        .frame(width: store.focusedEncounterID == item.encounter.id ? 30 : 22, height: store.focusedEncounterID == item.encounter.id ? 30 : 22)
                                        .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
                                    Image(systemName: store.selectedEncounterIDs.contains(item.encounter.id) ? "heart.fill" : "figure.run")
                                        .font(.caption.bold())
                                        .foregroundStyle(store.selectedEncounterIDs.contains(item.encounter.id) ? .white : DingTheme.primary)
                                }
                                if store.focusedEncounterID == item.encounter.id {
                                    Text(item.encounter.runner.displayName)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(DingTheme.text)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(Color.white)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .mapStyle(.standard(elevation: .realistic))

            VStack(alignment: .leading, spacing: 6) {
                Text("러닝 경로")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("종료 후 마주친 지점을 지도에서 바로 확인해보세요")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                if !store.dingSummary.candidates.isEmpty {
                    HStack(spacing: 8) {
                        Label("경로", systemImage: "point.topleft.down.curvedto.point.bottomright.up.fill")
                        Label("마주침 \(store.dingSummary.candidates.count)", systemImage: "figure.run")
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                }
            }
            .padding(14)
            .background(.black.opacity(0.35))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .padding(14)
        }
        .frame(height: 260)
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay(
            RoundedRectangle(cornerRadius: 24)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func runMetricCard(_ value: String, _ label: String) -> some View {
        VStack(spacing: 6) {
            Text(value).font(.system(size: 32, weight: .bold)).foregroundStyle(.white)
            Text(label).foregroundStyle(.white.opacity(0.7))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .background(.black.opacity(0.24))
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    private var currentPaceDisplayText: String {
        store.liveMetrics.movingTime > 0 ? store.liveMetrics.currentPaceText : "시작 전"
    }

    private var averagePaceDisplayText: String {
        store.liveMetrics.distanceKM > 0 ? store.liveMetrics.averagePaceText : "시작 전"
    }

    private var focusedEncounter: Encounter? {
        guard let focusedEncounterID = store.focusedEncounterID else { return nil }
        return store.dingSummary.candidates.first(where: { $0.id == focusedEncounterID })
    }

    private var sentEncounters: [Encounter] {
        store.dingSummary.candidates.filter { store.lastSentEncounterIDs.contains($0.id) }
    }

    private var summaryCandidates: [Encounter] {
        guard let focusedEncounterID = store.focusedEncounterID,
              let focused = store.dingSummary.candidates.first(where: { $0.id == focusedEncounterID })
        else { return store.dingSummary.candidates }
        return [focused] + store.dingSummary.candidates.filter { $0.id != focusedEncounterID }
    }

    private func encounterStatus(for encounter: Encounter, selected: Bool) -> (text: String, color: Color, systemImage: String) {
        let isMatched = store.dingSummary.matches.contains(where: { $0.runner.id == encounter.runner.id })
        let isSent = store.lastSentEncounterIDs.contains(encounter.id)

        if isMatched {
            return ("매칭됨", DingTheme.primary, "heart.fill")
        }
        if encounter.likedYou {
            return ("상대가 호감 보냄", DingTheme.primary, "heart.fill")
        }
        if isSent {
            return ("보냄 · 대기중", DingTheme.success, "paperplane.fill")
        }
        if selected {
            return ("내가 선택함", DingTheme.success, "checkmark.circle.fill")
        }
        return ("탐색 중", DingTheme.subtext, "eye.fill")
    }

    private func summaryMetric(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.headline)
            Text(label).font(.footnote).foregroundStyle(DingTheme.subtext)
        }
    }

    private func focusedEncounterCard(_ encounter: Encounter) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("선택한 마주침")
                .font(.headline)
                .foregroundStyle(.white)
            Text("\(encounter.runner.displayName) · \(encounter.place)")
                .fontWeight(.semibold)
                .foregroundStyle(.white)
            Text("약 \(encounter.encounterMinutes)분 함께 달렸고, 거리 차이는 \(encounter.distanceApartKM, specifier: "%.1f")km 였어요.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.72))
            Text(store.selectedEncounterIDs.contains(encounter.id) ? "이 포인트에 DING을 선택했어요. 아래 버튼으로 보내면 돼요." : "지도 포인트를 눌러 위치를 확인한 뒤, 아래 버튼으로 DING 대상을 선택하세요.")
                .font(.footnote)
                .foregroundStyle(DingTheme.primary)
            Button(store.selectedEncounterIDs.contains(encounter.id) ? "선택 해제" : "이 러너 선택") {
                store.send(.chooseEncounter(encounter.id))
            }
            .buttonStyle(PrimaryCTAButtonStyle())
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.12, green: 0.04, blue: 0.09))
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func focusCameraOnEncounterContext() {
        guard let encounter = focusedEncounter else { return }

        let coordinates = displayRouteCoordinates + [encounter.coordinate]
        guard !coordinates.isEmpty else { return }

        let latitudes = coordinates.map(\.latitude)
        let longitudes = coordinates.map(\.longitude)

        guard let minLatitude = latitudes.min(),
              let maxLatitude = latitudes.max(),
              let minLongitude = longitudes.min(),
              let maxLongitude = longitudes.max()
        else { return }

        let center = CLLocationCoordinate2D(
            latitude: (minLatitude + maxLatitude) / 2,
            longitude: (minLongitude + maxLongitude) / 2
        )
        let latitudeDelta = max((maxLatitude - minLatitude) * 1.35, 0.01)
        let longitudeDelta = max((maxLongitude - minLongitude) * 1.35, 0.01)

        withAnimation {
            cameraPosition = .region(
                MKCoordinateRegion(
                    center: center,
                    span: MKCoordinateSpan(latitudeDelta: latitudeDelta, longitudeDelta: longitudeDelta)
                )
            )
        }
    }

    private func focusCameraOnRoutePreview() {
        let coordinates = displayRouteCoordinates + positionedEncounters.map(\.coordinate)
        guard !coordinates.isEmpty else { return }

        let latitudes = coordinates.map(\.latitude)
        let longitudes = coordinates.map(\.longitude)

        guard let minLatitude = latitudes.min(),
              let maxLatitude = latitudes.max(),
              let minLongitude = longitudes.min(),
              let maxLongitude = longitudes.max()
        else { return }

        let center = CLLocationCoordinate2D(
            latitude: (minLatitude + maxLatitude) / 2,
            longitude: (minLongitude + maxLongitude) / 2
        )
        let latitudeDelta = max((maxLatitude - minLatitude) * 1.35, 0.005)
        let longitudeDelta = max((maxLongitude - minLongitude) * 1.35, 0.005)

        withAnimation {
            cameraPosition = .region(
                MKCoordinateRegion(
                    center: center,
                    span: MKCoordinateSpan(latitudeDelta: latitudeDelta, longitudeDelta: longitudeDelta)
                )
            )
        }
    }

    private func runButton(_ icon: String, action: (() -> Void)? = nil) -> some View {
        Button(action: { action?() }) {
            Circle()
                .stroke(Color.white.opacity(0.5), lineWidth: 1)
                .frame(width: 68, height: 68)
                .overlay(Image(systemName: icon).foregroundStyle(.white).font(.title2))
        }
    }

    private func encounterRow(_ encounter: Encounter, selected: Bool, readonly: Bool, focused: Bool = false) -> some View {
        let cardBackground = focused ? Color(red: 0.12, green: 0.04, blue: 0.09) : DingTheme.card
        let titleColor = focused ? Color.white : DingTheme.text
        let detailColor = focused ? Color.white.opacity(0.72) : DingTheme.subtext
        let status = encounterStatus(for: encounter, selected: selected)

        return HStack(spacing: 14) {
            Circle()
                .fill(Color.gray.opacity(0.3))
                .frame(width: 52, height: 52)
                .overlay(Text(String(encounter.runner.displayName.suffix(1))).fontWeight(.bold).foregroundStyle(focused ? .white : DingTheme.text))
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(encounter.runner.displayName)
                        .fontWeight(.semibold)
                        .foregroundStyle(titleColor)
                    Text(encounter.runner.badge)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(focused ? Color.white : DingTheme.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background((focused ? Color.white.opacity(0.12) : DingTheme.primary.opacity(0.1)))
                        .clipShape(Capsule())
                }
                HStack(spacing: 6) {
                    encounterInfoPill(systemImage: "figure.walk.motion", text: "\(encounter.encounterMinutes)분", focused: focused)
                    encounterInfoPill(systemImage: "point.bottomleft.forward.to.point.topright.scurvepath", text: "\(distanceText(encounter.distanceApartKM))km", focused: focused)
                    encounterInfoPill(systemImage: status.systemImage, text: status.text, focused: focused, tint: status.color)
                }
                Text("\(encounter.place) · pace \(encounter.averagePace)")
                    .font(.footnote)
                    .foregroundStyle(detailColor)
                Text("\(distanceText(encounter.distanceApartKM)) km apart · \(encounter.encounterMinutes) min together")
                    .font(.caption)
                    .foregroundStyle(detailColor)
            }
            Spacer()
            Image(systemName: readonly ? "heart.fill" : (selected ? "heart.fill" : "heart"))
                .foregroundStyle(DingTheme.primary)
        }
        .padding()
        .background(cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(focused || selected ? DingTheme.primary : .clear, lineWidth: 1.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch store.phase {
        case .ready, .running:
            runningScreen
        case .paused:
            pausedScreen
        case .summary:
            summaryScreen
        case .dingResults:
            dingResultsScreen
        case .sendDing:
            sendDingScreen
        case .match:
            matchScreen
        }
    }

    @ViewBuilder
    private func postRunNavigationBar(title: String, showsBack: Bool, foregroundStyle: Color = DingTheme.text) -> some View {
        HStack(spacing: 12) {
            if showsBack {
                Button {
                    store.send(.backTapped)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.headline.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .background(foregroundStyle.opacity(0.12))
                        .clipShape(Circle())
                }
                .foregroundStyle(foregroundStyle)
            }

            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(foregroundStyle)

            Spacer()

            Button("닫기") {
                dismiss()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(foregroundStyle.opacity(0.82))
        }
    }

    private func snackbar(message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "bell.badge.fill")
                .foregroundStyle(DingTheme.primary)
            Text(message)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                store.send(.noticeDismissed)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 28, height: 28)
                    .background(.white.opacity(0.08))
                    .clipShape(Circle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.88))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.24), radius: 12, y: 6)
    }

    private func distanceText(_ distanceKM: Double) -> String {
        String(format: "%.1f", distanceKM)
    }

    private var displayRouteCoordinates: [CLLocationCoordinate2D] {
        let source = store.summary.route.isEmpty ? store.liveMetrics.route : store.summary.route
        return source.map(\.coordinate)
    }

    private func encounterInfoPill(systemImage: String, text: String, focused: Bool, tint: Color? = nil) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
            Text(text)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(focused ? Color.white : (tint ?? DingTheme.text))
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(focused ? Color.white.opacity(0.12) : (tint ?? DingTheme.text).opacity(0.10))
        .clipShape(Capsule())
    }

    private func mapEdgeMarker(title: String, systemImage: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
            Text(title)
        }
        .font(.caption2.weight(.bold))
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(color)
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.22), radius: 6, y: 3)
    }

    private var lockedRunOverlay: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "lock.fill")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(.white)
            Text("화면이 잠겼어요")
                .font(.headline)
                .foregroundStyle(.white)
            Text("위로 슬라이드하거나 두 번 탭해서 잠금을 해제하세요.")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.8))
                .padding(.horizontal, 32)

            VStack(spacing: 10) {
                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 220, height: 56)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(DingTheme.primary)
                            .frame(width: 56, height: 56)
                            .overlay(
                                Image(systemName: "chevron.up")
                                    .font(.headline.bold())
                                    .foregroundStyle(.white)
                            )
                            .offset(x: min(max(unlockDragOffset, 0), 164))
                    }
                    .overlay {
                        Text("위로 밀어 잠금 해제")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }

                Text("또는 화면을 두 번 탭")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
            }

            Spacer().frame(height: 80)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.45))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            unlockScreen()
        }
        .gesture(
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    guard value.translation.height < 0 else { return }
                    unlockDragOffset = min(abs(value.translation.height), 164)
                }
                .onEnded { value in
                    if value.translation.height < -120 {
                        unlockScreen()
                    } else {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            unlockDragOffset = 0
                        }
                    }
                }
        )
        .ignoresSafeArea()
    }

    private func unlockScreen() {
        withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) {
            isScreenLocked = false
            unlockDragOffset = 0
        }
    }

    @MainActor
    private func generateRouteSnapshot() async {
        guard !displayRouteCoordinates.isEmpty else { return }
        isGeneratingSnapshot = true
        defer { isGeneratingSnapshot = false }

        let coordinates = displayRouteCoordinates + positionedEncounters.map(\.coordinate)
        guard let region = snapshotRegion(for: coordinates) else { return }

        let options = MKMapSnapshotter.Options()
        options.region = region
        options.size = CGSize(width: 1200, height: 1200)
        options.scale = UIScreen.main.scale

        do {
            let snapshot = try await MKMapSnapshotter(options: options).start()
            let image = renderSnapshotImage(snapshot)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("ding-route-snapshot.png")
            if let data = image.pngData() {
                try data.write(to: url, options: .atomic)
                routeSnapshotURL = url
            }
        } catch {
            store.send(.dingSendFailed("지도 이미지 생성에 실패했어요."))
        }
    }

    @MainActor
    private func generateLiveSnapshot() async {
        let coordinates = tracker.metrics.route.map(\.coordinate)
        guard !coordinates.isEmpty else {
            store.send(.finishFailed("러닝 경로가 아직 없어서 지도를 저장할 수 없어요."))
            return
        }

        isCapturingLiveSnapshot = true
        defer { isCapturingLiveSnapshot = false }

        guard let region = snapshotRegion(for: coordinates) else { return }

        let options = MKMapSnapshotter.Options()
        options.region = region
        options.size = CGSize(width: 1200, height: 1200)
        options.scale = UIScreen.main.scale

        do {
            let snapshot = try await MKMapSnapshotter(options: options).start()
            let image = renderLiveSnapshotImage(snapshot, coordinates: coordinates)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("ding-live-route-snapshot.png")
            if let data = image.pngData() {
                try data.write(to: url, options: .atomic)
                routeSnapshotURL = url
            }
        } catch {
            store.send(.finishFailed("러닝 지도 생성에 실패했어요."))
        }
    }

    private func snapshotRegion(for coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        guard !coordinates.isEmpty else { return nil }
        let latitudes = coordinates.map(\.latitude)
        let longitudes = coordinates.map(\.longitude)
        guard let minLatitude = latitudes.min(),
              let maxLatitude = latitudes.max(),
              let minLongitude = longitudes.min(),
              let maxLongitude = longitudes.max()
        else { return nil }

        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: (minLatitude + maxLatitude) / 2,
                longitude: (minLongitude + maxLongitude) / 2
            ),
            span: MKCoordinateSpan(
                latitudeDelta: max((maxLatitude - minLatitude) * 1.5, 0.005),
                longitudeDelta: max((maxLongitude - minLongitude) * 1.5, 0.005)
            )
        )
    }

    private func renderSnapshotImage(_ snapshot: MKMapSnapshotter.Snapshot) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: snapshot.image.size)
        return renderer.image { context in
            snapshot.image.draw(at: .zero)

            let cg = context.cgContext
            cg.setLineCap(.round)
            cg.setLineJoin(.round)

            let points = displayRouteCoordinates.map { snapshot.point(for: $0) }
            if points.count > 1 {
                cg.setStrokeColor(UIColor.white.withAlphaComponent(0.3).cgColor)
                cg.setLineWidth(20)
                cg.addLines(between: points)
                cg.strokePath()

                cg.setStrokeColor(UIColor(Color(hex: "#FF4D6D")).cgColor)
                cg.setLineWidth(12)
                cg.addLines(between: points)
                cg.strokePath()
            }

            if let start = displayRouteCoordinates.first {
                drawMarker(at: snapshot.point(for: start), title: "START", color: UIColor(Color(hex: "#22C55E")), in: cg)
            }
            if let end = displayRouteCoordinates.last {
                drawMarker(at: snapshot.point(for: end), title: "FINISH", color: UIColor(Color(hex: "#FF4D6D")), in: cg)
            }
        }
    }

    private func drawMarker(at point: CGPoint, title: String, color: UIColor, in context: CGContext) {
        let rect = CGRect(x: point.x - 34, y: point.y - 20, width: 68, height: 28)
        let path = UIBezierPath(roundedRect: rect, cornerRadius: 14)
        context.setFillColor(color.cgColor)
        context.addPath(path.cgPath)
        context.fillPath()

        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 12, weight: .bold),
            .foregroundColor: UIColor.white
        ]
        let size = title.size(withAttributes: attributes)
        let origin = CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        title.draw(at: origin, withAttributes: attributes)
    }

    private func renderLiveSnapshotImage(_ snapshot: MKMapSnapshotter.Snapshot, coordinates: [CLLocationCoordinate2D]) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: snapshot.image.size)
        return renderer.image { context in
            snapshot.image.draw(at: .zero)

            let cg = context.cgContext
            cg.setLineCap(.round)
            cg.setLineJoin(.round)

            let points = coordinates.map { snapshot.point(for: $0) }
            if points.count > 1 {
                cg.setStrokeColor(UIColor.white.withAlphaComponent(0.3).cgColor)
                cg.setLineWidth(20)
                cg.addLines(between: points)
                cg.strokePath()

                cg.setStrokeColor(UIColor(Color(hex: "#FF4D6D")).cgColor)
                cg.setLineWidth(12)
                cg.addLines(between: points)
                cg.strokePath()
            }

            if let start = coordinates.first {
                drawMarker(at: snapshot.point(for: start), title: "START", color: UIColor(Color(hex: "#22C55E")), in: cg)
            }
            if let end = coordinates.last {
                drawMarker(at: snapshot.point(for: end), title: "LIVE", color: UIColor(Color(hex: "#FF4D6D")), in: cg)
            }
        }
    }

    private var positionedEncounters: [PositionedEncounter] {
        let threshold = 0.00018
        let grouped = Dictionary(grouping: store.dingSummary.candidates) { encounter in
            let lat = (encounter.latitude / threshold).rounded()
            let lon = (encounter.longitude / threshold).rounded()
            return "\(lat)-\(lon)"
        }

        return store.dingSummary.candidates.map { encounter in
            let lat = (encounter.latitude / threshold).rounded()
            let lon = (encounter.longitude / threshold).rounded()
            let key = "\(lat)-\(lon)"
            let group = grouped[key] ?? [encounter]
            let sorted = group.sorted { $0.id.uuidString < $1.id.uuidString }
            let index = sorted.firstIndex(where: { $0.id == encounter.id }) ?? 0
            let spread = max(0.00012, Double(index / 2 + 1) * 0.00010)
            let angle = Double(index) * (.pi / 3)
            let latitude = encounter.latitude + (group.count > 1 ? sin(angle) * spread : 0)
            let longitude = encounter.longitude + (group.count > 1 ? cos(angle) * spread : 0)
            return PositionedEncounter(
                encounter: encounter,
                coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            )
        }
    }
}

private func latestMatchedResult(in summary: DingSummary, selectedIDs: [UUID]) -> MatchResult? {
    let selectedRunnerIDs = Set(
        summary.candidates
            .filter { selectedIDs.contains($0.id) }
            .map(\.runner.id)
    )
    return summary.matches.first(where: { selectedRunnerIDs.contains($0.runner.id) })
}

private struct PositionedEncounter: Identifiable {
    let encounter: Encounter
    let coordinate: CLLocationCoordinate2D

    var id: UUID { encounter.id }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

final class RunLocationTracker: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var metrics: LiveRunMetrics = .empty
    @Published var region: MKCoordinateRegion?
    @Published var authorizationStatus: CLAuthorizationStatus = .notDetermined
    @Published var isAutoPaused = false

    private let manager = CLLocationManager()
    private var timer: Timer?
    private var startedAt: Date?
    private var pausedElapsed: TimeInterval = 0
    private var movingElapsed: TimeInterval = 0
    private var lastLocation: CLLocation?
    private var isPaused = false
    private var stationarySeconds: TimeInterval = 0
    private var lastSplitKM: Int = 0
    private var lastSplitElapsed: TimeInterval = 0
    private var lastInstantSpeed: Double?
    private var startLocation: CLLocation?

    var latestCoordinate: CLLocationCoordinate2D? {
        metrics.route.last?.coordinate
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 1
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = false
        authorizationStatus = manager.authorizationStatus
    }

    func requestPermission() {
        authorizationStatus = manager.authorizationStatus
        if authorizationStatus == .notDetermined {
            manager.requestAlwaysAuthorization()
        }
    }

    func startRun(using initialMetrics: LiveRunMetrics? = nil) {
        isPaused = false
        stationarySeconds = 0
        lastInstantSpeed = nil
        lastLocation = nil
        startLocation = nil
        if let initialMetrics {
            metrics = initialMetrics
            pausedElapsed = initialMetrics.elapsedTime
            movingElapsed = initialMetrics.movingTime
            lastSplitKM = initialMetrics.splits.last?.kilometer ?? Int(initialMetrics.distanceKM.rounded(.down))
            lastSplitElapsed = initialMetrics.splits.reduce(0) { total, split in
                total + Self.duration(from: split.splitTime)
            }
            isAutoPaused = true
            startedAt = Date()
            if let firstPoint = initialMetrics.route.first {
                startLocation = CLLocation(latitude: firstPoint.latitude, longitude: firstPoint.longitude)
            }
        } else {
            startedAt = Date()
            pausedElapsed = 0
            movingElapsed = 0
            isAutoPaused = false
            lastSplitKM = 0
            lastSplitElapsed = 0
            metrics = .empty
        }
        if authorizationStatus == .authorizedAlways || authorizationStatus == .authorizedWhenInUse {
            manager.startUpdatingLocation()
        }
        startTimer()
    }

    func pauseRun() {
        isPaused = true
        isAutoPaused = false
        lastInstantSpeed = nil
        pausedElapsed = elapsedTime
        startedAt = nil
        timer?.invalidate()
        manager.stopUpdatingLocation()
    }

    func resumeRun() {
        isPaused = false
        isAutoPaused = false
        stationarySeconds = 0
        lastInstantSpeed = nil
        startedAt = Date()
        manager.startUpdatingLocation()
        startTimer()
    }

    func stopRun() {
        if metrics.route.isEmpty, let startLocation {
            metrics.route.append(
                RunRoutePoint(
                    latitude: startLocation.coordinate.latitude,
                    longitude: startLocation.coordinate.longitude,
                    timestamp: startLocation.timestamp
                )
            )
        }

        if let lastLocation {
            let lastPoint = RunRoutePoint(
                latitude: lastLocation.coordinate.latitude,
                longitude: lastLocation.coordinate.longitude,
                timestamp: lastLocation.timestamp
            )
            appendRoutePointIfNeeded(lastPoint, minimumTimeInterval: 0)
        }

        if metrics.distanceKM <= 0,
           let startLocation,
           let lastLocation {
            let fallbackDistance = startLocation.distance(from: lastLocation) / 1000
            if fallbackDistance > 0 {
                metrics.distanceKM = fallbackDistance
                metrics.averagePaceText = averagePaceText(distanceKM: metrics.distanceKM, elapsed: max(metrics.movingTime, 1))
            }
        }

        timer?.invalidate()
        manager.stopUpdatingLocation()
    }

    static func duration(from text: String) -> TimeInterval {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return 0 }
        return TimeInterval(parts[0] * 60 + parts[1])
    }

    private var elapsedTime: TimeInterval {
        pausedElapsed + (startedAt.map { Date().timeIntervalSince($0) } ?? 0)
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.metrics.elapsedTime = self.elapsedTime
            self.metrics.movingTime = self.movingElapsed
            self.metrics.averagePaceText = self.averagePaceText(distanceKM: self.metrics.distanceKM, elapsed: max(self.metrics.movingTime, 1))
            self.metrics.currentPaceText = self.currentPaceText()
        }
    }

    private func averagePaceText(distanceKM: Double, elapsed: TimeInterval) -> String {
        guard distanceKM > 0 else { return "--'--/km" }
        let secondsPerKM = Int(elapsed / distanceKM)
        return String(format: "%d'%02d/km", secondsPerKM / 60, secondsPerKM % 60)
    }

    private func currentPaceText() -> String {
        guard let lastInstantSpeed, lastInstantSpeed > 0 else { return "--'--/km" }
        let secondsPerKM = Int(1000 / lastInstantSpeed)
        return String(format: "%d'%02d/km", secondsPerKM / 60, secondsPerKM % 60)
    }

    private func registerSplitsIfNeeded() {
        let completedKM = Int(metrics.distanceKM.rounded(.down))
        guard completedKM > lastSplitKM else { return }
        for km in (lastSplitKM + 1)...completedKM {
            let splitElapsed = metrics.movingTime - lastSplitElapsed
            let split = LiveRunSplit(
                id: UUID(),
                kilometer: km,
                splitTime: AppFormatter.duration(splitElapsed),
                paceText: averagePaceText(distanceKM: 1, elapsed: max(splitElapsed, 1))
            )
            metrics.splits.append(split)
            lastSplitElapsed = metrics.movingTime
            lastSplitKM = km
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
        switch authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            if !isPaused {
                manager.startUpdatingLocation()
            }
        case .denied, .restricted:
            isAutoPaused = false
            manager.stopUpdatingLocation()
        case .notDetermined:
            break
        @unknown default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard !isPaused else { return }

        for location in locations {
            guard location.horizontalAccuracy > 0, location.horizontalAccuracy <= 25 else { continue }
            guard abs(location.timestamp.timeIntervalSinceNow) < 10 else { continue }

            region = MKCoordinateRegion(center: location.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01))

            let point = RunRoutePoint(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                timestamp: location.timestamp
            )

            if startLocation == nil {
                startLocation = location
                appendRoutePointIfNeeded(point, minimumTimeInterval: 0)
            }

            if let lastLocation {
                let deltaMeters = location.distance(from: lastLocation)
                let time = location.timestamp.timeIntervalSince(lastLocation.timestamp)

                if deltaMeters < 3 {
                    stationarySeconds += max(time, 0)
                    lastInstantSpeed = 0
                    if stationarySeconds >= 10 {
                        isAutoPaused = true
                    }
                    appendRoutePointIfNeeded(point, minimumTimeInterval: 1)
                    self.lastLocation = location
                    metrics.movingTime = movingElapsed
                    metrics.averagePaceText = averagePaceText(distanceKM: metrics.distanceKM, elapsed: max(movingElapsed, 1))
                    metrics.currentPaceText = currentPaceText()
                    registerSplitsIfNeeded()
                    continue
                }

                guard deltaMeters <= 80 else {
                    self.lastLocation = location
                    continue
                }

                if time > 0 {
                    let speed = deltaMeters / time
                    guard speed <= 6.5 else {
                        self.lastLocation = location
                        continue
                    }
                    lastInstantSpeed = speed
                    movingElapsed += time
                }

                stationarySeconds = 0
                if isAutoPaused {
                    isAutoPaused = false
                }
                metrics.distanceKM += deltaMeters / 1000
            }

            self.lastLocation = location
            appendRoutePointIfNeeded(point, minimumTimeInterval: 1)
            metrics.movingTime = movingElapsed
            metrics.averagePaceText = averagePaceText(distanceKM: metrics.distanceKM, elapsed: max(movingElapsed, 1))
            metrics.currentPaceText = currentPaceText()
            registerSplitsIfNeeded()
        }
    }

    private func appendRoutePointIfNeeded(_ point: RunRoutePoint, minimumTimeInterval: TimeInterval) {
        guard let lastPoint = metrics.route.last else {
            metrics.route.append(point)
            return
        }

        let coordinateChanged = lastPoint.latitude != point.latitude || lastPoint.longitude != point.longitude
        let enoughTimeElapsed = point.timestamp.timeIntervalSince(lastPoint.timestamp) >= minimumTimeInterval

        if coordinateChanged || enoughTimeElapsed {
            metrics.route.append(point)
        }
    }
}
