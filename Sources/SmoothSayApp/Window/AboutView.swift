import Foundation
import SwiftUI

/// About / О программе screen displaying branding, dynamic `Bundle.main` version metadata,
/// creator attribution, GitHub repository link, MIT license, and local engine/system info.
struct AboutView: View {
    private static let repositoryURL = URL(string: "https://github.com/r1soX/SmoothSay")!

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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                heroCard
                projectInfoCard
                systemAndEnginesCard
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
                Text("Version \(shortVersion) (Build \(buildVersion))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(
                    "Native Apple Silicon voice dictation with offline whisper.cpp speech recognition, " +
                    "optional local llama.cpp or cloud AI polishing, and deterministic secret redaction."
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
            Text("Project & Author")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text("Creator")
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
                    Text("License")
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

    private var systemAndEnginesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("System & Local Engines")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text("Architecture")
                        .foregroundStyle(.secondary)
                    Text("Apple Silicon (arm64)")
                }
                GridRow {
                    Text("macOS")
                        .foregroundStyle(.secondary)
                    Text(macOSVersionText)
                }
                GridRow {
                    Text("Unified Memory")
                        .foregroundStyle(.secondary)
                    Text(physicalMemoryText)
                }
                GridRow {
                    Text("Speech Engine")
                        .foregroundStyle(.secondary)
                    Text("whisper.cpp (Metal + Accelerate)")
                }
                GridRow {
                    Text("AI Engine")
                        .foregroundStyle(.secondary)
                    Text("llama.cpp (Isolated GGUF Helper) + OpenAI-Compatible")
                }
            }
            .font(.callout)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}
