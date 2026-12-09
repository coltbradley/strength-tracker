// Rest timer on the Lock Screen and in the Dynamic Island. Reads nothing but
// its own ActivityKit state: extensions never open the live database.

import ActivityKit
import SwiftUI
import WidgetKit

@main
struct RestActivityBundle: WidgetBundle {
    var body: some Widget {
        RestLiveActivity()
    }
}

private let accent = Color(red: 0x57 / 255, green: 0x41 / 255, blue: 0x7F / 255)
private let ochre = Color(red: 0xE6 / 255, green: 0xB0 / 255, blue: 0x4A / 255)

struct RestLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestActivityAttributes.self) { context in
            LockScreenRestView(state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Rest", systemImage: "timer").font(.headline).foregroundStyle(ochre)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RestCountdown(state: context.state).font(.title2.monospacedDigit().weight(.semibold))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.next ?? context.state.exerciseName)
                        .font(.subheadline).lineLimit(1)
                }
            } compactLeading: {
                Image(systemName: "timer").foregroundStyle(ochre)
            } compactTrailing: {
                RestCountdown(state: context.state).monospacedDigit().frame(maxWidth: 48)
            } minimal: {
                Image(systemName: "timer").foregroundStyle(ochre)
            }
        }
        .supplementalActivityFamilies([.small])
    }
}

struct RestCountdown: View {
    let state: RestActivityAttributes.ContentState
    var body: some View {
        if state.endsAt > Date() {
            Text(timerInterval: state.startedAt...state.endsAt, countsDown: true)
                .multilineTextAlignment(.trailing)
        } else {
            Text("Go")
        }
    }
}

struct LockScreenRestView: View {
    let state: RestActivityAttributes.ContentState
    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("REST").font(.caption.weight(.bold)).foregroundStyle(ochre)
                Text(state.next ?? state.exerciseName).font(.subheadline).foregroundStyle(.white).lineLimit(2)
            }
            Spacer()
            RestCountdown(state: state)
                .font(.system(size: 40, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
        }
        .padding(16)
    }
}
