import Foundation
import ComposableArchitecture

struct SocialStorage {
    var loadThreads: @Sendable () -> [ChatThread]
    var saveThreads: @Sendable ([ChatThread]) -> Void
    var loadMatches: @Sendable () -> [MatchResult]
    var saveMatches: @Sendable ([MatchResult]) -> Void
    var loadDingFilter: @Sendable () -> DingFilter?
    var saveDingFilter: @Sendable (DingFilter) -> Void
    var loadCrewRooms: @Sendable () -> [CrewRoom]
    var saveCrewRooms: @Sendable ([CrewRoom]) -> Void
}

extension SocialStorage: DependencyKey {
    static let liveValue = SocialStorage(
        loadThreads: {
            guard let data = UserDefaults.standard.data(forKey: SocialStorageKeys.threads) else { return [] }
            return (try? JSONDecoder().decode([ChatThread].self, from: data)) ?? []
        },
        saveThreads: { threads in
            guard let data = try? JSONEncoder().encode(threads) else { return }
            UserDefaults.standard.set(data, forKey: SocialStorageKeys.threads)
        },
        loadMatches: {
            guard let data = UserDefaults.standard.data(forKey: SocialStorageKeys.matches) else { return [] }
            return (try? JSONDecoder().decode([MatchResult].self, from: data)) ?? []
        },
        saveMatches: { matches in
            guard let data = try? JSONEncoder().encode(matches) else { return }
            UserDefaults.standard.set(data, forKey: SocialStorageKeys.matches)
        },
        loadDingFilter: {
            guard let data = UserDefaults.standard.data(forKey: SocialStorageKeys.filter) else { return nil }
            guard let decoded = try? JSONDecoder().decode(DingFilter.self, from: data) else { return nil }
            let sanitized = sanitizeDingFilter(decoded)
            if sanitized != decoded, let migrated = try? JSONEncoder().encode(sanitized) {
                UserDefaults.standard.set(migrated, forKey: SocialStorageKeys.filter)
                debugLogDingFilterMigration(from: decoded, to: sanitized)
            }
            return sanitized
        },
        saveDingFilter: { filter in
            guard let data = try? JSONEncoder().encode(filter) else { return }
            UserDefaults.standard.set(data, forKey: SocialStorageKeys.filter)
        },
        loadCrewRooms: {
            guard let data = UserDefaults.standard.data(forKey: SocialStorageKeys.crewRooms) else { return [] }
            return (try? JSONDecoder().decode([CrewRoom].self, from: data)) ?? []
        },
        saveCrewRooms: { rooms in
            guard let data = try? JSONEncoder().encode(rooms) else { return }
            UserDefaults.standard.set(data, forKey: SocialStorageKeys.crewRooms)
        }
    )
}

private enum SocialStorageKeys {
    static let threads = "ding.threads"
    static let matches = "ding.matches"
    static let filter = "ding.filter"
    static let crewRooms = "ding.crew.rooms"
}

extension DependencyValues {
    var socialStorage: SocialStorage {
        get { self[SocialStorage.self] }
        set { self[SocialStorage.self] = newValue }
    }
}

private func sanitizeDingFilter(_ filter: DingFilter) -> DingFilter {
    let migratedFromOldDefault = filter.maxDistanceKM == 0.6
        && filter.minimumEncounterMinutes == 5
        && filter.preference == .women

    if migratedFromOldDefault {
        return .default
    }

    return DingFilter(
        maxDistanceKM: min(max(filter.maxDistanceKM, 0.1), 1.0),
        minimumEncounterMinutes: min(max(filter.minimumEncounterMinutes, 0), 20),
        preference: filter.preference
    )
}

private func debugLogDingFilterMigration(from old: DingFilter, to new: DingFilter) {
    #if DEBUG
    print("[DING filter] migrated from {distance:\(old.maxDistanceKM), minMinutes:\(old.minimumEncounterMinutes), preference:\(old.preference.rawValue)} to {distance:\(new.maxDistanceKM), minMinutes:\(new.minimumEncounterMinutes), preference:\(new.preference.rawValue)}")
    #endif
}
