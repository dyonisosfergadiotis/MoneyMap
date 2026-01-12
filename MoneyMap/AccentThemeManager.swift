import SwiftUI

public struct AccentThemeManager {
    private static let key = "accentTheme"

    public static func current() -> AccentTheme {
        if let raw = UserDefaults.standard.string(forKey: key), let theme = AccentTheme(rawValue: raw) {
            return theme
        }
        return .default
    }

    public static func set(_ theme: AccentTheme) {
        UserDefaults.standard.set(theme.rawValue, forKey: key)
    }
}

public let allThemes: [AccentTheme] = AccentTheme.allCases
