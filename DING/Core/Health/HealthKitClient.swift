import Foundation
import HealthKit
import ComposableArchitecture

struct HealthKitClient {
    var isAvailable: @Sendable () -> Bool
    var requestAuthorization: @Sendable () async -> Bool
    var saveRunWorkout: @Sendable (_ metrics: LiveRunMetrics, _ summary: RunRecord) async -> Void
}

extension HealthKitClient: DependencyKey {
    static let liveValue = HealthKitClient(
        isAvailable: { HKHealthStore.isHealthDataAvailable() },
        requestAuthorization: {
            guard HKHealthStore.isHealthDataAvailable() else { return false }
            let store = HKHealthStore()
            guard let distance = HKObjectType.quantityType(forIdentifier: .distanceWalkingRunning) else { return false }
            let workout = HKObjectType.workoutType()
            let shareTypes: Set<HKSampleType> = [distance, workout]
            let readTypes: Set<HKObjectType> = [distance, workout]
            do {
                try await store.requestAuthorization(toShare: shareTypes, read: readTypes)
                return true
            } catch {
                return false
            }
        },
        saveRunWorkout: { metrics, summary in
            guard HKHealthStore.isHealthDataAvailable(), summary.distanceKM > 0 else { return }
            let store = HKHealthStore()
            guard let distanceType = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning) else { return }

            let end = Date()
            let duration = summaryDuration(summary.duration)
            let start = end.addingTimeInterval(-duration)
            let distance = HKQuantity(unit: .meter(), doubleValue: summary.distanceKM * 1000)
            let sample = HKQuantitySample(type: distanceType, quantity: distance, start: start, end: end)

            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .running
            configuration.locationType = .outdoor

            let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())

            do {
                try await beginCollection(for: builder, at: start)
                try await addSamples([sample], to: builder)
                try await endCollection(for: builder, at: end)
                _ = try await finishWorkout(for: builder)
            } catch {
                return
            }
        }
    )
}

extension DependencyValues {
    var healthKitClient: HealthKitClient {
        get { self[HealthKitClient.self] }
        set { self[HealthKitClient.self] = newValue }
    }
}

private func summaryDuration(_ text: String) -> TimeInterval {
    let parts = text.split(separator: ":").compactMap { Int($0) }
    guard parts.count == 2 else { return 0 }
    return TimeInterval(parts[0] * 60 + parts[1])
}

private func beginCollection(for builder: HKWorkoutBuilder, at start: Date) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        builder.beginCollection(withStart: start) { success, error in
            if let error {
                continuation.resume(throwing: error)
            } else if success {
                continuation.resume()
            } else {
                continuation.resume(throwing: HealthKitSaveError.beginCollectionFailed)
            }
        }
    }
}

private func addSamples(_ samples: [HKSample], to builder: HKWorkoutBuilder) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        builder.add(samples) { success, error in
            if let error {
                continuation.resume(throwing: error)
            } else if success {
                continuation.resume()
            } else {
                continuation.resume(throwing: HealthKitSaveError.addSamplesFailed)
            }
        }
    }
}

private func endCollection(for builder: HKWorkoutBuilder, at end: Date) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        builder.endCollection(withEnd: end) { success, error in
            if let error {
                continuation.resume(throwing: error)
            } else if success {
                continuation.resume()
            } else {
                continuation.resume(throwing: HealthKitSaveError.endCollectionFailed)
            }
        }
    }
}

private func finishWorkout(for builder: HKWorkoutBuilder) async throws -> HKWorkout {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<HKWorkout, Error>) in
        builder.finishWorkout { workout, error in
            if let error {
                continuation.resume(throwing: error)
            } else if let workout {
                continuation.resume(returning: workout)
            } else {
                continuation.resume(throwing: HealthKitSaveError.finishWorkoutFailed)
            }
        }
    }
}

private enum HealthKitSaveError: Error {
    case beginCollectionFailed
    case addSamplesFailed
    case endCollectionFailed
    case finishWorkoutFailed
}
