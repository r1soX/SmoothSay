import AppKit
import SwiftUI

/// Shared visual design tokens for SmoothSay's Native macOS Pro + Studio aesthetic.
enum SmoothSayTheme {
    /// Adaptive emerald-mint brand accent matching the SmoothSay app icon.
    static let brandEmerald = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(red: 0.063, green: 0.725, blue: 0.506, alpha: 1.0) // #10B981
            : NSColor(red: 0.020, green: 0.588, blue: 0.412, alpha: 1.0) // #059669
    })

    /// Subtle tinted brand fill for hero emblems, readiness pills, and highlights.
    static let brandEmeraldSoft = brandEmerald.opacity(0.14)

    /// Standard page outer padding across all detail views and top banners.
    static let pagePadding: CGFloat = 24

    /// Vertical spacing between top-level sections inside detail views.
    static let sectionSpacing: CGFloat = 18

    /// Standard internal padding inside `SurfaceCard`.
    static let cardPadding: CGFloat = 16

    /// Corner radius for primary cards and containers.
    static let outerRadius: CGFloat = 12

    /// Corner radius for nested tiles, rows, and input containers.
    static let innerRadius: CGFloat = 8

    /// Adaptive hairline stroke separating surfaces in both Light and Dark Mode.
    static let hairlineBorder = Color.primary.opacity(0.09)

    /// Subtle inner surface fill for inset rows and metric tiles.
    static let insetSurface = Color.primary.opacity(0.04)
}
