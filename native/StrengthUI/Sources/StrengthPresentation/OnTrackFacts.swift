// Each line of "On track": what it is now, what it is beside, and what the race
// asks. Unknown is left out or said, and never decides a comparison.

import Foundation
import StrengthCore
import StrengthReads

extension OnTrackWork {
    /// A line, with what decides whether and where it is shown.
    struct Fact {
        var line: OnTrack.Line
        var standing: OnTrack.Standing? { line.standing }
        /// How much of what the race asks was done. Orders the lines; never shown.
        var covered: Double?
        /// What it stands beside: "the plan", "your last build".
        var name: String?
        var isPlan = false
        var isWorthSaying = false
    }

    /// One kind over some days.
    struct Amount {
        var value: Double
        var run: TrackDay?
        /// Runs that might have changed it and hold no figure.
        var unknown = 0
        var count = 0
    }

    // MARK: Amounts

    func amount(_ kind: OnTrack.Kind, _ from: Int, _ to: Int) -> Amount? {
        let days = runs.filter { (from...max(from, to)).contains($0.day) }, weeks = Double(max(1, to - from + 1)) / 7
        func most(_ of: (TrackDay) -> Double?, _ among: [TrackDay]) -> Amount? {
            guard let best = among.filter({ of($0) != nil }).max(by: { (of($0) ?? 0) < (of($1) ?? 0) }), let value = of(best) else { return nil }
            return Amount(value: value, run: best, unknown: among.filter { of($0) == nil }.count, count: among.count)
        }
        switch kind {
        case .longRun: return days.isEmpty ? Amount(value: 0) : most(\.minutes, days)
        case .descent: return most(\.down, days.filter { !$0.isFlat || $0.down != nil })
        case .climb: return most(\.up, days.filter { !$0.isFlat || $0.up != nil })
        case .time:
            let known = days.compactMap(\.moving)
            guard !known.isEmpty else { return nil }
            return Amount(value: known.reduce(0, +) / weeks, unknown: days.count - known.count, count: days.count)
        case .strength:
            guard let first = lifts.min(), first <= from + 6 else { return nil }
            return Amount(value: Double(lifts.filter { (from...max(from, to)).contains($0) }.count) / weeks)
        case .fuel:
            let said = f.data.fuel.compactMap { x -> Double? in
                guard !x.race, let day = Dates.dayNumber(x.localDate), day >= from, day <= to else { return nil }
                return x.carbsGPerH
            }
            return middle(said)
        case .hold:
            return middle(f.hold.compactMap { x in
                guard let day = Dates.dayNumber(x.day), day >= from, day <= to else { return nil }
                return x.slowerLatePct
            })
        }
    }

    private func middle(_ values: [Double]) -> Amount? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted(), n = s.count
        return Amount(value: n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2, count: n)
    }

    // MARK: Words

    func said(_ kind: OnTrack.Kind, _ a: Amount) -> String {
        switch kind {
        case .longRun:
            guard a.value > 0 else { return "no run" }
            return ([OnTrackText.time(a.value), a.run?.metres.map(EnduranceText.distance)] as [String?]).compactMap { $0 }.joined(separator: ", ")
        case .descent, .climb: return "\(EnduranceText.height(a.value)) in one run"
        case .time: return "\(OnTrackText.time(a.value)) a week"
        case .strength:
            let n = TrendsText.short(a.value)
            return "\(n) \(n == "1" ? "session" : "sessions") a week"
        case .fuel: return "\(EnduranceText.whole(a.value)) g of carbohydrate an hour"
        case .hold:
            let n = Int(a.value.rounded())
            return n == 0 ? "no slower late" : "\(abs(n))% \(n > 0 ? "slower" : "faster") late"
        }
    }

    /// The same, where the line has already said what it is about.
    func brief(_ kind: OnTrack.Kind, _ a: Amount) -> String {
        switch kind {
        case .descent, .climb: EnduranceText.height(a.value)
        case .strength: "\(TrendsText.short(a.value)) a week"
        case .fuel: "\(EnduranceText.whole(a.value)) g"
        default: said(kind, a)
        }
    }

    private static func sentence(_ standing: OnTrack.Standing, _ name: String) -> String {
        switch standing {
        case .behind: "Behind \(name)"
        case .same: "About the same as \(name)"
        case .ahead: "Ahead of \(name)"
        }
    }

    // MARK: A line

    func fact(_ kind: OnTrack.Kind, beside: Beside?, own: Beside?) -> Fact? {
        guard let now = amount(kind, start, end) else { return nil }
        var fact = Fact(line: OnTrack.Line(kind: kind, now: said(kind, now).capitalizedFirst))
        ask(&fact, now, own?.earlier)
        if let plan = plan(kind, now) {
            fact.line.standing = plan.standing
            fact.line.beside = plan.text
            fact.name = "the plan"
            fact.isPlan = true
        } else if let beside, let then = amount(kind, start - beside.shift, end - beside.shift) {
            compare(&fact, now, then, beside)
        }
        detail(&fact, now, beside)
        if let target = target(kind) {
            fact.line.ask = ([fact.line.ask, target] as [String?]).compactMap { $0 }.joined(separator: " ")
            fact.isWorthSaying = true
        }
        fact.line.picture = picture(kind, own, isPlan: fact.isPlan)
        return fact
    }

    private func compare(_ fact: inout Fact, _ now: Amount, _ then: Amount, _ beside: Beside) {
        let kind = fact.line.kind, standing = OnTrack.Tolerance.standing(now.value, then.value, kind)
        // Holding on is a fact beside a fact, not something to be ahead on.
        if kind == .hold {
            guard min(now.count, then.count) >= OnTrack.holdRuns else { return }
            fact.line.beside = "\(beside.name.capitalizedFirst): \(said(kind, then))."
            fact.isWorthSaying = standing != .same
            return
        }
        // A run with no figure could turn it round.
        if (standing == .behind && now.unknown > 0) || (standing == .ahead && then.unknown > 0) { return }
        fact.line.standing = standing
        fact.line.beside = "\(Self.sentence(standing, beside.name)): \(brief(kind, then))."
        fact.name = beside.name
    }

    private func ask(_ fact: inout Fact, _ now: Amount, _ earlier: Earlier?) {
        guard isNear, let race else { return }
        switch fact.line.kind {
        case .longRun:
            guard let km = race.distanceKm, km > 0 else { return }
            var text = "The race is \(DistanceUnit.current.trimmedDistance(km * 1000, 1))"
            if let earlier, let time = knownTime(earlier) { text += "; \(earlier.name) took \(OnTrackText.time(time))" }
            fact.line.ask = text + "."
            fact.covered = now.value == 0 ? 0 : now.run?.metres.map { $0 / (km * 1000) }
        case .descent, .climb:
            let isDown = fact.line.kind == .descent
            guard let metres = isDown ? race.descentM : race.ascentM, metres > 0 else {
                if (isDown ? race.descentM : race.ascentM) == nil { fact.line.ask = "How far the race goes \(isDown ? "down" : "up") is not entered." }
                return
            }
            fact.line.ask = "The race goes \(isDown ? "down" : "up") \(EnduranceText.height(metres))."
            fact.covered = now.value / metres
        default: return
        }
    }

    /// How long a race of about this length took, when there was one. A fact, not a guess at this one.
    private func knownTime(_ e: Earlier) -> Double? {
        guard let km = race?.distanceKm, let metres = e.run?.metres, abs(metres - km * 1000) <= 0.2 * km * 1000 else { return nil }
        return e.run?.minutes
    }

    private func detail(_ fact: inout Fact, _ now: Amount, _ beside: Beside?) {
        switch fact.line.kind {
        case .longRun:
            fact.line.detail = now.run.map { Dates.day(Dates.day(fromNumber: $0.day), today: f.today) }
        case .descent, .climb:
            let isDown = fact.line.kind == .descent
            var parts: [String] = []
            let weekly = Dictionary(grouping: runs.filter { (start...end).contains($0.day) }) { ProgramWeek.start($0.day, f.weekStartsOn) }
                .values.map { days in days.compactMap { isDown ? $0.down : $0.up }.reduce(0, +) }
            if let most = weekly.max(), most > now.value + 1 { parts.append("\(EnduranceText.height(most)) in the biggest week") }
            if now.unknown > 0 { parts.append("\(TrendsText.count(now.unknown, "run")) with no height known") }
            fact.line.detail = parts.isEmpty ? nil : parts.joined(separator: " · ")
        case .time:
            guard let gaps = gaps(shiftedBy: 0), gaps > 0 else { return }
            let then = beside.flatMap { b in self.gaps(shiftedBy: weeksBack(b)).map { ($0, b.name) } }
            fact.line.detail = "\(gaps) of the last 6 full weeks had no run" + (then.map { $0.0 == gaps ? "" : "; \($0.0 == 0 ? "none" : String($0.0)) in \($0.1)" } ?? "")
            fact.isWorthSaying = gaps > (then?.0 ?? 0)
        case .fuel, .hold:
            fact.line.detail = "Middle of \(TrendsText.count(now.count, "long run"))"
        case .strength: return
        }
    }

    // MARK: Weeks, from the chosen start

    /// Whole weeks back to the weeks it is beside, race week on race week.
    private func weeksBack(_ b: Beside) -> Int {
        guard let e = b.earlier, let raceDay else { return b.shift / 7 }
        return (ProgramWeek.start(raceDay, f.weekStartsOn) - ProgramWeek.start(e.raceDay, f.weekStartsOn)) / 7
    }

    /// Of six full weeks, how many had no run. nil where the first of them is before the first run.
    func gaps(shiftedBy weeks: Int) -> Int? {
        let last = ProgramWeek.start(end + 1, f.weekStartsOn) - 7 * (weeks + 1), first = last - 7 * (OnTrack.weeks - 1)
        guard let known = runs.first?.day, known <= first + 6 else { return nil }
        let ran = Set(runs.map { ProgramWeek.start($0.day, f.weekStartsOn) })
        return stride(from: first, through: last, by: 7).filter { !ran.contains($0) }.count
    }

    /// nil: before the first run, or runs whose figure nobody knows.
    private func weekly(_ kind: OnTrack.Kind, _ week: Int, before limit: Int) -> Double? {
        guard let first = kind == .strength ? lifts.min() : runs.first?.day, week + 6 >= first else { return nil }
        if kind == .strength { return Double(lifts.filter { (week..<min(week + 7, limit)).contains($0) }.count) }
        let days = runs.filter { (week..<max(week, min(week + 7, limit))).contains($0.day) }
        guard !days.isEmpty else { return 0 }
        let known = days.compactMap { r -> Double? in
            switch kind {
            case .longRun: r.minutes
            case .descent: r.down
            case .climb: r.up
            default: r.moving
            }
        }
        return known.isEmpty ? nil : kind == .time ? known.reduce(0, +) : known.max()
    }

    private func picture(_ kind: OnTrack.Kind, _ beside: Beside?, isPlan: Bool) -> OnTrack.Picture? {
        guard kind != .fuel, kind != .hold else { return nil }
        let week = ProgramWeek.start(end, f.weekStartsOn), first = week - 7 * (OnTrack.weeks - 1)
        let last = isNear ? raceDay.map { ProgramWeek.start($0, f.weekStartsOn) } ?? week : week
        let slots = (last - first) / 7 + 1
        let now = (0..<OnTrack.weeks).compactMap { i -> OnTrack.Picture.Bar? in
            weekly(kind, first + 7 * i, before: end + 1).map { OnTrack.Picture.Bar(slot: i, value: $0, soFar: first + 7 * i + 6 > end) }
        }
        let then: [Double?] = (0..<slots).map { i in
            let w = first + 7 * i
            if isPlan { return planned(kind, w) }
            guard let beside else { return nil }
            // The earlier race itself is the mark at the end, not a week of the build.
            if let e = beside.earlier { return weekly(kind, w - 7 * weeksBack(beside), before: e.raceDay) }
            return w > week ? nil : weekly(kind, w - 7 * OnTrack.weeks, before: end + 1)
        }
        var pieces: [[OnTrack.Picture.Point]] = [[]]
        for (i, value) in then.enumerated() {
            if let value { pieces[pieces.count - 1].append(.init(slot: i, value: value)) } else if !(pieces.last ?? []).isEmpty { pieces.append([]) }
        }
        pieces.removeAll(where: \.isEmpty)
        var race: Double?
        if isNear {
            switch kind {
            case .descent: race = self.race?.descentM
            case .climb: race = self.race?.ascentM
            case .longRun: race = beside?.earlier.flatMap { knownTime($0) }
            default: break
            }
        }
        let top = (now.map(\.value) + then.compactMap { $0 } + [race ?? 0]).max() ?? 0
        guard top > 0 else { return nil }
        return OnTrack.Picture(slots: slots, now: now, then: pieces, race: race, top: top)
    }

    // MARK: The plan

    /// The plan's own figure for the days it has covered so far, and the person's over the same days.
    private func plan(_ kind: OnTrack.Kind, _ now: Amount) -> (standing: OnTrack.Standing, text: String)? {
        if kind == .strength { return phase }
        guard kind == .longRun || kind == .time else { return nil }
        let all = f.data.planned.compactMap { p in Dates.dayNumber(p.content.plannedOn).map { (day: $0, run: p.content) } }
        guard let began = all.map(\.day).min() else { return nil }
        let from = max(start, began), due = all.filter { (from...max(from, end)).contains($0.day) }.map(\.run)
        guard end - from >= 6, !due.isEmpty else { return nil }
        let minutes = due.compactMap(\.durationMin), far = due.compactMap(\.distanceKm).map { $0 * 1000 }, mine = runs.filter { (from...end).contains($0.day) }
        // A day the plan could not be read for may have been the longest, or more hours.
        let isPartial = f.data.planUnread.contains { $0.isEmpty || Dates.dayNumber($0).map { (from...end).contains($0) } ?? true }
        var ours: Double, its: Double, word: (Double) -> String, standing: OnTrack.Standing
        if kind == .time {
            guard minutes.count == due.count else { return nil }
            let weeks = Double(end - from + 1) / 7
            its = minutes.reduce(0, +) / weeks
            ours = mine.compactMap(\.moving).reduce(0, +) / weeks
            word = { "\(OnTrackText.time($0)) a week" }
            if mine.contains(where: { $0.moving == nil }), ours < its { return nil }
            standing = OnTrack.Tolerance.standing(ours, its, kind)
        } else if minutes.count == due.count, let longest = minutes.max() {
            its = longest
            ours = mine.compactMap(\.minutes).max() ?? 0
            word = OnTrackText.time
            standing = OnTrack.Tolerance.standing(ours, its, kind)
        } else if far.count == due.count, let longest = far.max() {
            its = longest
            ours = mine.compactMap(\.metres).max() ?? 0
            word = { EnduranceText.distance($0) }
            let room = OnTrack.Tolerance.of(kind).share * its
            standing = ours < its - room ? .behind : ours > its + room ? .ahead : .same
        } else { return nil }
        if isPartial, standing != .behind { return nil }
        let isSaid = ours == now.value || (kind == .longRun && ours == now.run?.metres)
        return (standing, "\(Self.sentence(standing, "the plan")): \(word(its))\(isSaid ? "" : since(from, ours == 0 ? "nothing" : word(ours))).")
    }

    /// What was done since the plan began, when the line's own figure is about longer.
    private func since(_ from: Int, _ ours: String) -> String { "; you did \(ours) since \(Dates.day(Dates.day(fromNumber: from), today: f.today))" }

    /// The phase a day is in, of the ones about this side.
    private func phase(_ side: String) -> PlanPhase? {
        let day = Dates.day(fromNumber: end)
        return f.data.phases.first { ($0.modality == side || $0.modality == "both") && $0.startsOn <= day && $0.endsOn >= day }
    }

    private var phase: (standing: OnTrack.Standing, text: String)? {
        guard let p = phase("strength"), let asked = p.sessionsPerWeek, let began = Dates.dayNumber(p.startsOn) else { return nil }
        let from = max(start, began)
        guard end - from >= 6, let mine = amount(.strength, from, end) else { return nil }
        let standing = OnTrack.Tolerance.standing(mine.value, Double(asked), .strength)
        return (standing, "\(Self.sentence(standing, "the plan")): \(asked) a week\(from == start ? "" : since(from, TrendsText.short(mine.value))).")
    }

    private func planned(_ kind: OnTrack.Kind, _ week: Int) -> Double? {
        let from = Dates.day(fromNumber: week), to = Dates.day(fromNumber: week + 6)
        if kind == .strength {
            return f.data.phases.first { ($0.modality == "strength" || $0.modality == "both") && $0.startsOn <= to && $0.endsOn >= from }?.sessionsPerWeek.map(Double.init)
        }
        let runs = f.data.planned.map(\.content).filter { $0.plannedOn >= from && $0.plannedOn <= to }, minutes = runs.compactMap(\.durationMin)
        guard !runs.isEmpty, minutes.count == runs.count else { return nil }
        return kind == .time ? minutes.reduce(0, +) : minutes.max()
    }

    /// The long run the season's phase wants to have seen, while it has not.
    private func target(_ kind: OnTrack.Kind) -> String? {
        guard kind == .longRun, let p = phase("running"), let gates = p.exitGates, let began = Dates.dayNumber(p.startsOn),
              let gate = (gates.all + gates.any).first(where: { $0.gate == "long_run_reached" }) else { return nil }
        let done = runs.filter { $0.day >= began }
        var parts: [String] = []
        if let km = gate.distanceKm, !done.contains(where: { ($0.metres ?? 0) >= km * 1000 }) { parts.append(DistanceUnit.current.trimmedDistance(km * 1000, 1)) }
        if let minutes = gate.durationMin.map({ Double($0) }), !done.contains(where: { ($0.minutes ?? 0) >= minutes }) { parts.append(OnTrackText.time(minutes)) }
        return parts.isEmpty ? nil : "\(p.name) asks for one run of \(parts.joined(separator: " and ")) by \(Dates.day(p.endsOn, today: f.today))."
    }
}
