import SwiftUI

// Default desktop theme, 4ff0598cbb79.css. Secondary text is foreground at 65%.
struct CodexPalette {
    let isDark: Bool
    static func rgb(_ hex: UInt32, opacity: Double = 1) -> Color {
        Color(.sRGB, red: Double((hex >> 16) & 255) / 255,
              green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: opacity)
    }
    var foreground: Color { Self.rgb(isDark ? 0xdfdfdf : 0x1a1c1f) }
    var secondary: Color { foreground.opacity(0.65) }
    var warning: Color { Self.rgb(isDark ? 0xe25507 : 0x923b0f) }
    var danger: Color { Self.rgb(isDark ? 0xe02e2a : 0x911e1b) }
    var green: Color { Self.rgb(0x04b84c) }
    var info: Color { Self.rgb(0xe5f3ff) }
    var surfaceSecondary: Color { Self.rgb(isDark ? 0x000000 : 0xf9f9f9) }
    var hover: Color { (isDark ? Color.white : foreground).opacity(isDark ? 0.08 : 0.05) }
    var pressed: Color { (isDark ? Color.white : Self.rgb(0x0d0d0d)).opacity(isDark ? 0.16 : 0.12) }
    func badgeBackground(for indicator: PetBubbleIndicator) -> Color {
        switch indicator {
        case .waiting: warning
        case .attention: danger
        case .review, .success: green
        case .none, .working: info
        }
    }
}
