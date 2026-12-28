// The ways from one run to the pages about many: "Your climbs" and Fitness. As
// with a race's page, the iPhone pushes them here and the Mac's window opens
// them itself, for the whole pane.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public enum FitnessDoor: String, Hashable, Identifiable, Sendable {
    case climbs, fitness
    public var id: String { rawValue }
}

private struct OpenFitnessKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable (FitnessDoor) -> Void)? = nil
}

public extension EnvironmentValues {
    /// Opens one of these pages. Unset, a run's page has no link to them.
    var openFitness: (@MainActor @Sendable (FitnessDoor) -> Void)? {
        get { self[OpenFitnessKey.self] }
        set { self[OpenFitnessKey.self] = newValue }
    }
}

struct FitnessDoorLink: View {
    let door: FitnessDoor
    @Environment(\.openFitness) private var open

    var body: some View {
        if let open {
            CardLink(door == .climbs ? Climbs.title : "Are you getting fitter?") { open(door) }
                .accessibilityIdentifier("run-open-\(door.rawValue)")
        }
    }
}

extension View {
    /// `reads` that cannot read many runs leave everything as it was.
    @ViewBuilder func fitnessPages(_ reads: any EnduranceReads, _ timeZone: TimeZone) -> some View {
        #if os(iOS)
        if let many = reads as? any (EnduranceReads & FitnessReads) {
            modifier(FitnessPages(reads: many, timeZone: timeZone))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct FitnessPages: ViewModifier {
    let reads: any (EnduranceReads & FitnessReads)
    let timeZone: TimeZone
    @State private var pushed: FitnessDoor?

    func body(content: Content) -> some View {
        content
            .environment(\.openFitness) { pushed = $0 }
            .navigationDestination(item: $pushed) { FitnessDoorPage(door: $0, reads: reads, timeZone: timeZone) }
    }
}

/// Holds what it opened, so each page goes on top of the one before.
private struct FitnessDoorPage: View {
    let door: FitnessDoor
    let reads: any (EnduranceReads & FitnessReads)
    let timeZone: TimeZone
    @State private var run: String?
    @State private var showsClimbs = false
    @State private var showsZones = false

    /// The made-up runs have their own today.
    private var today: String { AccountDay(reads is FixtureReads ? FixtureReads.now : Date(), timeZone).today }

    var body: some View {
        page
            .background(Theme.paper)
            .toolbarBackground(Theme.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $run) { ActivityScreen(reads: reads, id: $0, timeZone: timeZone, reload: 0) }
            .navigationDestination(isPresented: $showsClimbs) { FitnessDoorPage(door: .climbs, reads: reads, timeZone: timeZone) }
            .navigationDestination(isPresented: $showsZones) {
                if let zones = reads as? any RunningZonesReads { RunningZonesScreen(reads: zones, timeZone: timeZone, reload: 0).background(Theme.paper) }
            }
    }

    @ViewBuilder private var page: some View {
        switch door {
        case .climbs:
            ClimbsScreen(reads: reads, timeZone: timeZone, today: today, reload: 0) { run = $0 }
        case .fitness:
            FitnessScreen(reads: reads, timeZone: timeZone, today: today, reload: 0, openRun: { run = $0 }, openClimbs: { showsClimbs = true },
                          openZones: (reads is any RunningZonesReads) ? { showsZones = true } : nil)
        }
    }
}
#endif
#endif
