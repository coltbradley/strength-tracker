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
    let reload: Int
    var body: some View { EmptyView() }
}

/// After a race, under "How it went": carbohydrate an hour in the race.
struct RaceFuelSlot: View {
    let reads: any RaceDesk
    let runId: String
    let timeZone: TimeZone
    let reload: Int
    var body: some View { EmptyView() }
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
