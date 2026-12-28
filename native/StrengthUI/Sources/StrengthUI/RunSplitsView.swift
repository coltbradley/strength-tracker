// A run by the kilometre or mile (RunSplits): a row for each, its bar as long as
// it took. Beside the watch's own laps, where those say something else.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthStyle
import SwiftUI

/// What was picked on a run's splits; it stays while another part of the page is shown.
struct SplitsChoice: Equatable {
    enum Table: String, CaseIterable { case laps = "Laps", splits = "Splits" }
    var table = Table.laps
    var all = false
}

/// One table at a time, the laps first where they are the athlete's own.
struct SplitsOrLaps: View {
    let splits: RunSplits?
    let laps: [LapRow]
    @Binding var choice: SplitsChoice
    /// Goes to a moment on the map; nil where there is none.
    let go: ((Double) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let splits, !laps.isEmpty {
                Picker("Laps or splits", selection: $choice.table) {
                    ForEach(SplitsChoice.Table.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 280, minHeight: Theme.minTarget)
                .accessibilityIdentifier("laps-or-splits")
                if choice.table == .laps { lapTable(isNamed: false) } else { SplitRows(splits: splits, all: $choice.all, go: go) }
            } else if let splits {
                SplitRows(splits: splits, all: $choice.all, go: go)
            } else if !laps.isEmpty {
                lapTable(isNamed: true)
            }
        }
    }

    /// Seven columns: a phone scrolls them, never squeezes them.
    private func lapTable(isNamed: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { LapTable(laps: laps, isNamed: isNamed) }
    }
}

private struct SplitRows: View {
    let splits: RunSplits
    @Binding var all: Bool
    let go: ((Double) -> Void)?
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .callout) private var number: CGFloat = 36
    @ScaledMetric(relativeTo: .headline) private var pace: CGFloat = 54

    var body: some View {
        let rows = splits.visible(all: all)
        VStack(alignment: .leading, spacing: 0) {
            if !type.isAccessibilitySize {
                HStack(spacing: 8) {
                    Text(splits.heads[0]).frame(width: number, alignment: .leading)
                    Text(splits.heads[1]).frame(width: pace, alignment: .leading)
                }
                .font(Words.small)
                .foregroundStyle(Theme.textDim)
                .accessibilityHidden(true)
            }
            ForEach(rows) { row in
                if let go {
                    Button { go(row.start) } label: { line(row) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(row.spoken)
                        .accessibilityHint("Shows where it began on the map")
                        .accessibilityIdentifier("split-\(row.id + 1)")
                } else {
                    line(row)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(row.spoken)
                        .accessibilityIdentifier("split-\(row.id + 1)")
                }
            }
            if rows.count < splits.rows.count {
                Button { all = true } label: {
                    Text("Show all \(splits.rows.count)")
                        .font(Words.plainStrong)
                        .foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("splits-all")
            }
            Text(splits.basis + (go == nil ? "" : " Tap one to see it on the map."))
                .font(Words.small)
                .foregroundStyle(Theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
        .frame(maxWidth: 620, alignment: .leading)
    }

    @ViewBuilder private func line(_ row: RunSplits.Row) -> some View {
        Group {
            if type.isAccessibilitySize {
                // Beside large figures a bar would have no room.
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(row.label) \(splits.heads[0])").foregroundStyle(Theme.textDim)
                        Text(row.pace ?? "–").font(Words.strong)
                    }
                    bar(row)
                    if let mark = row.mark { Text(mark.rawValue).font(Words.smallStrong) }
                    detail(row)
                }
                .padding(.vertical, 6)
            } else {
                HStack(alignment: .center, spacing: 8) {
                    Text(row.label).foregroundStyle(Theme.textDim).frame(width: number, alignment: .leading)
                    Text(row.pace ?? "–").font(Words.strong).frame(width: pace, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        bar(row)
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            detail(row)
                            Spacer(minLength: 0)
                            if let mark = row.mark { Text(mark.rawValue).font(Words.smallStrong) }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .font(Words.plain)
        .monospacedDigit()
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// As in a set of reps: longer took longer, the fastest in the accent.
    private func bar(_ row: RunSplits.Row) -> some View {
        GeometryReader { box in
            if let fill = row.fill {
                Capsule().fill(row.mark == .fastest ? Theme.accent : Theme.info.opacity(0.45))
                    .frame(width: max(6, box.size.width * fill))
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func detail(_ row: RunSplits.Row) -> some View {
        if !row.detail.isEmpty {
            Text(row.detail).font(Words.small).foregroundStyle(Theme.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
