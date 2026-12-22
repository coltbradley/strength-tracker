// The PWA's look on native: colours are the generated role tokens
// (Tokens.generated.swift, from pwa/src/styles.css), type is the bundled
// Chivo / Chivo Mono, and the shapes are the Version D cards, keys and dock.
// No literal colours here: a colour changes in styles.css and nowhere else.

import SwiftUI
import UIKit

private func uiColor(_ c: RGBA) -> UIColor { UIColor(red: c.r, green: c.g, blue: c.b, alpha: c.a) }

private func role(_ pair: (light: RGBA, dark: RGBA)) -> Color {
    Color(UIColor { $0.userInterfaceStyle == .dark ? uiColor(pair.dark) : uiColor(pair.light) })
}

enum Theme {
    static let paper = role(Tokens.paper)
    static let raised = role(Tokens.raised)
    static let input = role(Tokens.input)
    static let card = role(Tokens.card)
    static let key = role(Tokens.key)
    static let keyPress = role(Tokens.keyPress)
    static let dock = role(Tokens.dock)
    static let dockEdge = role(Tokens.dockEdge)
    static let text = role(Tokens.text)
    static let textDim = role(Tokens.textDim)
    static let onAccent = role(Tokens.textOnAccent)
    static let ruleHair = role(Tokens.ruleHair)
    static let rule = role(Tokens.rule)
    static let controlOutline = role(Tokens.controlOutline)
    static let accent = role(Tokens.accent)
    static let accentPress = role(Tokens.accentPress)
    static let danger = role(Tokens.danger)
    static let info = role(Tokens.info)
    static let current = role(Tokens.current)
    static let completed = role(Tokens.completed)
    static let completedMark = role(Tokens.completedMark)
    static let future = role(Tokens.future)
    static let surfaceCurrent = role(Tokens.surfaceCurrent)
    static let surfaceDanger = role(Tokens.surfaceDanger)
    static let restSurface = role(Tokens.restSurface)
    static let placeholder = role(Tokens.placeholder)
    static let plate25 = role(Tokens.plate25)
    static let plate20 = role(Tokens.plate20)
    static let plate15 = role(Tokens.plate15)
    static let plate10 = role(Tokens.plate10)
    static let plate5 = role(Tokens.plate5)
    static let plate2h = role(Tokens.plate2h)
    static let plate1h = role(Tokens.plate1h)
    static let plateSteel = role(Tokens.plateSteel)

    /// AGENTS: controls are at least 44 pt.
    static let minTarget: CGFloat = Tokens.tapMin
    static let gutter: CGFloat = Tokens.gutter
}

/// The PWA's type: Chivo for words, Chivo Mono for labels and numbers that
/// line up. The bundled files are VARIABLE fonts (pwa/public/fonts, converted
/// to TTF), addressed by PostScript name with the weight set on the `wght`
/// axis. Sizes scale with Dynamic Type; nothing is ever below 11 pt.
enum Typeface {
    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        font("Chivo-Medium", size, weight, style)
    }

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .caption) -> Font {
        font("ChivoMono-Medium", size, weight, style)
    }

    private static func wght(_ w: Font.Weight) -> CGFloat {
        switch w {
        case .ultraLight: 200
        case .thin: 100
        case .light: 300
        case .medium: 500
        case .semibold: 600
        case .bold: 700
        case .heavy: 800
        case .black: 900
        default: 400
        }
    }

    private static func uiStyle(_ s: Font.TextStyle) -> UIFont.TextStyle {
        switch s {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .footnote: .footnote
        case .caption, .caption2: .caption1
        default: .body
        }
    }

    private static func font(_ postscript: String, _ size: CGFloat, _ weight: Font.Weight, _ style: Font.TextStyle) -> Font {
        let base = max(size, 11)
        let wghtTag = 0x7767_6874 // 'wght'
        let descriptor = UIFontDescriptor(fontAttributes: [
            .name: postscript,
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [wghtTag: wght(weight)],
        ])
        let ui = UIFont(descriptor: descriptor, size: base)
        guard ui.fontName.hasPrefix(postscript.split(separator: "-")[0]) else {
            return .system(size: base, weight: weight) // font missing: never invisible text
        }
        return Font(UIFontMetrics(forTextStyle: uiStyle(style)).scaledFont(for: ui))
    }
}

extension View {
    /// The tracked, uppercase mono label the PWA uses for eyebrows ("SET 2 OF 5").
    func eyebrow(_ color: Color = Theme.textDim, size: CGFloat = 13, weight: Font.Weight = .regular) -> some View {
        self.font(Typeface.mono(size, weight))
            .textCase(.uppercase)
            .tracking(size * Tokens.track3)
            .foregroundStyle(color)
    }

    /// A white index card with a hairline edge (`.card`).
    func cardStyle(padding: CGFloat = Tokens.s8, radius: CGFloat = Tokens.rCard) -> some View {
        self.padding(padding)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Theme.ruleHair, lineWidth: 1))
    }
}

/// The aubergine (ochre in dark) primary: Go, LOG SET, End session.
struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = Tokens.tapMd
    var size: CGFloat = 18
    var weight: Font.Weight = .bold
    var uppercase = false
    var enabled = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typeface.sans(size, weight, relativeTo: .headline))
            .textCase(uppercase ? .uppercase : nil)
            .padding(.horizontal, Tokens.s9)
            .frame(maxWidth: .infinity, minHeight: height)
            .foregroundStyle(Theme.onAccent)
            .background(enabled ? (configuration.isPressed ? Theme.accentPress : Theme.accent) : Theme.completed,
                        in: RoundedRectangle(cornerRadius: Tokens.rPanel))
    }
}

/// A grey key (`.key`): RPE, Note, Skip, Fix last, the RPE grid.
struct KeyButtonStyle: ButtonStyle {
    var selected = false
    var height: CGFloat = Tokens.tapMd
    var size: CGFloat = 16

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typeface.sans(size, .bold))
            .frame(minWidth: Theme.minTarget, maxWidth: .infinity, minHeight: height)
            .padding(.horizontal, Tokens.s4)
            .foregroundStyle(selected ? Theme.onAccent : Theme.text)
            .background(selected ? Theme.accent : (configuration.isPressed ? Theme.keyPress : Theme.key),
                        in: RoundedRectangle(cornerRadius: Tokens.rCard))
            .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.rule, lineWidth: selected ? 0 : 1))
    }
}

/// Kept for the screens that still use the older names.
typealias SecondaryButtonStyle = KeyButtonStyle

/// An underlined text link ("End rest now ›", "Fix").
struct LinkButtonStyle: ButtonStyle {
    var color: Color = Theme.accent
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typeface.sans(16, .bold))
            .foregroundStyle(color.opacity(configuration.isPressed ? 0.6 : 1))
            .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
            .contentShape(Rectangle())
    }
}
