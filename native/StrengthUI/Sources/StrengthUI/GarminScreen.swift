// Garmin workout delivery: the placeholder screen over the `WorkoutDelivery`
// seam. It shows the device status and lets the athlete preview a workout
// file; sending goes through the seam, whose only implementation today says
// it is not built and points at scripts/garmin-workouts/deliver.mjs.

#if canImport(SwiftUI)
import GarminDelivery
import StrengthStyle
import SwiftUI
import UniformTypeIdentifiers

public struct GarminScreen: View {
    let delivery: any WorkoutDelivery

    @State private var status: DeviceStatus?
    @State private var workout: RunWorkout?
    @State private var problem: String?
    @State private var receipt: DeliveryReceipt?
    @State private var importing = false

    public init(delivery: any WorkoutDelivery) { self.delivery = delivery }

    public var body: some View {
        Form {
            Section("Watch") {
                switch status {
                case nil: ProgressView()
                case .notConnected?: Label("No Garmin connected over USB.", systemImage: "cable.connector.slash")
                case .connected(let name)?: Label(name, systemImage: "applewatch")
                case .unavailable(let reason)?: Label(reason, systemImage: "hammer")
                }
            }
            Section("Workout") {
                Button("Open workout JSON…") { importing = true }
                if let problem { Text(problem).foregroundStyle(.red) }
                if let workout {
                    Text(workout.name).font(Words.strong)
                    ForEach(Array(workout.stepLines.enumerated()), id: \.offset) { Text($0.element).monospacedDigit() }
                    Button("Send to watch") {
                        let delivery = delivery
                        Task { receipt = await delivery.deliver(workout) }
                    }
                }
                if let receipt { Text(receipt.message).textSelection(.enabled) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Garmin")
        .task { status = await delivery.deviceStatus() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            receipt = nil
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                workout = try JSONDecoder().decode(RunWorkout.self, from: Data(contentsOf: url))
                problem = nil
            } catch {
                workout = nil
                problem = "Not a workout file: \(error.localizedDescription)"
            }
        }
    }
}
#endif
