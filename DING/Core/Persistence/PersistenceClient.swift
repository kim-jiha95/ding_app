import Foundation
import SwiftData
import ComposableArchitecture

@Model
final class RunHistoryEntity {
    var id: UUID
    var distanceKM: Double
    var duration: String
    var averagePace: String
    var calories: Int
    var dateLabel: String
    var routeData: Data
    var splitsData: Data
    var createdAt: Date

    init(id: UUID, distanceKM: Double, duration: String, averagePace: String, calories: Int, dateLabel: String, routeData: Data = Data(), splitsData: Data = Data(), createdAt: Date = .now) {
        self.id = id
        self.distanceKM = distanceKM
        self.duration = duration
        self.averagePace = averagePace
        self.calories = calories
        self.dateLabel = dateLabel
        self.routeData = routeData
        self.splitsData = splitsData
        self.createdAt = createdAt
    }
}

struct PersistenceClient {
    var seedRunsIfNeeded: @Sendable ([RunRecord]) async throws -> Void
    var fetchRuns: @Sendable () async throws -> [RunRecord]
    var fetchDashboardStats: @Sendable () async throws -> DashboardStats
    var fetchWeeklyActivityDistances: @Sendable () async throws -> [Double]
    var fetchTodayDistance: @Sendable () async throws -> Double
    var saveRun: @Sendable (RunRecord) async throws -> Void
}

extension PersistenceClient: DependencyKey {
    static let liveValue = PersistenceClient(
        seedRunsIfNeeded: { runs in
            let context = try SwiftDataStack.shared.context()
            let descriptor = FetchDescriptor<RunHistoryEntity>()
            let count = try context.fetchCount(descriptor)
            guard count == 0 else { return }
            for run in runs {
                context.insert(
                    RunHistoryEntity(
                        id: run.id,
                        distanceKM: run.distanceKM,
                        duration: run.duration,
                        averagePace: run.averagePace,
                        calories: run.calories,
                        dateLabel: run.dateLabel,
                        routeData: (try? JSONEncoder().encode(run.route)) ?? Data(),
                        splitsData: (try? JSONEncoder().encode(run.splits)) ?? Data()
                    )
                )
            }
            try context.save()
        },
        fetchRuns: {
            let context = try SwiftDataStack.shared.context()
            var descriptor = FetchDescriptor<RunHistoryEntity>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
            descriptor.fetchLimit = 50
            return try context.fetch(descriptor).map {
                RunRecord(
                    id: $0.id,
                    distanceKM: $0.distanceKM,
                    duration: $0.duration,
                    averagePace: $0.averagePace,
                    calories: $0.calories,
                    dateLabel: $0.dateLabel,
                    route: (try? JSONDecoder().decode([RunRoutePoint].self, from: $0.routeData)) ?? [],
                    splits: (try? JSONDecoder().decode([LiveRunSplit].self, from: $0.splitsData)) ?? []
                )
            }
        },
        fetchDashboardStats: {
            let context = try SwiftDataStack.shared.context()
            var descriptor = FetchDescriptor<RunHistoryEntity>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
            descriptor.fetchLimit = 50
            let runs = try context.fetch(descriptor)

            let calendar = Calendar.current
            let now = Date()
            let startOfToday = calendar.startOfDay(for: now)
            let weekday = calendar.component(.weekday, from: startOfToday)
            let offset = (weekday - calendar.firstWeekday + 7) % 7
            let startOfWeek = calendar.date(byAdding: .day, value: -offset, to: startOfToday) ?? startOfToday
            let startOfMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? startOfToday

            let weeklyDistance = runs
                .filter { $0.createdAt >= startOfWeek }
                .reduce(0) { $0 + $1.distanceKM }
            let monthlyDistance = runs
                .filter { $0.createdAt >= startOfMonth }
                .reduce(0) { $0 + $1.distanceKM }

            let recentRuns = runs.prefix(3).map {
                RunRecord(
                    id: $0.id,
                    distanceKM: $0.distanceKM,
                    duration: $0.duration,
                    averagePace: $0.averagePace,
                    calories: $0.calories,
                    dateLabel: $0.dateLabel,
                    route: (try? JSONDecoder().decode([RunRoutePoint].self, from: $0.routeData)) ?? [],
                    splits: (try? JSONDecoder().decode([LiveRunSplit].self, from: $0.splitsData)) ?? []
                )
            }

            return DashboardStats(
                weeklyDistance: weeklyDistance,
                monthlyDistance: monthlyDistance,
                recentRuns: recentRuns
            )
        },
        fetchWeeklyActivityDistances: {
            let context = try SwiftDataStack.shared.context()
            var descriptor = FetchDescriptor<RunHistoryEntity>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
            descriptor.fetchLimit = 50
            let runs = try context.fetch(descriptor)

            let calendar = Calendar.current
            let startOfToday = calendar.startOfDay(for: .now)
            let weekday = calendar.component(.weekday, from: startOfToday)
            let offset = (weekday - calendar.firstWeekday + 7) % 7
            let startOfWeek = calendar.date(byAdding: .day, value: -offset, to: startOfToday) ?? startOfToday

            return (0..<7).map { index in
                guard let dayStart = calendar.date(byAdding: .day, value: index, to: startOfWeek),
                      let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart)
                else { return 0 }
                return runs
                    .filter { $0.createdAt >= dayStart && $0.createdAt < dayEnd }
                    .reduce(0) { $0 + $1.distanceKM }
            }
        },
        fetchTodayDistance: {
            let context = try SwiftDataStack.shared.context()
            var descriptor = FetchDescriptor<RunHistoryEntity>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
            descriptor.fetchLimit = 50
            let runs = try context.fetch(descriptor)
            let calendar = Calendar.current
            let startOfToday = calendar.startOfDay(for: .now)
            guard let endOfToday = calendar.date(byAdding: .day, value: 1, to: startOfToday) else { return 0 }
            return runs
                .filter { $0.createdAt >= startOfToday && $0.createdAt < endOfToday }
                .reduce(0) { $0 + $1.distanceKM }
        },
        saveRun: { run in
            let context = try SwiftDataStack.shared.context()
            context.insert(
                RunHistoryEntity(
                    id: run.id,
                    distanceKM: run.distanceKM,
                    duration: run.duration,
                    averagePace: run.averagePace,
                    calories: run.calories,
                    dateLabel: run.dateLabel,
                    routeData: (try? JSONEncoder().encode(run.route)) ?? Data(),
                    splitsData: (try? JSONEncoder().encode(run.splits)) ?? Data()
                )
            )
            try context.save()
        }
    )
}

extension DependencyValues {
    var persistenceClient: PersistenceClient {
        get { self[PersistenceClient.self] }
        set { self[PersistenceClient.self] = newValue }
    }
}

enum SwiftDataStack {
    static let shared = Shared()

    final class Shared {
        private let container: ModelContainer?

        init() {
            let schema = Schema([RunHistoryEntity.self])

            do {
                let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
                container = try ModelContainer(for: schema, configurations: [config])
            } catch {
                print("SwiftData persistent container failed: \(error)")
                do {
                    let fallback = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
                    container = try ModelContainer(for: schema, configurations: [fallback])
                } catch {
                    print("SwiftData fallback container failed: \(error)")
                    container = nil
                }
            }
        }

        func context() throws -> ModelContext {
            guard let container else { throw SwiftDataStackError.unavailable }
            return ModelContext(container)
        }

        func modelContainer() -> ModelContainer? {
            container
        }
    }
}

enum SwiftDataStackError: LocalizedError {
    case unavailable

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "로컬 러닝 저장소를 사용할 수 없어요."
        }
    }
}

