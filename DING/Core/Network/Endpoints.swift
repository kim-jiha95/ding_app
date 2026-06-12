import Foundation

struct Endpoints {
    static let baseURL = Environment.current.baseURL

    struct Auth {
        static let signup = "\(baseURL)/auth/signup"
        static let login = "\(baseURL)/auth/login"
        static let refresh = "\(baseURL)/auth/refresh"
        static let bootstrap = "\(baseURL)/auth/bootstrap"
        static let preference = "\(baseURL)/auth/preference"
    }

    struct Run {
        static let dashboard = "\(baseURL)/runs/dashboard"
        static let activity = "\(baseURL)/runs/activity"
        static let finish = "\(baseURL)/runs/finish"
    }

    struct Ding {
        static let summary = "\(baseURL)/ding/summary"
        static let send = "\(baseURL)/ding/send"
    }

    struct Chat {
        static let threads = "\(baseURL)/chat/threads"
        static func thread(_ id: UUID) -> String { "\(threads)/\(id.uuidString.lowercased())" }
    }

    struct Profile {
        static let me = "\(baseURL)/profile/me"
        static let deviceTokens = "\(me)/device-tokens"
    }
}

extension Endpoints {
    enum Environment {
        case debug
        case staging
        case production

        static var current: Environment {
            let process = ProcessInfo.processInfo
            if let override = process.environment["DING_BASE_URL"], !override.isEmpty {
                return .debug
            }
#if DEBUG
            return .debug
#else
            return .production
#endif
        }

        var baseURL: String {
            let process = ProcessInfo.processInfo
            if let override = process.environment["DING_BASE_URL"], !override.isEmpty {
                return override
            }
            switch self {
            case .debug:
                return "https://dingserver-production.up.railway.app"
            case .staging:
                return "https://dingserver-production.up.railway.app"
            case .production:
                return "https://dingserver-production.up.railway.app"
            }
        }
    }
}
