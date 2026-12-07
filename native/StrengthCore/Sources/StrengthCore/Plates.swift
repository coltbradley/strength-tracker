// Plate math. Port of pwa/src/lib/plates.ts; read its header for the design.
// Inputs and outputs are kg (the storage unit); the ARITHMETIC is done in
// integers on the display unit's own grid (centi-lb or centi-kg), so
// "exact" is integer equality with the total the lifter SEES. The per-side
// stack is a small unbounded coin-change DP (fewest plates, heaviest on
// ties), with a plate-capped greedy fallback for huge targets.
//
// The integers are carried as Double, as in JavaScript, so that absurd
// inputs (a 1e300 kg plate, an infinite target) take exactly the same path.

import Foundation

public enum Plates {
    /// Lb values stored as 2-decimal kg can sit up to ~0.011 lb off the plate
    /// they mean; anything within this of a quarter-pound IS that quarter-pound.
    static let lbSnap: Double = 0.012

    /// Hard ceiling on plates loaded per side, so the loops are bounded.
    static let maxPlatesPerSide = 200

    /// Largest table the DP will build (per-side units of the plates' gcd).
    static let maxDpUnits: Double = 50_000

    /// kg -> the value a lifter reads in `unit`, to 0.01: the real plate, not
    /// its storage error (20.41 kg is "45", never "44.99").
    public static func plateDisplayValue(_ kg: Double, _ unit: LoadUnit) -> Double {
        if unit == .kg { return JSNumber.round(kg * 100) / 100 }
        let lb = kg / SetLoad.kgPerLb
        let q = JSNumber.round(lb * 4) / 4
        return Swift.abs(lb - q) < lbSnap ? q : JSNumber.round(lb * 100) / 100
    }

    static func centi(_ kg: Double, _ unit: LoadUnit) -> Double {
        JSNumber.round(plateDisplayValue(kg, unit) * 100)
    }

    static func fromCenti(_ c: Double, _ unit: LoadUnit) -> Double {
        unit == .kg ? c / 100 : (c / 100) * SetLoad.kgPerLb
    }

    /// The unit a (bar, inventory) pair was written in, when the caller did
    /// not say: lb iff every non-zero value is a quarter-pound and not every
    /// one is a quarter-kilo.
    static func inferUnit(_ values: [Double]) -> LoadUnit {
        let v = values.filter { $0.isFinite && $0 > 0 }
        if v.isEmpty { return .kg }
        func fits(_ x: Double, _ per: Double) -> Bool {
            let u = x / per
            return Swift.abs(u - JSNumber.round(u * 4) / 4) < lbSnap
        }
        return v.allSatisfy { fits($0, SetLoad.kgPerLb) } && !v.allSatisfy { fits($0, 1) } ? .lb : .kg
    }

    static func gcd(_ a: Double, _ b: Double) -> Double {
        b == 0 ? a : gcd(b, a.truncatingRemainder(dividingBy: b))
    }

    /// The plates per side for `targetKg` on a `barKg` base from
    /// `inventoryKg`, in `unit` (inferred from the values when nil).
    public static func split(_ targetKg: Double, barKg: Double, inventoryKg: [Double], unit: LoadUnit? = nil) -> PlateSplit {
        let plateList = inventoryKg.filter { $0.isFinite && $0 > 0 }
        let u = unit ?? inferUnit([barKg] + plateList)

        // Distinct real plates, heaviest first, on the display grid; the
        // first kg seen for a grid value is the one reported.
        var byCenti: [Double: Double] = [:]
        for kg in plateList {
            let c = centi(kg, u)
            if c > 0 && byCenti[c] == nil { byCenti[c] = kg }
        }
        let inv = byCenti.keys.sorted(by: >)

        let finite = targetKg.isFinite && barKg.isFinite
        let barC = barKg.isFinite ? JSNumber.max(0, centi(barKg, u)) : 0
        // the total the lifter is shown, on the same 0.01 grid
        let targetC = finite ? JSNumber.round(DisplayLoad.convertedLoadValue(targetKg, u) * 100) : .nan
        let wantedSide = finite ? JSNumber.floor((targetC - barC) / 2) : 0

        var counts: [Double: Int] = [:]
        var sideC: Double = 0
        if wantedSide > 0 && !inv.isEmpty {
            let g = inv.dropFirst().reduce(inv[0]) { gcd($0, $1) }
            let unitsD = JSNumber.floor(wantedSide / g)
            if unitsD <= maxDpUnits {
                let units = Int(unitsD)
                let inf = 9_007_199_254_740_991 // Number.MAX_SAFE_INTEGER
                var cost = [Int](repeating: inf, count: units + 1)
                cost[0] = 0
                if units >= 1 {
                    for s in 1...units {
                        for p in inv {
                            let pu = p / g
                            if pu <= Double(s) {
                                let prev = cost[s - Int(pu)]
                                if prev + 1 < cost[s] { cost[s] = prev + 1 }
                            }
                        }
                    }
                }
                var best = units
                while best > 0 && cost[best] > maxPlatesPerSide { best -= 1 }
                var s = best
                while s > 0 {
                    let p = inv.first { q in
                        let qu = q / g
                        return qu <= Double(s) && cost[s - Int(qu)] == cost[s] - 1
                    }!
                    counts[p, default: 0] += 1
                    s -= Int(p / g)
                }
                sideC = Double(best) * g
            } else {
                var remaining = wantedSide
                var loaded = 0
                for p in inv {
                    while remaining >= p && loaded < maxPlatesPerSide {
                        remaining -= p
                        loaded += 1
                        counts[p, default: 0] += 1
                        sideC += p
                    }
                }
            }
        }

        let plates = inv.compactMap { p in counts[p].map { PlateCount(plate: byCenti[p]!, count: $0) } }
        let achievedC = barC + 2 * sideC
        return PlateSplit(
            plates: plates,
            perSideKg: fromCenti(sideC, u),
            exact: finite && achievedC == targetC,
            achievedKg: fromCenti(achievedC, u)
        )
    }
}

public struct PlateCount: Equatable, Sendable {
    /// plate weight in kg (one plate; it goes on both sides)
    public var plate: Double
    /// count per side
    public var count: Int
}

public struct PlateSplit: Equatable, Sendable {
    public var plates: [PlateCount]
    /// total plate weight per side, kg
    public var perSideKg: Double
    /// the achieved total is the total the lifter is shown
    public var exact: Bool
    /// bar + both sides actually loaded, kg
    public var achievedKg: Double
}
