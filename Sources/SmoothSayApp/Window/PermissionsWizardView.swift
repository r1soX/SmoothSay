import SwiftUI

/// Modal setup wizard for macOS Microphone, Accessibility, and optional Screen Recording permissions.
struct PermissionsWizardView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: SmoothSayTheme.sectionSpacing) {
                    reassuranceBanner
                    microphoneStepCard
                    accessibilityStepCard
                    screenRecordingStepCard
                }
                .padding(SmoothSayTheme.pagePadding)
            }
            Divider()
            footerBar
        }
        .onAppear {
            viewModel.refreshPermissionsAndSyncMonitor()
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(localized("Разрешения macOS", "macOS Permissions"))
                    .font(.title3.bold())
                Text(
                    localized(
                        "Два обязательных шага для диктовки и один опциональный для записи созвонов.",
                        "Two required steps for dictation and one optional step for system audio meetings."
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                viewModel.refreshPermissionsAndSyncMonitor()
            } label: {
                Label(localized("Обновить", "Refresh"), systemImage: "arrow.clockwise")
            }
            .controlSize(.small)
        }
        .padding(.horizontal, SmoothSayTheme.pagePadding)
        .padding(.vertical, 14)
    }

    private var reassuranceBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .font(.title3)
                .foregroundStyle(SmoothSayTheme.brandEmerald)

            Text(
                localized(
                    "Вся обработка речи идёт 100% локально на вашем Mac. Доступ ко всему диску не требуется.",
                    "All speech processing stays 100% local on your Mac. Full Disk Access is never needed."
                )
            )
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            SmoothSayTheme.brandEmeraldSoft,
            in: RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
        )
    }

    private var microphoneStepCard: some View {
        PermissionStepCard(
            stepLabel: localized("Шаг 1", "Step 1"),
            title: localized("Доступ к микрофону", "Microphone Access"),
            description: localized(
                "Позволяет записывать ваш голос при удержании или нажатии клавиши диктовки.",
                "Lets SmoothSay capture audio when you hold or double-tap your dictation hotkey."
            ),
            isGranted: viewModel.permissions.microphoneAuthorized,
            statusLabel: viewModel.permissions.microphoneAuthorized
                ? localized("Разрешено", "Granted")
                : localized("Требуется", "Required")
        ) {
            HStack(spacing: 10) {
                if !viewModel.permissions.microphoneAuthorized {
                    Button(localized("Запросить доступ", "Request Access")) {
                        Task { await viewModel.resolveMicrophonePermission() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button(localized("Настройки Микрофона", "Microphone Settings")) {
                    dismiss()
                    viewModel.permissions.openMicrophoneSettings()
                }
            }
        }
    }

    private var accessibilityStepCard: some View {
        let granted = viewModel.permissions.accessibilityTrusted
        return PermissionStepCard(
            stepLabel: localized("Шаг 2", "Step 2"),
            title: localized("Универсальный доступ", "Accessibility Access"),
            description: localized(
                "Нужен для отслеживания клавиши диктовки в любых программах и вставки текста.",
                "Required to listen for your global hotkey across apps and insert text at your cursor."
            ),
            isGranted: granted,
            statusLabel: granted
                ? localized("Разрешено", "Granted")
                : localized("Требуется", "Required")
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    if granted {
                        Button(localized("Настройки Универсального доступа", "Accessibility Settings")) {
                            dismiss()
                            viewModel.permissions.openAccessibilitySettings()
                        }
                    } else {
                        Button(localized("Открыть Универсальный доступ", "Open Accessibility Settings")) {
                            dismiss()
                            viewModel.permissions.openAccessibilitySettings()
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    Button(localized("Показать в Finder", "Reveal in Finder")) {
                        viewModel.permissions.revealAppInFinder()
                    }
                }
                Text(
                    localized(
                        "Если SmoothSay уже в списке после обновления, но не срабатывает — удалите его " +
                        "кнопкой «−» и перетащите из Finder.",
                        "If SmoothSay is already listed after an update but doesn't trigger, remove it " +
                        "with − and drag it back from Finder."
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var screenRecordingStepCard: some View {
        let granted = viewModel.permissions.screenRecordingAuthorized
        return PermissionStepCard(
            stepLabel: localized("Опционально", "Optional"),
            title: localized("Запись экрана и системного звука", "Screen & System Audio Recording"),
            description: localized(
                "Нужно только для захвата голосов собеседников в Zoom, Meet или Telegram в «Записи созвонов».",
                "Only needed if you want Meeting Recorder to capture system audio from Zoom, Meet, or YouTube."
            ),
            isGranted: granted,
            statusLabel: granted
                ? localized("Разрешено", "Granted")
                : localized("Не настроено", "Not Configured"),
            isOptional: true
        ) {
            Button(localized("Открыть Запись экрана", "Open Screen Recording Settings")) {
                dismiss()
                viewModel.permissions.openScreenRecordingSettings()
            }
        }
    }

    private var footerBar: some View {
        HStack {
            if viewModel.permissions.allRequiredGranted {
                Label(
                    localized(
                        "Готово! Удерживайте \(viewModel.hotkeyDisplayName) для диктовки.",
                        "All set! Hold \(viewModel.hotkeyDisplayName) to dictate."
                    ),
                    systemImage: "checkmark.circle.fill"
                )
                .font(.callout.weight(.medium))
                .foregroundStyle(SmoothSayTheme.brandEmerald)
            } else {
                Label(
                    localized(
                        "Статус обновляется автоматически после выдачи прав.",
                        "Status updates automatically once approved in System Settings."
                    ),
                    systemImage: "clock.arrow.circlepath"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button(localized("Готово", "Done")) {
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, SmoothSayTheme.pagePadding)
        .padding(.vertical, 12)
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

    private var pillTint: Color {
        if isGranted { return SmoothSayTheme.brandEmerald }
        return isOptional ? .secondary : .orange
    }

    private var pillIcon: String {
        if isGranted { return "checkmark.circle.fill" }
        return isOptional ? "waveform" : "exclamationmark.circle.fill"
    }

    var body: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    StatusPill(stepLabel, tint: .secondary)
                    Text(title)
                        .font(.headline)
                    Spacer()
                    StatusPill(statusLabel, tint: pillTint, systemImage: pillIcon)
                }

                Text(description)
                    .font(.callout)
                    .foregroundStyle(.secondary)

                actions()
            }
        }
    }
}
