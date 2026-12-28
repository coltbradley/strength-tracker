// Finished workouts in Apple Health (ST-162). Off until the lifter switches it
// on in Settings, which is the only time permission is asked. Write only. The
// log is the record: a workout Health refuses waits here and is tried again
// when the app is opened, and Finish never waits for it. What is saved and what
// Settings says are StrengthPresentation's AppleHealth.

import CoreBridge
import HealthKit
import StrengthPresentation
import SwiftUI

@MainActor
final class AppleHealth {
    static let shared = AppleHealth()
    private static let key = "apple_health_waiting_v1"

    private let store = HKHealthStore()
    private var saving = false

    private(set) var queue: HealthQueue {
        didSet {
            if let data = try? JSONEncoder().encode(queue) { UserDefaults.standard.set(data, forKey: Self.key) }
        }
    }

    private init() {
        queue = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(HealthQueue.self, from: $0) } ?? HealthQueue()
    }

    var access: HealthAccess {
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        switch store.authorizationStatus(for: HKObjectType.workoutType()) {
        case .sharingAuthorized: return .allowed
        case .sharingDenied: return .refused
        default: return .notAsked
        }
    }

    /// The system's own sheet, shown once; after that iOS answers for itself.
    func ask() async -> HealthAccess {
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        do {
            try await store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [])
            return access
        } catch {
            return .failed
        }
    }

    func finished(sessionId: String, start: Date?, end: Date) {
        guard DeviceSettings.load().appleHealthOn,
              let workout = HealthWorkout(sessionId: sessionId, start: start, end: end) else { return }
        queue.add(workout)
        saveWaiting()
    }

    /// Switched off: what was waiting is not saved later.
    func forgetWaiting() { queue = HealthQueue() }

    func saveWaiting() {
        guard !saving, !queue.waiting.isEmpty, DeviceSettings.load().appleHealthOn, access == .allowed else { return }
        saving = true
        Task {
            var tried: Set<String> = []
            // Read again each time: one may have finished, or the switch gone off, meanwhile.
            while let next = queue.waiting.first(where: { !tried.contains($0.sessionId) }) {
                tried.insert(next.sessionId)
                if await save(next) { queue.saved(next.sessionId) }
            }
            saving = false
        }
    }

    /// False when it may not have been saved: it stays in the queue. Trying
    /// again is safe, because Health keeps one workout per sync identifier.
    private func save(_ workout: HealthWorkout) async -> Bool {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        do {
            try await builder.beginCollection(at: workout.start)
            try await builder.addMetadata([
                HKMetadataKeyExternalUUID: workout.sessionId,
                HKMetadataKeySyncIdentifier: workout.sessionId,
                HKMetadataKeySyncVersion: 1,
            ])
            try await builder.endCollection(at: workout.end)
            // Nil, with no error, is a locked phone.
            return try await builder.finishWorkout() != nil
        } catch {
            return false
        }
    }
}

/// The switch in Settings, and what it does.
struct AppleHealthSection: View {
    @Binding var isOn: Bool
    @State private var access: HealthAccess = .notAsked
    @State private var asking = false

    var body: some View {
        Section {
            Toggle("Save workouts to Apple Health", isOn: Binding(get: { isOn || asking }, set: { change($0) }))
                .disabled(asking || access == .unavailable)
                .accessibilityIdentifier("settings-apple-health")
        } footer: { FormFoot {
            Text(access.footer(isOn: isOn, waiting: AppleHealth.shared.queue.waiting.count))
        } }
        .onAppear { access = AppleHealth.shared.access }
    }

    /// On only once Health has said yes; the footer says why when it has not.
    private func change(_ on: Bool) {
        guard on else {
            isOn = false
            AppleHealth.shared.forgetWaiting()
            return
        }
        asking = true
        Task {
            access = await AppleHealth.shared.ask()
            isOn = access == .allowed
            asking = false
        }
    }
}
