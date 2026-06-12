import Foundation
import ComposableArchitecture

struct DingMatchingEngine {
    var eligibleEncounters: @Sendable (_ dingOn: Bool, _ runCompleted: Bool, _ filter: DingFilter, _ encounters: [Encounter]) -> [Encounter]
    var matchResult: @Sendable (_ selectedIDs: [UUID], _ summary: DingSummary) -> MatchResult?
}

extension DingMatchingEngine: DependencyKey {
    static let liveValue = DingMatchingEngine(
        eligibleEncounters: { dingOn, runCompleted, filter, encounters in
            guard dingOn, runCompleted else { return [] }
            return encounters.filter {
                let distanceMatches = $0.distanceApartKM <= 0 || $0.distanceApartKM <= filter.maxDistanceKM
                let minutesMatches = $0.encounterMinutes <= 0 || $0.encounterMinutes >= filter.minimumEncounterMinutes
                return distanceMatches
                    && minutesMatches
                    && preferenceMatches(filter.preference, gender: $0.runner.gender)
            }
        },
        matchResult: { selectedIDs, summary in
            let likedByThem = Set(summary.received.map(\.id))
            guard let matchedID = selectedIDs.first(where: { likedByThem.contains($0) }) else { return nil }
            return summary.matches.first(where: { $0.runner.id == summary.candidates.first(where: { $0.id == matchedID })?.runner.id })
        }
    )
}

extension DependencyValues {
    var dingMatchingEngine: DingMatchingEngine {
        get { self[DingMatchingEngine.self] }
        set { self[DingMatchingEngine.self] = newValue }
    }
}

private func preferenceMatches(_ preference: GenderPreference, gender: RunnerGender?) -> Bool {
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
