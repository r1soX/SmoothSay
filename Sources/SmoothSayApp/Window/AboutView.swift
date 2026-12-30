import AppKit
import Foundation
import SwiftUI

/// Compact About & System Info card embedded inside the Updates screen,
/// with dynamic version metadata, GitHub/MIT links, and one-click "Copy System Info".
struct AboutSectionCard: View {
    private static let repositoryURL = URL(string: "https://github.com/r1soX/SmoothSay")!

    let uiLanguage: AppInterfaceLanguage
    @State private var copiedInfo = false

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
        SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("SmoothSay \(shortVersion)")
                            .font(.headline.monospacedDigit())
                        Text(
                            localized(
                                "Сборка \(buildVersion) · Автор: r1soX · MIT License",
                                "Build \(buildVersion) · Created by r1soX · MIT License"
                            )
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button {
                        copySystemInfo()
                    } label: {
                        Label(
                            copiedInfo
                                ? localized("Скопировано", "Copied")
                                : localized("Копировать системную инфу", "Copy System Info"),
                            systemImage: copiedInfo ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .controlSize(.small)
                }

                Divider()

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow {
                        Text("GitHub")
                            .foregroundStyle(.secondary)
                        Link("https://github.com/r1soX/SmoothSay", destination: Self.repositoryURL)
                    }
                    GridRow {
                        Text("macOS")
                            .foregroundStyle(.secondary)
                        Text("\(macOSVersionText) · \(physicalMemoryText)")
                    }
                    GridRow {
                        Text(localized("Движок", "Engine"))
                            .foregroundStyle(.secondary)
                        Text(localized("whisper.cpp + Qwen (100% офлайн)", "whisper.cpp + Qwen (100% offline)"))
                    }
                }
                .font(.caption)
            }
        }
    }

    private func copySystemInfo() {
        let info = """
        SmoothSay \(shortVersion) (Build \(buildVersion))
        macOS: \(macOSVersionText)
        Memory: \(physicalMemoryText)
        Repo: https://github.com/r1soX/SmoothSay
        """
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(info, forType: .string)
        copiedInfo = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copiedInfo = false
        }
    }
}
