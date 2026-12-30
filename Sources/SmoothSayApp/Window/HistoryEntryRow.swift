import SmoothSayCore
import SwiftUI

/// Single dictation history row with hairline layout, AI/Raw badge, copy action, and expandable raw diff.
struct HistoryEntryRow: View {
    let entry: DictationHistoryEntry
    let uiLanguage: AppInterfaceLanguage
    let isCopied: Bool
    let isReadOnly: Bool
    let onCopy: () -> Void
    let onCopyRaw: () -> Void
    let onDelete: () -> Void

    @State private var showRawDiff = false

    private func localized(_ ru: String, _ en: String) -> String {
        uiLanguage.localized(ru, en)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(entry.appName ?? localized("Неизвестное приложение", "Unknown App"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                StatusPill(
                    entry.usedAI ? localized("ИИ", "AI") : localized("Текст", "Raw"),
                    tint: entry.usedAI ? SmoothSayTheme.brandEmerald : .secondary
                )

                Text(entry.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button(action: onCopy) {
                    Label(
                        isCopied ? localized("Скопировано", "Copied") : localized("Копировать", "Copy"),
                        systemImage: isCopied ? "checkmark" : "doc.on.doc"
                    )
                    .font(.caption)
                }
                .buttonStyle(.borderless)
                .help(localized("Скопировать текст", "Copy text"))

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .disabled(isReadOnly)
                .help(localized("Удалить из истории", "Delete from history"))
                .accessibilityLabel(localized("Удалить запись из истории", "Delete history entry"))
            }

            Text(entry.finalText)
                .font(.callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            if entry.usedAI && entry.rawText != entry.finalText {
                DisclosureGroup(
                    localized("Показать исходный текст", "Show raw transcript"),
                    isExpanded: $showRawDiff
                ) {
                    HStack(alignment: .top, spacing: 8) {
                        Text(entry.rawText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button(localized("Копировать исходник", "Copy Raw"), action: onCopyRaw)
                            .buttonStyle(.borderless)
                            .font(.caption2)
                    }
                    .padding(.top, 4)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
