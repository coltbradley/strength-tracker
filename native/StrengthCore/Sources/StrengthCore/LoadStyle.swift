// Load-style resolution, ported from pwa/src/lib/loadStyle.ts and held to
// vectors/loadStyle.json: whether a BARBELL or MACHINE/CABLE exercise shows a
// bar-and-plates calculator or a pin stack. Presentation only, orthogonal to
// LoadEntry's per-side convention; nothing here touches `load_kg`.

import Foundation

public enum LoadStyleMode: String, Sendable, Hashable, CaseIterable {
    case plates
    case stack
}

public enum LoadStyle {
    /// free-exercise-db's strings for anything with a plates OR pin-stack
    /// concept. Prefix match, as LoadEntry's per-side equipment ("cables").
    static let machineLikeEquipment = ["machine", "cable"]

    static func isMachineLikeEquipment(_ equipment: String?) -> Bool {
        guard let equipment else { return false }
        let e = equipment.lowercased()
        return machineLikeEquipment.contains { jsStartsWith(e, $0) }
    }

    /// Named plate-loaded machines: `/\b(leg press|hack squat|smith machine)/i`.
    static let plateMachineNames = ["leg press", "hack squat", "smith machine"]

    /// Names with a plausible plate-loaded sibling:
    /// `/\b(leg press|hack squat|smith|chest press|shoulder press|calf raise|plate[- ]loaded)/i`.
    static let plateAlternativeNames = [
        "leg press", "hack squat", "smith", "chest press", "shoulder press", "calf raise",
        "plate-loaded", "plate loaded",
    ]

    /// `/\b(a|b|...)/i.test(name)`, matched by hand as LoadEntry.isUnilateralName
    /// is: JavaScript's `\b` and `/i` (no `/u`) work on UTF-16 code units and
    /// fold ASCII letters only. Each phrase starts with a word character, so
    /// the leading `\b` means "at the start, or after a non-word unit"; there is
    /// no trailing boundary ("Hack Squats" matches).
    static func containsPhrase(_ name: String, _ phrases: [String]) -> Bool {
        let u: [UInt16] = name.utf16.map { ($0 >= 65 && $0 <= 90) ? $0 + 32 : $0 }
        func isWord(_ i: Int) -> Bool {
            guard i >= 0 && i < u.count else { return false }
            let c = u[i]
            return (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95
        }
        let needles = phrases.map { Array($0.utf16) }
        for start in 0..<u.count where isWord(start) != isWord(start - 1) {
            for needle in needles where start + needle.count <= u.count
                && u[start..<(start + needle.count)].elementsEqual(needle) {
                return true
            }
        }
        return false
    }

    /// Whether the exercise offers the plates<->stack toggle at all.
    public static func offersLoadStyle(equipment: String?, name: String) -> Bool {
        isMachineLikeEquipment(equipment)
    }

    /// The guess when nobody has asserted anything: a barbell is plates; a
    /// named plate-loaded machine is plates; every other machine or cable is a
    /// stack; anything else is the inert "stack" (callers gate before reading).
    public static func defaultLoadStyle(equipment: String?, name: String) -> LoadStyleMode {
        if let equipment, jsStringEquals(equipment.lowercased(), "barbell") { return .plates }
        if isMachineLikeEquipment(equipment) {
            return containsPhrase(name, plateMachineNames) ? .plates : .stack
        }
        return .stack
    }

    /// The user's own per-exercise override, else the guess.
    public static func resolveLoadStyle(override: LoadStyleMode?, equipment: String?, name: String) -> LoadStyleMode {
        override ?? defaultLoadStyle(equipment: equipment, name: name)
    }

    /// Whether the sled/stack switch is worth offering: a named machine with a
    /// plausible plate-loaded alternative, or a choice already made that
    /// differs from the guess (so it can always be undone). Never a cable.
    public static func offersLoadStyleSwitch(equipment: String?, name: String, override: LoadStyleMode? = nil) -> Bool {
        guard isMachineLikeEquipment(equipment) else { return false }
        let e = equipment?.lowercased() ?? ""
        if jsStartsWith(e, "machine") && containsPhrase(name, plateAlternativeNames) { return true }
        return override != nil && override != defaultLoadStyle(equipment: equipment, name: name)
    }
}
