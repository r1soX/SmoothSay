import Foundation
import SwiftUI

/// About screen displaying branding, dynamic `Bundle.main` version metadata,
/// creator attribution, GitHub repository link, MIT license, and local system info.
struct AboutView: View {
    private static let repositoryURL = URL(string: "https://github.com/r1soX/SmoothSay")!

    let uiLanguage: AppInterfaceLanguage

    private var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    private var buildVersion: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }

    private var macOSVersionText: String {
        ProcessInfo.processInfo.operatingSystemVersionString
    }

    private var physicalMemoryText: String {
        ByteCountFormatter.string(
            fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory),
            countStyle: .memory
        )
    }

    private func localized(_ ru: String, _ en: String) -> String {
        uiLanguage.localized(ru, en)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                heroCard
                projectInfoCard
                systemInfoCard
            }
            .padding(24)
        }
    }

    private var heroCard: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.accentColor, .purple],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 64, height: 64)

                Image(systemName: "waveform.badge.mic")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("SmoothSay")
                    .font(.title.bold())
                Text(
                    localized(
                        "Версия \(shortVersion) (сборка \(buildVersion))",
                        "Version \(shortVersion) (Build \(buildVersion))"
                    )
                )
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                Text(
                    localized(
                        "Быстрая офлайн-диктовка на русском и английском языках для Mac с Apple Silicon.",
                        "Fast offline voice dictation in Russian and English for Apple Silicon Macs."
                    )
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var projectInfoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(localized("Проект и автор", "Project & Author"))
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text(localized("Автор", "Creator"))
                        .foregroundStyle(.secondary)
                    Text("r1soX")
                        .fontWeight(.medium)
                }
                GridRow {
                    Text("GitHub")
                        .foregroundStyle(.secondary)
                    Link("https://github.com/r1soX/SmoothSay", destination: Self.repositoryURL)
                }
                GridRow {
                    Text(localized("Лицензия", "License"))
                        .foregroundStyle(.secondary)
                    Text("MIT License")
                }
            }
            .font(.callout)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var systemInfoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(localized("Система и распознавание речи", "System & Speech Engine"))
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text(localized("Архитектура", "Architecture"))
                        .foregroundStyle(.secondary)
                    Text("Apple Silicon (arm64)")
                }
                GridRow {
                    Text("macOS")
                        .foregroundStyle(.secondary)
                    Text(macOSVersionText)
                }
                GridRow {
                    Text(localized("Память", "Unified Memory"))
                        .foregroundStyle(.secondary)
                    Text(physicalMemoryText)
                }
                GridRow {
                    Text(localized("Распознавание речи", "Speech Engine"))
                        .foregroundStyle(.secondary)
                    Text("Whisper (100% офлайн / local)")
                }
            }
            .font(.callout)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}
