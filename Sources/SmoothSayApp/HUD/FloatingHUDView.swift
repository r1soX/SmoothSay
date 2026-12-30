import SmoothSayCore
import SwiftUI

/// Compact dark glass HUD displaying live dictation progress, live transcript preview,
/// interactive Variant A review choices, completion preview, or error status inside ``FloatingHUDPanel``.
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

    private var cornerRadius: CGFloat {
        usesExpandedCard ? 16 : 22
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
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.black.opacity(0.80))
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        }
        .environment(\.colorScheme, .dark)
    }
}

private struct RecordingWaveformContent: View {
    let level: Float
    let livePreview: String
    let animationStyle: HUDAnimationStyle
    let showRecordingTimer: Bool
    let recordingStartedAt: Date?

    private var trimmedPreview: String {
        livePreview.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 8) {
            if !trimmedPreview.isEmpty {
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
                .foregroundStyle(.white.opacity(0.75))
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

    private var translateButtonLabel: String {
        switch TranslationMode.suggestedTarget(for: rawText) {
        case .toEnglish:
            return "🌐 EN"
        case .toRussian, .off:
            return "🌐 RU"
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
            VStack(alignment: .leading, spacing: 6) {
                if let aiText = trimmedAI, aiText != rawText {
                    previewBlock(label: localized("ИИ", "AI"), text: aiText, tint: .purple)
                    previewBlock(label: localized("Текст", "Raw"), text: rawText, tint: .secondary)
                } else {
                    Text(trimmedAI ?? rawText)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(3)
                        .truncationMode(.tail)
                        .frame(maxWidth: 360, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let reason = aiUnavailableReason, !reason.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text(reason)
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.orange)
            }

            HStack(spacing: 8) {
                Button(action: onChooseRaw) {
                    HStack(spacing: 4) {
                        Text(localized("Как есть", "As is"))
                            .font(.system(size: 12, weight: .semibold))
                        keyHint("1")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)

                Button(action: onChooseAI) {
                    HStack(spacing: 5) {
                        if isAIPreparing {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(.white)
                        }
                        Text(localized("✨ Улучшить ИИ", "✨ Improve with AI"))
                            .font(.system(size: 12, weight: .semibold))
                        keyHint("2")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Color.accentColor.opacity(isAIDisabled ? 0.35 : 0.85),
                        in: Capsule()
                    )
                    .opacity(isAIDisabled ? 0.5 : 1.0)
                }
                .buttonStyle(.plain)
                .disabled(isAIDisabled)

                Button(action: onChooseTranslate) {
                    HStack(spacing: 4) {
                        Text(translateButtonLabel)
                            .font(.system(size: 12, weight: .semibold))
                        keyHint("3")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Color.teal.opacity(isAIDisabled ? 0.25 : 0.78),
                        in: Capsule()
                    )
                    .opacity(isAIDisabled ? 0.5 : 1.0)
                }
                .buttonStyle(.plain)
                .disabled(isAIDisabled)
                .help(localized("Перевести текст (RU ↔ EN)", "Translate text (RU ↔ EN)"))

                Spacer(minLength: 4)

                Button(action: onCancel) {
                    Text("✕")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .help(localized("Отменить диктовку", "Cancel dictation"))
            }
            .frame(maxWidth: 400)
        }
    }

    private func keyHint(_ key: String) -> some View {
        Text(key)
            .font(.system(size: 10, weight: .bold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.75))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 4))
    }

    private func previewBlock(label: String, text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(tint.opacity(0.55), in: Capsule())

            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(label == "AI" ? 1.0 : 0.72))
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: 320, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ProgressStatusContent: View {
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .tint(.white)

            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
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
                    .foregroundStyle(aiFallbackUsed ? .orange : .green)

                Text(preview)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            if aiFallbackUsed {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 10, weight: .semibold))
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
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.red)

            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: 280, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
