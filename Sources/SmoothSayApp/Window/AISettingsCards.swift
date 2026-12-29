import SmoothSayCore
import SwiftUI

struct LocalLlamaSettingsCard: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Local llama.cpp Helper & Models")
                    .font(.headline)
                Spacer()
                Button {
                    viewModel.refreshHelperStatus()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }

            helperStatusRow

            VStack(spacing: 10) {
                ForEach(LLMModelDescriptor.catalog) { model in
                    LLMModelRow(model: model, viewModel: viewModel)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var helperStatusRow: some View {
        HStack(spacing: 10) {
            let isAvailable = viewModel.helperExecutablePath != nil
            Image(systemName: isAvailable ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(isAvailable ? .green : .orange)

            VStack(alignment: .leading, spacing: 2) {
                Text(isAvailable ? "Helper Ready" : "Helper Not Found")
                    .font(.subheadline.weight(.semibold))
                Text(
                    viewModel.helperExecutablePath ??
                    "Expected Contents/Helpers/smoothsay-llm or /opt/homebrew/bin/llama-server " +
                    "(brew install llama.cpp)."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct OllamaSettingsCard: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ollama (Localhost)")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Base URL")
                        .foregroundStyle(.secondary)
                    TextField(AppSettingsStore.Defaults.ollamaBaseURL, text: $viewModel.aiSettings.ollamaBaseURL)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Model Name")
                        .foregroundStyle(.secondary)
                    TextField(
                        AppSettingsStore.Defaults.ollamaModelName,
                        text: $viewModel.aiSettings.ollamaModelName
                    )
                    .textFieldStyle(.roundedBorder)
                }
            }

            Text("Localhost endpoints run on your machine without sending text to external servers.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct OpenAICompatibleSettingsCard: View {
    @Bindable var viewModel: AppViewModel
    @State private var apiKeyDraft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("OpenAI-Compatible Cloud Provider")
                    .font(.headline)
                Spacer()
                StatusBadge(
                    label: viewModel.hasStoredOpenAIAPIKey ? "Key in Keychain" : "No API Key",
                    systemImage: viewModel.hasStoredOpenAIAPIKey ? "key.fill" : "key",
                    tint: viewModel.hasStoredOpenAIAPIKey ? .green : .orange
                )
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Base URL")
                        .foregroundStyle(.secondary)
                    TextField(AppSettingsStore.Defaults.openAIBaseURL, text: $viewModel.aiSettings.openAIBaseURL)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Model Name")
                        .foregroundStyle(.secondary)
                    TextField(
                        AppSettingsStore.Defaults.openAIModelName,
                        text: $viewModel.aiSettings.openAIModelName
                    )
                    .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("API Key")
                        .foregroundStyle(.secondary)
                    apiKeyControls
                }
            }

            Text(
                "API keys are stored strictly in macOS Keychain (never in UserDefaults). " +
                "SecretRedactor masks detected secrets before every non-localhost request and restores them locally."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var apiKeyControls: some View {
        HStack(spacing: 8) {
            SecureField(
                viewModel.hasStoredOpenAIAPIKey
                    ? "Stored in macOS Keychain (enter new to replace)"
                    : "sk-...",
                text: $apiKeyDraft
            )
            .textFieldStyle(.roundedBorder)

            Button("Save") {
                viewModel.saveOpenAIAPIKey(apiKeyDraft)
                apiKeyDraft = ""
            }
            .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if viewModel.hasStoredOpenAIAPIKey {
                Button("Clear", role: .destructive) {
                    viewModel.clearOpenAIAPIKey()
                    apiKeyDraft = ""
                }
            }
        }
    }
}

struct SecretRedactorTestCard: View {
    @State private var sampleInput =
        "Deploy using sk-proj-abc123456789012345 and password=mysecret123; обычный токен авторизации."

    var body: some View {
        let result = SecretRedactor.redact(sampleInput)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Secret Redactor Test")
                    .font(.headline)
                Spacer()
                StatusBadge(
                    label: "\(result.vault.count) redacted",
                    systemImage: "lock.shield",
                    tint: result.vault.isEmpty ? .secondary : .green
                )
            }

            TextField(
                "Paste sample text with API keys, passwords, JWTs, or prose…",
                text: $sampleInput,
                axis: .vertical
            )
            .textFieldStyle(.roundedBorder)
            .lineLimit(2...4)

            VStack(alignment: .leading, spacing: 4) {
                Text("Sanitized Output (sent to cloud LLMs)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(result.sanitizedText.isEmpty ? "—" : result.sanitizedText)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct LLMModelRow: View {
    let model: LLMModelDescriptor
    @Bindable var viewModel: AppViewModel

    private var isDownloaded: Bool {
        viewModel.isLLMModelDownloaded(model)
    }

    private var isActive: Bool {
        isDownloaded && viewModel.activeLLMModelDescriptor?.id == model.id
    }

    private var progress: Double? {
        viewModel.llmDownloadProgress(for: model)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(model.displayName)
                            .font(.subheadline.weight(.semibold))
                        if model.isRecommended {
                            badge("Recommended", tint: .blue)
                        }
                        if isActive {
                            badge("Active", tint: .green)
                        } else if isDownloaded {
                            badge("Downloaded", tint: .secondary)
                        }
                    }
                    Text("\(model.filename) · ~\(model.approximateSizeMB) MB")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                rowControls
            }

            if let progress {
                HStack(spacing: 8) {
                    ProgressView(value: progress, total: 1.0)
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var rowControls: some View {
        if progress != nil {
            Button("Cancel", role: .cancel) {
                viewModel.cancelLLMDownload(for: model)
            }
        } else if isDownloaded {
            HStack(spacing: 8) {
                if !isActive {
                    Button("Use Model") {
                        viewModel.selectLLMModel(model)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Label("Selected", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                }

                Button(role: .destructive) {
                    Task {
                        await viewModel.deleteLLMModel(model)
                    }
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        } else {
            Button {
                viewModel.downloadLLMModel(model)
            } label: {
                Label("Download", systemImage: "arrow.down.circle")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }
}
