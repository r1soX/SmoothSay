import SmoothSayCore
import SwiftUI

/// Updates, release channel management, beta rollback to Stable, Version History, and About info.
struct UpdatesAndChangelogView: View {
    @Bindable var viewModel: AppViewModel
    @State private var confirmRollbackToStable = false

    private var buildVersion: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SmoothSayTheme.sectionSpacing) {
                headerSection
                updatesSettingsCard
                if viewModel.isRunningBetaBuild {
                    betaRollbackCard
                }
                changelogSection
                AboutSectionCard(uiLanguage: viewModel.uiLanguage)
            }
            .padding(SmoothSayTheme.pagePadding)
        }
        .task {
            await viewModel.refreshChangelogIfNeeded()
        }
        .confirmationDialog(
            localized("Откатиться на стабильную версию?", "Rollback to Latest Stable?"),
            isPresented: $confirmRollbackToStable,
            titleVisibility: .visible
        ) {
            Button(localized("Переключить на Stable и открыть релиз", "Switch to Stable & Open Release")) {
                viewModel.rollbackToLatestStable()
            }
            Button(localized("Отмена", "Cancel"), role: .cancel) {}
        } message: {
            Text(
                localized(
                    "Канал обновлений переключится на «Стабильный» и откроется последний стабильный релиз " +
                    "SmoothSay (.dmg) — перетащите его в /Applications с заменой. Настройки и история сохранятся.",
                    "Your update channel will switch to Stable and open the latest stable SmoothSay release (.dmg) " +
                    "— drag it into /Applications to replace the beta. Settings and history stay intact."
                )
            )
        }
    }

    private var headerSection: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(localized("Обновления", "Updates"))
                    .font(.title2.bold())
                Text(
                    localized(
                        "Установлена версия \(viewModel.currentShortVersion) (сборка \(buildVersion))",
                        "Installed version \(viewModel.currentShortVersion) (Build \(buildVersion))"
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
    }

    private var updatesSettingsCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                Toggle(
                    localized("Автоматически проверять обновления", "Automatically check for updates"),
                    isOn: Bindable(viewModel.sparkleUpdater).automaticallyChecksForUpdates
                )
                .toggleStyle(.switch)

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(localized("Канал обновлений", "Release Channel"))
                            .font(.subheadline.weight(.medium))
                        Text(
                            localized(
                                "Бета-канал получает новые функции и редизайны раньше релиза (-beta).",
                                "Beta channel receives new features and redesign previews early (-beta)."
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
        }
    }

    private var betaRollbackCard: some View {
        SurfaceCard(borderTint: Color.purple.opacity(0.35)) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "flask.fill")
                    .font(.title3)
                    .foregroundStyle(.purple)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(localized("Установлена бета-версия", "Running Beta Build"))
                            .font(.subheadline.weight(.semibold))
                        StatusPill(viewModel.currentShortVersion, tint: .purple)
                    }
                    Text(
                        localized(
                            "Если что-то пойдёт не так, можно в любой момент вернуться на последний стабильный релиз.",
                            "If anything feels off, you can roll back to the latest stable release anytime."
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    confirmRollbackToStable = true
                } label: {
                    Label(
                        localized("Откатиться на Stable…", "Rollback to Stable…"),
                        systemImage: "arrow.uturn.backward"
                    )
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var changelogSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                localized("История версий", "Version History"),
                subtitle: changelogStatusSubtitle
            ) {
                Button {
                    Task { await viewModel.refreshChangelog() }
                } label: {
                    if viewModel.isRefreshingChangelog {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(localized("Обновить", "Refresh"), systemImage: "arrow.clockwise")
                    }
                }
                .controlSize(.small)
                .disabled(viewModel.isRefreshingChangelog)
            }

            if viewModel.localizedChangelogReleases.isEmpty {
                SurfaceCard {
                    Text(localized("Записи об изменениях пока недоступны.", "No release notes available yet."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else {
                let releases = viewModel.localizedChangelogReleases
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(releases.enumerated()), id: \.element.id) { index, release in
                        ReleaseNoteCard(
                            release: release,
                            uiLanguage: viewModel.uiLanguage,
                            isCurrentVersion: isMatchingCurrentVersion(release.version),
                            initiallyExpanded: index < 2
                        )
                    }
                }
            }
        }
    }

    private var changelogStatusSubtitle: String {
        let snapshot = viewModel.activeChangelogSnapshot
        let prefix: String = switch snapshot.source {
        case .remoteFresh, .remoteNotModifiedCache:
            localized("Актуальный список изменений", "Up to date")
        case .localCacheOffline:
            localized("Офлайн · локальная копия", "Offline · saved copy")
        case .bundledFallback:
            localized("Встроенная история версий", "Bundled version history")
        }
        if let lastUpdated = snapshot.lastUpdated {
            let formatted = lastUpdated.formatted(date: .abbreviated, time: .shortened)
            return "\(prefix) · \(formatted)"
        }
        return prefix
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
    @State private var isExpanded: Bool

    init(
        release: ReleaseNote,
        uiLanguage: AppInterfaceLanguage,
        isCurrentVersion: Bool,
        initiallyExpanded: Bool
    ) {
        self.release = release
        self.uiLanguage = uiLanguage
        self.isCurrentVersion = isCurrentVersion
        _isExpanded = State(initialValue: initiallyExpanded || isCurrentVersion)
    }

    private func localized(_ ru: String, _ en: String) -> String {
        uiLanguage.localized(ru, en)
    }

    var body: some View {
        SurfaceCard(padding: 14, borderTint: isCurrentVersion ? SmoothSayTheme.brandEmerald.opacity(0.45) : nil) {
            DisclosureGroup(isExpanded: $isExpanded) {
                if release.sections.isEmpty {
                    Text(localized("Подробности не указаны.", "No details recorded."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(release.sections.enumerated()), id: \.offset) { _, section in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(localizedSectionTitle(section.title))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                                    HStack(alignment: .top, spacing: 6) {
                                        Text("•").foregroundStyle(.secondary)
                                        markdownText(item)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .font(.callout)
                                }
                            }
                        }
                    }
                    .padding(.top, 8)
                }
            } label: {
                HStack(spacing: 8) {
                    Text(release.version)
                        .font(.subheadline.bold().monospacedDigit())
                    if isCurrentVersion {
                        StatusPill(localized("Текущая", "Current"), tint: SmoothSayTheme.brandEmerald)
                    }
                    StatusPill(
                        release.channel == .beta ? localized("Бета", "Beta") : localized("Стабильная", "Stable"),
                        tint: release.channel == .beta ? .purple : .blue
                    )
                    Spacer()
                    if let date = release.date {
                        Text(date)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func localizedSectionTitle(_ rawTitle: String) -> String {
        switch rawTitle.lowercased() {
        case "added": localized("Новое", "Added")
        case "changed": localized("Улучшения", "Changed")
        case "fixed": localized("Исправления", "Fixed")
        case "security": localized("Безопасность", "Security")
        case "breaking": localized("Важные изменения", "Breaking")
        default: rawTitle
        }
    }

    private func markdownText(_ raw: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let attributed = try? AttributedString(markdown: raw, options: options) {
            return Text(attributed)
        }
        return Text(raw)
    }
}
