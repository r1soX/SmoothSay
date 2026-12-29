import SmoothSayCore
import SwiftUI

/// Configuration screen for AI post-processing modes, local `llama.cpp` GGUF models,
/// Ollama/OpenAI-compatible providers (with Keychain API keys), and live SecretRedactor testing.
struct AISettingsView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection

                if let error = viewModel.llmActionError {
                    errorBanner(error)
                }

                modeSection
                providerSection
                providerDetailsSection
                SecretRedactorTestCard()
            }
            .padding(24)
        }
        .task {
            viewModel.refreshHelperStatus()
            await viewModel.refreshDownloadedLLMModels()
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("AI & Privacy")
                .font(.title2.bold())
            Text(
                "Configure optional AI text polishing, choose between local or cloud LLMs, " +
                "and verify how SecretRedactor protects sensitive tokens."
            )
            .foregroundStyle(.secondary)
        }
    }

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Post-Processing Mode")
                .font(.headline)

            Picker("Mode", selection: $viewModel.aiSettings.mode) {
                Text("Ask in HUD").tag(PostProcessingMode.askInHUD)
                Text("Auto AI").tag(PostProcessingMode.autoAI)
                Text("Auto Raw").tag(PostProcessingMode.autoRaw)
            }
            .pickerStyle(.segmented)

            Text(modeDescription(for: viewModel.aiSettings.mode))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var providerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("LLM Provider")
                .font(.headline)

            Picker("Provider", selection: $viewModel.aiSettings.provider) {
                Text("Local Qwen2.5").tag(LLMProviderKind.localLlama)
                Text("Ollama").tag(LLMProviderKind.ollama)
                Text("Cloud OpenAI").tag(LLMProviderKind.openAICompatible)
                Text("Disabled").tag(LLMProviderKind.disabled)
            }
            .pickerStyle(.segmented)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var providerDetailsSection: some View {
        switch viewModel.aiSettings.provider {
        case .localLlama:
            LocalLlamaSettingsCard(viewModel: viewModel)
        case .ollama:
            OllamaSettingsCard(viewModel: viewModel)
        case .openAICompatible:
            OpenAICompatibleSettingsCard(viewModel: viewModel)
        case .disabled:
            disabledSection
        }
    }

    private var disabledSection: some View {
        HStack(spacing: 10) {
            Image(systemName: "slash.circle")
                .foregroundStyle(.secondary)
            Text("AI post-processing is disabled. SmoothSay will insert raw Whisper transcription text.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.callout)
            Spacer()
            Button("Dismiss") {
                viewModel.llmActionError = nil
            }
            .buttonStyle(.borderless)
        }
        .padding(12)
        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }

    private func modeDescription(for mode: PostProcessingMode) -> String {
        switch mode {
        case .askInHUD:
            return "Default: displays \"Как есть\" and \"✨ Улучшить ИИ\" buttons in the floating HUD after speech."
        case .autoAI:
            return "Automatically refines every transcript with the selected LLM (falls back to raw on error)."
        case .autoRaw:
            return "Skips AI post-processing and inserts raw speech recognition output immediately."
        }
    }
}
