import AppKit
import SmoothSayCore
import SwiftUI
import UniformTypeIdentifiers

/// Main workspace dashboard: studio hero header, auto-collapsing readiness strip,
/// interactive stats, quick audio/video drop bar, and compact hotkey reference.
struct OverviewView: View {
    @Bindable var viewModel: AppViewModel
    @State private var isDropTargeted = false

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    private var allSystemsReady: Bool {
        viewModel.permissions.allRequiredGranted && !viewModel.downloadedModelIDs.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SmoothSayTheme.sectionSpacing) {
                heroHeader
                readinessSection
                OverviewStatsCard(
                    historyEntries: viewModel.historyEntries,
                    hotkeyDisplayName: viewModel.hotkeyDisplayName,
                    uiLanguage: viewModel.uiLanguage,
                    onOpenHistory: { viewModel.selectedTab = .dictionaryAndHistory }
                )
                quickDropStrip
                hotkeyReferenceStrip
            }
            .padding(SmoothSayTheme.pagePadding)
        }
    }

    private var heroHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(viewModel.isReadyForDictation ? SmoothSayTheme.brandEmeraldSoft : Color.orange.opacity(0.14))
                    .frame(width: 48, height: 48)
                Image(systemName: viewModel.menuBarIconName)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(viewModel.isReadyForDictation ? SmoothSayTheme.brandEmerald : .orange)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("SmoothSay")
                        .font(.title2.bold())
                    KeycapBadge(viewModel.hotkeyDisplayName)
                }
                Text(viewModel.statusText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Toggle(localized("Диктовка", "Dictation"), isOn: $viewModel.isEnabled)
                .toggleStyle(.switch)
        }
    }

    @ViewBuilder
    private var readinessSection: some View {
        if allSystemsReady {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(SmoothSayTheme.brandEmerald)
                Text(
                    localized(
                        "Всё готово к работе · \(viewModel.activeModelSummary)",
                        "All systems ready · \(viewModel.activeModelSummary)"
                    )
                )
                .font(.callout.weight(.medium))
                Spacer()
                Button(localized("Разрешения…", "Permissions…")) {
                    viewModel.openPermissionsSheet()
                }
                .buttonStyle(.borderless)
                .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                SmoothSayTheme.brandEmeraldSoft,
                in: RoundedRectangle(cornerRadius: SmoothSayTheme.outerRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: SmoothSayTheme.outerRadius, style: .continuous)
                    .strokeBorder(SmoothSayTheme.brandEmerald.opacity(0.28), lineWidth: 1)
            }
        } else {
            SurfaceCard(borderTint: Color.orange.opacity(0.30)) {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(
                        localized("Завершите настройку", "Finish Setup"),
                        subtitle: localized(
                            "Нужны права доступа и локальная модель Whisper.",
                            "Required permissions and a local Whisper model."
                        )
                    )

                    ReadinessChecklistRow(
                        title: localized("Доступ к микрофону", "Microphone Permission"),
                        subtitle: viewModel.permissions.microphoneAuthorized
                            ? localized("Разрешён для локальной записи", "Authorized for local voice capture")
                            : localized("Нужен для записи вашего голоса", "Required to record your voice"),
                        isComplete: viewModel.permissions.microphoneAuthorized,
                        actionTitle: localized("Настроить", "Fix")
                    ) { viewModel.openPermissionsSheet() }

                    ReadinessChecklistRow(
                        title: localized("Универсальный доступ", "Accessibility Permission"),
                        subtitle: viewModel.permissions.accessibilityTrusted
                            ? localized("Разрешён для хоткея и вставки", "Trusted for global hotkeys and pasting")
                            : localized("Нужен для хоткея и вставки текста", "Required for hotkeys and pasting"),
                        isComplete: viewModel.permissions.accessibilityTrusted,
                        actionTitle: localized("Настроить", "Fix")
                    ) { viewModel.openPermissionsSheet() }

                    ReadinessChecklistRow(
                        title: localized("Локальная модель Whisper", "Local Whisper Model"),
                        subtitle: viewModel.activeModelSummary,
                        isComplete: !viewModel.downloadedModelIDs.isEmpty,
                        actionTitle: localized("Скачать", "Download")
                    ) { viewModel.selectedTab = .models }
                }
            }
        }
    }

    private var quickDropStrip: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.badge.plus")
                .font(.title3)
                .foregroundStyle(isDropTargeted ? SmoothSayTheme.brandEmerald : .secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(localized("Быстрая расшифровка аудио и видео", "Quick Audio & Video Transcription"))
                    .font(.subheadline.weight(.semibold))
                Text(
                    localized(
                        "Перетащите .mp4, .mov, .m4a, .mp3, .wav или .ogg — откроется в «Файлы и встречи»",
                        "Drop .mp4, .mov, .m4a, .mp3, .wav, or .ogg — opens directly in Files & Meetings"
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            Button(localized("Выбрать файл…", "Choose File…")) {
                pickMediaFile()
            }
            .disabled(viewModel.downloadedModelIDs.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: SmoothSayTheme.outerRadius, style: .continuous)
                .fill(isDropTargeted ? SmoothSayTheme.brandEmeraldSoft : SmoothSayTheme.insetSurface)
        )
        .overlay {
            RoundedRectangle(cornerRadius: SmoothSayTheme.outerRadius, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? SmoothSayTheme.brandEmerald : Color.secondary.opacity(0.28),
                    style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])
                )
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
    }

    private var hotkeyReferenceStrip: some View {
        SurfaceCard(padding: 14) {
            HStack(spacing: 16) {
                shortcutHint(
                    key: viewModel.hotkeyDisplayName,
                    label: localized("Удерживать — диктовка", "Hold to dictate")
                )
                Divider().frame(height: 16)
                shortcutHint(
                    key: "2×",
                    label: localized("Без рук", "Hands-free")
                )
                Divider().frame(height: 16)
                shortcutHint(
                    key: "Esc",
                    label: localized("Отмена", "Cancel")
                )
                Spacer()
                Button(localized("Настроить…", "Customize…")) {
                    viewModel.selectedTab = .settings
                }
                .buttonStyle(.borderless)
                .font(.caption.weight(.medium))
            }
        }
    }

    private func shortcutHint(key: String, label: String) -> some View {
        HStack(spacing: 6) {
            KeycapBadge(key)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func pickMediaFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .movie, .mpeg4Audio, .mpeg4Movie, .quickTimeMovie, .mp3, .wav]
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            viewModel.enqueueFiles(panel.urls)
            viewModel.selectedTab = .filesAndVideo
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard !viewModel.downloadedModelIDs.isEmpty else {
            viewModel.selectedTab = .models
            return false
        }
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }

        for provider in matching {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL? = if let data = item as? Data {
                    URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    url
                } else {
                    nil
                }
                guard let resolvedURL else { return }
                Task { @MainActor in
                    viewModel.enqueueFiles([resolvedURL])
                    viewModel.selectedTab = .filesAndVideo
                }
            }
        }
        return true
    }
}

private struct ReadinessChecklistRow: View {
    let title: String
    let subtitle: String
    let isComplete: Bool
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isComplete ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.title3)
                .foregroundStyle(isComplete ? SmoothSayTheme.brandEmerald : .orange)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !isComplete {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
    }
}
