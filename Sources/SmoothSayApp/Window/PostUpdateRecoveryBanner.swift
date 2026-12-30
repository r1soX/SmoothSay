import SmoothSayCore
import SwiftUI

/// Displays actionable top-level recovery banners for App Translocation / read-only `.dmg`
/// launches, post-update ad-hoc TCC permission resets, and read-only SQLite downgrade guards.
struct PostUpdateRecoveryBanner: View {
    @Bindable var viewModel: AppViewModel

    private var shouldShowTCCBanner: Bool {
        viewModel.didUpdateVersion && !viewModel.permissions.allRequiredGranted
    }

    private var isTranslocatedOrReadOnly: Bool {
        if case .translocatedOrReadOnly = viewModel.bundleInstallState {
            return true
        }
        return false
    }

    var body: some View {
        if isTranslocatedOrReadOnly || shouldShowTCCBanner || viewModel.isDatabaseReadOnlyDowngrade {
            VStack(spacing: 10) {
                if case let .translocatedOrReadOnly(path) = viewModel.bundleInstallState {
                    translocationBanner(path: path)
                }

                if shouldShowTCCBanner {
                    tccRecoveryBanner
                }

                if viewModel.isDatabaseReadOnlyDowngrade {
                    readOnlyDowngradeBanner
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
        }
    }

    private func translocationBanner(path: String) -> some View {
        BannerCard(
            title: "Move SmoothSay to /Applications",
            icon: "externaldrive.badge.exclamationmark",
            tint: .red
        ) {
            Text(
                "SmoothSay is running from a read-only disk image or App Translocation path (\(path)). " +
                "Move SmoothSay.app to /Applications and relaunch so permissions and Sparkle updates work."
            )
            .font(.callout)
            .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button("Reveal in Finder") {
                    viewModel.permissions.revealAppInFinder()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var tccRecoveryBanner: some View {
        BannerCard(
            title: "Refresh Permissions After Update",
            icon: "arrow.triangle.2.circlepath.circle.fill",
            tint: .orange
        ) {
            Text(tccRecoveryDescription)
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                if !viewModel.permissions.accessibilityTrusted {
                    Button("Reset Stale Entry") {
                        viewModel.permissions.resetAndRequestAccessibilityPrompt()
                        viewModel.refreshPermissionsAndSyncMonitor()
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Request Accessibility") {
                        viewModel.requestAccessibilityAccess()
                    }
                }

                if !viewModel.permissions.microphoneAuthorized {
                    Button("Request Microphone") {
                        Task {
                            await viewModel.resolveMicrophonePermission()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button("Refresh") {
                    viewModel.refreshPermissionsAndSyncMonitor()
                }
            }
        }
    }

    private var readOnlyDowngradeBanner: some View {
        BannerCard(
            title: "Dictionary & History Opened Read-Only",
            icon: "lock.doc.fill",
            tint: .orange
        ) {
            Text(
                "Your local database was created by a newer version of SmoothSay. " +
                "It has been opened in read-only mode to prevent data loss; updates to dictionary " +
                "and history are paused until you upgrade."
            )
            .font(.callout)
            .foregroundStyle(.secondary)

            if viewModel.selectedTab != .updatesAndChangelog {
                Button("Open Updates & Changelog") {
                    viewModel.selectedTab = .updatesAndChangelog
                }
            }
        }
    }

    private var tccRecoveryDescription: String {
        if let previous = viewModel.previousShortVersion {
            return "SmoothSay updated from \(previous) to \(viewModel.currentShortVersion). " +
                "Because macOS ad-hoc code signing rotates signatures across builds, " +
                "Accessibility or Microphone permissions may need a quick refresh."
        }
        return "SmoothSay updated to \(viewModel.currentShortVersion). " +
            "Refresh Accessibility or Microphone permissions below if macOS invalidated the prior entry."
    }
}

private struct BannerCard<Content: View>: View {
    let title: String
    let icon: String
    let tint: Color
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline)
                content()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(tint.opacity(0.28), lineWidth: 1)
        }
    }
}
