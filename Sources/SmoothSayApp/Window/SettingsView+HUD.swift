import SwiftUI

/// Settings card for customizing the floating HUD recording animation, screen position,
/// and recording timer, with a realistic desktop-backdrop glass preview and 5 visual style tiles.
struct HUDCustomizationSettingsCard: View {
    @Bindable var viewModel: AppViewModel

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 16) {
                SectionHeader(
                    localized("Внешний вид HUD", "HUD Appearance"),
                    subtitle: localized(
                        "Настройте анимацию записи, положение на экране и отображение таймера.",
                        "Customize recording animation, screen anchor position, and elapsed timer."
                    )
                ) {
                    Button {
                        viewModel.previewHUDOnScreen()
                    } label: {
                        Label(localized("Проверить на экране", "Preview on Screen"), systemImage: "eye")
                    }
                    .controlSize(.small)
                }

                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    let now = context.date.timeIntervalSinceReferenceDate
                    let simulatedLevel = Self.simulatedLevel(at: now)

                    VStack(alignment: .leading, spacing: 14) {
                        livePreviewBanner(level: simulatedLevel, time: now)
                        animationStyleGrid(level: simulatedLevel, time: now)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text(localized("Позиция на экране", "Screen Position"))
                        .font(.subheadline.weight(.medium))

                    Picker(localized("Позиция на экране", "Screen Position"), selection: $viewModel.hudPosition) {
                        ForEach(HUDPosition.allCases) { position in
                            Text(position.displayName(in: viewModel.uiLanguage)).tag(position)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }

                Divider()

                Toggle(isOn: $viewModel.showRecordingTimer) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(localized("Таймер записи в HUD", "Recording Timer in HUD"))
                            .font(.subheadline.weight(.medium))
                        Text(
                            localized(
                                "Показывает длительность диктовки (например, 0:08) рядом с анимацией.",
                                "Shows elapsed dictation time (e.g. 0:08) next to the waveform."
                            )
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
            }
        }
    }

    private static func simulatedLevel(at time: TimeInterval) -> Float {
        let slowPulse = 0.5 + 0.5 * sin(time * 3.1)
        let fastRipple = 0.65 + 0.35 * sin(time * 7.3)
        return Float(0.28 + 0.42 * slowPulse * fastRipple)
    }

    private func livePreviewBanner(level: Float, time: TimeInterval) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius + 2, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.08, green: 0.14, blue: 0.18),
                            Color(red: 0.10, green: 0.24, blue: 0.22),
                            Color(red: 0.12, green: 0.15, blue: 0.26),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            HStack(spacing: 10) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 8, height: 8)
                    .shadow(color: Color.red.opacity(0.7), radius: 3)

                HUDRecordingAnimationView(
                    style: viewModel.hudAnimationStyle,
                    level: level,
                    externalTime: time
                )

                if viewModel.showRecordingTimer {
                    Text("0:07")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.78))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background {
                HUDGlassBackground(cornerRadius: 22)
            }
            .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
            .environment(\.colorScheme, .dark)
        }
        .frame(height: 82)
        .frame(maxWidth: .infinity)
    }

    private func animationStyleGrid(level: Float, time: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(localized("Анимация записи", "Recording Animation"))
                .font(.subheadline.weight(.medium))

            HStack(spacing: 8) {
                ForEach(HUDAnimationStyle.allCases) { style in
                    let isSelected = viewModel.hudAnimationStyle == style
                    Button {
                        viewModel.hudAnimationStyle = style
                    } label: {
                        VStack(spacing: 6) {
                            HUDRecordingAnimationView(style: style, level: level, externalTime: time)
                                .scaleEffect(0.78)
                                .frame(height: 24)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 5)
                                .background(
                                    Color.black.opacity(0.72),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                                .environment(\.colorScheme, .dark)

                            Text(style.displayName(in: viewModel.uiLanguage))
                                .font(.caption2.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? SmoothSayTheme.brandEmerald : .secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity)
                        .background(
                            isSelected ? SmoothSayTheme.brandEmeraldSoft : SmoothSayTheme.insetSurface,
                            in: RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
                                .strokeBorder(
                                    isSelected ? SmoothSayTheme.brandEmerald : SmoothSayTheme.hairlineBorder,
                                    lineWidth: isSelected ? 1.5 : 1
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
