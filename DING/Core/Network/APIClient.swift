import Foundation
import ComposableArchitecture

struct APIClient {
    var signup: @Sendable (_ email: String, _ password: String, _ username: String) async throws -> (AuthSession, UserProfile)
    var login: @Sendable (_ email: String, _ password: String) async throws -> (AuthSession, UserProfile)
    var refreshSession: @Sendable () async throws -> AuthSession
    var loadBootstrap: @Sendable () async throws -> (AuthSession, UserProfile)
    var updatePreference: @Sendable (_ preference: GenderPreference) async throws -> AuthSession
    var fetchDashboard: @Sendable () async throws -> DashboardStats
    var fetchActivity: @Sendable () async throws -> [RunRecord]
    var finishRun: @Sendable (LiveRunMetrics) async throws -> RunRecord
    var fetchDingSummary: @Sendable () async throws -> DingSummary
    var sendDings: @Sendable ([UUID]) async throws -> MatchResult?
    var fetchChatThreads: @Sendable () async throws -> [ChatThread]
    var saveThread: @Sendable (ChatThread) async throws -> ChatThread
    var fetchProfile: @Sendable () async throws -> UserProfile
    var updateProfile: @Sendable (_ name: String, _ bio: String) async throws -> UserProfile
}

extension APIClient: DependencyKey {
    static let liveValue = APIClient(
        signup: { email, password, username in
            struct Response: Codable { let session: AuthSession; let profile: UserProfile }
            let response: Response = try await Network.perform(url: Endpoints.Auth.signup, method: "POST", body: ["email": email, "password": password, "username": username], token: nil)
            return (response.session, response.profile)
        },
        login: { email, password in
            struct Response: Codable { let session: AuthSession; let profile: UserProfile }
            let response: Response = try await Network.perform(url: Endpoints.Auth.login, method: "POST", body: ["email": email, "password": password], token: nil)
            return (response.session, response.profile)
        },
        refreshSession: {
            @Dependency(\.sessionStorage) var sessionStorage
            return try await Network.refreshSession(sessionStorage: sessionStorage)
        },
        loadBootstrap: {
            @Dependency(\.sessionStorage) var sessionStorage
            struct BootstrapResponse: Codable { var session: AuthSession; var profile: UserProfile }
            let response: BootstrapResponse = try await Network.performAuthorized(url: Endpoints.Auth.bootstrap, method: "GET", body: Optional<String>.none, sessionStorage: sessionStorage)
            return (response.session, response.profile)
        },
        updatePreference: { preference in
            @Dependency(\.sessionStorage) var sessionStorage
            return try await Network.performAuthorized(url: Endpoints.Auth.preference, method: "PATCH", body: ["preference": preference.rawValue], sessionStorage: sessionStorage)
        },
        fetchDashboard: {
            @Dependency(\.sessionStorage) var sessionStorage
            return try await Network.performAuthorized(url: Endpoints.Run.dashboard, method: "GET", body: Optional<String>.none, sessionStorage: sessionStorage)
        },
        fetchActivity: {
            @Dependency(\.sessionStorage) var sessionStorage
            return try await Network.performAuthorized(url: Endpoints.Run.activity, method: "GET", body: Optional<String>.none, sessionStorage: sessionStorage)
        },
        finishRun: { metrics in
            @Dependency(\.sessionStorage) var sessionStorage
            let run = RunRecord(
                id: UUID(),
                distanceKM: max(metrics.distanceKM, 0),
                duration: AppFormatter.duration(metrics.elapsedTime),
                averagePace: metrics.averagePaceText,
                calories: Int(max(metrics.distanceKM, 0) * 68),
                dateLabel: AppFormatter.runDateLabel(from: .now),
                route: metrics.route,
                splits: metrics.splits
            )
            return try await Network.performAuthorized(url: Endpoints.Run.finish, method: "POST", body: run, sessionStorage: sessionStorage)
        },
        fetchDingSummary: {
            @Dependency(\.sessionStorage) var sessionStorage
            return try await Network.performAuthorized(url: Endpoints.Ding.summary, method: "GET", body: Optional<String>.none, sessionStorage: sessionStorage)
        },
        sendDings: { ids in
            @Dependency(\.sessionStorage) var sessionStorage
            let encounterIDs = ids.map { $0.uuidString.lowercased() }

            struct BodyCamelUpper: Codable { let encounterIDs: [String] }
            struct BodyCamelLower: Codable { let encounterIds: [String] }
            struct BodySnake: Codable { let encounter_ids: [String] }

            do {
                let response: SendDingResponse = try await Network.performAuthorized(
                    url: Endpoints.Ding.send,
                    method: "POST",
                    body: BodyCamelUpper(encounterIDs: encounterIDs),
                    sessionStorage: sessionStorage
                )
                return response.match
            } catch let error as Network.RequestError where [400, 404, 422].contains(error.statusCode ?? -1) {
                #if DEBUG
                print("[DING send] retrying with alternate request key after status=\(error.statusCode ?? -1)")
                #endif
                do {
                    let response: SendDingResponse = try await Network.performAuthorized(
                        url: Endpoints.Ding.send,
                        method: "POST",
                        body: BodyCamelLower(encounterIds: encounterIDs),
                        sessionStorage: sessionStorage
                    )
                    return response.match
                } catch let secondError as Network.RequestError where [400, 404, 422].contains(secondError.statusCode ?? -1) {
                    #if DEBUG
                    print("[DING send] retrying with snake_case request key after status=\(secondError.statusCode ?? -1)")
                    #endif
                    let response: SendDingResponse = try await Network.performAuthorized(
                        url: Endpoints.Ding.send,
                        method: "POST",
                        body: BodySnake(encounter_ids: encounterIDs),
                        sessionStorage: sessionStorage
                    )
                    return response.match
                }
            }
        },
        fetchChatThreads: {
            @Dependency(\.sessionStorage) var sessionStorage
            return try await Network.performAuthorized(url: Endpoints.Chat.threads, method: "GET", body: Optional<String>.none, sessionStorage: sessionStorage)
        },
        saveThread: { thread in
            @Dependency(\.sessionStorage) var sessionStorage
            struct Body: Codable { let messages: [ChatMessage]; let preview: String }
            return try await Network.performAuthorized(url: Endpoints.Chat.thread(thread.id), method: "PUT", body: Body(messages: thread.messages, preview: thread.preview), sessionStorage: sessionStorage)
        },
        fetchProfile: {
            @Dependency(\.sessionStorage) var sessionStorage
            return try await Network.performAuthorized(url: Endpoints.Profile.me, method: "GET", body: Optional<String>.none, sessionStorage: sessionStorage)
        },
        updateProfile: { name, bio in
            @Dependency(\.sessionStorage) var sessionStorage
            return try await Network.performAuthorized(url: Endpoints.Profile.me, method: "PATCH", body: ["name": name, "bio": bio], sessionStorage: sessionStorage)
        }
    )
}

extension DependencyValues {
    var apiClient: APIClient {
        get { self[APIClient.self] }
        set { self[APIClient.self] = newValue }
    }
}

extension Notification.Name {
    static let dingSessionExpired = Notification.Name("dingSessionExpired")
}

private struct SendDingResponse: Decodable {
    let match: MatchResult?

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if single.decodeNil() {
                self.match = nil
                return
            }
            if let match = try? single.decode(MatchResult.self) {
                self.match = match
                return
            }
            if let matches = try? single.decode([MatchResult].self) {
                self.match = matches.first
                return
            }
            if (try? single.decode(String.self)) != nil || (try? single.decode(Bool.self)) != nil {
                self.match = nil
                return
            }
        }

        if let container = try? decoder.container(keyedBy: CodingKeys.self) {
            if let match = Self.decodeMatch(in: container, for: [.match, .data, .result, .matchedResult]) {
                self.match = match
                return
            }
            if let matches = Self.decodeMatches(in: container, for: [.matches, .data, .results]) {
                self.match = matches.first
                return
            }
            self.match = nil
            return
        }

        self.match = nil
    }

    private static func decodeMatch(in container: KeyedDecodingContainer<CodingKeys>, for keys: [CodingKeys]) -> MatchResult? {
        for key in keys {
            if let match = try? container.decodeIfPresent(MatchResult.self, forKey: key) {
                return match
            }
        }
        return nil
    }

    private static func decodeMatches(in container: KeyedDecodingContainer<CodingKeys>, for keys: [CodingKeys]) -> [MatchResult]? {
        for key in keys {
            if let matches = try? container.decodeIfPresent([MatchResult].self, forKey: key) {
                return matches
            }
        }
        return nil
    }

    private enum CodingKeys: String, CodingKey {
        case match
        case matches
        case data
        case result
        case results
        case matchedResult = "matched_result"
        case message
        case success
        case status
    }
}

enum Network {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.waitsForConnectivity = true
        return URLSession(configuration: configuration)
    }()

    private static let retryableStatusCodes: Set<Int> = [408, 429, 500, 502, 503, 504]
    private static let maxAttempts = 3

    private struct ErrorResponse: Decodable {
        let message: Message

        enum Message: Decodable {
            case text(String)
            case list([String])

            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let text = try? container.decode(String.self) {
                    self = .text(text)
                } else {
                    self = .list(try container.decode([String].self))
                }
            }

            var description: String {
                switch self {
                case .text(let text): return text
                case .list(let list): return list.joined(separator: "\n")
                }
            }
        }
    }

    struct RequestError: LocalizedError {
        let message: String
        let statusCode: Int?
        var errorDescription: String? { message }
    }

    private struct RefreshTokenBody: Codable {
        let refreshToken: String
    }

    private struct RefreshResponse: Decodable {
        let session: AuthSession?
        let accessToken: String?
        let refreshToken: String?
    }

    static func perform<Response: Decodable, Body: Encodable>(url: String, method: String, body: Body?, token: String?) async throws -> Response {
        var lastError: Error?

        for attempt in 1...maxAttempts {
            do {
                return try await performRequest(url: url, method: method, body: body, token: token)
            } catch {
                let shouldRetryRequest = shouldRetry(error)
                let normalized = normalize(error)
                lastError = normalized
                guard attempt < maxAttempts, shouldRetryRequest else {
                    throw normalized
                }
                try? await Task.sleep(for: .milliseconds(250 * attempt))
            }
        }

        throw lastError ?? RequestError(message: "네트워크 요청에 실패했어요.", statusCode: nil)
    }

    private static func performRequest<Response: Decodable, Body: Encodable>(url: String, method: String, body: Body?, token: String?) async throws -> Response {
        guard let endpoint = URL(string: url) else { throw URLError(.badURL) }
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 15
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body { request.httpBody = try JSONEncoder().encode(body) }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }

        if url == Endpoints.Ding.summary {
            debugLogDingSummaryResponse(data: data, statusCode: http.statusCode)
        }
        if url == Endpoints.Ding.send {
            debugLogDingSendRequest(body: body)
            debugLogDingSendResponse(data: data, statusCode: http.statusCode)
        }

        guard 200..<300 ~= http.statusCode else {
            if let errorResponse = try? JSONDecoder().decode(ErrorResponse.self, from: data) {
                throw RequestError(message: errorResponse.message.description, statusCode: http.statusCode)
            }
            throw RequestError(message: HTTPURLResponse.localizedString(forStatusCode: http.statusCode), statusCode: http.statusCode)
        }
        if Response.self == EmptyResponse.self { return EmptyResponse() as! Response }

        let bodyText = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if data.isEmpty || bodyText?.isEmpty == true {
            return try JSONDecoder().decode(Response.self, from: Data("{}".utf8))
        }

        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            if url == Endpoints.Ding.send {
                throw RequestError(
                    message: "DING 보내기 응답 형식을 읽지 못했어요. 서버 응답 형식을 확인해주세요.",
                    statusCode: http.statusCode
                )
            }
            throw error
        }
    }

    private static func debugLogDingSummaryResponse(data: Data, statusCode: Int) {
        #if DEBUG
        let raw = String(data: data, encoding: .utf8) ?? "<non-utf8 response: \(data.count) bytes>"
        print("[DING summary] status=\(statusCode) raw=\(raw)")
        #endif
    }

    private static func debugLogDingSendRequest<Body: Encodable>(body: Body?) {
        #if DEBUG
        guard let body else {
            print("[DING send] request_body=nil")
            return
        }
        if let data = try? JSONEncoder().encode(body),
           let raw = String(data: data, encoding: .utf8) {
            print("[DING send] request_body=\(raw)")
        } else {
            print("[DING send] request_body=<unencodable>")
        }
        #endif
    }

    private static func debugLogDingSendResponse(data: Data, statusCode: Int) {
        #if DEBUG
        let raw = String(data: data, encoding: .utf8) ?? "<non-utf8 response: \(data.count) bytes>"
        print("[DING send] status=\(statusCode) raw=\(raw)")
        #endif
    }

    private static func shouldRetry(_ error: Error) -> Bool {
        if let error = error as? RequestError {
            return retryableStatusCodes.contains(error.statusCode ?? -1)
        }

        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .resourceUnavailable, .internationalRoamingOff, .callIsActive, .dataNotAllowed:
            return true
        case .notConnectedToInternet:
            return false
        default:
            return false
        }
    }

    private static func normalize(_ error: Error) -> Error {
        guard let urlError = error as? URLError else { return error }
        switch urlError.code {
        case .notConnectedToInternet:
            return RequestError(message: "오프라인 상태예요. 네트워크 연결을 확인해주세요.", statusCode: nil)
        case .timedOut:
            return RequestError(message: "요청 시간이 초과됐어요. 잠시 후 다시 시도해주세요.", statusCode: nil)
        default:
            return urlError
        }
    }

    static func refreshSession(sessionStorage: SessionStorage) async throws -> AuthSession {
        guard var session = sessionStorage.loadSession() else { throw URLError(.userAuthenticationRequired) }
        guard let refreshToken = session.refreshToken, !refreshToken.isEmpty else {
            NotificationCenter.default.post(name: .dingSessionExpired, object: nil)
            throw URLError(.userAuthenticationRequired)
        }

        let response: RefreshResponse = try await perform(
            url: Endpoints.Auth.refresh,
            method: "POST",
            body: RefreshTokenBody(refreshToken: refreshToken),
            token: nil
        )

        if let refreshedSession = response.session {
            sessionStorage.saveSession(refreshedSession)
            return refreshedSession
        }

        guard let accessToken = response.accessToken else {
            NotificationCenter.default.post(name: .dingSessionExpired, object: nil)
            throw RequestError(message: "토큰 재발급에 실패했어요.", statusCode: 401)
        }

        session.accessToken = accessToken
        session.refreshToken = response.refreshToken ?? session.refreshToken
        sessionStorage.saveSession(session)
        return session
    }

    static func performAuthorized<Response: Decodable, Body: Encodable>(url: String, method: String, body: Body?, sessionStorage: SessionStorage) async throws -> Response {
        guard let token = sessionStorage.loadSession()?.accessToken else { throw URLError(.userAuthenticationRequired) }

        do {
            return try await perform(url: url, method: method, body: body, token: token)
        } catch let error as RequestError where error.statusCode == 401 {
            do {
                let refreshed = try await refreshSession(sessionStorage: sessionStorage)
                return try await perform(url: url, method: method, body: body, token: refreshed.accessToken)
            } catch {
                NotificationCenter.default.post(name: .dingSessionExpired, object: nil)
                throw error
            }
        }
    }
}

struct EmptyResponse: Codable {}
