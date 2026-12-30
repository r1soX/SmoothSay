import SmoothSayCore
import SwiftUI

/// Interactive dictation statistics card shown on the Overview tab with a motivating empty state.
struct OverviewStatsCard: View {
    let historyEntries: [DictationHistoryEntry]
    let hotkeyDisplayName: String
    let uiLanguage: AppInterfaceLanguage
    var onOpenHistory: () -> Void = {}

    private func localized(_ ru: String, _ en: String) -> String {
        uiLanguage.localized(ru, en)
    }

    private var stats: DictationUsageStats {
        DictationUsageStats(entries: historyEntries)
    }

    var body: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(localized("Статистика диктовки", "Dictation Stats")) {
                    if stats.totalDictations > 0 {
                        Button(localized("Открыть историю →", "Open History →"), action: onOpenHistory)
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.medium))
                    }
                }

                if stats.totalDictations == 0 {
                    HStack(spacing: 12) {
                        Image(systemName: "waveform.and.mic")
                            .font(.title2)
                            .foregroundStyle(SmoothSayTheme.brandEmerald)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(localized("Попробуйте первую диктовку", "Try your first dictation"))
                                .font(.subheadline.weight(.semibold))
                            Text(
                                localized(
                                    "Зажмите \(hotkeyDisplayName) в любом приложении и скажите фразу — " +
                                    "здесь появятся слова и сэкономленное время.",
                                    "Hold \(hotkeyDisplayName) in any app and speak — " +
                                    "your words and time saved will appear here."
                                )
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        SmoothSayTheme.insetSurface,
                        in: RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
                    )
                } else {
                    HStack(spacing: 12) {
                        StatTile(
                            value: "\(stats.wordsToday)",
                            label: localized("Слов сегодня", "Words Today"),
                            icon: "text.bubble.fill",
                            tint: .blue,
                            action: onOpenHistory
                        )
                        StatTile(
                            value: "\(stats.totalWords)",
                            label: localized("Всего слов", "Total Words"),
                            icon: "character.textbox",
                            tint: .purple,
                            action: onOpenHistory
                        )
                        StatTile(
                            value: "\(stats.totalDictations)",
                            label: localized("Диктовок", "Dictations"),
                            icon: "waveform",
                            tint: .teal,
                            action: onOpenHistory
                        )
                        StatTile(
                            value: stats.formattedTimeSaved(in: uiLanguage),
                            label: localized("Сэкономлено", "Time Saved"),
                            icon: "clock.badge.checkmark",
                            tint: SmoothSayTheme.brandEmerald,
                            action: onOpenHistory
                        )
                    }
                }
            }
        }
    }
}

private struct StatTile: View {
    let value: String
    let label: String
    let icon: String
    let tint: Color
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: icon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                    Text(label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                Text(value)
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                SmoothSayTheme.insetSurface.opacity(isHovered ? 1.6 : 1.0),
                in: RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
                    .strokeBorder(isHovered ? tint.opacity(0.35) : .clear, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct DictationUsageStats {
    let wordsToday: Int
    let totalWords: Int
    let totalDictations: Int

    init(entries: [DictationHistoryEntry], calendar: Calendar = .current) {
        totalDictations = entries.count
        var todayCount = 0
        var overallCount = 0

        for entry in entries {
            let count = Self.wordCount(in: entry.finalText)
            overallCount += count
            if calendar.isDateInToday(entry.createdAt) {
                todayCount += count
            }
        }

        wordsToday = todayCount
        totalWords = overallCount
    }

    func formattedTimeSaved(in uiLanguage: AppInterfaceLanguage) -> String {
        let secondsSaved = Int((Double(totalWords) * 1.04).rounded())
        if secondsSaved < 60 {
            return totalWords == 0
                ? uiLanguage.localized("0 мин", "0 min")
                : uiLanguage.localized("< 1 мин", "< 1 min")
        }
        let totalMinutes = secondsSaved / 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            return uiLanguage.localized("\(hours) ч \(minutes) мин", "\(hours)h \(minutes)m")
        }
        return uiLanguage.localized("\(totalMinutes) мин", "\(totalMinutes) min")
    }

    private static func wordCount(in text: String) -> Int {
        text.split { $0.isWhitespace || $0.isNewline }.count
    }
}
