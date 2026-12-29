// The same ground, run before: the times over the stretch every one of them
// shares, and one of them picked to run beside this one on the map. What is
// compared is decided in StrengthPresentation (Race.swift).

#if canImport(SwiftUI)
import Foundation
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

enum SameGroundLoad {
    /// Off the main thread: it goes through every line there is.
    static func load(_ id: String, _ timeline: RouteTimeline, _ reads: any EnduranceReads & RouteMapReads, _ timeZone: TimeZone) async -> SameGround? {
        guard let routes = await reads.recordedRoutes()?.value else { return nil }
        var others: [(id: String, startedAt: String, timeline: RouteTimeline)] = []
        for r in SameGround.candidates(for: id, among: routes) {
            guard !Task.isCancelled else { return nil }
            guard let detail = await reads.activity(id: r.id)?.value,
                  let line = ActivityDetailModel.build(detail, timeZone: timeZone)?.timeline else { continue }
            others.append((r.id, r.startedAt, line))
        }
        guard !others.isEmpty else { return nil }
        return SameGround.build(timeline, others: others, today: Dates.localDate(Date(), timeZone), timeZone: timeZone)
    }
}

struct SameGroundView: View {
    let ground: SameGround
    @Binding var racing: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ground.title).font(Words.strong)
            ForEach(ground.rows) { row in
                if row.isThis {
                    line(row).padding(.vertical, 4)
                } else {
                    let isPicked = racing == row.id
                    Button { racing = isPicked ? nil : row.id } label: {
                        line(row).padding(.vertical, 4).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // The page above grows as one is picked; without this the row alone slides after it, over the one above.
                    .geometryGroup()
                    .accessibilityAddTraits(isPicked ? .isSelected : [])
                    .accessibilityHint("Shows it beside this run on the map")
                    .accessibilityIdentifier("same-ground-\(row.id)")
                }
            }
            Text(racing == nil ? "Pick one to run it beside this one on the map." : "The hollow dot on the map is the older run. Drag the handle on the heights.")
                .font(Words.small)
                .foregroundStyle(Theme.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("same-ground")
    }

    private func line(_ row: SameGround.Row) -> some View {
        let isPicked = racing == row.id
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.title).font(row.isThis ? Words.plainStrong : Words.plain)
                if row.isFastest { Text("Fastest").font(Words.smallStrong).foregroundStyle(Theme.textDim) }
                Spacer(minLength: 0)
                Text(row.time).font(Words.plainStrong.monospacedDigit())
                if !row.isThis {
                    Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isPicked ? Theme.info : Theme.textDim)
                        .accessibilityHidden(true)
                }
            }
            GeometryReader { box in
                Capsule().fill(row.isThis || isPicked ? Theme.info : Theme.controlOutline).frame(width: box.size.width * row.fill)
            }
            .frame(height: 5)
            .accessibilityHidden(true)
            if let against = row.against { Text(against).font(Words.small).foregroundStyle(Theme.textDim) }
        }
        .foregroundStyle(Theme.text)
        .accessibilityElement(children: .combine)
    }
}
#endif
