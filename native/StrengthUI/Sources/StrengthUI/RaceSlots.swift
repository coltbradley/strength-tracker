// The places on a race's page that other work fills. Each is drawn where it
// belongs already and shows nothing until its body does: give it one, and
// nothing else has to change. An empty one takes no room.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthReads
import SwiftUI

/// After a race, right under its result: "How it went".
struct RaceHowItWentSlot: View {
    let reads: any RaceDesk
    /// The run that was the race, as `ActivityScreen` takes it.
    let runId: String
    let timeZone: TimeZone
    var body: some View { RunStoryView(id: runId, reads: reads as? any RunStoryReads, timeZone: timeZone, above: 16) }
}

/// After a race, under "How it went": what was taken, by the hour.
struct RaceFuelSlot: View {
    let reads: any RaceDesk
    let fuel: FuelSubject?
    let timeZone: TimeZone
    var body: some View {
        if let fuel, let reads = reads as? any FuelReads { RunFuelView(subject: fuel, reads: reads, timeZone: timeZone) }
    }
}

/// Before a race, first on the page: "On track".
struct RaceOnTrackSlot: View {
    let reads: any RaceDesk
    let race: RaceEvent
    /// Races like it that were run, newest first (`RaceRow.id` is the event's).
    let earlier: [RaceRow]
    let timeZone: TimeZone
    let today: String
    let reload: Int
    var body: some View { EmptyView() }
}
#endif
