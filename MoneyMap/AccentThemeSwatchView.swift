import SwiftUI

struct AccentThemeSwatchView: View {
    @Environment(\.colorScheme) private var colorScheme
    let theme: AccentTheme
    let size: CGFloat

    init(theme: AccentTheme, size: CGFloat = 28) {
        self.theme = theme
        self.size = size
    }

    var body: some View {
        ZStack {
            if theme == .default {
                // Circle split diagonally black and white
                GeometryReader { geo in
                    let s = min(geo.size.width, geo.size.height)
                    ZStack {
                        Circle()
                            .fill(Color.white)
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: s))
                            path.addLine(to: CGPoint(x: s, y: 0))
                            path.addLine(to: CGPoint(x: s, y: s))
                            path.closeSubpath()
                        }
                        .fill(Color.black)
                    }
                }
            } else {
                // fill with accent color, then ring with darker stroke in dark mode
                let accent = sampledAccentColor()
                Circle()
                    .fill(accent)
                Circle()
                    .strokeBorder(Color.black.opacity(colorScheme == .dark ? 0.35 : 0.08), lineWidth: 1)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private func sampledAccentColor() -> Color {
        let isLight = colorScheme != .dark
        switch theme {
        case .default:
            return isLight ? .black : .white
        case .blue:
            return baseAdjusted(.systemBlue, isLight)
        case .green:
            return baseAdjusted(.systemGreen, isLight)
        case .orange:
            return baseAdjusted(.systemOrange, isLight)
        case .pink:
            return baseAdjusted(.systemPink, isLight)
        case .purple:
            return baseAdjusted(.systemPurple, isLight)
        case .teal:
            return baseAdjusted(.systemTeal, isLight)
        }
    }

    private func baseAdjusted(_ uiColor: UIColor, _ isLight: Bool) -> Color {
        let adjusted: UIColor
        if isLight {
            adjusted = uiColor.adjustedBrightness(by: 0.08)
        } else {
            adjusted = uiColor.adjustedBrightness(by: -0.10)
        }
        return Color(adjusted)
    }
}

#Preview {
    HStack(spacing: 12) {
        ForEach(AccentTheme.allCases) { theme in
            AccentThemeSwatchView(theme: theme)
        }
    }
    .padding()
    .background(Color.softBackgroundLight)
}
