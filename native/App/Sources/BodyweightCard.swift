// Bodyweight on Today (ST-154): the PWA's BodyweightRow. One line saying what
// the lifter last weighed and when, taking today's figure in a tap; the
// recent weigh-ins under it, the standalone ones correctable and removable.
// Reads `v_bodyweight` only (both homes), with this phone's queue applied.

import CoreBridge
import StrengthPresentation
import StrengthStore
import StrengthSync
import SwiftUI

struct BodyweightCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tabIsShown) private var tabIsShown
    @State private var lastRead = LastRead()
    @State private var points: [BodyweightPoint] = []
    @State private var fresh = false
    @State private var loaded = false
    @State private var editing: Editing?
    @State private var text = ""
    @State private var error: String?
    @State private var showHistory = false
    @State private var armedRemove: String?

    enum Editing: Equatable {
        case new
        case correct(String)
    }

    var unit: LoadUnit { model.settings.unit }
    var latest: BodyweightPoint? { points.first }

    func shown(_ kg: Double) -> String { "\(formatLoad(kg, unit)) \(unit.rawValue)" }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Bodyweight").eyebrow(weight: .bold)
                Spacer()
                if editing == nil, model.account != nil {
                    Button(latest.map { Bodyweight.agoLabel(measuredAt: $0.measuredAt, now: Date()) == "today" } == true
                           ? "Weigh in again" : "Log today") { begin(.new) }
                        .buttonStyle(KeyButtonStyle(size: 15)).fixedSize()
                        .accessibilityIdentifier("bodyweight-log")
                }
            }
            if let latest {
                Text("\(shown(latest.weightKg)) · \(Bodyweight.agoLabel(measuredAt: latest.measuredAt, now: Date()))"
                     + (latest.source == .session ? " · before training" : "") + (latest.pending ? " · on this phone" : ""))
                    .font(Typeface.sans(17, .bold)).foregroundStyle(Theme.text)
                    .accessibilityIdentifier("bodyweight-latest")
            } else if loaded {
                Text("No weigh-ins yet.").font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
            }
            if let editing { editor(editing) }
            if let error { Text(error).font(Typeface.sans(14)).foregroundStyle(Theme.danger) }
            if points.count > 1 || points.contains(where: { $0.source == .log }) {
                Button(showHistory ? "Hide weigh-ins" : "Weigh-ins") { showHistory.toggle() }
                    .buttonStyle(LinkButtonStyle())
            }
            if showHistory { history }
        }
        .cardStyle(radius: Tokens.rPanel)
        .task(id: "\(model.account?.ownerId ?? "")|\(model.logRevision)|\(tabIsShown)") { if tabIsShown, !lastRead.holds(model.readKey) { await load() } }
    }

    func editor(_ e: Editing) -> some View {
        let fine: Double = unit == .kg ? 0.1 : 0.2
        return VStack(alignment: .leading, spacing: Tokens.s4) {
            HStack(spacing: Tokens.s4) {
                Button("−") { nudge(-fine) }.buttonStyle(KeyButtonStyle(size: 22)).frame(width: 56)
                    .accessibilityLabel("Less")
                TextField("0", text: $text).keyboardType(.decimalPad).multilineTextAlignment(.center)
                    .font(Typeface.sans(28, .heavy).monospacedDigit())
                    .accessibilityIdentifier("bodyweight-value")
                Text(unit.rawValue).foregroundStyle(Theme.textDim)
                Button("+") { nudge(fine) }.buttonStyle(KeyButtonStyle(size: 22)).frame(width: 56)
                    .accessibilityLabel("More")
            }
            if let kg = typedKg { Text(Format.formatStoredTwin(kg, unit)).font(Typeface.sans(13)).foregroundStyle(Theme.textDim) }
            HStack {
                Button(e == .new ? "Save weigh-in" : "Save correction") { save(e) }
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 18, enabled: typedKg != nil))
                    .disabled(typedKg == nil)
                    .accessibilityIdentifier("bodyweight-save")
                Button("Cancel") { editing = nil; error = nil }.buttonStyle(KeyButtonStyle(size: 16)).fixedSize()
            }
        }
    }

    var history: some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            ForEach(points) { p in
                HStack {
                    Text("\(shown(p.weightKg)) · \(Self.day(p.measuredAt))" + (p.source == .session ? " · before training" : "")
                         + (p.pending ? " · on this phone" : ""))
                        .font(Typeface.mono(14)).foregroundStyle(Theme.text)
                    Spacer()
                    // A session's weigh-in is part of that workout: not edited here.
                    if p.source == .log, let id = p.sourceId {
                        Button("Edit") { begin(.correct(id), from: p.weightKg) }.buttonStyle(LinkButtonStyle())
                        Button(armedRemove == id ? "Remove?" : "Remove") {
                            if armedRemove == id { remove(id) } else { armedRemove = id }
                        }
                        .buttonStyle(LinkButtonStyle())
                        .accessibilityIdentifier("bodyweight-remove")
                    }
                }
            }
        }
    }

    /// The typed figure as stored kg (two decimals), or nil when not a weight.
    var typedKg: Double? {
        guard let v = Double(text.replacingOccurrences(of: ",", with: ".")) else { return nil }
        let kg = Bodyweight.storedKg(typed: v, unit: unit)
        return Bodyweight.isValid(kg) ? kg : nil
    }

    func begin(_ e: Editing, from kg: Double? = nil) {
        error = nil
        armedRemove = nil
        let start = kg ?? latest?.weightKg ?? 80
        text = jsNumberText(DisplayLoad.displayLoadNumber(start, unit))
        editing = e
    }

    func nudge(_ d: Double) {
        let v = Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0
        text = jsNumberText(max(0, ((v + d) * 10).rounded() / 10))
    }

    func save(_ e: Editing) {
        guard let kg = typedKg, let log = model.account?.log else { return }
        do {
            switch e {
            case .new: try Bodyweight.record(log, weightKg: kg)
            case .correct(let id): try Bodyweight.edit(log, id: id, weightKg: kg)
            }
            editing = nil
            model.flush()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func remove(_ id: String) {
        guard let log = model.account?.log else { return }
        do {
            try Bodyweight.remove(log, id: id)
            armedRemove = nil
            model.flush()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func load() async {
        guard let account = model.account else { return }
        let key = model.readKey
        defer { if !Task.isCancelled { lastRead.keep(key) } }
        if let read = await account.reads.bodyweight(ownerId: account.ownerId) {
            fresh = read.stale == nil
            points = (try? Bodyweight.series(server: read.value, serverFresh: fresh, log: account.log)) ?? read.value
        } else {
            points = (try? Bodyweight.series(server: [], serverFresh: false, log: account.log)) ?? []
        }
        loaded = true
    }

    static func day(_ iso: String) -> String {
        guard let d = ISOTime.date(iso) else { return iso }
        return Dates.day(Dates.localDate(d, .current), today: AppModel.today())
    }
}
