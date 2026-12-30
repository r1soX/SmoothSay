import SmoothSayCore
import SwiftUI

/// Management screen for the user's personal vocabulary dictionary and local dictation history.
struct DictionaryAndHistoryView: View {
    @Bindable var viewModel: AppViewModel

    @State private var termInput = ""
    @State private var replacementInput = ""
    @State private var editingEntry: DictionaryEntry?
    @State private var copiedHistoryID: UUID?
    @State private var historySearchText = ""
    @State private var confirmClearDictionary = false
    @State private var confirmClearHistory = false

    private var filteredHistoryEntries: [DictationHistoryEntry] {
        let query = historySearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return viewModel.historyEntries
        }
        return viewModel.historyEntries.filter { entry in
            entry.finalText.localizedCaseInsensitiveContains(query)
                || entry.rawText.localizedCaseInsensitiveContains(query)
                || (entry.appName?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                headerSection

                if let error = viewModel.storageError {
                    errorBanner(error)
                }

                dictionarySection
                historySection
            }
            .padding(24)
        }
        .task {
            await viewModel.refreshDictionaryAndHistory()
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(localized("Словарь и история", "Dictionary & History"))
                .font(.title2.bold())
            Text(
                localized(
                    "Добавляйте термины и голосовые сниппеты (например, «моя почта» → ваш email — " +
                    "подставляется автоматически после диктовки), а также просматривайте историю.",
                    "Add custom terms and voice snippets (e.g. \"my email\" → your address, expanded " +
                    "automatically after dictation), and browse your local history."
                )
            )
            .foregroundStyle(.secondary)
        }
    }

    private var dictionarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(localized("Личный словарь", "Personal Dictionary"))
                    .font(.headline)
                Spacer()
                if !viewModel.dictionaryEntries.isEmpty {
                    Button(localized("Очистить всё", "Clear All"), role: .destructive) {
                        confirmClearDictionary = true
                    }
                    .buttonStyle(.borderless)
                    .disabled(viewModel.isDatabaseReadOnlyDowngrade)
                    .confirmationDialog(
                        localized("Очистить весь словарь?", "Clear entire dictionary?"),
                        isPresented: $confirmClearDictionary,
                        titleVisibility: .visible
                    ) {
                        Button(localized("Удалить все записи", "Delete All Entries"), role: .destructive) {
                            Task { await viewModel.clearDictionary(); cancelEditing() }
                        }
                        Button(localized("Отмена", "Cancel"), role: .cancel) {}
                    }
                }
            }

            HStack(spacing: 8) {
                TextField(
                    localized("Термин (например, SmoothSay, Kubernetes)", "Term (e.g. SmoothSay, Kubernetes)"),
                    text: $termInput
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit { submitDictionaryEntry() }
                .disabled(viewModel.isDatabaseReadOnlyDowngrade)

                TextField(
                    localized("Точное написание (необязательно)", "Canonical spelling (optional)"),
                    text: $replacementInput
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit { submitDictionaryEntry() }
                .disabled(viewModel.isDatabaseReadOnlyDowngrade)

                Button(
                    editingEntry == nil
                        ? localized("Добавить", "Add")
                        : localized("Сохранить", "Save")
                ) {
                    submitDictionaryEntry()
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    viewModel.isDatabaseReadOnlyDowngrade
                        || termInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )

                if editingEntry != nil {
                    Button(localized("Отмена", "Cancel"), action: cancelEditing)
                }
            }

            if viewModel.dictionaryEntries.isEmpty {
                Text(
                    localized(
                        "Словарь пока пуст. Добавленные сюда слова помогают точнее распознавать редкие термины.",
                        "No dictionary entries yet. Terms added here help Whisper recognize custom names."
                    )
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.vertical, 6)
            } else {
                VStack(spacing: 8) {
                    ForEach(viewModel.dictionaryEntries) { entry in
                        dictionaryRow(entry)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func dictionaryRow(_ entry: DictionaryEntry) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.term)
                    .font(.subheadline.weight(.semibold))
                if let replacement = entry.replacement {
                    Text("→ \(replacement)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button(localized("Изменить", "Edit")) {
                editingEntry = entry
                termInput = entry.term
                replacementInput = entry.replacement ?? ""
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.isDatabaseReadOnlyDowngrade)

            Button(role: .destructive) {
                Task {
                    if editingEntry?.id == entry.id {
                        cancelEditing()
                    }
                    await viewModel.deleteDictionaryEntry(id: entry.id)
                }
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.isDatabaseReadOnlyDowngrade)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }
}

private extension DictionaryAndHistoryView {
    var historySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(localized("История последних диктовок", "Recent Dictation History"))
                    .font(.headline)
                Spacer()
                if !viewModel.historyEntries.isEmpty {
                    Button(localized("Очистить всё", "Clear All"), role: .destructive) {
                        confirmClearHistory = true
                    }
                    .buttonStyle(.borderless)
                    .disabled(viewModel.isDatabaseReadOnlyDowngrade)
                    .confirmationDialog(
                        localized("Очистить всю историю диктовок?", "Clear entire dictation history?"),
                        isPresented: $confirmClearHistory,
                        titleVisibility: .visible
                    ) {
                        Button(localized("Удалить историю", "Delete History"), role: .destructive) {
                            Task { await viewModel.clearHistory() }
                        }
                        Button(localized("Отмена", "Cancel"), role: .cancel) {}
                    }
                }
            }

            if viewModel.historyEntries.isEmpty {
                Text(
                    localized(
                        "Здесь появятся ваши последние продиктованные тексты.",
                        "Your recent dictations will appear here after you dictate text."
                    )
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.vertical, 6)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField(
                        localized("Поиск по истории и приложениям…", "Search history and apps…"),
                        text: $historySearchText
                    )
                    .textFieldStyle(.plain)
                    if !historySearchText.isEmpty {
                        Button {
                            historySearchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))

                if filteredHistoryEntries.isEmpty {
                    Text(localized("Ничего не найдено.", "No matching dictations found."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    VStack(spacing: 10) {
                        ForEach(filteredHistoryEntries) { entry in
                            HistoryEntryRow(
                                entry: entry,
                                uiLanguage: viewModel.uiLanguage,
                                isCopied: copiedHistoryID == entry.id,
                                isReadOnly: viewModel.isDatabaseReadOnlyDowngrade,
                                onCopy: {
                                    viewModel.copyHistoryText(entry.finalText)
                                    copiedHistoryID = entry.id
                                    let copiedID = entry.id
                                    Task { @MainActor in
                                        try? await Task.sleep(for: .seconds(1.5))
                                        if copiedHistoryID == copiedID {
                                            copiedHistoryID = nil
                                        }
                                    }
                                },
                                onDelete: {
                                    Task {
                                        await viewModel.deleteHistoryEntry(id: entry.id)
                                    }
                                }
                            )
                        }
                    }
                }
            }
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
            Button(localized("Скрыть", "Dismiss")) {
                viewModel.storageError = nil
            }
            .buttonStyle(.borderless)
        }
        .padding(12)
        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }

    private func submitDictionaryEntry() {
        let term = termInput
        let replacement = replacementInput
        let existing = editingEntry
        cancelEditing()

        Task {
            if let existing {
                await viewModel.updateDictionaryEntry(existing, term: term, replacement: replacement)
            } else {
                await viewModel.addDictionaryEntry(term: term, replacement: replacement)
            }
        }
    }

    private func cancelEditing() {
        editingEntry = nil
        termInput = ""
        replacementInput = ""
    }
}

private struct HistoryEntryRow: View {
    let entry: DictationHistoryEntry
    let uiLanguage: AppInterfaceLanguage
    let isCopied: Bool
    let isReadOnly: Bool
    let onCopy: () -> Void
    let onDelete: () -> Void

    private func localized(_ ru: String, _ en: String) -> String {
        uiLanguage.localized(ru, en)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerRow

            Text(entry.finalText)
                .font(.callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            if entry.usedAI && entry.rawText != entry.finalText {
                Text("\(localized("Исходный текст", "Raw")): \(entry.rawText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Text(entry.appName ?? localized("Неизвестное приложение", "Unknown App"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Text(entry.usedAI ? "AI" : localized("Текст", "Raw"))
                .font(.caption2.weight(.bold))
                .foregroundStyle(entry.usedAI ? .purple : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    (entry.usedAI ? Color.purple : Color.secondary).opacity(0.14),
                    in: Capsule()
                )

            Text(entry.createdAt.formatted(date: .abbreviated, time: .shortened))
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            Button(action: onCopy) {
                Label(
                    isCopied ? localized("Скопировано", "Copied") : localized("Копировать", "Copy"),
                    systemImage: isCopied ? "checkmark" : "doc.on.doc"
                )
                .font(.caption)
            }
            .buttonStyle(.borderless)

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .disabled(isReadOnly)
        }
    }
}
