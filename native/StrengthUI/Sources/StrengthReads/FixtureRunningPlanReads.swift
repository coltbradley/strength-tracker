// A made-up running coach's plan for the demo, previews and tests, over the
// same rules as the server: a confirm, a correction or a withdrawal changes
// what the next read answers. No real person's data.

import Foundation

extension FixtureReads: RunningPlanReads, RunningPlanWrites {
    public func runningPlan(week offset: Int) async -> Cached<RunningPlanState>? {
        wrap(await FixtureRunningPlan.shared.state(week: offset))
    }

    public func readPlanFiles(name: String, data: Data) async throws -> [PlanFileResult] {
        try online()
        return FixtureRunningPlan.files
    }

    public func importPlan(_ draft: PlanDraft) async throws {
        try online()
        try await FixtureRunningPlan.shared.add(draft, sourceKind: "fit_workouts")
    }

    public func correctPlan(_ draft: PlanDraft) async throws {
        try online()
        guard draft.supersedes != nil else { throw RunningPlanError.refused("There is no draft to correct.") }
        try await FixtureRunningPlan.shared.add(draft, sourceKind: nil)
    }

    public func confirmPlan(id: String) async throws {
        try online()
        try await FixtureRunningPlan.shared.confirm(id)
    }

    public func dismissPlan(id: String) async throws {
        try online()
        try await FixtureRunningPlan.shared.dismiss(id)
    }

    public func withdrawPlan(id: String) async throws {
        try online()
        try await FixtureRunningPlan.shared.withdraw(id)
    }

    private func online() throws {
        if stale == .offline { throw RunningPlanError.offline }
    }
}

/// The demo's plans, kept in memory until the app closes.
actor FixtureRunningPlan {
    static let shared = FixtureRunningPlan(draft: ProcessInfo.processInfo.arguments.contains("-plan-draft"))

    private struct Revision: Sendable {
        var plan: RunningPlan
        var runs: [PlannedRun]
        var dismissed = false
        var withdrawnOn: String?
    }

    private let today: String
    private let monday: String
    /// Oldest first; a draft that waits is always the last.
    private var revisions: [Revision]

    /// The demo has no server to ask, so its day is this device's, as the
    /// demo's lifting week is.
    init(today: String = FixtureRunningPlan.deviceDay(), draft: Bool) {
        let monday = PostgRESTAnalysisReads.weekStart(of: today) ?? today
        self.today = today
        self.monday = monday
        let before = Self.day(monday, -7), sunday = Self.day(monday, 6), saturday = Self.day(monday, 5)
        let label = "Hollis Running"

        let first = RunningPlan(id: "fixture-plan-1", sourceKind: "coach_screenshot", sourceLabel: label, coversFrom: before, coversTo: Self.day(monday, -1),
                                revision: 1, createdAt: "\(Self.day(before, -1))T18:00:00+00:00",
                                confirmedAt: "\(Self.day(before, -1))T18:05:00+00:00", effectiveFrom: before)
        // The day it could not read is never today, so Today always has a run.
        let unread = today == saturday ? Self.day(monday, 4) : saturday
        let live = RunningPlan(id: "fixture-plan-2", sourceKind: "coach_screenshot", sourceLabel: label, coversFrom: monday,
                               coversTo: Self.day(monday, 13), revision: 2,
                               unreadable: [RunningPlan.Unread(item: "cut off in the screenshot", on: unread)],
                               createdAt: "\(Self.day(monday, -1))T18:00:00+00:00",
                               confirmedAt: "\(Self.day(monday, -1))T18:05:00+00:00", effectiveFrom: monday)
        var thisWeek = Self.week(from: monday, longMin: 140)
        if !thisWeek.contains(where: { $0.plannedOn == today }) {
            thisWeek.append(RunContent(plannedOn: today, title: "Easy", durationMin: 30, sourceLabels: ["easy"]))
        }
        var all = [
            Revision(plan: first, runs: Self.numbered(Self.week(from: before, longMin: 130), first)),
            Revision(plan: live, runs: Self.numbered(thisWeek + Self.week(from: Self.day(monday, 7), longMin: 150), live)),
        ]
        if draft {
            let waiting = RunningPlan(id: "fixture-plan-3", sourceKind: "coach_screenshot", sourceLabel: label, coversFrom: monday, coversTo: sunday,
                                      revision: 3, unreadable: [RunningPlan.Unread(item: "cut off in the screenshot", on: saturday)],
                                      createdAt: "\(today)T07:00:00+00:00")
            all.append(Revision(plan: waiting, runs: Self.numbered(Self.week(from: monday, longMin: 170), waiting)))
        }
        revisions = all
    }

    // MARK: What the server would answer

    func state(week offset: Int) -> RunningPlanState {
        let from = Self.day(monday, 7 * offset), to = Self.day(from, 6)
        var state = RunningPlanState(today: today, weekStart: from)
        if let newest = revisions.last(where: { $0.plan.confirmedAt != nil }), newest.withdrawnOn == nil { state.live = newest.plan }
        for (i, revision) in revisions.enumerated() {
            state.runs += revision.runs.filter { run in
                let on = run.content.plannedOn
                return on >= from && on <= to && inForce(i, on)
            }
        }
        state.runs.sort { ($0.content.plannedOn, $0.position) < ($1.content.plannedOn, $1.position) }
        if let draft = waiting {
            state.draft = draft.plan
            state.draftRuns = draft.runs
            if let long = draft.runs.first(where: { ($0.content.durationMin ?? 0) > 154 }) {
                state.warnings = [PlanWarning(
                    reason: "This run is past your next step up: 154 min, from a longest of 140 min. It is your coach's plan and stays as written; talk to them about it.",
                    plannedOn: long.content.plannedOn, title: long.content.title)]
            }
        }
        return state
    }

    /// `v_external_plan_sessions`: the newest confirmed revision that speaks
    /// for a day, and none of them from the day one was withdrawn.
    private func inForce(_ i: Int, _ on: String) -> Bool {
        guard let from = revisions[i].plan.effectiveFrom, on >= from else { return false }
        return !revisions[i...].enumerated().contains { n, later in
            if let withdrawn = later.withdrawnOn, withdrawn <= on { return true }
            guard n > 0, let laterFrom = later.plan.effectiveFrom else { return false }
            return laterFrom <= on
        }
    }

    private var waiting: Revision? {
        revisions.last.flatMap { $0.plan.confirmedAt == nil && !$0.dismissed ? $0 : nil }
    }

    // MARK: What the athlete does

    /// `sourceKind` nil: a correction, which keeps the kind of the draft it replaces.
    func add(_ draft: PlanDraft, sourceKind: String?) throws {
        if revisions.contains(where: { $0.plan.id == draft.id }) { return }
        guard draft.supersedes == waiting?.plan.id else {
            throw RunningPlanError.refused(waiting == nil ? "That draft is no longer waiting." : "A draft plan is already waiting for the athlete.")
        }
        guard !draft.runs.isEmpty, draft.runs.allSatisfy({ $0.plannedOn >= draft.coversFrom && $0.plannedOn <= draft.coversTo }) else {
            throw RunningPlanError.refused("The server did not take one of the names, days or distances. Check them and try again.")
        }
        let plan = RunningPlan(id: draft.id, sourceKind: sourceKind ?? waiting?.plan.sourceKind ?? "coach_text", sourceLabel: draft.sourceLabel,
                               coversFrom: draft.coversFrom, coversTo: draft.coversTo, revision: revisions.count + 1,
                               unreadable: draft.unreadable, proposedBy: "athlete", createdAt: "\(today)T08:00:00+00:00")
        revisions.append(Revision(plan: plan, runs: Self.numbered(draft.runs, plan)))
    }

    func confirm(_ id: String) throws {
        let i = try index(id)
        if revisions[i].plan.confirmedAt != nil, revisions[i].withdrawnOn == nil { return }
        guard waiting?.plan.id == id else { throw RunningPlanError.refused("That external plan was already decided.") }
        let from = revisions[i].plan.coversFrom
        let spokenFor = revisions.contains { $0.plan.confirmedAt != nil && $0.plan.coversTo >= from }
        revisions[i].plan.confirmedAt = "\(today)T08:05:00+00:00"
        // What was planned before today stays as it was.
        revisions[i].plan.effectiveFrom = from < today && spokenFor ? today : from
    }

    func dismiss(_ id: String) throws {
        let i = try index(id)
        if revisions[i].dismissed { return }
        guard waiting?.plan.id == id else { throw RunningPlanError.refused("That external plan was already decided.") }
        revisions[i].dismissed = true
    }

    func withdraw(_ id: String) throws {
        let i = try index(id)
        if revisions[i].withdrawnOn != nil { return }
        guard revisions[i].plan.confirmedAt != nil else { throw RunningPlanError.refused("That plan was never confirmed.") }
        guard revisions.last(where: { $0.plan.confirmedAt != nil })?.plan.id == id else {
            throw RunningPlanError.refused("A newer revision is live; withdraw that one.")
        }
        revisions[i].withdrawnOn = today
    }

    private func index(_ id: String) throws -> Int {
        guard let i = revisions.firstIndex(where: { $0.plan.id == id }) else {
            throw RunningPlanError.refused("That plan is no longer there.")
        }
        return i
    }

    // MARK: Data

    /// Five runs, Friday off and nothing read for Saturday.
    private static func week(from monday: String, longMin: Double) -> [RunContent] {
        [
            RunContent(plannedOn: monday, title: "Easy", durationMin: 40, target: "RPE 3", sourceLabels: ["easy"]),
            RunContent(plannedOn: day(monday, 1), title: "Hill repeats", description: "Strong but controlled. Walk back down if you need to.",
                       steps: [PlanStep(kind: "warm_up", durationS: 900), PlanStep(kind: "work", repeats: 6, durationS: 240, target: "uphill"),
                               PlanStep(kind: "cool_down", durationS: 600)], sourceLabels: ["key"]),
            RunContent(plannedOn: day(monday, 2), title: "Easy", durationMin: 45, sourceLabels: ["easy"]),
            RunContent(plannedOn: day(monday, 3), title: "Easy + strides", durationMin: 40,
                       steps: [PlanStep(kind: "strides", repeats: 6)], sourceLabels: ["easy"]),
            RunContent(plannedOn: day(monday, 6), title: "Long run", description: "Hilly.", durationMin: longMin, sourceLabels: ["long"]),
        ]
    }

    private static func numbered(_ runs: [RunContent], _ plan: RunningPlan) -> [PlannedRun] {
        var perDay: [String: Int] = [:]
        // By day, and within a day in the order given.
        let ordered = runs.enumerated().sorted { ($0.element.plannedOn, $0.offset) < ($1.element.plannedOn, $1.offset) }
        return ordered.map { n, content in
            let position = perDay[content.plannedOn] ?? 0
            perDay[content.plannedOn] = position + 1
            let origin = plan.confirmedAt.map { PlannedRun.Origin(revision: plan.revision, sourceKind: plan.sourceKind, confirmedAt: $0) }
            return PlannedRun(id: "\(plan.id)-run-\(n)", sourceLabel: plan.sourceLabel, position: position, content: content, plan: origin)
        }
    }

    static let files: [PlanFileResult] = [
        .read(name: "hills.fit", run: RunContent(plannedOn: "", title: "Hill repeats",
                                                 steps: [PlanStep(kind: "warm_up", durationS: 900), PlanStep(kind: "work", repeats: 6, durationS: 240),
                                                         PlanStep(kind: "cool_down", durationS: 600)]), unreadable: ["the target of step 2"]),
        .read(name: "long.fit", run: RunContent(plannedOn: "", title: "Long run", distanceKm: 24, steps: [PlanStep(kind: "work", distanceM: 24_000)]),
              unreadable: []),
        .rejected(name: "tuesday.fit", why: "this is a recorded activity, not a planned workout"),
    ]

    private static func day(_ day: String, _ n: Int) -> String { PostgRESTAnalysisReads.day(day, plus: n) ?? day }

    static func deviceDay() -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        #if os(macOS)
        // The Mac's sample lives on the sample's own day.
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: FixtureReads.now)
        #else
        return f.string(from: Date())
        #endif
    }
}
