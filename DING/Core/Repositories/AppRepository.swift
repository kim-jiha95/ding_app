import Foundation
import ComposableArchitecture

struct AppRepository {
    var signup: @Sendable (_ email: String, _ password: String, _ username: String) async throws -> (AuthSession, UserProfile)
    var login: @Sendable (_ email: String, _ password: String) async throws -> (AuthSession, UserProfile)
    var bootstrap: @Sendable () async throws -> (AuthSession, UserProfile)
    var updatePreference: @Sendable (_ preference: GenderPreference) async throws -> AuthSession
    var dashboard: @Sendable () async throws -> DashboardStats
    var activity: @Sendable () async throws -> [RunRecord]
    var finishRun: @Sendable (LiveRunMetrics) async throws -> RunRecord
    var dingSummary: @Sendable (_ dingOn: Bool, _ runCompleted: Bool, _ filter: DingFilter) async throws -> DingSummary
    var sendDings: @Sendable (_ selectedIDs: [UUID], _ summary: DingSummary) async throws -> MatchResult?
    var chatThreads: @Sendable () async throws -> [ChatThread]
    var saveThreads: @Sendable (_ threads: [ChatThread]) async -> Void
    var upsertChatThread: @Sendable (_ thread: ChatThread) async -> ChatThread
    var profile: @Sendable () async throws -> UserProfile
    var updateProfile: @Sendable (_ name: String, _ bio: String) async throws -> UserProfile
}

extension AppRepository: DependencyKey {
    static let liveValue = AppRepository(
        signup: { email, password, username in
            @Dependency(\.apiClient) var apiClient
            return try await apiClient.signup(email, password, username)
        },
        login: { email, password in
            @Dependency(\.apiClient) var apiClient
            return try await apiClient.login(email, password)
        },
        bootstrap: {
            @Dependency(\.apiClient) var apiClient

            // Server response is source of truth.
            let (session, profile) = try await apiClient.loadBootstrap()
            return (session, profile)
        },
        updatePreference: { preference in
            @Dependency(\.apiClient) var apiClient
            return try await apiClient.updatePreference(preference)
        },
        dashboard: {
            @Dependency(\.persistenceClient) var persistenceClient
            return try await persistenceClient.fetchDashboardStats()
        },
        activity: {
            @Dependency(\.persistenceClient) var persistenceClient
            return try await persistenceClient.fetchRuns()
        },
        finishRun: { metrics in
            @Dependency(\.apiClient) var apiClient
            @Dependency(\.persistenceClient) var persistenceClient
            let run = try await apiClient.finishRun(metrics)
            try await persistenceClient.saveRun(run)
            return run
        },
        dingSummary: { dingOn, runCompleted, filter in
            @Dependency(\.apiClient) var apiClient
            @Dependency(\.dingMatchingEngine) var engine
            @Dependency(\.socialStorage) var socialStorage
            let remoteSummary = try await apiClient.fetchDingSummary()
            #if DEBUG
            let summary = runCompleted ? summaryWithMockMatch(remoteSummary) : remoteSummary
            #else
            let summary = remoteSummary
            #endif
            let filtered = engine.eligibleEncounters(dingOn, runCompleted, filter, summary.candidates)
            let runnerIDs = Set(filtered.map(\.runner.id))
            let ids = Set(filtered.map(\.id))
            let received = summary.received.filter { ids.contains($0.id) || runnerIDs.contains($0.runner.id) || $0.likedYou }
            let matches = summary.matches.filter { runnerIDs.contains($0.runner.id) }
            debugLogDingSummary(summary: summary, filtered: filtered, filter: filter, dingOn: dingOn, runCompleted: runCompleted)
            socialStorage.saveMatches(matches)
            return DingSummary(
                encounters: filtered.count,
                sentCount: min(summary.sentCount, filtered.count),
                matchCount: matches.count,
                topLocations: filtered.isEmpty ? 0 : min(summary.topLocations, filtered.count),
                received: received,
                candidates: filtered,
                matches: matches
            )
        },
        sendDings: { selectedIDs, summary in
            @Dependency(\.apiClient) var apiClient
            @Dependency(\.socialStorage) var socialStorage

            let match = try await apiClient.sendDings(selectedIDs)
            if let match {
                var matches = socialStorage.loadMatches()
                if !matches.contains(where: { $0.id == match.id }) {
                    matches.insert(match, at: 0)
                    socialStorage.saveMatches(matches)
                }
            }
            return match
        },
        chatThreads: {
            @Dependency(\.apiClient) var apiClient
            @Dependency(\.socialStorage) var socialStorage
            let remote = try await apiClient.fetchChatThreads()
            socialStorage.saveThreads(remote)
            return remote
        },
        saveThreads: { threads in
            @Dependency(\.socialStorage) var socialStorage
            @Dependency(\.apiClient) var apiClient
            socialStorage.saveThreads(threads)
            for thread in threads {
                _ = try? await apiClient.saveThread(thread)
            }
        },
        upsertChatThread: { thread in
            @Dependency(\.socialStorage) var socialStorage
            @Dependency(\.apiClient) var apiClient
            var threads = socialStorage.loadThreads()
            if let index = threads.firstIndex(where: { $0.id == thread.id || $0.participant.id == thread.participant.id }) {
                threads[index] = thread
            } else {
                threads.insert(thread, at: 0)
            }
            socialStorage.saveThreads(threads)
            _ = try? await apiClient.saveThread(thread)
            return thread
        },
        profile: {
            @Dependency(\.apiClient) var apiClient
            return try await apiClient.fetchProfile()
        },
        updateProfile: { name, bio in
            @Dependency(\.apiClient) var apiClient
            return try await apiClient.updateProfile(name, bio)
        }
    )
}

extension DependencyValues {
    var appRepository: AppRepository {
        get { self[AppRepository.self] }
        set { self[AppRepository.self] = newValue }
    }
}

#if DEBUG
private func summaryWithMockMatch(_ summary: DingSummary) -> DingSummary {
    let hasRealData = !summary.candidates.isEmpty || !summary.received.isEmpty || !summary.matches.isEmpty
    guard !hasRealData else { return summary }

    let mockRunnerID = UUID(uuidString: "11111111-1111-1111-1111-111111111111") ?? UUID()
    let mockEncounterID = UUID(uuidString: "22222222-2222-2222-2222-222222222222") ?? UUID()

    let runner = RunnerProfile(
        id: mockRunnerID,
        displayName: "매칭 테스트 러너",
        age: 29,
        badge: "🔥 테스트 매치",
        intro: "매칭 플로우 확인용 목데이터예요. 러닝 끝나고 같이 쿨다운할래요?",
        gender: nil
    )

    let encounter = Encounter(
        id: mockEncounterID,
        runner: runner,
        place: "한강공원",
        averagePace: "5'18/km",
        encounterMinutes: 12,
        distanceApartKM: 0.2,
        likedYou: false,
        latitude: 37.5283,
        longitude: 126.9326
    )

    return DingSummary(
        encounters: 1,
        sentCount: 0,
        matchCount: 0,
        topLocations: 1,
        received: [],
        candidates: [encounter],
        matches: []
    )
}
#endif

private func debugLogDingSummary(summary: DingSummary, filtered: [Encounter], filter: DingFilter, dingOn: Bool, runCompleted: Bool) {
    #if DEBUG
    let filteredIDs = Set(filtered.map(\.id))
    print("[DING summary] dingOn=\(dingOn) runCompleted=\(runCompleted) filter={distance:\(filter.maxDistanceKM), minMinutes:\(filter.minimumEncounterMinutes), preference:\(filter.preference.rawValue)} raw={candidates:\(summary.candidates.count), received:\(summary.received.count), matches:\(summary.matches.count), sent:\(summary.sentCount), topLocations:\(summary.topLocations)} filtered={candidates:\(filtered.count)}")
    for encounter in summary.candidates {
        let gender = encounter.runner.gender?.rawValue ?? "nil"
        let reasons = debugRejectionReasons(encounter: encounter, filter: filter, dingOn: dingOn, runCompleted: runCompleted)
        let reasonsText = reasons.isEmpty ? "[]" : reasons.joined(separator: ",")
        let result = filteredIDs.contains(encounter.id) ? "PASS" : "FAIL"
        print("[DING candidate] result=\(result) id=\(encounter.id.uuidString.lowercased()) runner=\(encounter.runner.displayName) distanceKM=\(encounter.distanceApartKM) minutes=\(encounter.encounterMinutes) gender=\(gender) likedYou=\(encounter.likedYou) reasons=\(reasonsText)")
    }
    #endif
}

private func debugRejectionReasons(encounter: Encounter, filter: DingFilter, dingOn: Bool, runCompleted: Bool) -> [String] {
    var reasons: [String] = []

    if !dingOn {
        reasons.append("dingOff")
    }
    if !runCompleted {
        reasons.append("runNotCompleted")
    }
    if encounter.distanceApartKM > 0, encounter.distanceApartKM > filter.maxDistanceKM {
        reasons.append("distance>\(filter.maxDistanceKM)")
    }
    if encounter.encounterMinutes > 0, encounter.encounterMinutes < filter.minimumEncounterMinutes {
        reasons.append("minutes<\(filter.minimumEncounterMinutes)")
    }
    if !debugPreferenceMatches(filter.preference, gender: encounter.runner.gender) {
        reasons.append("genderMismatch")
    }

    return reasons
}

private func debugPreferenceMatches(_ preference: GenderPreference, gender: RunnerGender?) -> Bool {
    guard let gender else { return true }
    switch preference {
    case .everyone:
        return true
    case .women:
        return gender == .woman
    case .men:
        return gender == .man
    }
}
