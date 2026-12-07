// Role tokens from pwa/src/styles.css (:root light, [data-theme="dark"]),
// one place, both themes. Screens use roles, never literals.

import SwiftUI
import UIKit

private func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> UIColor {
    UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

private func dynamic(_ light: UIColor, _ dark: UIColor) -> Color {
    Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
}

enum Theme {
    static let paper = dynamic(rgb(0xF7F6FA), rgb(0x16131C))
    static let raised = dynamic(rgb(0xFCFBFD), rgb(0x221E2A))
    static let input = dynamic(rgb(0xFCFBFD), rgb(0x2D2836))
    static let card = dynamic(rgb(0xFFFFFF), rgb(0x2A2533))
    static let key = dynamic(rgb(0xEBE8F0), rgb(0x362F43))
    static let text = dynamic(rgb(0x302B3A), rgb(0xF3F1F6))
    static let textDim = dynamic(rgb(0x302B3A, 0.7), rgb(0xF3F1F6, 0.7))
    static let rule = dynamic(rgb(0x302B3A, 0.22), rgb(0xF3F1F6, 0.22))
    static let accent = dynamic(rgb(0x57417F), rgb(0xE6B04A))
    static let onAccent = dynamic(rgb(0xFCFBFD), rgb(0x16131C))
    static let danger = dynamic(rgb(0xA8321F), rgb(0xEC7A62))
    static let current = dynamic(rgb(0x855600), rgb(0xE6B04A))
    static let completed = dynamic(rgb(0x665F71), rgb(0x9A93A5))
    static let restSurface = dynamic(rgb(0xEFEAF4), rgb(0x2E2833))

    /// Minimum control size (AGENTS: controls are at least 44 pt).
    static let minTarget: CGFloat = 44
}

struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(Theme.onAccent)
            .background(tint.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
            .padding(.horizontal, 12)
            .foregroundStyle(Theme.text)
            .background(Theme.key.opacity(configuration.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: 12))
    }
}
