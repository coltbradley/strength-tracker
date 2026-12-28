// The weigh-in on the finish, kept while the lifter goes back to the workout
// and maybe changes its unit there. The number typed keeps the unit it was
// typed in: the other unit only quotes it, until it is typed over.

import Foundation

public struct TypedWeighIn: Codable, Equatable, Sendable {
    /// What the field shows, in the workout's unit.
    public private(set) var text = ""
    /// The pair behind a quoted `text`.
    private var quoted: TypedLoad?

    public init() {}

    public var isBlank: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The lifter's own number.
    public mutating func type(_ new: String) {
        guard new != text else { return }
        text = new
        quoted = nil
    }

    /// The workout changed unit under it.
    public mutating func change(from old: LoadUnit, to new: LoadUnit) {
        guard old != new, let t = typed(in: old), t.value.isFinite else { return }
        quoted = t
        text = DisplayLoad.formatLoad(Units.fromDisplay(t.value, t.unit), new, typed: t)
    }

    /// The number and the unit it was typed in; nil when blank or no number.
    public func typed(in unit: LoadUnit) -> TypedLoad? {
        if let quoted { return quoted }
        return Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)).map { TypedLoad(value: $0, unit: unit) }
    }

    /// As the column stores it, whichever unit is on screen.
    public func kg(in unit: LoadUnit) -> Double? { typed(in: unit).map { Units.toStoredKg(Units.fromDisplay($0.value, $0.unit)) } }

    /// Why it cannot be saved, in the unit on screen; nil when blank or fine.
    public func problem(in unit: LoadUnit) -> String? {
        if isBlank { return nil }
        if let kg = kg(in: unit), kg >= 1, kg <= Units.maxBodyweightKg { return nil }
        return unit == .kg ? "Bodyweight is between 1 and 400 kg." : "Bodyweight is between 3 and 881 lb."
    }
}
