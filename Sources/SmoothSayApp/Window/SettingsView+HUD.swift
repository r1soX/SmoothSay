import SwiftUI

/// Settings card for customizing the floating HUD recording animation, screen position,
/// and recording timer, with a live animated preview capsule.
struct HUDCustomizationSettingsCard: View {
    @Bindable var viewModel: AppViewModel

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(localized("Внешний вид HUD", "HUD Appearance"))
                .font(.headline)

            livePreviewBanner

            VStack(alignment: .leading, spacing: 6) {
                Text(localized("Анимация записи", "Recording Animation"))
                    .font(.subheadline.weight(.medium))

                Picker(
                    localized("Анимация записи", "Recording Animation"),
                    selection: $viewModel.hudAnimationStyle
                ) {
                    ForEach(HUDAnimationStyle.allCases) { style in
                        Text(style.displayName(in: viewModel.uiLanguage)).tag(style)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text(localized("Позиция на экране", "Screen Position"))
                    .font(.subheadline.weight(.medium))

                Picker(
                    localized("Позиция на экране", "Screen Position"),
                    selection: $viewModel.hudPosition
                ) {
                    ForEach(HUDPosition.allCases) { position in
                        Text(position.displayName(in: viewModel.uiLanguage)).tag(position)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(localized("Таймер записи в HUD", "Recording Timer in HUD"))
                        .font(.subheadline.weight(.medium))
                    Text(
                        localized(
                            "Показывает длительность текущей диктовки (например, 0:08) рядом с анимацией.",
                            "Shows elapsed dictation time (e.g. 0:08) next to the waveform."
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(
                    localized("Таймер записи в HUD", "Recording Timer in HUD"),
                    isOn: $viewModel.showRecordingTimer
                )
                .labelsHidden()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private static func simulatedLevel(at date: Date) -> Float {
        let time = date.timeIntervalSinceReferenceDate
        let slowPulse = 0.5 + 0.5 * sin(time * 3.1)
        let fastRipple = 0.65 + 0.35 * sin(time * 7.3)
        return Float(0.28 + 0.42 * slowPulse * fastRipple)
    }

    private var livePreviewBanner: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let simulatedLevel = Self.simulatedLevel(at: context.date)

            HStack {
                Spacer()
                HStack(spacing: 10) {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 8, height: 8)

                    HUDRecordingAnimationView(
                        style: viewModel.hudAnimationStyle,
                        level: simulatedLevel
                    )

                    if viewModel.showRecordingTimer {
                        Text("0:07")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.black.opacity(0.84))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                }
                Spacer()
            }
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}
