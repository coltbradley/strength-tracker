// What the focus screen DRAWS for a load (pwa/src/lib/loadPicture.ts and
// components/session/LoadPicture.tsx): plates on a bar, or a pair of
// dumbbells. Presentation only: nothing here feeds load_kg.

import CoreBridge
import SwiftUI

enum PlateClass: CaseIterable { case p25, p20, p15, p10, p5, p2h, p1h

    /// An lb plate takes the colour of the kg plate it stands in for (45 is the "20").
    static func of(_ plateKg: Double, unit: LoadUnit) -> PlateClass {
        let lbTable: [(Double, PlateClass)] = [(45, .p20), (35, .p15), (25, .p10), (10, .p5), (5, .p2h), (2.5, .p1h)]
        let kgTable: [(Double, PlateClass)] = [(25, .p25), (20, .p20), (15, .p15), (10, .p10), (5, .p5), (2.5, .p2h), (1.25, .p1h)]
        let value = unit == .lb ? plateKg / kgPerLb : plateKg
        for (floor, cls) in (unit == .lb ? lbTable : kgTable) where value >= floor - 0.05 { return cls }
        return .p1h
    }

    /// [height, width] in pt: the heavier plate is taller and thicker.
    var size: (CGFloat, CGFloat) {
        switch self {
        case .p25: (56, 15)
        case .p20: (54, 13)
        case .p15: (48, 12)
        case .p10: (42, 10)
        case .p5: (32, 8)
        case .p2h: (26, 7)
        case .p1h: (20, 6)
        }
    }

    var color: Color {
        switch self {
        case .p25: Theme.plate25
        case .p20: Theme.plate20
        case .p15: Theme.plate15
        case .p10: Theme.plate10
        case .p5: Theme.plate5
        case .p2h: Theme.plate2h
        case .p1h: Theme.plate1h
        }
    }
}

/// One side's plates, heaviest first (innermost), and the words for them.
struct PlateLoadout {
    let plates: [(cls: PlateClass, label: String)]
    let text: String

    init(totalKg: Double, barKg: Double, inventory: [Double], unit: LoadUnit) {
        let split = Plates.split(totalKg, barKg: barKg, inventoryKg: inventory, unit: unit)
        plates = split.plates.flatMap { p in
            Array(repeating: (PlateClass.of(p.plate, unit: unit), Format.formatPlate(p.plate, unit)), count: p.count)
        }
        let words = plates.isEmpty ? (barKg > 0 ? "Bar only" : "No plates") : "\(plates.map(\.label).joined(separator: " + ")) per side"
        text = split.exact ? words : "\(words) · closest is \(formatLoad(split.achievedKg, unit)) \(unit.rawValue)"
    }
}

/// A bar seen from the front, plates on both sides (small ones outside).
struct PlateDrawing: View {
    let loadout: PlateLoadout
    var scale: CGFloat = 1
    /// The visible bar between the plates; the compact card draws a stub.
    var barLength: CGFloat = 150

    var body: some View {
        HStack(spacing: 0) {
            Capsule().fill(Theme.plateSteel).frame(width: 18 * scale, height: 8 * scale)
            ForEach(Array(loadout.plates.reversed().enumerated()), id: \.offset) { _, p in plate(p.cls) }
            Rectangle().fill(Theme.plateSteel).frame(width: barLength * scale, height: 7 * scale)
            ForEach(Array(loadout.plates.enumerated()), id: \.offset) { _, p in plate(p.cls) }
            Capsule().fill(Theme.plateSteel).frame(width: 18 * scale, height: 8 * scale)
        }
        .frame(height: 60 * scale)
        .accessibilityElement()
        .accessibilityLabel(loadout.text)
    }

    func plate(_ c: PlateClass) -> some View {
        RoundedRectangle(cornerRadius: 2 * scale)
            .fill(c.color)
            .overlay(RoundedRectangle(cornerRadius: 2 * scale).stroke(Color.black.opacity(0.25), lineWidth: 1))
            .frame(width: c.size.1 * scale, height: c.size.0 * scale)
            .padding(.horizontal, 0.5)
    }
}

/// A pair of dumbbells (or one), head colour by the weight of one.
struct DumbbellDrawing: View {
    let implementKg: Double
    let pair: Bool

    var cls: PlateClass {
        let lb = max(0, implementKg) / kgPerLb
        return lb >= 70 ? .p25 : lb >= 50 ? .p20 : lb >= 35 ? .p15 : lb >= 20 ? .p10 : .p5
    }

    var body: some View {
        HStack(spacing: 28) {
            bell
            if pair { bell }
        }
        .frame(height: 60)
        .accessibilityHidden(true)
    }

    var bell: some View {
        let h = 24 + min(28, (implementKg / kgPerLb) / 3)
        return HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 3).fill(cls.color).frame(width: 14, height: h)
            Rectangle().fill(Theme.plateSteel).frame(width: 34, height: 7)
            RoundedRectangle(cornerRadius: 3).fill(cls.color).frame(width: 14, height: h)
        }
    }
}

/// The picture of the staged set in Focus, or the compact LOAD NEXT card
/// under the rest clock. Barbells get plates, dumbbells get bells; anything
/// else draws nothing (a machine's stack is never given an invented pin).
struct LoadPicture: View {
    @Bindable var model: SessionModel
    let entry: Entry
    var compact = false

    var body: some View {
        if let total = model.stagedTotalKg(entry), total > 0 {
            if model.isBarbell(entry) {
                let loadout = PlateLoadout(totalKg: total, barKg: model.barKg, inventory: model.plateInventory, unit: model.unit)
                let bar = "Bar \(formatLoad(model.barKg, model.unit)) \(model.unit.rawValue)"
                if compact {
                    card {
                        PlateDrawing(loadout: loadout, scale: 0.6, barLength: 24).fixedSize()
                        caption(loadout.text, sub: nil)
                    }
                } else {
                    VStack(spacing: Tokens.s4) {
                        PlateDrawing(loadout: loadout)
                        Text(loadout.text).font(Typeface.mono(16, .bold)).foregroundStyle(Theme.text)
                            .accessibilityIdentifier("plate-text")
                        Text(bar).font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Tokens.s8)
                }
            } else if (entry.equipment ?? "").lowercased() == "dumbbell" {
                let pair = model.draft(for: entry).loadEntry == .perSide
                let one = pair ? total / 2 : total
                let text = pair
                    ? "\(formatLoad(one, model.unit)) + \(formatLoad(one, model.unit)) = \(formatLoad(total, model.unit)) \(model.unit.rawValue) total"
                    : "\(formatLoad(one, model.unit)) \(model.unit.rawValue) · one dumbbell is the total"
                if compact {
                    card {
                        DumbbellDrawing(implementKg: one, pair: pair).scaleEffect(0.5).frame(width: 110, height: 34)
                        caption(text, sub: nil)
                    }
                } else {
                    VStack(spacing: Tokens.s4) {
                        DumbbellDrawing(implementKg: one, pair: pair)
                        Text(text).font(Typeface.mono(16, .bold)).foregroundStyle(Theme.text)
                        Button(pair ? "Switch to one dumbbell" : "Switch to two dumbbells") {
                            let next: LoadEntryMode = pair ? .total : .perSide
                            model.entryOverride[entry.exerciseId] = next
                            var d = model.draft(for: entry)
                            d.loadEntry = next
                            d.carried = nil
                            model.drafts[entry.id] = d
                        }
                        .buttonStyle(LinkButtonStyle())
                        .accessibilityIdentifier("per-hand")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Tokens.s8)
                }
            }
        }
    }

    func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: Tokens.s6) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle(radius: Tokens.rPanel)
            .accessibilityIdentifier("load-next")
    }

    func caption(_ text: String, sub: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Load next").eyebrow(size: 13)
            Text(text).font(Typeface.sans(16, .bold)).foregroundStyle(Theme.text)
        }
    }
}
