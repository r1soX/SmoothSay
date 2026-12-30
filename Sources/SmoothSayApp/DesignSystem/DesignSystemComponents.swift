import SwiftUI

/// Unified surface container with consistent padding, radius, and adaptive hairline border.
struct SurfaceCard<Content: View>: View {
    let padding: CGFloat
    let borderTint: Color?
    let content: Content

    init(
        padding: CGFloat = SmoothSayTheme.cardPadding,
        borderTint: Color? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.borderTint = borderTint
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                .background.secondary,
                in: RoundedRectangle(cornerRadius: SmoothSayTheme.outerRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: SmoothSayTheme.outerRadius, style: .continuous)
                    .strokeBorder(borderTint ?? SmoothSayTheme.hairlineBorder, lineWidth: 1)
            }
    }
}

/// Consistent section header with optional subtitle and trailing action slot.
struct SectionHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let trailing: Trailing

    init(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title, subtitle: subtitle) {
            EmptyView()
        }
    }
}

/// Canonical status pill used across Models, Permissions, Updates, and Overview.
struct StatusPill: View {
    let text: String
    let tint: Color
    let systemImage: String?

    init(_ text: String, tint: Color, systemImage: String? = nil) {
        self.text = text
        self.tint = tint
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.semibold))
            }
            Text(text)
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(0.14), in: Capsule())
    }
}

/// Tactile macOS keycap badge for shortcuts in Overview, Settings, and Floating HUD.
struct KeycapBadge: View {
    enum Style {
        case standard
        case hud
    }

    let label: String
    let style: Style

    init(_ label: String, style: Style = .standard) {
        self.label = label
        self.style = style
    }

    var body: some View {
        Text(label)
            .font(.system(size: style == .hud ? 10 : 11, weight: .semibold, design: .rounded))
            .foregroundStyle(style == .hud ? Color.white.opacity(0.82) : Color.primary.opacity(0.8))
            .padding(.horizontal, style == .hud ? 5 : 6)
            .padding(.vertical, style == .hud ? 2 : 2.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(style == .hud ? Color.white.opacity(0.14) : Color.primary.opacity(0.07))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(
                        style == .hud ? Color.white.opacity(0.22) : Color.primary.opacity(0.14),
                        lineWidth: 0.75
                    )
            }
    }
}

/// Shared frosted-glass surface for both the live Floating HUD and Settings HUD preview.
struct HUDGlassBackground: View {
    let cornerRadius: CGFloat
    let borderTint: Color

    init(cornerRadius: CGFloat, borderTint: Color = Color.white.opacity(0.20)) {
        self.cornerRadius = cornerRadius
        self.borderTint = borderTint
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(.ultraThinMaterial)
            shape.fill(Color.black.opacity(0.46))
        }
        .overlay {
            shape.strokeBorder(borderTint, lineWidth: 0.75)
        }
    }
}
