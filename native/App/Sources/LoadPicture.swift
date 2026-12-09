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

/// One side's plates, heaviest first (innermost), and the words for them
/// (LoadPictureText.plateText: "Bar only" on a bar, "Sled only" on a sled).
struct PlateLoadout {
    let plates: [(cls: PlateClass, label: String)]
    let text: String

    init(split: PlateSplit, baseKg: Double, unit: LoadUnit, baseName: LoadPresentation.BaseName) {
        plates = split.plates.flatMap { p in
            Array(repeating: (PlateClass.of(p.plate, unit: unit), Format.formatPlate(p.plate, unit)), count: p.count)
        }
        text = LoadPictureText.plateText(split, baseKg: baseKg, unit: unit, baseName: baseName)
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

/// A generic weight stack: equal plates and a pin rod, with NO pin position.
/// A stack's per-plate weight differs by machine, so any position drawn from
/// the load would be invented; the caption ("Pin at 40 lb") is the claim.
struct StackDrawing: View {
    var scale: CGFloat = 1

    var body: some View {
        ZStack {
            VStack(spacing: 2 * scale) {
                ForEach(0..<6, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 2 * scale).fill(Theme.plateSteel).frame(width: 64 * scale, height: 7 * scale)
                }
            }
            Rectangle().fill(Theme.textDim).frame(width: 3 * scale, height: 56 * scale)
        }
        .frame(height: 60 * scale)
        .accessibilityHidden(true)
    }
}

/// The picture of the staged set in Focus, or the compact LOAD NEXT card
/// under the rest clock (components/session/LoadPicture.tsx), by the
/// exercise's load presentation (LoadPresentation): plates on a bar or a
/// sled, a pin stack, one or two bells; bodyweight and anything else draw
/// nothing. Presentation only: nothing here feeds load_kg.
struct LoadPicture: View {
    @Bindable var model: SessionModel
    let entry: Entry
    var compact = false
    /// Opens this exercise's settings (base weight, plates or stack, ...).
    var openSettings: (() -> Void)? = nil

    var body: some View {
        let p = model.presentation(entry)
        if let total = model.stagedTotalKg(entry), total > 0 {
            switch p.picture {
            case .plates: plates(p, total)
            case .stack: stack(p, total)
            case .pair, .single: bells(p, total)
            case .bodyweight, .plain: EmptyView()
            }
        }
    }

    var unit: LoadUnit { model.unit }

    @ViewBuilder
    func plates(_ p: LoadPresentation, _ total: Double) -> some View {
        if let split = p.plateSplit(totalKg: total, inventoryKg: model.plateInventory, unit: unit) {
            let loadout = PlateLoadout(split: split, baseKg: p.baseKg, unit: unit, baseName: p.baseName)
            if compact {
                card {
                    PlateDrawing(loadout: loadout, scale: 0.6, barLength: 24).fixedSize()
                    caption(loadout.text)
                }
            } else {
                VStack(spacing: Tokens.s4) {
                    PlateDrawing(loadout: loadout)
                    Text(loadout.text).font(Typeface.mono(16, .bold)).foregroundStyle(Theme.text)
                        .accessibilityIdentifier("plate-text")
                    settingsLink(LoadPictureText.baseText(p, unit: unit) + (openSettings == nil ? "" : " · change ›"))
                        .accessibilityIdentifier("plate-base")
                    styleSwitch(p)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Tokens.s8)
            }
        } else if !compact {
            // A sled nobody has weighed: ask, never draw an empty sled as truth.
            VStack(spacing: Tokens.s4) {
                Text(LoadPictureText.baseText(p, unit: unit)).font(Typeface.sans(16, .bold)).foregroundStyle(Theme.text)
                settingsLink("Set \(p.baseName.rawValue.lowercased()) weight ›").accessibilityIdentifier("plate-base")
                styleSwitch(p)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Tokens.s6)
        }
    }

    @ViewBuilder
    func stack(_ p: LoadPresentation, _ total: Double) -> some View {
        let text = LoadPictureText.stackText(totalKg: total, unit: unit)
        if compact {
            card {
                StackDrawing(scale: 0.5).frame(width: 40, height: 34)
                caption(text)
            }
        } else {
            VStack(spacing: Tokens.s4) {
                StackDrawing()
                Text(text).font(Typeface.mono(16, .bold)).foregroundStyle(Theme.text)
                    .accessibilityIdentifier("stack-text")
                Text("Pin-stack machine · the number on the pin is the load")
                    .font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
                styleSwitch(p)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Tokens.s8)
        }
    }

    @ViewBuilder
    func bells(_ p: LoadPresentation, _ total: Double) -> some View {
        let pair = p.picture == .pair
        let one = pair ? total / 2 : total
        let d = model.draft(for: entry)
        let shown = d.typedForWrite(unit).flatMap { $0.unit == unit ? $0.value : nil }
        let text = LoadPictureText.bellText(implementKg: one, pair: pair, unit: unit, word: p.bellWord ?? "dumbbell",
                                            shown: shown)
        if compact {
            card {
                DumbbellDrawing(implementKg: one, pair: pair).scaleEffect(0.5).frame(width: 110, height: 34)
                caption(text)
            }
        } else {
            VStack(spacing: Tokens.s4) {
                DumbbellDrawing(implementKg: one, pair: pair)
                Text(text).font(Typeface.mono(16, .bold)).foregroundStyle(Theme.text)
                if p.canToggleEntry {
                    let word = p.bellWord ?? "dumbbell"
                    Button(pair ? "Switch to one \(word)" : "Switch to two \(word)s") {
                        model.setLoadEntry(entry, pair ? .total : .perSide)
                    }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityIdentifier("per-hand")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Tokens.s8)
        }
    }

    /// "Switch to the plate sled" / "Switch to the pin stack", where a
    /// plate-loaded sibling is plausible or a choice was already made.
    @ViewBuilder
    func styleSwitch(_ p: LoadPresentation) -> some View {
        if p.canSwitchStyle, let style = p.style {
            Button(style == .plates ? "Switch to the pin stack" : "Switch to the plate sled") {
                model.setLoadStyle(entry, style == .plates ? .stack : .plates)
            }
            .buttonStyle(LinkButtonStyle())
            .accessibilityIdentifier("load-style")
        }
    }

    @ViewBuilder
    func settingsLink(_ text: String) -> some View {
        if let openSettings {
            Button(text, action: openSettings).buttonStyle(LinkButtonStyle())
        } else {
            Text(text).font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
        }
    }

    func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: Tokens.s6) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle(radius: Tokens.rPanel)
            .accessibilityIdentifier("load-next")
    }

    func caption(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Load next").eyebrow(size: 13)
            Text(text).font(Typeface.sans(16, .bold)).foregroundStyle(Theme.text)
        }
    }
}
