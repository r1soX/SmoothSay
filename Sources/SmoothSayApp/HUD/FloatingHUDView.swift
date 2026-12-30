import SmoothSayCore
import SwiftUI

/// Compact frosted-glass HUD displaying live dictation progress, live transcript preview,
/// interactive review choices, completion preview, or error status inside ``FloatingHUDPanel``.
struct FloatingHUDView: View {
    let state: DictationState
    var uiLanguage: AppInterfaceLanguage = .systemDefault
    var animationStyle: HUDAnimationStyle = .classicBars
    var showRecordingTimer: Bool = true
    var recordingStartedAt: Date?
    var onChooseRaw: () -> Void = {}
    var onChooseAI: () -> Void = {}
    var onChooseTranslate: () -> Void = {}
    var onCancel: () -> Void = {}

    private func localized(_ ru: String, _ en: String) -> String {
        uiLanguage.localized(ru, en)
    }

    private var usesExpandedCard: Bool {
        switch state {
        case let .recording(_, livePreview):
            return !livePreview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .awaitingReview:
            return true
        case let .done(_, aiFallbackUsed):
            return aiFallbackUsed
        case .idle, .transcribing, .polishing, .inserting, .error:
            return false
        }
    }

    private var cornerRadius: CGFloat { usesExpandedCard ? 16 : 22 }

    private var borderTint: Color {
        if case .error = state { return Color.red.opacity(0.55) }
        return Color.white.opacity(0.20)
    }

    var body: some View {
        Group {
            switch state {
            case .idle:
                EmptyView()
            case let .recording(level, livePreview):
                RecordingWaveformContent(
                    level: level,
                    livePreview: livePreview,
                    uiLanguage: uiLanguage,
                    animationStyle: animationStyle,
                    showRecordingTimer: showRecordingTimer,
                    recordingStartedAt: recordingStartedAt
                )
            case .transcribing:
                ProgressStatusContent(title: localized("Распознавание…", "Transcribing…"))
            case .polishing:
                ProgressStatusContent(title: localized("Улучшение ИИ…", "Polishing…"))
            case let .awaitingReview(rawText, aiPreview, isAIPreparing, aiUnavailableReason):
                AwaitingReviewContent(
                    rawText: rawText,
                    aiPreview: aiPreview,
                    isAIPreparing: isAIPreparing,
                    aiUnavailableReason: aiUnavailableReason,
                    uiLanguage: uiLanguage,
                    onChooseRaw: onChooseRaw,
                    onChooseAI: onChooseAI,
                    onChooseTranslate: onChooseTranslate,
                    onCancel: onCancel
                )
            case .inserting:
                ProgressStatusContent(title: localized("Вставка…", "Inserting…"))
            case let .done(preview, aiFallbackUsed):
                DoneStatusContent(preview: preview, aiFallbackUsed: aiFallbackUsed, uiLanguage: uiLanguage)
            case let .error(error):
                ErrorStatusContent(message: error.localizedDescription)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, usesExpandedCard ? 12 : 10)
        .background {
            HUDGlassBackground(cornerRadius: cornerRadius, borderTint: borderTint)
        }
        .environment(\.colorScheme, .dark)
    }
}

private struct RecordingWaveformContent: View {
    let level: Float
    let livePreview: String
    let uiLanguage: AppInterfaceLanguage
    let animationStyle: HUDAnimationStyle
    let showRecordingTimer: Bool
    let recordingStartedAt: Date?

    private var trimmedPreview: String {
        livePreview.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isVoiceEditMode: Bool {
        trimmedPreview == "⚡ Voice Edit"
    }

    var body: some View {
        VStack(spacing: 8) {
            if isVoiceEditMode {
                HStack(spacing: 5) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 11, weight: .semibold))
                    Text(uiLanguage.localized("Голосовое редактирование", "Voice Edit"))
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(SmoothSayTheme.brandEmerald)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(SmoothSayTheme.brandEmeraldSoft, in: Capsule())
            } else if !trimmedPreview.isEmpty {
                Text(trimmedPreview)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(2)
                    .truncationMode(.head)
                    .frame(maxWidth: 340, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 8, height: 8)
                    .shadow(color: Color.red.opacity(0.7), radius: 3)

                HUDRecordingAnimationView(style: animationStyle, level: level)

                if showRecordingTimer, let startedAt = recordingStartedAt {
                    RecordingTimerLabel(startedAt: startedAt)
                        .frame(minWidth: 36, alignment: .trailing)
                }
            }
            .fixedSize()
        }
    }
}

private struct RecordingTimerLabel: View {
    let startedAt: Date

    var body: some View {
        TimelineView(.periodic(from: startedAt, by: 1.0)) { context in
            let elapsed = max(0, Int(context.date.timeIntervalSince(startedAt)))
            let minutes = elapsed / 60
            let seconds = elapsed % 60
            Text(String(format: "%d:%02d", minutes, seconds))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)
                .fixedSize()
        }
    }
}

private struct AwaitingReviewContent: View {
    let rawText: String
    let aiPreview: String?
    let isAIPreparing: Bool
    let aiUnavailableReason: String?
    let uiLanguage: AppInterfaceLanguage
    let onChooseRaw: () -> Void
    let onChooseAI: () -> Void
    let onChooseTranslate: () -> Void
    let onCancel: () -> Void

    private var translateShortCode: String {
        switch TranslationMode.suggestedTarget(for: rawText) {
        case .toEnglish: "EN"
        case .toRussian, .off: "RU"
        }
    }

    private func localized(_ ru: String, _ en: String) -> String {
        uiLanguage.localized(ru, en)
    }

    private var trimmedAI: String? {
        guard let aiPreview else { return nil }
        let trimmed = aiPreview.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private var isAIDisabled: Bool {
        aiUnavailableReason != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            previewSection
            if let reason = aiUnavailableReason, !reason.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text(reason)
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.orange)
            }
            actionBar
        }
    }

    @ViewBuilder
    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let aiText = trimmedAI, aiText != rawText {
                previewBlock(
                    label: localized("ИИ", "AI"),
                    text: aiText,
                    tint: SmoothSayTheme.brandEmerald,
                    isPrimary: true
                )
                previewBlock(
                    label: localized("Текст", "Raw"),
                    text: rawText,
                    tint: .secondary,
                    isPrimary: false
                )
            } else {
                Text(trimmedAI ?? rawText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .frame(maxWidth: 380, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var actionBar: some View {
        HStack(spacing: 7) {
            HUDActionPillButton(
                title: localized("Как есть", "As is"),
                systemImage: "checkmark",
                keyHint: "1",
                tint: .white.opacity(0.15),
                action: onChooseRaw
            )

            HUDActionPillButton(
                title: localized("Улучшить", "Improve"),
                systemImage: isAIPreparing ? nil : "sparkles",
                keyHint: "2",
                tint: SmoothSayTheme.brandEmerald.opacity(isAIDisabled ? 0.30 : 0.85),
                isLoading: isAIPreparing,
                isDisabled: isAIDisabled,
                action: onChooseAI
            )

            HUDActionPillButton(
                title: translateShortCode,
                systemImage: "globe",
                keyHint: "3",
                tint: Color.teal.opacity(isAIDisabled ? 0.25 : 0.78),
                isDisabled: isAIDisabled,
                action: onChooseTranslate
            )
            .help(localized("Перевести текст (RU ↔ EN)", "Translate text (RU ↔ EN)"))

            Spacer(minLength: 4)

            HUDActionPillButton(
                title: nil,
                systemImage: "xmark",
                keyHint: "Esc",
                tint: .white.opacity(0.12),
                action: onCancel
            )
            .help(localized("Отменить диктовку (Esc)", "Cancel dictation (Esc)"))
        }
        .frame(maxWidth: 410)
    }

    private func previewBlock(label: String, text: String, tint: Color, isPrimary: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(tint.opacity(0.60), in: Capsule())

            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(isPrimary ? 1.0 : 0.70))
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: 330, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct HUDActionPillButton: View {
    let title: String?
    let systemImage: String?
    let keyHint: String
    let tint: Color
    var isLoading: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 11, weight: .semibold))
                }
                if let title {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                }
                KeycapBadge(keyHint, style: .hud)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(tint.opacity(isHovered && !isDisabled ? 1.0 : 0.88), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Color.white.opacity(isHovered && !isDisabled ? 0.32 : 0.12), lineWidth: 0.75)
            }
            .opacity(isDisabled ? 0.45 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
    }
}

private struct ProgressStatusContent: View {
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).tint(.white)
            Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
        }
    }
}

private struct DoneStatusContent: View {
    let preview: String
    let aiFallbackUsed: Bool
    let uiLanguage: AppInterfaceLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: aiFallbackUsed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(aiFallbackUsed ? .orange : SmoothSayTheme.brandEmerald)
                Text(preview)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white).lineLimit(1).truncationMode(.tail)
            }
            if aiFallbackUsed {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.circle.fill").font(.system(size: 10, weight: .semibold))
                    Text(uiLanguage.localized("ИИ недоступен — вставлен исходный текст", "AI fallback — raw text"))
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.orange)
            }
        }
    }
}

private struct ErrorStatusContent: View {
    let message: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.red)
            Text(message)
                .font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                .lineLimit(2).truncationMode(.tail)
                .frame(maxWidth: 300, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
    }
}
