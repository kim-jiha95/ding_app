import Foundation
import CoreLocation

struct AuthSession: Equatable, Codable {
    var userID: UUID
    var username: String
    var accessToken: String
    var refreshToken: String?
    var hasCompletedOnboarding: Bool
    var preference: GenderPreference
}

enum GenderPreference: String, CaseIterable, Codable, Equatable {
    case women = "Women"
    case men = "Men"
    case everyone = "Everyone"
}

enum RunnerGender: String, Codable, Equatable {
    case woman = "Woman"
    case man = "Man"

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? ""
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "woman", "women", "female", "f":
            self = .woman
        case "man", "men", "male", "m":
            self = .man
        default:
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported RunnerGender: \(raw)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

struct UserProfile: Equatable, Codable {
    var id: UUID
    var name: String
    var level: Int
    var bio: String
    var totalDistance: Double
    var longestRun: Double
    var averagePace: String
    var currentStreak: Int
}

struct DashboardStats: Equatable, Codable {
    var weeklyDistance: Double
    var monthlyDistance: Double
    var recentRuns: [RunRecord]
}

struct RunRecord: Equatable, Codable, Identifiable {
    var id: UUID
    var distanceKM: Double
    var duration: String
    var averagePace: String
    var calories: Int
    var dateLabel: String
    var route: [RunRoutePoint] = []
    var splits: [LiveRunSplit] = []
}

struct RunRoutePoint: Equatable, Codable, Identifiable {
    var id: UUID = UUID()
    var latitude: Double
    var longitude: Double
    var timestamp: Date = .now

    init(id: UUID = UUID(), latitude: Double, longitude: Double, timestamp: Date = .now) {
        self.id = id
        self.latitude = latitude
        self.longitude = longitude
        self.timestamp = timestamp
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        self.id = container.decodeUUID(["id"]) ?? UUID()
        self.latitude = container.decodeDouble(["latitude", "lat"]) ?? 0
        self.longitude = container.decodeDouble(["longitude", "lng", "lon"]) ?? 0
        self.timestamp = container.decodeValue(["timestamp"], as: Date.self)
            ?? container.decodeISO8601Date(["timestamp"])
            ?? container.decodeUnixDate(["timestamp", "ts"])
            ?? .now
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        try container.encode(id, forKey: .id)
        try container.encode(latitude, forKey: .latitude)
        try container.encode(longitude, forKey: .longitude)
        try container.encode(formatter.string(from: timestamp), forKey: .timestamp)
    }

    private enum CodingKeys: String, CodingKey {
        case id, latitude, longitude, timestamp
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

struct LiveRunSplit: Equatable, Codable, Identifiable {
    var id: UUID
    var kilometer: Int
    var splitTime: String
    var paceText: String
}

struct LiveRunMetrics: Equatable, Codable {
    var distanceKM: Double
    var elapsedTime: TimeInterval
    var movingTime: TimeInterval
    var averagePaceText: String
    var currentPaceText: String
    var route: [RunRoutePoint]
    var splits: [LiveRunSplit]

    static let empty = LiveRunMetrics(distanceKM: 0, elapsedTime: 0, movingTime: 0, averagePaceText: "--'--/km", currentPaceText: "--'--/km", route: [], splits: [])
}

struct RunnerProfile: Equatable, Codable {
    var id: UUID
    var displayName: String
    var age: Int
    var badge: String
    var intro: String
    var gender: RunnerGender?

    init(id: UUID, displayName: String, age: Int, badge: String, intro: String, gender: RunnerGender?) {
        self.id = id
        self.displayName = displayName
        self.age = age
        self.badge = badge
        self.intro = intro
        self.gender = gender
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        self.id = container.decodeUUID(["id", "runnerId", "runner_id"]) ?? UUID()
        self.displayName = container.decodeString(["displayName", "display_name", "name", "username"]) ?? "Runner"
        self.age = container.decodeInt(["age"]) ?? 0
        self.badge = container.decodeString(["badge", "levelBadge", "level_badge"]) ?? ""
        self.intro = container.decodeString(["intro", "bio", "description"]) ?? ""
        self.gender = container.decodeValue(["gender", "sex"], as: RunnerGender.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(displayName, forKey: .displayName)
        try container.encode(age, forKey: .age)
        try container.encode(badge, forKey: .badge)
        try container.encode(intro, forKey: .intro)
        try container.encodeIfPresent(gender, forKey: .gender)
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, age, badge, intro, gender
    }
}

struct Encounter: Equatable, Codable, Identifiable {
    var id: UUID
    var runner: RunnerProfile
    var place: String
    var averagePace: String
    var encounterMinutes: Int
    var distanceApartKM: Double
    var likedYou: Bool
    var latitude: Double
    var longitude: Double

    init(id: UUID, runner: RunnerProfile, place: String, averagePace: String, encounterMinutes: Int, distanceApartKM: Double, likedYou: Bool, latitude: Double, longitude: Double) {
        self.id = id
        self.runner = runner
        self.place = place
        self.averagePace = averagePace
        self.encounterMinutes = encounterMinutes
        self.distanceApartKM = distanceApartKM
        self.likedYou = likedYou
        self.latitude = latitude
        self.longitude = longitude
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        self.id = container.decodeUUID(["id", "encounterId", "encounter_id"]) ?? UUID()
        self.runner = container.decodeValue(["runner", "user", "profile"], as: RunnerProfile.self)
            ?? RunnerProfile(id: UUID(), displayName: "Runner", age: 0, badge: "", intro: "", gender: nil)
        self.place = container.decodeString(["place", "location", "address", "title"]) ?? "Unknown"
        self.averagePace = container.decodeString(["averagePace", "average_pace", "pace"]) ?? "--'--/km"
        self.encounterMinutes = container.decodeInt(["encounterMinutes", "encounter_minutes", "minutes", "durationMinutes", "duration_minutes"]) ?? 0
        self.distanceApartKM = container.decodeDouble(["distanceApartKM", "distance_apart_km", "distanceKM", "distance_km", "distanceApart"]) ?? 0
        self.likedYou = container.decodeBool(["likedYou", "liked_you", "isLikedYou"]) ?? false
        self.latitude = container.decodeDouble(["latitude", "lat"]) ?? 0
        self.longitude = container.decodeDouble(["longitude", "lng", "lon"]) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(runner, forKey: .runner)
        try container.encode(place, forKey: .place)
        try container.encode(averagePace, forKey: .averagePace)
        try container.encode(encounterMinutes, forKey: .encounterMinutes)
        try container.encode(distanceApartKM, forKey: .distanceApartKM)
        try container.encode(likedYou, forKey: .likedYou)
        try container.encode(latitude, forKey: .latitude)
        try container.encode(longitude, forKey: .longitude)
    }

    private enum CodingKeys: String, CodingKey {
        case id, runner, place, averagePace, encounterMinutes, distanceApartKM, likedYou, latitude, longitude
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

struct MatchResult: Equatable, Codable {
    var id: UUID
    var runner: RunnerProfile
    var matchedAt: String
    var conversationUnlocked: Bool

    init(id: UUID, runner: RunnerProfile, matchedAt: String, conversationUnlocked: Bool) {
        self.id = id
        self.runner = runner
        self.matchedAt = matchedAt
        self.conversationUnlocked = conversationUnlocked
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        self.id = container.decodeUUID(["id", "matchId", "match_id"]) ?? UUID()
        self.runner = container.decodeValue(["runner", "user", "profile"], as: RunnerProfile.self)
            ?? RunnerProfile(id: UUID(), displayName: "Runner", age: 0, badge: "", intro: "", gender: nil)
        self.matchedAt = container.decodeString(["matchedAt", "matched_at", "createdAt", "created_at"]) ?? ""
        self.conversationUnlocked = container.decodeBool(["conversationUnlocked", "conversation_unlocked", "chatUnlocked", "chat_unlocked"]) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(runner, forKey: .runner)
        try container.encode(matchedAt, forKey: .matchedAt)
        try container.encode(conversationUnlocked, forKey: .conversationUnlocked)
    }

    private enum CodingKeys: String, CodingKey {
        case id, runner, matchedAt, conversationUnlocked
    }
}

struct DingSummary: Equatable, Codable {
    var encounters: Int
    var sentCount: Int
    var matchCount: Int
    var topLocations: Int
    var received: [Encounter]
    var candidates: [Encounter]
    var matches: [MatchResult]

    init(encounters: Int, sentCount: Int, matchCount: Int, topLocations: Int, received: [Encounter], candidates: [Encounter], matches: [MatchResult]) {
        self.encounters = encounters
        self.sentCount = sentCount
        self.matchCount = matchCount
        self.topLocations = topLocations
        self.received = received
        self.candidates = candidates
        self.matches = matches
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        let candidates = container.decodeArray(["candidates", "encounters", "data"], as: Encounter.self) ?? []
        let received = container.decodeArray(["received", "receivedLikes", "received_likes", "likedYou", "liked_you"], as: Encounter.self) ?? []
        let matches = container.decodeArray(["matches", "matched", "data"], as: MatchResult.self) ?? []
        self.encounters = container.decodeInt(["encounters", "encounterCount", "encounter_count"]) ?? candidates.count
        self.sentCount = container.decodeInt(["sentCount", "sent_count", "dingsSent", "dings_sent"]) ?? 0
        self.matchCount = container.decodeInt(["matchCount", "match_count"]) ?? matches.count
        self.topLocations = container.decodeInt(["topLocations", "top_locations"]) ?? 0
        self.received = received
        self.candidates = candidates
        self.matches = matches
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(encounters, forKey: .encounters)
        try container.encode(sentCount, forKey: .sentCount)
        try container.encode(matchCount, forKey: .matchCount)
        try container.encode(topLocations, forKey: .topLocations)
        try container.encode(received, forKey: .received)
        try container.encode(candidates, forKey: .candidates)
        try container.encode(matches, forKey: .matches)
    }

    private enum CodingKeys: String, CodingKey {
        case encounters, sentCount, matchCount, topLocations, received, candidates, matches
    }
}

struct DingFilter: Equatable, Codable {
    var maxDistanceKM: Double
    var minimumEncounterMinutes: Int
    var preference: GenderPreference

    static let `default` = DingFilter(maxDistanceKM: 0.6, minimumEncounterMinutes: 0, preference: .everyone)
}

struct ChatParticipant: Equatable, Codable, Identifiable {
    var id: UUID
    var displayName: String
    var isOnline: Bool
}

struct ChatThread: Equatable, Codable, Identifiable {
    var id: UUID
    var participant: ChatParticipant
    var preview: String
    var messages: [ChatMessage]
    var unreadCount: Int
}

struct ChatMessage: Equatable, Codable, Identifiable {
    var id: UUID
    var senderID: UUID
    var body: String
    var timestamp: String

    func isMine(currentUserID: UUID) -> Bool {
        senderID == currentUserID
    }
}

struct CrewMember: Equatable, Codable, Identifiable {
    var id: UUID
    var name: String
    var todayDistanceKM: Double
    var isCurrentUser: Bool
}

struct CrewRoom: Equatable, Codable, Identifiable {
    var id: UUID
    var title: String
    var goalKM: Double
    var inviteCode: String
    var createdAt: Date
    var members: [CrewMember]

    var totalDistanceKM: Double {
        members.reduce(0) { $0 + $1.todayDistanceKM }
    }

    var progress: Double {
        guard goalKM > 0 else { return 0 }
        return min(totalDistanceKM / goalKM, 1)
    }

    var remainingKM: Double {
        max(goalKM - totalDistanceKM, 0)
    }

    var isCompleted: Bool {
        totalDistanceKM >= goalKM
    }

    var maxMemberCount: Int { 10 }

    var canInviteMore: Bool {
        members.count < maxMemberCount
    }
}

private struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init?(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(intValue: Int) {
        self.stringValue = "\(intValue)"
        self.intValue = intValue
    }

    init(_ string: String) {
        self.stringValue = string
        self.intValue = nil
    }
}

private extension KeyedDecodingContainer where K == AnyCodingKey {
    func decodeString(_ keys: [String]) -> String? {
        for key in keys {
            let codingKey = AnyCodingKey(key)
            if let value = try? decodeIfPresent(String.self, forKey: codingKey) {
                return value
            }
        }
        return nil
    }

    func decodeInt(_ keys: [String]) -> Int? {
        for key in keys {
            let codingKey = AnyCodingKey(key)
            if let value = try? decodeIfPresent(Int.self, forKey: codingKey) {
                return value
            }
            if let value = try? decodeIfPresent(Double.self, forKey: codingKey) {
                return Int(value)
            }
            if let value = try? decodeIfPresent(String.self, forKey: codingKey), let intValue = Int(value) {
                return intValue
            }
        }
        return nil
    }

    func decodeDouble(_ keys: [String]) -> Double? {
        for key in keys {
            let codingKey = AnyCodingKey(key)
            if let value = try? decodeIfPresent(Double.self, forKey: codingKey) {
                return value
            }
            if let value = try? decodeIfPresent(Int.self, forKey: codingKey) {
                return Double(value)
            }
            if let value = try? decodeIfPresent(String.self, forKey: codingKey), let doubleValue = Double(value) {
                return doubleValue
            }
        }
        return nil
    }

    func decodeBool(_ keys: [String]) -> Bool? {
        for key in keys {
            let codingKey = AnyCodingKey(key)
            if let value = try? decodeIfPresent(Bool.self, forKey: codingKey) {
                return value
            }
            if let value = try? decodeIfPresent(Int.self, forKey: codingKey) {
                return value != 0
            }
            if let value = try? decodeIfPresent(String.self, forKey: codingKey) {
                switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "true", "1", "yes", "y": return true
                case "false", "0", "no", "n": return false
                default: break
                }
            }
        }
        return nil
    }

    func decodeUUID(_ keys: [String]) -> UUID? {
        for key in keys {
            let codingKey = AnyCodingKey(key)
            if let value = try? decodeIfPresent(UUID.self, forKey: codingKey) {
                return value
            }
            if let value = try? decodeIfPresent(String.self, forKey: codingKey), let uuid = UUID(uuidString: value) {
                return uuid
            }
        }
        return nil
    }

    func decodeValue<T: Decodable>(_ keys: [String], as type: T.Type) -> T? {
        for key in keys {
            if let value = try? decodeIfPresent(T.self, forKey: AnyCodingKey(key)) {
                return value
            }
        }
        return nil
    }

    func decodeISO8601Date(_ keys: [String]) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        for key in keys {
            let codingKey = AnyCodingKey(key)
            if let value = try? decodeIfPresent(String.self, forKey: codingKey) {
                if let date = formatter.date(from: value) {
                    return date
                }
                let fallback = ISO8601DateFormatter()
                if let date = fallback.date(from: value) {
                    return date
                }
            }
        }
        return nil
    }

    func decodeUnixDate(_ keys: [String]) -> Date? {
        for key in keys {
            let codingKey = AnyCodingKey(key)
            if let seconds = try? decodeIfPresent(Double.self, forKey: codingKey) {
                return Date(timeIntervalSince1970: seconds > 10_000_000_000 ? seconds / 1000 : seconds)
            }
            if let seconds = try? decodeIfPresent(Int.self, forKey: codingKey) {
                let value = Double(seconds)
                return Date(timeIntervalSince1970: value > 10_000_000_000 ? value / 1000 : value)
            }
            if let text = try? decodeIfPresent(String.self, forKey: codingKey), let value = Double(text) {
                return Date(timeIntervalSince1970: value > 10_000_000_000 ? value / 1000 : value)
            }
        }
        return nil
    }

    func decodeArray<T: Decodable>(_ keys: [String], as type: T.Type) -> [T]? {
        for key in keys {
            if let value = try? decodeIfPresent([T].self, forKey: AnyCodingKey(key)) {
                return value
            }
        }
        return nil
    }
}

enum MainTab: String, CaseIterable, Equatable {
    case home
    case activity
    case profile
}

enum RunPhase: Equatable {
    case ready
    case running
    case paused
    case summary
    case dingResults
    case sendDing
    case match
}

enum AppFormatter {
    static func duration(_ time: TimeInterval) -> String {
        let minutes = Int(time) / 60
        let seconds = Int(time) % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    static func runDateLabel(from date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return "Today"
        }
        if calendar.isDateInYesterday(date) {
            return "Yesterday"
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d"
        return formatter.string(from: date)
    }

    static func chatTimestamp(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
