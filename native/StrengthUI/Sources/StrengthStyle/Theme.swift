// The app's one look, for every screen: colours are the generated role tokens
// (Tokens.generated.swift, from pwa/src/styles.css), type is Chivo and Chivo
// Mono, and the shapes are the Version D cards, keys and dock. The iPhone app
// and the shared screens of StrengthUI both draw with it.
// No literal colours here: a colour changes in styles.css and nowhere else.
// On the Mac the same type is a step smaller, as a Mac's text is, and controls
// are the size a pointer needs.

#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit

private func platform(_ c: RGBA) -> UIColor { UIColor(red: c.r, green: c.g, blue: c.b, alpha: c.a) }

private func uiRole(_ pair: (light: RGBA, dark: RGBA)) -> UIColor {
    UIColor { $0.userInterfaceStyle == .dark ? platform(pair.dark) : platform(pair.light) }
}

private func role(_ pair: (light: RGBA, dark: RGBA)) -> Color { Color(uiRole(pair)) }
#else
import AppKit

private func platform(_ c: RGBA) -> NSColor { NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a) }

private func role(_ pair: (light: RGBA, dark: RGBA)) -> Color {
    Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? platform(pair.dark) : platform(pair.light) })
}
#endif

public enum Theme {
    public static let paper = role(Tokens.paper)
    public static let raised = role(Tokens.raised)
    public static let input = role(Tokens.input)
    public static let card = role(Tokens.card)
    public static let key = role(Tokens.key)
    public static let keyPress = role(Tokens.keyPress)
    public static let dock = role(Tokens.dock)
    public static let dockEdge = role(Tokens.dockEdge)
    public static let text = role(Tokens.text)
    public static let textDim = role(Tokens.textDim)
    public static let onAccent = role(Tokens.textOnAccent)
    public static let ruleHair = role(Tokens.ruleHair)
    public static let rule = role(Tokens.rule)
    public static let controlOutline = role(Tokens.controlOutline)
    public static let accent = role(Tokens.accent)
    public static let accentPress = role(Tokens.accentPress)
    public static let danger = role(Tokens.danger)
    public static let info = role(Tokens.info)
    public static let current = role(Tokens.current)
    public static let completed = role(Tokens.completed)
    public static let completedMark = role(Tokens.completedMark)
    public static let future = role(Tokens.future)
    public static let surfaceCurrent = role(Tokens.surfaceCurrent)
    public static let surfaceDanger = role(Tokens.surfaceDanger)
    public static let restSurface = role(Tokens.restSurface)
    public static let placeholder = role(Tokens.placeholder)
    public static let plate25 = role(Tokens.plate25)
    public static let plate20 = role(Tokens.plate20)
    public static let plate15 = role(Tokens.plate15)
    public static let plate10 = role(Tokens.plate10)
    public static let plate5 = role(Tokens.plate5)
    public static let plate2h = role(Tokens.plate2h)
    public static let plate1h = role(Tokens.plate1h)
    public static let plateSteel = role(Tokens.plateSteel)

    /// AGENTS: controls are at least 44 pt. A pointer needs less than a finger.
    #if os(macOS)
    public static let minTarget: CGFloat = 28
    #else
    public static let minTarget: CGFloat = Tokens.tapMin
    #endif
    public static let gutter: CGFloat = Tokens.gutter
}

/// The PWA's type: Chivo for words, Chivo Mono for labels and numbers that
/// line up. The bundled files are VARIABLE fonts (pwa/public/fonts, converted
/// to TTF), addressed by PostScript name with the weight set on the `wght`
/// axis. Sizes scale with Dynamic Type; nothing is ever below 11 pt.
public enum Typeface {
    public static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        font("Chivo-Medium", size, weight, style)
    }

    public static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .caption) -> Font {
        font("ChivoMono-Medium", size, weight, style)
    }

    /// For the bars round every page: as in the system's own, their words stop
    /// growing, or they would push the page off the screen's side. A capped
    /// `dynamicTypeSize` does nothing to these fonts, which are sized here.
    public static func bar(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        #if canImport(UIKit)
        let metrics = UIFontMetrics(forTextStyle: .caption1), base = max(size, 11)
        let most = metrics.scaledValue(for: base, compatibleWith: UITraitCollection(preferredContentSizeCategory: .extraExtraLarge))
        return Font(metrics.scaledFont(for: plain("ChivoMono-Medium", base, weight), maximumPointSize: most))
        #else
        return mono(size, weight)
        #endif
    }

    #if canImport(UIKit)
    /// For a segmented control, whose parts share the width: past the largest of
    /// these sizes "Overview" and "Endurance" are cut. The system's own does not grow at all.
    static func segment(_ weight: Font.Weight) -> UIFont {
        let metrics = UIFontMetrics(forTextStyle: .subheadline)
        let most = metrics.scaledValue(for: 14, compatibleWith: UITraitCollection(preferredContentSizeCategory: .extraLarge))
        // A plain font of that size: a scaled one is scaled again by the control, past its own maximum.
        return plain("Chivo-Medium", min(most, metrics.scaledValue(for: 14)), weight)
    }
    #endif

    /// For a picture, which is the same size whatever the device's text size is.
    /// `least` lets a map's credit be as small as it is meant to be there; on a screen nothing is below 11.
    public static func fixed(_ size: CGFloat, _ weight: Font.Weight = .regular, isMono: Bool = false, least: CGFloat = 11) -> Font {
        let name = isMono ? "ChivoMono-Medium" : "Chivo-Medium"
        #if canImport(UIKit)
        return Font(plain(name, size, weight, least: least))
        #else
        return Font(nsFont(name, size, weight) as CTFont)
        #endif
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

    #if canImport(UIKit)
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
        Font(uiFont(postscript, size, weight, style))
    }

    static func uiFont(_ postscript: String, _ size: CGFloat, _ weight: Font.Weight, _ style: Font.TextStyle) -> UIFont {
        UIFontMetrics(forTextStyle: uiStyle(style)).scaledFont(for: plain(postscript, size, weight))
    }

    private static func plain(_ postscript: String, _ size: CGFloat, _ weight: Font.Weight, least: CGFloat = 11) -> UIFont {
        let base = max(size, least)
        let wghtTag = 0x7767_6874 // 'wght'
        let descriptor = UIFontDescriptor(fontAttributes: [
            .name: postscript,
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [wghtTag: wght(weight)],
        ])
        let ui = UIFont(descriptor: descriptor, size: base)
        guard ui.fontName.hasPrefix(postscript.split(separator: "-")[0]) else {
            return .systemFont(ofSize: base, weight: weight == .regular ? .regular : .bold) // font missing: never invisible text
        }
        return ui
    }
    #else
    private static func font(_ postscript: String, _ size: CGFloat, _ weight: Font.Weight, _ style: Font.TextStyle) -> Font {
        Font(nsFont(postscript, size, weight) as CTFont)
    }

    /// The iPhone's 16-point body is 14 here; nothing is below 11.
    static func nsFont(_ postscript: String, _ size: CGFloat, _ weight: Font.Weight) -> NSFont {
        let points = max(11, (size * 0.86).rounded())
        let wghtTag = 0x7767_6874 // 'wght'
        let descriptor = NSFontDescriptor(fontAttributes: [.name: postscript, .variation: [wghtTag: wght(weight)]])
        if let chivo = NSFont(descriptor: descriptor, size: points), chivo.fontName.hasPrefix(postscript.split(separator: "-")[0]) { return chivo }
        // The font is missing: never invisible text.
        let system: NSFont.Weight = weight == .regular ? .regular : .bold
        return postscript.hasPrefix("ChivoMono") ? .monospacedSystemFont(ofSize: points, weight: system) : .systemFont(ofSize: points, weight: system)
    }
    #endif
}

/// The steps of the type, by what the words are for.
public enum Words {
    /// The name of a page or of the thing it is about.
    public static var title: Font { Typeface.sans(27, .black, relativeTo: .title2) }
    /// The one number a page is about.
    public static var figure: Font { Typeface.sans(38, .black, relativeTo: .largeTitle) }
    /// The name of a card, and a figure that leads one.
    public static var heading: Font { Typeface.sans(20, .bold, relativeTo: .title3) }
    /// The name of a row.
    public static var strong: Font { Typeface.sans(17, .bold, relativeTo: .headline) }
    public static var body: Font { Typeface.sans(16, .regular, relativeTo: .body) }
    /// A sentence of a card.
    public static var plain: Font { Typeface.sans(15, .regular, relativeTo: .callout) }
    public static var plainStrong: Font { Typeface.sans(15, .bold, relativeTo: .callout) }
    /// What only explains.
    public static var note: Font { Typeface.sans(14, .regular, relativeTo: .subheadline) }
    public static var noteStrong: Font { Typeface.sans(14, .bold, relativeTo: .subheadline) }
    /// Axes, keys and credits.
    public static var small: Font { Typeface.sans(12, .regular, relativeTo: .caption) }
    public static var smallStrong: Font { Typeface.sans(12, .bold, relativeTo: .caption) }
}

#if canImport(UIKit)
/// The parts UIKit draws itself: a bar's title and a segmented control. Once, at launch.
public enum SystemParts {
    @MainActor public static func dress() {
        let bar = UINavigationBar.appearance(), ink = uiRole(Tokens.text)
        bar.titleTextAttributes = [.font: Typeface.uiFont("Chivo-Medium", 17, .bold, .headline), .foregroundColor: ink]
        // The same as the names Program and Record draw for themselves.
        bar.largeTitleTextAttributes = [.font: Typeface.uiFont("Chivo-Medium", 30, .heavy, .largeTitle), .foregroundColor: ink,
                                        .kern: 30 * Tokens.trackTight]
        let segments = UISegmentedControl.appearance()
        segments.setTitleTextAttributes([.font: Typeface.segment(.medium), .foregroundColor: ink], for: .normal)
        segments.setTitleTextAttributes([.font: Typeface.segment(.bold), .foregroundColor: ink], for: .selected)
    }
}
#endif

extension View {
    /// The tracked, uppercase mono label the PWA uses for eyebrows ("SET 2 OF 5").
    public func eyebrow(_ color: Color = Theme.textDim, size: CGFloat = 13, weight: Font.Weight = .regular) -> some View {
        self.font(Typeface.mono(size, weight))
            .textCase(.uppercase)
            .tracking(size * Tokens.track3)
            .foregroundStyle(color)
    }

    /// A white index card with a hairline edge (`.card`).
    public func cardStyle(padding: CGFloat = Tokens.s8, radius: CGFloat = Tokens.rCard) -> some View {
        self.padding(padding)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Theme.ruleHair, lineWidth: 1))
    }
}

extension View {
    /// The first page of a tab has its name large, at the left; a page opened from it has it in the bar.
    @ViewBuilder public func pageTitle(opened: Bool) -> some View {
        #if os(macOS)
        self
        #else
        navigationBarTitleDisplayMode(opened ? .inline : .large)
        #endif
    }
}

extension View {
    /// The name of a page in its bar. The Mac's window keeps several pages alive
    /// at once and names the one that shows itself.
    @ViewBuilder public func screenTitle(_ title: String) -> some View {
        #if os(macOS)
        self
        #else
        navigationTitle(title)
        #endif
    }
}

/// A row that leads somewhere: it dims under a finger and lights up under a pointer.
public struct RowButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { RowFace(configuration: configuration) }
}

private struct RowFace: View {
    let configuration: ButtonStyleConfiguration
    #if os(macOS)
    @State private var isOver = false
    #endif

    var body: some View {
        #if os(macOS)
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: Tokens.rCard).fill(Theme.key)
                    .padding(.horizontal, -Tokens.s4)
                    .opacity(isOver || configuration.isPressed ? 1 : 0)
            }
            .onHover { isOver = $0 }
        #else
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
        #endif
    }
}

/// The aubergine (ochre in dark) primary: Start session, LOG SET, Finish session.
/// Unable, it is a flat key with dim words, so it never looks ready in either theme.
public struct PrimaryButtonStyle: ButtonStyle {
    public var height: CGFloat = Tokens.tapMd
    public var size: CGFloat = 18
    public var weight: Font.Weight = .bold
    public var uppercase = false
    public var enabled = true

    public init(height: CGFloat = Tokens.tapMd, size: CGFloat = 18, weight: Font.Weight = .bold, uppercase: Bool = false, enabled: Bool = true) {
        self.height = height
        self.size = size
        self.weight = weight
        self.uppercase = uppercase
        self.enabled = enabled
    }

    public func makeBody(configuration: Configuration) -> some View { PrimaryFace(style: self, configuration: configuration) }
}

/// A view of its own, because only a view can read whether its button is disabled.
private struct PrimaryFace: View {
    let style: PrimaryButtonStyle
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let isReady = style.enabled && isEnabled
        configuration.label
            .font(Typeface.sans(style.size, style.weight, relativeTo: .headline))
            .textCase(style.uppercase ? .uppercase : nil)
            .padding(.horizontal, Tokens.s9)
            .frame(maxWidth: .infinity, minHeight: style.height)
            .foregroundStyle(isReady ? Theme.onAccent : Theme.textDim)
            .background(isReady ? (configuration.isPressed ? Theme.accentPress : Theme.accent) : Theme.key,
                        in: RoundedRectangle(cornerRadius: Tokens.rPanel))
            .overlay(RoundedRectangle(cornerRadius: Tokens.rPanel).stroke(isReady ? Color.clear : Theme.rule, lineWidth: 1))
    }
}

/// A grey key (`.key`): RPE, Note, Skip, Fix last, the RPE grid.
public struct KeyButtonStyle: ButtonStyle {
    public var selected = false
    public var height: CGFloat = Tokens.tapMd
    public var size: CGFloat = 16

    public init(selected: Bool = false, height: CGFloat = Tokens.tapMd, size: CGFloat = 16) {
        self.selected = selected
        self.height = height
        self.size = size
    }

    public func makeBody(configuration: Configuration) -> some View {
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
public typealias SecondaryButtonStyle = KeyButtonStyle

/// An underlined text link ("End rest now ›", "Fix").
public struct LinkButtonStyle: ButtonStyle {
    public var color: Color = Theme.accent

    public init(color: Color = Theme.accent) { self.color = color }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typeface.sans(16, .bold))
            .foregroundStyle(color.opacity(configuration.isPressed ? 0.6 : 1))
            .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
            .contentShape(Rectangle())
    }
}
#endif
