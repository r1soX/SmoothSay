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

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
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
            title: localized("Переместите SmoothSay в папку «Программы»", "Move SmoothSay to /Applications"),
            icon: "externaldrive.badge.exclamationmark",
            tint: .red
        ) {
            Text(
                localized(
                    "Приложение запущено из образа диска или временной папки (\(path)). " +
                    "Перенесите SmoothSay.app в /Applications и перезапустите, чтобы работали разрешения и обновления.",
                    "SmoothSay is running from a read-only disk image or App Translocation path (\(path)). " +
                    "Move SmoothSay.app to /Applications and relaunch so permissions and updates work."
                )
            )
            .font(.callout)
            .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button(localized("Показать в Finder", "Reveal in Finder")) {
                    viewModel.permissions.revealAppInFinder()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var tccRecoveryBanner: some View {
        BannerCard(
            title: localized("Обновите разрешения после обновления", "Refresh Permissions After Update"),
            icon: "arrow.triangle.2.circlepath.circle.fill",
            tint: .orange
        ) {
            Text(tccRecoveryDescription)
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                if !viewModel.permissions.accessibilityTrusted {
                    Button(localized("Открыть настройки Универсального доступа", "Open Accessibility Settings")) {
                        viewModel.permissions.openAccessibilitySettings()
                    }
                    .buttonStyle(.borderedProminent)
                }

                if !viewModel.permissions.microphoneAuthorized {
                    Button(localized("Открыть настройки Микрофона", "Open Microphone Settings")) {
                        viewModel.permissions.openMicrophoneSettings()
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button(localized("Обновить статус", "Refresh Status")) {
                    viewModel.refreshPermissionsAndSyncMonitor()
                }
            }
        }
    }

    private var readOnlyDowngradeBanner: some View {
        BannerCard(
            title: localized("Словарь и история открыты только для чтения", "Dictionary & History Opened Read-Only"),
            icon: "lock.doc.fill",
            tint: .orange
        ) {
            Text(
                localized(
                    "Локальная база создана более новой версией SmoothSay и открыта только для чтения, " +
                    "чтобы защитить данные. Добавление записей приостановлено до обновления приложения.",
                    "Your local database was created by a newer version of SmoothSay. It has been opened " +
                    "in read-only mode to prevent data loss; updates are paused until you upgrade."
                )
            )
            .font(.callout)
            .foregroundStyle(.secondary)

            if viewModel.selectedTab != .updatesAndChangelog {
                Button(localized("Открыть раздел «Обновления»", "Open Updates & Changelog")) {
                    viewModel.selectedTab = .updatesAndChangelog
                }
            }
        }
    }

    private var tccRecoveryDescription: String {
        if let previous = viewModel.previousShortVersion {
            return localized(
                "SmoothSay обновился с \(previous) до \(viewModel.currentShortVersion). " +
                "После обновления macOS может потребовать заново подтвердить разрешения.",
                "SmoothSay updated from \(previous) to \(viewModel.currentShortVersion). " +
                "After an update, macOS may require re-enabling Accessibility or Microphone permissions."
            )
        }
        return localized(
            "SmoothSay обновился до \(viewModel.currentShortVersion). " +
            "Проверьте разрешения в Системных настройках, если диктовка не срабатывает.",
            "SmoothSay updated to \(viewModel.currentShortVersion). " +
            "Check Accessibility or Microphone permissions in System Settings if macOS reset them."
        )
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
