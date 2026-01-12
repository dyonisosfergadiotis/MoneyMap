import SwiftUI

// MARK: - Accent Theme
public enum AccentTheme: String, CaseIterable, Identifiable {
    case `default` // black/white background with contrasting accent
    case blue
    case green
    case orange
    case pink
    case purple
    case teal

    public var id: String { rawValue }
}

private enum AccentThemeStorage {
    static let key = "accentTheme"

    static func current() -> AccentTheme {
        if let raw = UserDefaults.standard.string(forKey: key), let theme = AccentTheme(rawValue: raw) {
            return theme
        }
        return .default
    }

    static func set(_ theme: AccentTheme) {
        UserDefaults.standard.set(theme.rawValue, forKey: key)
    }
}

// MARK: - UIColor helpers
public extension UIColor {
    func adjustedBrightness(by delta: CGFloat) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return self }
        let newB = min(max(b + delta, 0.0), 1.0)
        return UIColor(hue: h, saturation: s, brightness: newB, alpha: a)
    }

    func mixed(with other: UIColor, weight: CGFloat) -> UIColor {
        // weight in 0...1; returns self*(1-weight) + other*weight
        let w = min(max(weight, 0), 1)
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1*(1-w) + r2*w,
                       green: g1*(1-w) + g2*w,
                       blue: b1*(1-w) + b2*w,
                       alpha: a1*(1-w) + a2*w)
    }
}

// MARK: - Theme palette
private struct ThemePalette {
    let base: UIColor // base accent hue

    func accent(lightMode: Bool) -> Color {
        // Light variant a bit lighter, dark variant a bit darker
        let ui: UIColor
        if lightMode {
            ui = base.adjustedBrightness(by: 0.08)
        } else {
            ui = base.adjustedBrightness(by: -0.10)
        }
        return Color(ui)
    }

    func background(lightMode: Bool) -> Color {
        // Bind background softly to base hue
        // Use white/black as anchors and blend slightly towards base hue
        let anchor = lightMode ? UIColor.white : UIColor.black
        let blend = base.mixed(with: anchor, weight: 0.06) // subtle tint
        let ui = lightMode ? blend.adjustedBrightness(by: 0.02) : blend.adjustedBrightness(by: -0.02)
        return Color(ui)
    }
}

private func palette(for theme: AccentTheme) -> ThemePalette? {
    switch theme {
    case .default:
        return nil // handled specially
    case .blue:
        return ThemePalette(base: UIColor.systemBlue)
    case .green:
        return ThemePalette(base: UIColor.systemGreen)
    case .orange:
        return ThemePalette(base: UIColor.systemOrange)
    case .pink:
        return ThemePalette(base: UIColor.systemPink)
    case .purple:
        return ThemePalette(base: UIColor.systemPurple)
    case .teal:
        return ThemePalette(base: UIColor.systemTeal)
    }
}

// MARK: - Centralized theme utilities
public extension Color {
    // Softer backgrounds bound to the selected theme
    static var softBackgroundLight: Color {
        let theme = AccentThemeStorage.current()
        if let pal = palette(for: theme) {
            return pal.background(lightMode: true)
        } else {
            // default: pure white background
            return Color.white
        }
    }

    static var softBackgroundDark: Color {
        let theme = AccentThemeStorage.current()
        if let pal = palette(for: theme) {
            return pal.background(lightMode: false)
        } else {
            // default: pure black background
            return Color.black
        }
    }

    // Dynamic accent bound to selected theme and interface style
    static var dynamicAccent: Color {
        Color(UIColor { trait in
            let theme = AccentThemeStorage.current()
            if let pal = palette(for: theme) {
                return UIColor(pal.accent(lightMode: trait.userInterfaceStyle != .dark))
            } else {
                // default: contrast to background (black on light, white on dark)
                return trait.userInterfaceStyle == .dark ? UIColor.white : UIColor.black
            }
        })
    }
}

// Text readability via soft shadows
public struct ReadableTextShadow: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    public func body(content: Content) -> some View {
        content
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.55 : 0.25), radius: 2, x: 0, y: 1)
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.30 : 0.12), radius: 4, x: 0, y: 2)
    }
}

public extension View {
    func readableTextShadow() -> some View { modifier(ReadableTextShadow()) }
}
