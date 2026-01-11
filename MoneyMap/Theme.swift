import SwiftUI

// Centralized theme utilities
public extension Color {
    // Softer backgrounds instead of pure white/black
    static var softBackgroundLight: Color { Color(white: 0.96) }   // near-white
    static var softBackgroundDark: Color { Color(white: 0.10) }    // near-black

    // Dynamic accent that adapts to the current interface style
    static var dynamicAccent: Color {
        Color(UIColor { trait in
            // Choose an accent that works well on both backgrounds
            return trait.userInterfaceStyle == .dark
                ? UIColor.systemTeal
                : UIColor.systemIndigo
        })
    }
}

// Text readability via soft shadows
public struct ReadableTextShadow: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    public func body(content: Content) -> some View {
        content
            // Subtle layered shadow that works on both light and dark backgrounds
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.55 : 0.25), radius: 2, x: 0, y: 1)
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.30 : 0.12), radius: 4, x: 0, y: 2)
    }
}

public extension View {
    func readableTextShadow() -> some View { modifier(ReadableTextShadow()) }
}
