// A winter of ski days: how far down, the runs and lifts, the biggest day, the
// top speed, the runs and lifts gone back to most often, and every day, which opens its own page.
// Read-only; the words and numbers are decided in StrengthPresentation
// (SkiSeason.swift, SkiMostSkied.swift). Run names come only from the map on
// this device, and the lines they are found with go nowhere.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct SkiSeasonScreen: View {
    let reads: any EnduranceReads
    let timeZone: TimeZone
    let reload: Int
    /// Opens a day beside this page (the Mac); nil pushes it.
    let open: ((String) -> Void)?

    /// nil is the newest.
    @State private var chosen: String?
    @State private var pushed: String?
    @Environment(\.screenColors) private var colors

    public init(reads: any EnduranceReads, timeZone: TimeZone, reload: Int, open: ((String) -> Void)? = nil) {
        self.reads = reads
        self.timeZone = timeZone
        self.reload = reload
        self.open = open
    }

    public var body: some View {
        let reads = reads
        ReadView(reload: reload, timeZone: timeZone, load: { await reads.skiDays() }) { records in
            let seasons = SkiSeason.build(records, timeZone: timeZone)
            if let season = seasons.first(where: { $0.id == chosen }) ?? seasons.first {
                page(season, seasons)
            } else {
                ContentUnavailableView("No ski days yet", systemImage: "figure.skiing.downhill",
                                       description: Text("Ski days from your watch appear here after a sync."))
            }
        }
        .screenTitle("Ski season")
        #if os(iOS)
        // Without its own ground the back button lies on top of what scrolls under it.
        .toolbarBackground(colors.map { AnyShapeStyle($0.page) } ?? AnyShapeStyle(.background), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .navigationDestination(item: $pushed) { ActivityScreen(reads: reads, id: $0, timeZone: timeZone, reload: reload) }
        #endif
    }

    private func show(_ id: String) {
        if let open { open(id) } else { pushed = id }
    }

    private func page(_ season: SkiSeason, _ seasons: [SkiSeason]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(season, seasons)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(season.headlines) { fact in
                        HeadlineFact(fact: fact, id: fact.label == "Total climb" ? "ski-season-climb" : "ski-season-descent")
                    }
                }
                FactGrid(facts: season.facts)
                if let best = season.best { peak("Most descent in a day", best, "ski-season-best") }
                if let top = season.top { peak("Top speed", top, "ski-season-top") }
                SkiMostSkiedView(reads: reads, season: season, reload: reload)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Days").font(Words.strong).padding(.bottom, 4)
                    let shown = season.days.count > Self.shown + 2 ? Self.shown : season.days.count
                    days(season.days.prefix(shown))
                    if season.days.count > shown {
                        FoldSection("Earlier days", line: TrendsText.count(season.days.count - shown, "day"), fold: .list("ski-days")) {
                            VStack(alignment: .leading, spacing: 0) { days(season.days.dropFirst(shown)) }
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 900, alignment: .leading)
            // A wide window keeps the page at its left, as the activity pages do.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background { colors?.page.ignoresSafeArea() }
    }

    private static let shown = 6

    private func days(_ all: ArraySlice<SkiSeasonDay>) -> some View {
        ForEach(all) { day in
            Button { show(day.id) } label: { SkiSeasonDayRow(day: day) }
                .buttonStyle(.plain)
                .accessibilityLabel(day.spoken)
                .accessibilityIdentifier("ski-season-day-\(day.id)")
            Divider()
        }
    }

    private func header(_ season: SkiSeason, _ seasons: [SkiSeason]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if seasons.count > 1 {
                Menu {
                    Picker("Season", selection: Binding(get: { season.id }, set: { chosen = $0 })) {
                        ForEach(seasons) { Text($0.winter.title).tag($0.id) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(season.winter.title).font(Words.title).multilineTextAlignment(.leading)
                        Image(systemName: "chevron.up.chevron.down").font(Words.plain).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Season, \(season.winter.title)")
                .accessibilityIdentifier("ski-season-choose")
            } else {
                Text(season.winter.title).font(Words.title)
            }
            Text(season.count).font(Words.strong).accessibilityIdentifier("ski-season-count")
            Text(season.winter.dates).font(Words.plain).foregroundStyle(Theme.textDim)
        }
    }

    private func peak(_ title: String, _ top: SkiSeason.Top, _ id: String) -> some View {
        Button { show(top.activityId) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Words.small).foregroundStyle(Theme.textDim)
                    Text(top.value).font(Words.heading).monospacedDigit()
                    Text(top.date).font(Words.plain)
                    if let coverage = top.coverage { Text(coverage).font(Words.small).foregroundStyle(Theme.textDim) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the day")
        .accessibilityIdentifier(id)
    }
}

private struct SkiSeasonDayRow: View {
    let day: SkiSeasonDay

    var body: some View {
        HStack(spacing: 10) {
            // One under the other, so large text has the whole width.
            VStack(alignment: .leading, spacing: 2) {
                Text(day.date).font(Words.plain).foregroundStyle(Theme.textDim)
                Text(day.title).font(Words.strong)
                Text(day.height).font(Words.body).monospacedDigit()
                Text(day.detail).font(Words.plain).monospacedDigit().foregroundStyle(Theme.textDim)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// The runs and lifts by name. It comes after the rest of the page, which never waits for it.
private struct SkiMostSkiedView: View {
    let reads: any EnduranceReads
    let season: SkiSeason
    let reload: Int

    private struct Answer {
        var season: String
        /// nil when the runs could not be read.
        var model: SkiMostSkied?
        /// Days whose names could not be read from the map's file.
        var unread = 0
        var isSaved = false
    }

    @State private var answer: Answer?
    @Environment(\.skiMap) private var skiMap

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Runs skied most often").font(Words.strong).padding(.bottom, 4)
            if let answer, answer.season == season.id {
                if let model = answer.model {
                    ForEach(model.rows) { row($0, "run") }
                    if !model.lifts.isEmpty {
                        Text("Lifts ridden most often").font(Words.strong).padding(.top, 12).padding(.bottom, 4)
                        ForEach(model.lifts) { row($0, "lift") }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(model.notes, id: \.self) { Text($0) }
                        if answer.unread > 0 { Text("Some names could not be read from the map on this device.") }
                        if answer.isSaved { Text("From the copy saved on this device.") }
                    }
                    .font(Words.plain)
                    .foregroundStyle(Theme.textDim)
                    .padding(.top, 4)
                    // The names and signs are the map's, so its credit is under them.
                    if !model.rows.isEmpty || !model.lifts.isEmpty { SkiCreditView().padding(.top, 8) }
                } else {
                    Text("Your runs could not be read. They need a connection the first time.").font(Words.plain).foregroundStyle(Theme.textDim)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Finding the names of your runs").font(Words.plain).foregroundStyle(Theme.textDim)
                }
                .frame(minHeight: 44)
            }
        }
        .task(id: "\(season.id) \(reload) \(season.days.map(\.id).joined(separator: " "))") { await name() }
    }

    private func row(_ row: SkiMostSkied.Row, _ kind: String) -> some View {
        HStack(spacing: 10) {
            ZStack {
                if let sign = row.sign { SkiMark(sign: sign) } else if kind == "lift" { Image(systemName: "cablecar").foregroundStyle(Theme.textDim) }
            }
            .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).font(Words.strong)
                Text(row.detail).font(Words.plain).foregroundStyle(Theme.textDim).monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .accessibilityElement()
        .accessibilityLabel(row.spoken)
        .accessibilityIdentifier("ski-season-\(kind)-\(row.id)")
    }

    private func name() async {
        let season = season
        let lines = await reads.skiLines(season: season.id, days: season.days.map(\.id))
        guard !Task.isCancelled else { return }
        guard let lines else {
            answer = Answer(season: season.id, model: nil)
            return
        }
        var found: [SkiRunsOfDay] = [], unread = 0
        // A day at a time and off the main actor: each is thousands of points.
        for line in lines.value {
            let route = await Task.detached(priority: .userInitiated) { line.drawing }.value
            guard !Task.isCancelled else { return }
            guard let route, let pack = skiMap?(route) else { continue }
            let day = await Task.detached(priority: .userInitiated) { () -> SkiRunsOfDay? in
                do {
                    return try SkiRunsOfDay.read(line.activityId, route, from: pack)
                } catch {
                    return nil // said on the page, above
                }
            }.value
            guard !Task.isCancelled else { return }
            if let day { found.append(day) } else { unread += 1 }
        }
        answer = Answer(season: season.id, model: SkiMostSkied.build(found, of: season), unread: unread, isSaved: lines.stale != nil)
    }
}
#endif
