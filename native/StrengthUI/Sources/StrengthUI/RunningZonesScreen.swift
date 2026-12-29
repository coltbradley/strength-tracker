// Zones: a change that waits for the athlete, the zones they have by heart rate
// with the pace they lately ran there, the paces for hard running, how those have changed, and how each threshold was measured. The
// words are RunningZonesModel's and ZoneHistory's; every edge is the server's.
// Nothing here changes but by the athlete's own hand.

#if canImport(SwiftUI)
import Charts
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct RunningZonesScreen: View {
    public typealias Reads = RunningZonesReads & RunningZonesWrites & FitnessReads
    let reads: any Reads
    let timeZone: TimeZone
    let today: String
    let reload: Int
    /// Changes made here, so they are read back.
    @State private var changes = 0
    /// Comes after the zones: it goes over a year of runs.
    @State private var lately: Fitness.InZones?

    /// `today` is the athlete's local date.
    public init(reads: any Reads, timeZone: TimeZone, today: String, reload: Int) {
        self.reads = reads
        self.timeZone = timeZone
        self.today = today
        self.reload = reload
    }

    public var body: some View {
        let reads = reads
        ReadView(reload: reload * 1_000 + changes, timeZone: timeZone, load: { await reads.runningZones() }) { data in
            let held = lately?.held.flatMap { h in data.zones.hr?.zones?.contains { $0.zone == 2 && $0.high.map { HeartZone.top(2, $0) } == h.bpm } == true ? h : nil }
            RunningZonesView(data: data, model: RunningZonesModel.build(data, timeZone: timeZone, lately: lately?.paces ?? []),
                             history: data.timeline.flatMap { ZoneHistory.build($0, today: today) }, held: held, today: today, writes: reads) { changes += 1 }
        }
        .task(id: reload * 1_000 + changes) {
            let found = await FitnessLoad.inZones(reads, today: today, timeZone: timeZone)
            if !Task.isCancelled { lately = found }
        }
        .screenTitle("Zones")
    }
}

struct RunningZonesView: View {
    let data: RunningZones
    let model: RunningZonesModel
    let history: ZoneHistory?
    let held: Fitness.Held?
    let today: String
    let writes: any RunningZonesWrites
    let changed: () -> Void
    @State private var draft: ZoneForm?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !model.proposals.isEmpty { proposals }
                CardFrame(title: "Your zones") {
                    if model.zones.isEmpty { NoteText(RunningZonesModel.none) } else { ZoneRows(rows: model.zones) }
                    if let note = model.latelyNote { NoteText(note) }
                    if let stale = model.stale { NoteText(stale) }
                    if !model.basis.isEmpty {
                        FoldSection("What they rest on", line: nil, fold: .list("zone-basis")) {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(model.basis, id: \.self) { NoteText($0) }
                            }
                        }
                    }
                    Button(model.zones.isEmpty ? "Set your zones" : "Change your zones") { draft = ZoneForm(draft: ZoneDraft(data, today: today)) }
                        .font(Words.strong)
                        .foregroundStyle(Theme.accent)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("change-zones")
                }
                ForEach(model.hard) { hard in
                    CardFrame(title: hard.title) {
                        ZoneRows(rows: hard.rows.map { .init(id: $0.id, ranges: [$0.range]) }, names: Dictionary(uniqueKeysWithValues: hard.rows.map { ($0.id, $0.label) }))
                        ForEach(hard.lines, id: \.self) { NoteText($0) }
                    }
                }
                if let compare = ThresholdCompare.build(data.opinions) { CardFrame(title: ThresholdCompare.title) { CompareRows(compare: compare, writes: writes, today: today, changed: changed) } }
                if let history { CardFrame(title: ZoneHistory.title) { ZoneHistoryView(history: history, held: held) } }
                FoldSection("Where each comes from", line: nil, fold: .list("zone-thresholds")) {
                    LazyVGrid(columns: cardColumns(minimum: 340), spacing: 16) { ForEach(model.thresholds) { threshold($0) } }
                }
            }
            .foregroundStyle(Theme.text)
            .padding(16)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .sheet(item: $draft) { ZoneSheet(writes: writes, form: $0, saved: changed) }
    }

    private var proposals: some View {
        CardFrame(title: "Waiting for you") {
            NoteText(RunningZonesModel.proposalNote)
            ForEach(model.proposals) { p in
                Divider()
                ProposalRow(proposal: p, writes: writes, answered: changed)
            }
        }
    }

    private func threshold(_ t: ThresholdCard) -> some View {
        CardFrame(title: t.name) {
            HStack(alignment: .firstTextBaseline) {
                Text(t.value).font(Words.heading).monospacedDigit().foregroundStyle(t.isSet ? Theme.text : Theme.textDim)
                if t.isStale { TagText("Stale") }
            }
            if let staleness = t.staleness { Text(staleness).font(Words.plain).fixedSize(horizontal: false, vertical: true) }
            ForEach(t.lines, id: \.self) { NoteText($0) }
        }
    }
}

private struct ProposalRow: View {
    let proposal: ZoneProposalCard
    let writes: any RunningZonesWrites
    let answered: () -> Void
    @State private var isSending = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(proposal.name).font(Words.strong)
            Text(proposal.proposed).monospacedDigit()
            Text(proposal.current).monospacedDigit().foregroundStyle(Theme.textDim)
            ForEach(proposal.lines, id: \.self) { NoteText($0) }
            NoteText("Taken, it counts from today. Earlier runs keep the zones they had.")
            HStack(spacing: 24) {
                Button("Use it") { answer(true) }.fontWeight(.semibold).accessibilityIdentifier("zone-take-\(proposal.id)")
                Button("Not now") { answer(false) }.accessibilityIdentifier("zone-leave-\(proposal.id)")
            }
            .foregroundStyle(Theme.accent)
            .frame(minHeight: 44)
            .disabled(isSending)
            if let problem { Text(problem).font(Words.plain).foregroundStyle(Theme.danger) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func answer(_ takes: Bool) {
        isSending = true
        problem = nil
        Task {
            do {
                try await writes.answerZoneProposal(id: proposal.id, takes: takes)
                answered()
            } catch let error as ZoneWriteError {
                problem = error.message
            } catch {
                problem = "That was not saved. Try again."
            }
            isSending = false
        }
    }
}

/// Our threshold and the watch's, and a way to take either.
private struct CompareRows: View {
    let compare: ThresholdCompare
    let writes: any RunningZonesWrites
    let today: String
    let changed: () -> Void
    @State private var isSending = false
    @State private var problem: String?
    /// One id, so a second try is the same change.
    @State private var id = UUID().uuidString.lowercased()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(compare.sentence).font(Words.plainStrong).monospacedDigit().fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("threshold-compare")
            ForEach(compare.rows) { r in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(r.title).font(Words.strong)
                        Spacer(minLength: 8)
                        Text(r.value).monospacedDigit()
                    }
                    NoteText(r.detail)
                    if r.inUse {
                        TagText("In use")
                    } else if r.canTake {
                        HStack(spacing: 24) {
                            Button("Use this one") { send { try await take(r) } }.fontWeight(.semibold)
                                .accessibilityLabel("Use \(r.value), \(r.title)").accessibilityIdentifier("threshold-take-\(r.id)")
                            if r.canLeave, let waiting = compare.waiting {
                                Button("Not now") { send { try await writes.answerZoneProposal(id: waiting, takes: false) } }
                                    .accessibilityLabel("Not now, \(r.title)").accessibilityIdentifier("threshold-leave-\(r.id)")
                            }
                        }
                        .foregroundStyle(Theme.accent).frame(minHeight: 44).disabled(isSending)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if r.id != compare.rows.last?.id { Divider() }
            }
            if let problem { Text(problem).font(Words.plain).foregroundStyle(Theme.danger) }
            NoteText(ThresholdCompare.note)
        }
    }

    private func take(_ r: ThresholdCompare.Row) async throws {
        switch r.source {
        case .ours: try await writes.setZones([ZoneEdit(id: id, anchor: "lthr", method: "from_runs", input: [:])], from: today)
        case .watch: if let waiting = compare.waiting { try await writes.answerZoneProposal(id: waiting, takes: true) }
        }
    }

    private func send(_ write: @escaping @MainActor () async throws -> Void) {
        isSending = true
        problem = nil
        Task {
            do {
                try await write()
                // Done: taking it again later is another change.
                id = UUID().uuidString.lowercased()
                changed()
            } catch let error as ZoneWriteError {
                problem = error.message
            } catch {
                problem = "That was not saved. Try again."
            }
            isSending = false
        }
    }
}

/// Zone and heart rate side by side; under each other in large type.
private struct ZoneRows: View {
    let rows: [RunningZonesModel.Zone]
    /// Another name than "Zone 4".
    var names: [Int: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { z in
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        name(z).fixedSize()
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 1) { ranges(z) }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        name(z)
                        ranges(z)
                    }
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if z.id != rows.last?.id { Divider() }
            }
        }
    }

    private func name(_ z: RunningZonesModel.Zone) -> some View { Text(names[z.id] ?? "Zone \(z.id)").font(Words.strong) }
    private func ranges(_ z: RunningZonesModel.Zone) -> some View {
        ForEach(z.ranges, id: \.self) { r in
            Text(r).font(r == z.ranges.first ? Words.plain : Words.note).foregroundStyle(r == z.ranges.first ? Theme.text : Theme.textDim).monospacedDigit()
        }
    }
}

struct ZoneHistoryView: View {
    let history: ZoneHistory
    /// The pace run at the top of zone 2, as on the Running page.
    let held: Fitness.Held?
    @State private var showsPace = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(shown?.sentence ?? history.sentence).font(Words.plainStrong).monospacedDigit().fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("zone-history")
            if held != nil {
                Picker("Zone 2 by", selection: $showsPace) {
                    Text("Heart rate").tag(false)
                    Text("Pace").tag(true)
                }
                    .pickerStyle(.segmented).labelsHidden().frame(minHeight: 44)
            }
            if let shown {
                HeldChart(held: shown)
                NoteText(shown.key)
            } else if let chart = history.charts.first {
                picture(chart)
            }
            ForEach(history.entries) { e in
                VStack(alignment: .leading, spacing: 1) {
                    Text(e.day).font(Words.noteStrong)
                    ForEach(e.lines, id: \.self) { Text($0).font(Words.plain).monospacedDigit().fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            NoteText(ZoneHistory.note)
        }
    }

    private var shown: Fitness.Held? { showsPace ? held : nil }

    private func picture(_ c: ZoneHistory.Chart) -> some View {
        Chart {
            ForEach(c.moved, id: \.self) { d in
                RuleMark(x: .value("Changed", Double(d))).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(Theme.textDim.opacity(0.6))
            }
            ForEach(c.steps) { s in
                RuleMark(xStart: .value("From", Double(s.from)), xEnd: .value("To", Double(s.to)), y: .value("Edge", s.value))
                    .lineStyle(StrokeStyle(lineWidth: s.edge == 2 ? 3 : 1.5, lineCap: .round))
                    .foregroundStyle(s.edge == 2 ? TrendInk.run : Theme.textDim)
            }
        }
        .chartYScale(domain: .automatic(includesZero: false, reversed: c.kind == .pace))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel { if let v = value.as(Double.self) { Text(c.label(v)).font(Words.note) } }
            }
            // The names stand beside the picture, where no line crosses them.
            AxisMarks(position: .trailing, values: c.steps.filter { c.names[$0.id] != nil }.map(\.value)) { value in
                AxisValueLabel {
                    if let v = value.as(Double.self), let s = c.steps.last(where: { c.names[$0.id] != nil && $0.value == v }), let name = c.names[s.id] {
                        Text("\(name)\n\(c.label(v))").font(Words.note).monospacedDigit().foregroundStyle(Theme.text)
                    }
                }
            }
        }
        .monthAxis(history.axis)
        .frame(height: 190)
        .chartSpoken(c.spoken)
    }
}

// MARK: changing them

struct ZoneForm: Identifiable {
    let id = UUID()
    let draft: ZoneDraft
}

struct ZoneSheet: View {
    let writes: any RunningZonesWrites
    let saved: () -> Void
    @State private var draft: ZoneDraft
    @State private var highest = 185
    @State private var problem: String?
    @State private var isSaving = false
    @Environment(\.dismiss) private var dismiss

    init(writes: any RunningZonesWrites, form: ZoneForm, saved: @escaping () -> Void) {
        self.writes = writes
        self.saved = saved
        _draft = State(initialValue: form.draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let problem { Text(problem).foregroundStyle(Theme.danger).accessibilityIdentifier("zones-problem") }
                Section {
                    edge("Zone 2 ends at", 2)
                    edge("Threshold heart rate", 4)
                } header: { Text("Heart rate") } footer: { Text("Zone 2 ends where you can still talk in sentences. Threshold heart rate is what you could hold for about an hour.") }
                Section {
                    if let estimates = draft.estimates { Text(estimates).font(Words.note).foregroundStyle(Theme.textDim).accessibilityIdentifier("zones-estimates") }
                    ForEach(draft.rows) { r in LabeledContent(r.label, value: r.range).monospacedDigit() }
                    DisclosureGroup("Move the other two edges") {
                        edge("Zone 1 ends at", 1)
                        edge("Zone 3 ends at", 3)
                    }
                    DisclosureGroup("Fill in from your highest heart rate") {
                        Stepper("\(highest) bpm", value: $highest, in: 140...220).monospacedDigit()
                        Button("Fill in the zones") { draft.fill(highest: highest) }.accessibilityIdentifier("zones-fill")
                    }
                    if let warns = draft.warns { Text(warns).font(Words.note).foregroundStyle(Theme.textDim) }
                } header: { Text("The zones") }
                Section {
                    if let pace = draft.pace {
                        Stepper(value: Binding(get: { -pace }, set: { draft.pace = -$0 }), in: -900 ... -120) {
                            LabeledContent("Threshold pace", value: DistanceUnit.current.pace(seconds: Double(pace)))
                        }
                        .monospacedDigit()
                        .accessibilityIdentifier("zones-pace")
                    } else {
                        Button("Add a threshold pace") { draft.pace = Int((DistanceUnit.current.metres / 3.33).rounded()) }.frame(minHeight: 44)
                    }
                } header: { Text("Pace") } footer: { Text("For flat ground. Your paces for hard running come from this; what you run in zone 2 comes from your runs.") }
                Section {
                    CivilDayPicker(title: "From", day: $draft.from, latest: draft.today).accessibilityIdentifier("zones-from")
                } footer: { Text(draft.counts) }
            }
            .formStyle(.grouped)
            .disabled(isSaving)
            .onChange(of: draft) { problem = nil }
            .navigationTitle("Change your zones")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(isSaving) }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(isSaving).accessibilityIdentifier("zones-save") }
            }
        }
        .interactiveDismissDisabled(isSaving)
        #if os(macOS)
        .frame(width: 460, height: 620)
        #endif
    }

    private func edge(_ title: String, _ zone: Int) -> some View {
        Stepper(value: Binding(get: { draft.edges[zone - 1] }, set: { draft.move(zone, to: $0) }), in: ZoneDraft.beats) {
            LabeledContent(title, value: draft.label(zone))
        }
        .disabled(!draft.canMove(zone))
        .monospacedDigit()
        .accessibilityIdentifier("zone-edge-\(zone)")
    }

    private func save() {
        if let why = draft.problem {
            problem = why
            return
        }
        isSaving = true
        let edits = draft.edits, day = draft.from
        Task {
            do {
                try await writes.setZones(edits, from: day)
                saved()
                dismiss()
            } catch let error as ZoneWriteError {
                problem = error.message
            } catch {
                problem = "Your zones were not saved. Try again."
            }
            isSaving = false
        }
    }
}
#endif
