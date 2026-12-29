import SwiftUI

/// Step-by-step setup wizard for the two macOS permissions SmoothSay needs:
/// Microphone and Accessibility.
struct PermissionsWizardView: View {
    @Bindable var viewModel: AppViewModel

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
                Text("Permissions Wizard")
                    .font(.title2.bold())
                Text("Complete these two quick macOS steps so SmoothSay can hear your voice and insert text.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                viewModel.refreshPermissionsAndSyncMonitor()
            } label: {
                Label("Refresh Status", systemImage: "arrow.clockwise")
            }
        }
    }

    private var reassuranceCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.title2)
                .foregroundStyle(.green)

            VStack(alignment: .leading, spacing: 4) {
                Text("Only Microphone and Accessibility are required")
                    .font(.headline)
                Text(
                    "SmoothSay never asks for Full Disk Access, Screen Recording, or any System " +
                    "Integrity Protection overrides. All speech processing stays local on your Mac."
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
            stepNumber: 1,
            title: "Microphone Access",
            description: "Lets SmoothSay capture audio when you hold or double-tap your dictation hotkey.",
            isGranted: viewModel.permissions.microphoneAuthorized
        ) {
            HStack(spacing: 10) {
                if !viewModel.permissions.microphoneAuthorized {
                    Button("Request Microphone Access") {
                        Task {
                            await viewModel.resolveMicrophonePermission()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button("Open Microphone Settings") {
                    viewModel.permissions.openMicrophoneSettings()
                }
            }
        }
    }

    private var accessibilityStepCard: some View {
        PermissionStepCard(
            stepNumber: 2,
            title: "Accessibility Access",
            description:
                "Lets SmoothSay listen for your global hotkey across apps and paste transcribed text " +
                "at your cursor.",
            isGranted: viewModel.permissions.accessibilityTrusted
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    if !viewModel.permissions.accessibilityTrusted {
                        Button("Request Accessibility Access") {
                            viewModel.requestAccessibilityAccess()
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Reset Stale Entry") {
                            viewModel.permissions.resetAndRequestAccessibilityPrompt()
                            viewModel.refreshPermissionsAndSyncMonitor()
                        }
                    }

                    Button("Open Accessibility Settings") {
                        viewModel.permissions.openAccessibilitySettings()
                    }

                    Button("Reveal SmoothSay in Finder") {
                        viewModel.permissions.revealAppInFinder()
                    }
                }

                Text(
                    "Clicking \"Request Accessibility Access\" prompts macOS and opens Privacy & Security → " +
                    "Accessibility. After rebuilding or updating, if SmoothSay is already listed and ON but " +
                    "not working, click \"Reset Stale Entry\" (or remove it with − and re-add)."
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
                    "Both permissions are granted. SmoothSay is ready to listen for \(viewModel.hotkeyDisplayName).",
                    systemImage: "checkmark.circle.fill"
                )
                .font(.callout.weight(.medium))
                .foregroundStyle(.green)
            } else {
                Label(
                    "Status updates automatically as soon as you approve each permission in System Settings.",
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
    let stepNumber: Int
    let title: String
    let description: String
    let isGranted: Bool
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Step \(stepNumber)")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.14), in: Capsule())

                Text(title)
                    .font(.headline)

                Spacer()

                StatusBadge(
                    label: isGranted ? "Granted" : "Action Needed",
                    systemImage: isGranted ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                    tint: isGranted ? .green : .orange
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
