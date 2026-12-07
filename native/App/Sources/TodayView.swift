import StrengthStore
import StrengthSync
import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Environment(RestController.self) private var rest
    @State private var plan: Cached<TodayPlan>?
    @State private var loading = true
    @State private var openSession: ActiveSession?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let active = model.activeSession {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("IN PROGRESS").font(.caption.weight(.bold)).foregroundStyle(Theme.current)
                        Text(active.label ?? "Workout").font(.title2.weight(.semibold)).foregroundStyle(Theme.text)
                        Button("Resume") { openSession = active }
                            .buttonStyle(PrimaryButtonStyle())
                            .accessibilityIdentifier("resume")
                    }
                    .padding(16)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
                }

                if loading && plan == nil {
                    ProgressView().frame(maxWidth: .infinity)
                } else if let plan {
                    if let stale = plan.stale { StaleNote(stale: stale, asOf: plan.fetchedAt) }
                    if plan.value.workouts.isEmpty {
                        Text("Nothing planned today.").foregroundStyle(Theme.textDim)
                    }
                    ForEach(plan.value.workouts) { w in
                        dayCard(w, done: plan.value.doneWorkoutIds.contains(w.id),
                                finishedHere: finishedOnThisPhone.contains(w.id))
                    }
                } else {
                    Text("Couldn’t load today’s plan, and none is saved on this phone yet.")
                        .foregroundStyle(Theme.textDim)
                }

                if model.activeSession == nil {
                    Button("Start a workout without a plan") { start(nil) }
                        .buttonStyle(SecondaryButtonStyle())
                }
            }
            .padding(16)
        }
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle(Self.title(model.localDate))
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SyncChip() } }
        .refreshable { await load() }
        .task(id: "\(model.localDate)|\(model.activeSession?.id ?? "")") { await load() }
        .navigationDestination(item: $openSession) { s in
            if let account = model.account {
                SessionView(model: SessionModel(session: s, account: account, rest: rest,
                                                deviceUnit: .init(rawValue: model.settings.unit) ?? .kg))
            }
        }
    }

    static func title(_ date: String) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: date) else { return "Today" }
        return d.formatted(.dateTime.weekday(.wide).month().day())
    }

    @ViewBuilder
    func dayCard(_ w: PlannedWorkout, done serverDone: Bool, finishedHere: Bool) -> some View {
        let draft = (w.exerciseCount ?? 1) == 0
        let done = serverDone || finishedHere
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(serverDone ? "DONE" : finishedHere ? "FINISHED · ON THIS PHONE" : w.skippedAt != nil ? "SKIPPED" : draft ? "DRAFT" : "TODAY")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(done ? Theme.completed : Theme.accent)
                Spacer()
                if let n = w.exerciseCount, n > 0 {
                    Text("\(n) exercise\(n == 1 ? "" : "s")").font(.footnote).foregroundStyle(Theme.textDim)
                }
            }
            Text(w.label ?? "Day \(w.dayIndex ?? 0)").font(.title2.weight(.semibold)).foregroundStyle(Theme.text)
            if let notes = w.notes, !notes.isEmpty {
                Text(notes).font(.callout).foregroundStyle(Theme.textDim)
            }
            if let note = w.planNote, !note.isEmpty {
                Text(note).font(.callout).foregroundStyle(Theme.text)
            }
            if !done && model.activeSession == nil && !draft {
                Button("Start") { start(w) }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("start-\(w.id)")
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    /// Planned days whose session this phone finished (its end not yet confirmed by the server).
    var finishedOnThisPhone: Set<String> {
        _ = model.logRevision
        guard let all = try? model.account?.log.all() else { return [] }
        let ended = Set(all.filter { $0.name == .patchSession }.compactMap { m -> String? in
            guard let p = try? m.decodeArgs(SessionPatch.self), p.endedAt != nil else { return nil }
            return p.sessionId
        })
        return Set(all.filter { $0.name == .insertSession }.compactMap { m -> String? in
            guard let s = try? m.decodeArgs(SessionInsert.self), ended.contains(s.id) else { return nil }
            return s.plannedWorkoutId
        })
    }

    func load() async {
        loading = true
        defer { loading = false }
        guard let reads = model.account?.reads else { return }
        plan = await reads.today(model.localDate)
        if let w = plan?.value.workouts.first {
            // Warm the prescriptions cache so the session opens in a basement.
            _ = await reads.prescriptions(plannedWorkoutId: w.id)
        }
    }

    /// The session insert is durable in the log BEFORE the pointer to it exists.
    func start(_ w: PlannedWorkout?) {
        guard let log = model.account?.log else { return }
        let s = ActiveSession(id: UUID().uuidString.lowercased(), plannedWorkoutId: w?.id,
                              startedAt: ISOTime.string(Date()), label: w?.label ?? "Workout")
        do {
            try SessionWrites.startSession(log, SessionInsert(id: s.id, plannedWorkoutId: s.plannedWorkoutId, startedAt: s.startedAt))
        } catch {
            return
        }
        model.setActive(s)
        model.flush()
        RestController.requestPermission()
        openSession = s
    }
}

struct StaleNote: View {
    let stale: StaleReason
    let asOf: Date
    var body: some View {
        let when = asOf.formatted(.relative(presentation: .named))
        switch stale {
        case .offline:
            Label("Offline — showing what this phone saved \(when)", systemImage: "wifi.slash")
                .font(.footnote).foregroundStyle(Theme.textDim)
        case .refused:
            Label("Couldn’t refresh — showing what this phone saved \(when)", systemImage: "exclamationmark.circle")
                .font(.footnote).foregroundStyle(Theme.textDim)
        }
    }
}
