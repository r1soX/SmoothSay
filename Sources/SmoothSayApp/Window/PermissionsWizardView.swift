import SwiftUI

/// Step-by-step setup wizard for the two macOS permissions SmoothSay needs:
/// Microphone and Accessibility.
struct PermissionsWizardView: View {
    @Bindable var viewModel: AppViewModel

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                reassuranceCard
                microphoneStepCard
                accessibilityStepCard
                footerSection
            }
            .padding(24)
        }
        .onAppear {
            viewModel.refreshPermissionsAndSyncMonitor()
        }
    }

    private var headerSection: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text(localized("Разрешения macOS", "Permissions"))
                    .font(.title2.bold())
                Text(
                    localized(
                        "Выполните два простых шага, чтобы SmoothSay слышал голос и мог вставлять текст.",
                        "Complete these two quick macOS steps so SmoothSay can hear your voice and insert text."
                    )
                )
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                viewModel.refreshPermissionsAndSyncMonitor()
            } label: {
                Label(localized("Обновить статус", "Refresh Status"), systemImage: "arrow.clockwise")
            }
        }
    }

    private var reassuranceCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.title2)
                .foregroundStyle(.green)

            VStack(alignment: .leading, spacing: 4) {
                Text(
                    localized(
                        "Нужны только Микрофон и Универсальный доступ",
                        "Only Microphone and Accessibility are required"
                    )
                )
                .font(.headline)
                Text(
                    localized(
                        "Для голосовой диктовки не нужен доступ ко всему диску или экрану. Запись экрана " +
                        "запрашивается только по желанию для захвата системного звука созвонов. Вся обработка " +
                        "идёт локально на вашем Mac.",
                        "Dictation never needs Full Disk Access or Screen Recording (Screen Recording is only " +
                        "requested optionally if you capture Mac system audio in Meeting Recorder). All speech " +
                        "processing stays 100% local on your Mac."
                    )
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.green.opacity(0.25), lineWidth: 1)
        }
    }

    private var microphoneStepCard: some View {
        PermissionStepCard(
            stepLabel: localized("Шаг 1", "Step 1"),
            title: localized("Доступ к микрофону", "Microphone Access"),
            description: localized(
                "Позволяет записывать ваш голос, когда вы удерживаете или нажимаете клавишу диктовки.",
                "Lets SmoothSay capture audio when you hold or double-tap your dictation hotkey."
            ),
            isGranted: viewModel.permissions.microphoneAuthorized,
            statusLabel: viewModel.permissions.microphoneAuthorized
                ? localized("Разрешено", "Granted")
                : localized("Требуется доступ", "Action Needed")
        ) {
            HStack(spacing: 10) {
                if !viewModel.permissions.microphoneAuthorized {
                    Button(localized("Запросить доступ к микрофону", "Request Microphone Access")) {
                        Task {
                            await viewModel.resolveMicrophonePermission()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button(localized("Открыть настройки Микрофона", "Open Microphone Settings")) {
                    viewModel.permissions.openMicrophoneSettings()
                }
            }
        }
    }

    private var accessibilityStepCard: some View {
        PermissionStepCard(
            stepLabel: localized("Шаг 2", "Step 2"),
            title: localized("Универсальный доступ", "Accessibility Access"),
            description: localized(
                "Позволяет отслеживать клавишу диктовки в любых программах и вставлять текст в место курсора.",
                "Lets SmoothSay listen for your global hotkey across apps and paste text at your cursor."
            ),
            isGranted: viewModel.permissions.accessibilityTrusted,
            statusLabel: viewModel.permissions.accessibilityTrusted
                ? localized("Разрешено", "Granted")
                : localized("Требуется доступ", "Action Needed")
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Button(localized("Открыть настройки Универсального доступа", "Open Accessibility Settings")) {
                        viewModel.permissions.openAccessibilitySettings()
                    }
                    .buttonStyle(.borderedProminent)

                    Button(localized("Показать SmoothSay в Finder", "Reveal SmoothSay in Finder")) {
                        viewModel.permissions.revealAppInFinder()
                    }
                }

                Text(
                    localized(
                        "Включите SmoothSay в списке Универсального доступа. Если приложение уже в списке, " +
                        "но не срабатывает после обновления — удалите его кнопкой «−» и перетащите из Finder.",
                        "Enable SmoothSay in Accessibility settings. If it is already listed after an update " +
                        "but does not work, remove it with − and drag it back from Finder."
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var footerSection: some View {
        Group {
            if viewModel.permissions.allRequiredGranted {
                Label(
                    localized(
                        "Оба разрешения выданы. Нажмите или удерживайте \(viewModel.hotkeyDisplayName) для диктовки.",
                        "Both permissions are granted. SmoothSay is ready for \(viewModel.hotkeyDisplayName)."
                    ),
                    systemImage: "checkmark.circle.fill"
                )
                .font(.callout.weight(.medium))
                .foregroundStyle(.green)
            } else {
                Label(
                    localized(
                        "Статус обновится автоматически сразу после выдачи разрешений в Системных настройках.",
                        "Status updates automatically as soon as you approve each permission in System Settings."
                    ),
                    systemImage: "clock.arrow.circlepath"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 4)
    }
}

private struct PermissionStepCard<Actions: View>: View {
    let stepLabel: String
    let title: String
    let description: String
    let isGranted: Bool
    let statusLabel: String
    var isOptional = false
    @ViewBuilder let actions: () -> Actions

    private var badgeIcon: String {
        if isGranted {
            return "checkmark.circle.fill"
        }
        return isOptional ? "waveform" : "exclamationmark.circle.fill"
    }

    private var badgeTint: Color {
        if isGranted {
            return .green
        }
        return isOptional ? .secondary : .orange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(stepLabel)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.14), in: Capsule())

                Text(title)
                    .font(.headline)

                Spacer()

                StatusBadge(
                    label: statusLabel,
                    systemImage: badgeIcon,
                    tint: badgeTint
                )
            }

            Text(description)
                .font(.callout)
                .foregroundStyle(.secondary)

            actions()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }
}

struct StatusBadge: View {
    let label: String
    let systemImage: String
    let tint: Color

    var body: some View {
        Label(label, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(tint.opacity(0.12), in: Capsule())
    }
}
