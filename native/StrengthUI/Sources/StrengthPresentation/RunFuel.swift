// What was taken during a run: the card, the draft behind the sheet, and the
// look back over long runs. Pure. "Not said" is nil throughout and is never
// shown, summed or sent as 0. A saved rate is the server's own number;
// `FuelRate` works one out only for what the server has not answered for yet.

import Foundation
import StrengthReads

/// v_activity_annotations' rate, by its own arithmetic (validate-db.mjs holds
/// this rule against the view): amount over hours, each division rounded where
/// Postgres rounds it, then to one decimal for carbs and none for the rest.
public enum FuelRate {
    public static func perHour(_ amount: Int, seconds: Int, places: Int) -> Double? {
        guard seconds > 0 else { return nil }
        let scale = seconds <= 3600 ? 20 : 16
        let hours = rounded(Decimal(seconds) / 3600, scale)
        return Double("\(rounded(rounded(Decimal(amount) / hours, scale), places))")
    }

    private static func rounded(_ value: Decimal, _ places: Int) -> Decimal {
        var from = value, to = Decimal()
        NSDecimalRound(&to, &from, places, .plain)
        return to
    }
}

/// The run being asked about, and the time its rates are over: the server
/// divides by moving time, or by elapsed time when the watch gave no other.
public struct FuelSubject: Hashable, Sendable, Identifiable {
    public var id: String
    public var seconds: Int
    public var isMoving: Bool

    public init(id: String, seconds: Int, isMoving: Bool = true) {
        self.id = id
        self.seconds = seconds
        self.isMoving = isMoving
    }

    /// nil when it is not a run: fuel is for runs only.
    public init?(_ a: Activity) {
        guard Sport.isRun(a.sport) else { return nil }
        self.init(id: a.id, seconds: Int((a.movingS ?? a.elapsedS ?? 0).rounded()), isMoving: a.movingS != nil)
    }

    public init(_ run: FuelRun) {
        self.init(id: run.id, seconds: run.durationS, isMoving: run.durationBasis != "elapsed")
    }

    public var basis: String { "Per hour of \(isMoving ? "moving" : "elapsed") time, \(EnduranceText.duration(Double(seconds)))" }
}

public enum FuelField: String, CaseIterable, Sendable {
    case carbs = "carbs_g", fluid = "fluid_ml", sodium = "sodium_mg", gut = "gi_symptoms"

    /// What is counted. `gut` is not.
    public static let taken: [FuelField] = [.carbs, .fluid, .sodium]

    public var name: String {
        switch self {
        case .carbs: "Carbs"
        case .fluid: "Fluid"
        case .sodium: "Sodium"
        case .gut: "Stomach"
        }
    }
    public var unit: String { self == .carbs ? "g" : self == .fluid ? "ml" : "mg" }
    var places: Int { self == .carbs ? 1 : 0 }
    /// The most the server's column holds for one run.
    var most: Int { self == .carbs ? 5_000 : 50_000 }

    func amount(_ n: Int) -> String { "\(EnduranceText.whole(Double(n))) \(unit)" }
    func rate(_ v: Double) -> String { "\(v == v.rounded() ? EnduranceText.whole(v) : TrainingDays.trimmed(v)) \(unit)/h" }
}

public typealias FuelAmounts = [FuelField: Int]

extension FuelProduct {
    subscript(field: FuelField) -> Int? {
        switch field {
        case .carbs: carbsG
        case .fluid: fluidMl
        case .sodium: sodiumMg
        case .gut: nil
        }
    }

    /// "25 g", "40 g · 500 ml · 300 mg sodium", "500 ml".
    public var holds: String {
        [carbsG > 0 || (fluidMl == nil && sodiumMg == nil) ? FuelField.carbs.amount(carbsG) : nil, fluidMl.map(FuelField.fluid.amount),
         sodiumMg.map { "\(FuelField.sodium.amount($0)) sodium" }].compactMap { $0 }.joined(separator: " · ")
    }

    /// Generic things to start from, for somebody who has none of their own.
    /// One is kept only when it is used.
    public static func starters(_ newId: () -> String) -> [FuelProduct] {
        [FuelProduct(id: newId(), label: "Gel", carbsG: 25), FuelProduct(id: newId(), label: "Drink mix, bottle", carbsG: 40, fluidMl: 500),
         FuelProduct(id: newId(), label: "Water, bottle", carbsG: 0, fluidMl: 500)]
    }
}

// MARK: What is known

/// One run's fuel: the server's answer with this phone's own laid over it.
public struct FuelNow: Equatable, Sendable {
    /// Only what was said.
    public var amounts: FuelAmounts = [:]
    public var rates: [FuelField: Double] = [:]
    /// Per product, when this phone was the last to write.
    public var taps: [FuelTap] = []
    public var isWaiting = false
    /// Answers the server refused, and its words for the last.
    public var refused: [RunFuelWrite] = []
    public var refusal: String?
    /// The server's rule asks about this run, and nothing was said yet.
    public var isAsked = false
    /// False when what was said before could not be read.
    public var isRead = false

    public init(_ subject: FuelSubject, read: Cached<RunFuel>?, book: FuelBook) {
        isRead = read != nil
        if let n = read?.value.note {
            for (field, amount, rate) in [(FuelField.carbs, n.carbsG, n.carbsGPerH), (.fluid, n.fluidMl, n.fluidMlPerH),
                                          (.sodium, n.sodiumMg, n.sodiumMgPerH), (.gut, n.giSymptoms, nil)] {
                amounts[field] = amount
                rates[field] = rate
            }
        }
        for local in book.answers where local.write.activityId == subject.id {
            switch local.state {
            case .refused(let why):
                refused.append(local.write)
                refusal = why
                continue
            case .sent(let at):
                if let read, at <= read.fetchedAt {
                    // Seen by the server's answer. Its counts still hold if nobody wrote since.
                    taps = read.value.note?.annotationId == local.write.id ? local.write.taps : []
                    continue
                }
            case .waiting: isWaiting = true
            }
            lay(local.write, subject)
            taps = local.write.taps
        }
        taps = Self.fitting(taps, amounts)
        isAsked = read?.value.promptStatus == "due" && amounts[.carbs] == nil && amounts[.gut] == nil && !book.skipped.contains(subject.id)
    }

    private mutating func lay(_ write: RunFuelWrite, _ subject: FuelSubject) {
        for (key, value) in write.said {
            guard let field = FuelField(rawValue: key) else { continue }
            amounts[field] = value
            rates[field] = field == .gut ? nil : value.flatMap { FuelRate.perHour($0, seconds: subject.seconds, places: field.places) }
        }
    }

    /// Counts that hold more than the total are not this total's counts.
    static func fitting(_ taps: [FuelTap], _ amounts: FuelAmounts) -> [FuelTap] {
        let fits = FuelField.taken.allSatisfy { field in FuelDraft.sum(taps, field).map { $0 <= amounts[field] ?? -1 } ?? true }
        return fits ? taps : []
    }

    public var isSaid: Bool { !amounts.isEmpty }
    public var tookNothing: Bool { FuelDraft.isNothing(amounts) }
}

// MARK: The card

public struct FuelCard: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        public var id: String { name }
        public var name: String
        /// "71.2 g/h", or the total when there is no time to divide by.
        public var figure: String
        public var total: String?
        public var spoken: String
    }

    public var rows: [Row] = []
    /// "Nothing taken", in place of three zeros.
    public var nothing: String?
    public var stomach: String?
    /// What the rates are over.
    public var basis: String?
    public var waiting: String?
    public var problem: String?
    /// The one thing to do: add, or change.
    public var action: String
    /// The rule asks about this run.
    public var isAsked: Bool
    /// One row: nothing said, and nobody asks.
    public var isQuiet: Bool { rows.isEmpty && nothing == nil && stomach == nil && problem == nil && waiting == nil && !isAsked }

    public static let waits = "Waiting to send. It is saved on this phone."

    /// `isAnswered`: the server was asked, so what is missing cannot be read.
    public init(_ now: FuelNow, _ subject: FuelSubject, isAnswered: Bool = true) {
        isAsked = now.isAsked
        action = now.isSaid || !now.refused.isEmpty ? "Change" : "Add what you took"
        if now.tookNothing {
            nothing = "Nothing taken"
        } else {
            rows = FuelField.taken.compactMap { field in
                now.amounts[field].map { n in
                    let rate = now.rates[field].map(field.rate)
                    return Row(name: field.name, figure: rate ?? field.amount(n), total: rate == nil ? nil : "\(field.amount(n)) total",
                               spoken: [field.name, rate.map { $0.replacingOccurrences(of: "/h", with: " per hour") },
                                        "\(field.amount(n)) in total"].compactMap { $0 }.joined(separator: ", "))
                }
            }
            if rows.contains(where: { $0.total != nil }) { basis = subject.basis }
        }
        stomach = now.amounts[.gut].flatMap(FuelStomach.words)
        waiting = now.isWaiting ? Self.waits : nil
        if let why = now.refusal {
            problem = "Your last answer was not saved: \(why)"
        } else if isAnswered, !now.isRead, !now.isSaid {
            problem = "What you said before could not be read. You can still add to it."
        }
    }
}

public enum FuelStomach {
    /// The server's scale, 0 to 3.
    public static let choices = ["None", "Mild", "Moderate", "Severe"]
    static func words(_ level: Int) -> String? {
        ActivityDetailModel.gut.indices.contains(level) ? ActivityDetailModel.gut[level].capitalizedFirst : nil
    }
}

// MARK: The sheet

/// What to save. `replaces` are the refused answers the draft was opened with.
public struct FuelSave: Equatable, Sendable {
    public var write: RunFuelWrite
    public var replaces: Set<String>
    /// Products used here for the first time.
    public var newProducts: [FuelProduct]
    /// Carbs and stomach are both left unsaid on a run the rule asks about: do not ask again.
    public var skipsAsk: Bool
}

public struct FuelDraft: Equatable, Sendable {
    public let subject: FuelSubject
    /// What stands, to tell what changed.
    let standing: FuelAmounts
    let standingTaps: [FuelTap]
    let replaces: Set<String>
    let isAsked: Bool

    public private(set) var taps: [FuelTap]
    /// "Anything else", as typed. What was saved without counts starts here.
    public var typed: [FuelField: String] { didSet { if typed != oldValue, typed.values.contains(where: { !$0.isEmpty }) { tookNothing = false } } }
    public private(set) var tookNothing: Bool
    public var gut: Int?

    public init(_ subject: FuelSubject, _ now: FuelNow) {
        self.subject = subject
        standing = now.amounts
        standingTaps = now.taps
        replaces = Set(now.refused.map(\.id))
        isAsked = now.isAsked
        // A refused answer opens as it was, to be put right.
        var shown = now.amounts, counts = now.taps
        for write in now.refused {
            for (key, value) in write.said { if let field = FuelField(rawValue: key) { shown[field] = value } }
            counts = write.taps
        }
        counts = FuelNow.fitting(counts, shown)
        taps = counts
        gut = shown[.gut]
        tookNothing = Self.isNothing(shown)
        typed = [:]
        if !tookNothing {
            for field in FuelField.taken {
                guard let total = shown[field] else { continue }
                let counted = Self.sum(counts, field)
                if counted == nil || total > counted ?? 0 { typed[field] = String(total - (counted ?? 0)) }
            }
        }
    }

    static func isNothing(_ amounts: FuelAmounts) -> Bool { FuelField.taken.allSatisfy { amounts[$0] == 0 } }

    /// nil when no product counted here says.
    static func sum(_ taps: [FuelTap], _ field: FuelField) -> Int? {
        let known = taps.compactMap { tap in tap.product[field].map { $0 * tap.count } }
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    // MARK: Taps

    public func count(_ id: String) -> Int { taps.first { $0.product.id == id }?.count ?? 0 }

    public mutating func add(_ product: FuelProduct) {
        tookNothing = false
        if let i = taps.firstIndex(where: { $0.product.id == product.id }) {
            taps[i].count = min(taps[i].count + 1, 99)
        } else {
            taps.append(FuelTap(product: product, count: 1))
        }
    }

    public mutating func remove(_ id: String) {
        guard let i = taps.firstIndex(where: { $0.product.id == id }) else { return }
        taps[i].count -= 1
        if taps[i].count == 0 { taps.remove(at: i) }
    }

    /// A product was changed, which makes a new one: its count here moves over.
    public mutating func swap(_ id: String, for product: FuelProduct) {
        if let i = taps.firstIndex(where: { $0.product.id == id }) { taps[i].product = product }
    }

    public mutating func setNothing(_ isNothing: Bool) {
        tookNothing = isNothing
        if isNothing {
            taps = []
            typed = [:]
        }
    }

    // MARK: Totals

    /// What was typed is no whole number the server takes.
    public var problem: String? {
        for field in FuelField.taken {
            let text = Self.trimmed(typed[field])
            if !text.isEmpty, Self.number(text) == nil { return "\(field.name): type a whole number of \(field.unit)." }
            if let total = total(field), total > field.most { return "\(field.name): \(field.amount(field.most)) is the most one run can hold." }
        }
        return nil
    }

    /// nil: not said.
    public func total(_ field: FuelField) -> Int? {
        if field == .gut { return gut }
        if tookNothing { return 0 }
        let counted = Self.sum(taps, field), extra = Self.number(Self.trimmed(typed[field]))
        return counted == nil && extra == nil ? nil : (counted ?? 0) + (extra ?? 0)
    }

    public func rate(_ field: FuelField) -> String? {
        total(field).flatMap { FuelRate.perHour($0, seconds: subject.seconds, places: field.places) }.map(field.rate)
    }

    public func amount(_ field: FuelField) -> String? { total(field).map(field.amount) }

    static func trimmed(_ text: String?) -> String { (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Six digits are past every limit and far from overflowing.
    static func number(_ text: String) -> Int? {
        text.count <= 6 && !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber } ? Int(text) : nil
    }

    // MARK: Saving

    /// Only what changed, so that nothing written elsewhere is written back.
    var said: [String: Int?] {
        var out: [String: Int?] = [:]
        for field in FuelField.allCases where total(field) != standing[field] { out.updateValue(total(field), forKey: field.rawValue) }
        // The same totals from other counts, or a refused answer taken back.
        if out.isEmpty, taps != standingTaps || !replaces.isEmpty { out.updateValue(total(.carbs), forKey: FuelField.carbs.rawValue) }
        return out
    }

    public var canSave: Bool { problem == nil && !said.isEmpty }

    /// `known` are the products already kept.
    public func save(id: String, known: Set<String>) -> FuelSave? {
        guard canSave else { return nil }
        return FuelSave(write: RunFuelWrite(id: id, activityId: subject.id, said: said, taps: taps), replaces: replaces,
                        newProducts: taps.map(\.product).filter { !known.contains($0.id) },
                        skipsAsk: isAsked && total(.carbs) == nil && gut == nil)
    }
}

/// The person's products: the server's, less those put away here, plus those made here.
public struct FuelShelf: Equatable, Sendable {
    public var products: [FuelProduct]
    /// The ids already kept. The rest are starters.
    public var known: Set<String>
    public var problem: String?

    /// `starters` are offered only when it is known that there are none.
    public init(read: Cached<[FuelProduct]>?, book: FuelBook, starters: [FuelProduct]) {
        var own = (read?.value ?? []).filter { !book.retired.contains($0.id) }
        for a in book.added where !book.retired.contains(a.product.id) && !own.contains(where: { $0.id == a.product.id }) {
            // Sent before the read and not in it: put away on another device.
            if let at = a.at, let read, at <= read.fetchedAt { continue }
            own.append(a.product)
        }
        known = Set(own.map(\.id)).union(book.retired)
        products = own.isEmpty && read != nil ? starters : own
        problem = book.refused.map { "A change to your products was not saved: \($0)" }
            ?? (read == nil && own.isEmpty ? "Your products could not be read. You can still type the amounts." : nil)
    }

    /// The buttons: these, and any counted here that has since been put away.
    public func shown(_ draft: FuelDraft) -> [FuelProduct] {
        products + draft.taps.map(\.product).filter { p in !products.contains { $0.id == p.id } }
    }
}

/// A product as it is typed.
public struct FuelProductDraft: Equatable, Sendable {
    public var label = ""
    public var carbs = ""
    public var fluid = ""
    public var sodium = ""

    public init() {}
    public init(_ p: FuelProduct) {
        label = p.label
        carbs = p.carbsG == 0 ? "" : String(p.carbsG)
        fluid = p.fluidMl.map(String.init) ?? ""
        sodium = p.sodiumMg.map(String.init) ?? ""
    }

    private var name: String { FuelDraft.trimmed(label) }

    /// What is wrong, in words, or nil.
    public var problem: String? {
        if name.isEmpty { return "Give it a name." }
        // As Postgres counts and refuses them.
        if name.unicodeScalars.count > 40 { return "Keep the name to 40 characters." }
        if name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) { return "Keep the name to one line of plain text." }
        for (what, text, most) in [("Carbs", carbs, 200), ("Fluid", fluid, 5_000), ("Sodium", sodium, 10_000)] {
            let t = FuelDraft.trimmed(text)
            if !t.isEmpty, FuelDraft.number(t).map({ $0 > most }) ?? true { return "\(what): a whole number up to \(EnduranceText.whole(Double(most)))." }
        }
        return value(carbs) == nil && value(fluid) == nil && value(sodium) == nil ? "Say what one holds: carbs, fluid or sodium." : nil
    }

    /// 0 is nothing to hold, as blank is.
    private func value(_ text: String) -> Int? { FuelDraft.number(FuelDraft.trimmed(text)).flatMap { $0 == 0 ? nil : $0 } }

    public func product(id: String) -> FuelProduct? {
        problem == nil ? FuelProduct(id: id, label: name, carbsG: value(carbs) ?? 0, fluidMl: value(fluid), sodiumMg: value(sodium)) : nil
    }
}

// MARK: Long runs

/// Carbs per hour against how long the run was, and how the stomach was.
public struct FuelHistory: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        public var id: String
        public var day: String
        /// "2:31:40", "3:00:00 · race".
        public var length: String
        /// "71.2 g/h", "No carbs" or "Not said".
        public var figure: String
        public var stomach: String?
        public var isSaid: Bool
    }

    public struct Point: Identifiable, Equatable, Sendable {
        public var id: String
        public var hours: Double
        public var carbs: Double
        /// Moderate or severe.
        public var hadTrouble: Bool
    }

    public var rows: [Row]
    public var points: [Point]
    /// "5 of 6 runs say what you took".
    public var summary: String

    public static let about = "Runs over 90 minutes, and races. These are your own numbers; the app sets no target."

    public init(_ runs: [FuelRun], book: FuelBook, readAt: Date, today: String) {
        rows = []
        points = []
        for run in runs {
            let note = run.carbsG == nil && run.giSymptoms == nil ? nil
                : FuelNote(annotationId: "", carbsG: run.carbsG, carbsGPerH: run.carbsGPerH, giSymptoms: run.giSymptoms)
            let now = FuelNow(FuelSubject(run), read: Cached(value: RunFuel(note: note, promptStatus: run.promptStatus), fetchedAt: readAt, stale: nil), book: book)
            let carbs = now.amounts[.carbs], rate = now.rates[.carbs], gut = now.amounts[.gut]
            rows.append(Row(id: run.id, day: Dates.day(run.localDate, today: today),
                            length: EnduranceText.duration(Double(run.durationS)) + (run.isRace ? " · race" : ""),
                            figure: carbs == nil ? "Not said" : carbs == 0 ? "No carbs" : rate.map(FuelField.carbs.rate) ?? FuelField.carbs.amount(carbs ?? 0),
                            stomach: gut.flatMap(FuelStomach.words), isSaid: carbs != nil))
            if let rate { points.append(Point(id: run.id, hours: Double(run.durationS) / 3600, carbs: rate, hadTrouble: (gut ?? 0) >= 2)) }
        }
        summary = "\(rows.filter(\.isSaid).count) of \(rows.count) \(rows.count == 1 ? "run says" : "runs say") how many carbs you took"
    }
}

// MARK: Today

extension FuelRun {
    var question: String { "What did you take on your \(isRace ? "race" : "long run")?" }
}

extension FuelHistory {
    /// The latest run the rule asks about, from today or yesterday, still unanswered here too.
    /// `book` is read only when there is such a run.
    public static func toAsk(_ read: Cached<[FuelRun]>?, book: @autoclosure () -> FuelBook, today: String) -> FuelRun? {
        guard let read, let now = Dates.dayNumber(today) else { return nil }
        let due = read.value.filter { run in
            run.promptStatus == "due" && Dates.dayNumber(run.localDate).map { (0...1).contains(now - $0) } ?? false
        }
        guard !due.isEmpty else { return nil }
        let book = book()
        return due.first { run in !book.skipped.contains(run.id) && !book.answers.contains { $0.write.activityId == run.id } }
    }
}
