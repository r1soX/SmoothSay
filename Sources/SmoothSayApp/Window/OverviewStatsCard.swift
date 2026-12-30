import SmoothSayCore
import SwiftUI

/// Compact dictation statistics card shown on the Overview tab (words today, total words,
/// total dictations, and estimated time saved compared to typing).
struct OverviewStatsCard: View {
    let historyEntries: [DictationHistoryEntry]
    let uiLanguage: AppInterfaceLanguage

    private func localized(_ ru: String, _ en: String) -> String {
        uiLanguage.localized(ru, en)
    }

    private var stats: DictationUsageStats {
        DictationUsageStats(entries: historyEntries)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(localized("Статистика диктовки", "Dictation Stats"))
                .font(.headline)

            HStack(spacing: 12) {
                StatTile(
                    value: "\(stats.wordsToday)",
                    label: localized("Слов сегодня", "Words Today"),
                    icon: "text.bubble.fill",
                    tint: .blue
                )
                StatTile(
                    value: "\(stats.totalWords)",
                    label: localized("Всего слов", "Total Words"),
                    icon: "character.textbox",
                    tint: .purple
                )
                StatTile(
                    value: "\(stats.totalDictations)",
                    label: localized("Диктовок", "Dictations"),
                    icon: "waveform",
                    tint: .teal
                )
                StatTile(
                    value: stats.formattedTimeSaved(in: uiLanguage),
                    label: localized("Сэкономлено", "Time Saved"),
                    icon: "clock.badge.checkmark",
                    tint: .green
                )
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct StatTile: View {
    let value: String
    let label: String
    let icon: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text(value)
                .font(.title3.bold().monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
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
        // Average typing (~40 WPM) vs speaking (~130 WPM) saves ~1.04 seconds per word.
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
