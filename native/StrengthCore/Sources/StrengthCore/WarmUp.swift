// The way up to a heavy set, when the plan names none: three or four steps
// worked out from the working load and what this gym has. A suggestion on the
// screen and nothing more. It is never stored, and a step is a warm-up set
// only once the lifter logs it.

import Foundation

public struct WarmUpStep: Equatable, Hashable, Sendable {
    /// The whole load, as the lifter reads and types it in `unit`.
    public var value: Double
    public var unit: LoadUnit
    public var reps: Int

    public init(value: Double, unit: LoadUnit, reps: Int) {
        self.value = value
        self.unit = unit
        self.reps = reps
    }

    public var kg: Double { unit == .kg ? value : value * SetLoad.kgPerLb }
}

public enum WarmUp {
    public enum Kit: Equatable, Sendable {
        /// Plates on a bar or a sled whose own weight is known.
        case plates(baseKg: Double, inventoryKg: [Double])
        /// A pin stack that goes up in steps.
        case stack(stepKg: Double)
    }

    /// Under this a set is its own warm-up.
    static let lightestKg = 40.0
    static let rungs: [(share: Double, reps: Int)] = [(0.4, 5), (0.6, 3), (0.8, 2)]

    /// Empty when the load is too light to need any, or nothing sits usefully
    /// between the empty bar and it.
    public static func steps(workingKg: Double, kit: Kit, unit: LoadUnit) -> [WarmUpStep] {
        guard workingKg.isFinite, workingKg >= lightestKg else { return [] }
        var out: [WarmUpStep] = []
        func add(_ kg: Double, _ reps: Int) {
            let value = Plates.plateDisplayValue(kg, unit)
            let step = WarmUpStep(value: value, unit: unit, reps: reps)
            // Up each time, and still clearly under the work.
            guard value > 0, step.kg <= workingKg * 0.9, step.kg >= (out.last?.kg ?? 0) + workingKg * 0.08 else { return }
            out.append(step)
        }
        switch kit {
        case .plates(let base, let inventory):
            guard workingKg >= base * 2 else { return [] }
            if base > 0 { add(base, 10) }
            // Two small plates a side to warm up with is time on the floor.
            let small = unit == .kg ? 2.5 : 5 * SetLoad.kgPerLb
            let handy = inventory.filter { $0 > small - 0.01 }
            for r in rungs {
                add(Plates.split(workingKg * r.share, barKg: base, inventoryKg: handy.isEmpty ? inventory : handy, unit: unit).achievedKg, r.reps)
            }
        case .stack(let step):
            guard step > 0 else { return [] }
            let grid = Plates.plateDisplayValue(step, unit)
            let shown = DisplayLoad.convertedLoadValue(workingKg, unit)
            for r in rungs {
                let value = (shown * r.share / grid).rounded(.down) * grid
                add(unit == .kg ? value : value * SetLoad.kgPerLb, r.reps == 5 ? 8 : r.reps == 3 ? 5 : 3)
            }
        }
        return out.count >= 2 ? out : []
    }

    /// "Warm up · 20, 45, 65, 90 kg": what is on offer before it is opened.
    public static func line(_ steps: [WarmUpStep]) -> String {
        guard let unit = steps.first?.unit else { return "" }
        return "Warm up · " + steps.map { DisplayLoad.text($0.value) }.joined(separator: ", ") + " \(unit.rawValue)"
    }
}
