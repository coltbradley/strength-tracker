import CoreBridge
import StrengthUI
import SwiftUI

/// Today's one line about the next race, when one is within reach (OnTrackViews.swift).
struct OnTrackToday: View {
    /// The account's zone; without it the week is not known, and nothing is said.
    let zone: TimeZone?
    @Environment(AppModel.self) private var model

    var body: some View {
        if let zone, model.activeSession == nil {
            OnTrackRow(reads: RunReads.source(for: model), timeZone: zone, today: model.localDate, reload: model.localRevision)
                // A race opened from it has its run's map.
                .routeMaps()
        }
    }
}

extension View {
    /// The chosen first day of a week, for the shared pages that count weeks.
    func trackWeeks(from settings: DeviceSettings) -> some View {
        environment(\.trackWeekStart, settings[SettingKeys.weekStartsOn])
    }
}
