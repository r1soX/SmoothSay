import SmoothSayCore
import SwiftUI

/// Settings and release history screen for Sparkle 2 updates,
/// release channels, and offline-capable changelog browsing.
struct UpdatesAndChangelogView: View {
    @Bindable var viewModel: AppViewModel

    private var buildVersion: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }

    private var isRunningNonDevBetaOnStable: Bool {
        viewModel.sparkleUpdater.channel == .stable
            && ChangelogParser.channel(forVersion: viewModel.currentShortVersion) == .beta
            && viewModel.currentShortVersion.caseInsensitiveCompare("0.0.0-dev") != .orderedSame
    }

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                updatesSettingsCard
                changelogSection
            }
            .padding(24)
        }
        .task {
            await viewModel.refreshChangelogIfNeeded()
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(localized("Обновления и история версий", "Updates & Changelog"))
                .font(.title2.bold())
            Text(
                localized(
                    "Настройте автоматическую проверку обновлений, выберите канал выпуска и посмотрите, что нового.",
                    "Manage automatic updates, choose Stable or Beta releases, and browse What's New."
                )
            )
            .foregroundStyle(.secondary)
        }
    }

    private var updatesSettingsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(localized("Обновления приложения", "Software Updates"))
                        .font(.headline)
                    Text(
                        localized(
                            "Установленная версия: \(viewModel.currentShortVersion) (сборка \(buildVersion))",
                            "Installed version: \(viewModel.currentShortVersion) (Build \(buildVersion))"
                        )
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    viewModel.sparkleUpdater.checkForUpdates()
                } label: {
                    Label(
                        localized("Проверить обновления…", "Check for Updates…"),
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(!viewModel.sparkleUpdater.isUpdateCheckAvailable)
            }

            Divider()

            Toggle(
                localized("Автоматически проверять обновления", "Automatically check for updates"),
                isOn: Bindable(viewModel.sparkleUpdater).automaticallyChecksForUpdates
            )

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(localized("Канал обновлений", "Release Channel"))
                        .font(.subheadline.weight(.medium))
                    Text(
                        localized(
                            "Бета-канал включает тестовые сборки (-beta, -rc).",
                            "Beta includes prerelease builds (-beta, -rc)."
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Picker(
                    localized("Канал обновлений", "Release Channel"),
                    selection: Bindable(viewModel.sparkleUpdater).channel
                ) {
                    Text(localized("Стабильный", "Stable")).tag(UpdateChannel.stable)
                    Text(localized("Бета", "Beta")).tag(UpdateChannel.beta)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 190)
            }

            if isRunningNonDevBetaOnStable {
                betaOnStableNotice
            }

            if let statusMessage = viewModel.sparkleUpdater.statusMessage {
                Label(
                    statusMessage,
                    systemImage: viewModel.sparkleUpdater.hasDeferredRelaunch
                        ? "clock.badge.checkmark"
                        : "info.circle"
                )
                .font(.caption)
                .foregroundStyle(viewModel.sparkleUpdater.hasDeferredRelaunch ? .orange : .secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var betaOnStableNotice: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.uturn.left.circle.fill")
                .foregroundStyle(.blue)
            Text(
                localized(
                    "Сейчас установлена бета-версия (\(viewModel.currentShortVersion)), а выбран стабильный " +
                    "канал. Приложение не будет откатываться назад и перейдёт на стабильную ветку со " +
                    "следующим обычным релизом.",
                    "You are currently running a prerelease build (\(viewModel.currentShortVersion)) while the " +
                    "Stable channel is selected. SmoothSay will return to Stable on the next stable release."
                )
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var changelogSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(localized("Что нового · История версий", "What's New · Version History"))
                        .font(.headline)
                    sourceStatusRow
                }

                Spacer()

                Button {
                    Task {
                        await viewModel.refreshChangelog()
                    }
                } label: {
                    if viewModel.isRefreshingChangelog {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label(localized("Обновить", "Refresh"), systemImage: "arrow.clockwise")
                    }
                }
                .disabled(viewModel.isRefreshingChangelog)
            }

            if viewModel.localizedChangelogReleases.isEmpty {
                Text(localized("Записи об изменениях пока недоступны.", "No release notes available yet."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(viewModel.localizedChangelogReleases) { release in
                        ReleaseNoteCard(
                            release: release,
                            uiLanguage: viewModel.uiLanguage,
                            isCurrentVersion: isMatchingCurrentVersion(release.version)
                        )
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var sourceStatusRow: some View {
        let snapshot = viewModel.activeChangelogSnapshot
        HStack(spacing: 8) {
            switch snapshot.source {
            case .remoteFresh:
                Label(
                    localized("Онлайн · Свежие заметки о выпуске", "Online · Latest release notes"),
                    systemImage: "checkmark.circle.fill"
                )
                .foregroundStyle(.green)
            case .remoteNotModifiedCache:
                Label(
                    localized("Онлайн · Актуальный кэш", "Online · Cached (Not Modified)"),
                    systemImage: "checkmark.circle"
                )
                .foregroundStyle(.green)
            case .localCacheOffline:
                Label(
                    localized("Офлайн · Локальный кэш", "Offline · Showing local cache"),
                    systemImage: "wifi.slash"
                )
                .foregroundStyle(.orange)
            case .bundledFallback:
                Label(
                    localized("Офлайн · Встроенный список изменений", "Offline · Showing bundled changelog"),
                    systemImage: "doc.text"
                )
                .foregroundStyle(.orange)
            }

            if let lastUpdated = snapshot.lastUpdated {
                let formattedDate = lastUpdated.formatted(date: .abbreviated, time: .shortened)
                Text("· \(localized("Обновлено", "Updated")) \(formattedDate)")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
    }

    private func isMatchingCurrentVersion(_ releaseVersion: String) -> Bool {
        let cleanRelease = normalizedVersionString(releaseVersion)
        let cleanCurrent = normalizedVersionString(viewModel.currentShortVersion)
        return !cleanRelease.isEmpty && cleanRelease == cleanCurrent
    }

    private func normalizedVersionString(_ version: String) -> String {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutLeadingV = (trimmed.hasPrefix("v") || trimmed.hasPrefix("V"))
            ? String(trimmed.dropFirst())
            : trimmed
        return withoutLeadingV.lowercased()
    }
}

private struct ReleaseNoteCard: View {
    let release: ReleaseNote
    let uiLanguage: AppInterfaceLanguage
    let isCurrentVersion: Bool

    private func localized(_ ru: String, _ en: String) -> String {
        uiLanguage.localized(ru, en)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(release.version)
                    .font(.subheadline.bold().monospacedDigit())

                if isCurrentVersion {
                    badge(localized("Текущая", "Current"), tint: .green)
                }

                badge(
                    release.channel == .beta
                        ? localized("Бета", "Beta")
                        : localized("Стабильная", "Stable"),
                    tint: release.channel == .beta ? .purple : .blue
                )

                Spacer()

                if let date = release.date {
                    Text(date)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if release.sections.isEmpty {
                Text(localized("Подробности для этой версии не указаны.", "No details recorded for this entry."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(release.sections.enumerated()), id: \.offset) { _, section in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(localizedSectionTitle(section.title))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .top, spacing: 6) {
                                Text("•")
                                    .foregroundStyle(.secondary)
                                markdownText(item)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .font(.callout)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private func localizedSectionTitle(_ rawTitle: String) -> String {
        switch rawTitle.lowercased() {
        case "added":
            return localized("Новое", "Added")
        case "changed":
            return localized("Улучшения", "Changed")
        case "fixed":
            return localized("Исправления", "Fixed")
        case "security":
            return localized("Безопасность", "Security")
        case "breaking":
            return localized("Важные изменения", "Breaking")
        default:
            return rawTitle
        }
    }

    private func markdownText(_ raw: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let attributed = try? AttributedString(markdown: raw, options: options) {
            return Text(attributed)
        }
        return Text(raw)
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }
}
