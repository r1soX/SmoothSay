import SmoothSayCore
import SwiftUI

/// Settings and release history ("Что нового") screen for Sparkle 2 updates,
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
            Text("Updates & Changelog")
                .font(.title2.bold())
            Text(
                "Manage Sparkle 2 automatic updates, choose Stable or Beta releases, " +
                "and browse Version History (Что нового)."
            )
            .foregroundStyle(.secondary)
        }
    }

    private var updatesSettingsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Software Updates")
                        .font(.headline)
                    Text("Installed version: \(viewModel.currentShortVersion) (Build \(buildVersion))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    viewModel.sparkleUpdater.checkForUpdates()
                } label: {
                    Label("Check for Updates…", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!viewModel.sparkleUpdater.isUpdateCheckAvailable)
            }

            Divider()

            Toggle(
                "Automatically check for updates",
                isOn: Bindable(viewModel.sparkleUpdater).automaticallyChecksForUpdates
            )

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Release Channel")
                        .font(.subheadline.weight(.medium))
                    Text("Beta includes prerelease builds (`-beta`, `-rc`).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Release Channel", selection: Bindable(viewModel.sparkleUpdater).channel) {
                    Text("Stable").tag(UpdateChannel.stable)
                    Text("Beta").tag(UpdateChannel.beta)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 180)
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
                "You are currently running a prerelease build (\(viewModel.currentShortVersion)) while the " +
                "Stable channel is selected. SmoothSay will not auto-downgrade; it will return to the " +
                "Stable track automatically on the next stable release."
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
                    Text("Что нового · Version History")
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
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(viewModel.isRefreshingChangelog)
            }

            if viewModel.changelogSnapshot.releases.isEmpty {
                Text("No release notes available yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(viewModel.changelogSnapshot.releases) { release in
                        ReleaseNoteCard(
                            release: release,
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
        let snapshot = viewModel.changelogSnapshot
        HStack(spacing: 8) {
            switch snapshot.source {
            case .remoteFresh:
                Label("Online · Latest release notes", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .remoteNotModifiedCache:
                Label("Online · Cached (Not Modified)", systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            case .localCacheOffline:
                Label("Offline · Showing local cache", systemImage: "wifi.slash")
                    .foregroundStyle(.orange)
            case .bundledFallback:
                Label("Offline · Showing bundled CHANGELOG.md", systemImage: "doc.text")
                    .foregroundStyle(.orange)
            }

            if let lastUpdated = snapshot.lastUpdated {
                Text("· Updated \(lastUpdated.formatted(date: .abbreviated, time: .shortened))")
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
    let isCurrentVersion: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(release.version)
                    .font(.subheadline.bold().monospacedDigit())

                if isCurrentVersion {
                    badge("Current", tint: .green)
                }

                badge(
                    release.channel == .beta ? "Beta" : "Stable",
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
                Text("No details recorded for this entry.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(release.sections.enumerated()), id: \.offset) { _, section in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(section.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .top, spacing: 6) {
                                Text("•")
                                    .foregroundStyle(.secondary)
                                Text(item)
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

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }
}
