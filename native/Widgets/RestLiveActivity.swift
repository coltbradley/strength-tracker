// Rest timer on the Lock Screen and in the Dynamic Island, in the app's look.
// Reads nothing but its own ActivityKit state: extensions never open the live
// database. What it says is decided in StrengthPresentation (RestFace); the
// system draws it again at the end of the rest, when its content goes stale.

import ActivityKit
import StrengthPresentation
import StrengthStyle
import SwiftUI
import WidgetKit

@main
struct RestActivityBundle: WidgetBundle {
    var body: some Widget {
        RestLiveActivity()
        // On once this extension holds the app group too: see project.yml.
        #if GLANCE_WIDGETS
        NextWorkoutWidget()
        WeekWidget()
        RaceWidget()
        NightWidget()
        RouteWidget()
        WorkoutControl()
        CheckInControl()
        #endif
    }
}

private func face(_ context: ActivityViewContext<RestActivityAttributes>) -> RestFace {
    let s = context.state
    return RestFace(startedAt: s.startedAt, endsAt: s.endsAt, exerciseName: s.exerciseName, next: s.next, plan: s.plan,
                    now: Date(), isStale: context.isStale)
}

struct RestLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestActivityAttributes.self) { context in
            LockScreenRestView(face: face(context))
                .activityBackgroundTint(Theme.paper)
                .activitySystemActionForegroundColor(Theme.text)
                .widgetURL(GlancePlace.session.url)
        } dynamicIsland: { context in
            island(face(context))
        }
        .supplementalActivityFamilies([.small])
    }

    private func island(_ face: RestFace) -> DynamicIsland {
        DynamicIsland {
            DynamicIslandExpandedRegion(.leading) {
                RestLabel(face: face).onIsland().padding(.leading, Tokens.s2)
            }
            DynamicIslandExpandedRegion(.trailing) {
                RestClock(face: face, size: 30).onIsland().padding(.trailing, Tokens.s2)
            }
            DynamicIslandExpandedRegion(.bottom) {
                VStack(alignment: .leading, spacing: Tokens.s4) {
                    RestNext(face: face)
                    RestBar(face: face)
                }
                .onIsland().padding(.horizontal, Tokens.s2)
            }
        } compactLeading: {
            RestSymbol(face: face).onIsland()
        } compactTrailing: {
            RestClock(face: face, size: 15).onIsland().frame(maxWidth: 48)
        } minimal: {
            RestSymbol(face: face).onIsland()
        }
        .widgetURL(GlancePlace.session.url)
        .keylineTint(Theme.accent)
    }
}

private extension View {
    /// The island is black whatever the phone's appearance: the dark colours.
    func onIsland() -> some View { environment(\.colorScheme, .dark) }
}

private struct RestSymbol: View {
    let face: RestFace
    var body: some View {
        Image(systemName: face.isOver ? "dumbbell.fill" : "timer").foregroundStyle(Theme.accent).accessibilityLabel(face.label)
    }
}

private struct RestLabel: View {
    let face: RestFace
    var body: some View {
        Text(face.label).eyebrow(Theme.accent, size: 13, weight: .bold).lineLimit(1).minimumScaleFactor(0.8)
    }
}

/// Down to the end, then up from the last set, by itself.
private struct RestClock: View {
    let face: RestFace
    let size: CGFloat
    var body: some View {
        Text(timerInterval: face.clock, countsDown: !face.isOver)
            .font(Typeface.sans(size, .heavy, relativeTo: .title).monospacedDigit())
            .foregroundStyle(face.isOver ? Theme.accent : Theme.text)
            .multilineTextAlignment(.trailing)
            .lineLimit(1).minimumScaleFactor(0.6)
    }
}

/// The next set in words.
private struct RestNext: View {
    let face: RestFace
    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            Text(verbatim: face.title).font(Words.strong).foregroundStyle(Theme.text).lineLimit(2).minimumScaleFactor(0.85)
            if let detail = face.detail {
                Text(verbatim: detail).font(Typeface.mono(14)).foregroundStyle(Theme.textDim).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The app's bar that runs down. Gone once the rest is over.
private struct RestBar: View {
    let face: RestFace
    var body: some View {
        if !face.isOver {
            ProgressView(timerInterval: face.clock, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.linear)
                .tint(Theme.accent)
                .accessibilityHidden(true)
        }
    }
}

private struct LockScreenRestView: View {
    let face: RestFace
    @Environment(\.activityFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s5) {
            HStack(alignment: .center, spacing: Tokens.s8) {
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    RestLabel(face: face)
                    RestNext(face: face)
                }
                RestClock(face: face, size: family == .small ? 26 : 42)
                    .frame(maxWidth: family == .small ? 76 : 132, alignment: .trailing)
            }
            RestBar(face: face)
        }
        .padding(family == .small ? Tokens.s5 : Tokens.s8)
        // With the words, so the two are always of one appearance.
        .background(Theme.paper)
    }
}
