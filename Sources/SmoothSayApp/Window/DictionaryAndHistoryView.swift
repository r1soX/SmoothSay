import SmoothSayCore
import SwiftUI

private enum HistoryDictionarySubTab: String, CaseIterable, Identifiable {
    case history
    case dictionary

    var id: String { rawValue }
}

/// Tabbed management screen for local dictation history (with native `⌘F` search) and personal dictionary.
struct DictionaryAndHistoryView: View {
    @Bindable var viewModel: AppViewModel

    @State private var selectedTab: HistoryDictionarySubTab = .history
    @State private var termInput = ""
    @State private var replacementInput = ""
    @State private var editingEntry: DictionaryEntry?
    @State private var copiedHistoryID: UUID?
    @State private var historySearchText = ""
    @State private var confirmClearDictionary = false
    @State private var confirmClearHistory = false
    @FocusState private var isTermFieldFocused: Bool

    private var filteredHistoryEntries: [DictationHistoryEntry] {
        let query = historySearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return viewModel.historyEntries }
        return viewModel.historyEntries.filter { entry in
            entry.finalText.localizedCaseInsensitiveContains(query)
                || entry.rawText.localizedCaseInsensitiveContains(query)
                || (entry.appName?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private var filteredDictionaryEntries: [DictionaryEntry] {
        let query = historySearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return viewModel.dictionaryEntries }
        return viewModel.dictionaryEntries.filter { entry in
            entry.term.localizedCaseInsensitiveContains(query)
                || (entry.replacement?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: SmoothSayTheme.sectionSpacing) {
                    if let error = viewModel.storageError {
                        errorBanner(error)
                    }
                    switch selectedTab {
                    case .history:
                        historySection
                    case .dictionary:
                        dictionarySection
                    }
                }
                .padding(SmoothSayTheme.pagePadding)
            }
        }
        .searchable(
            text: $historySearchText,
            prompt: selectedTab == .history
                ? localized("Поиск по истории и приложениям…", "Search history and apps…")
                : localized("Поиск по словарю…", "Search dictionary…")
        )
        .task {
            await viewModel.refreshDictionaryAndHistory()
        }
    }

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(localized("История и словарь", "History & Dictionary"))
                    .font(.title2.bold())
                Spacer()
                clearActionButton
            }

            Picker(localized("Раздел", "Section"), selection: $selectedTab) {
                Text(
                    localized(
                        "История (\(viewModel.historyEntries.count))",
                        "History (\(viewModel.historyEntries.count))"
                    )
                )
                .tag(HistoryDictionarySubTab.history)
                Text(
                    localized(
                        "Словарь (\(viewModel.dictionaryEntries.count))",
                        "Dictionary (\(viewModel.dictionaryEntries.count))"
                    )
                )
                .tag(HistoryDictionarySubTab.dictionary)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, SmoothSayTheme.pagePadding)
        .padding(.top, SmoothSayTheme.pagePadding)
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private var clearActionButton: some View {
        if selectedTab == .history, !viewModel.historyEntries.isEmpty {
            Button(localized("Очистить историю", "Clear History"), role: .destructive) {
                confirmClearHistory = true
            }
            .buttonStyle(.borderless)
            .font(.caption.weight(.medium))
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
        } else if selectedTab == .dictionary, !viewModel.dictionaryEntries.isEmpty {
            Button(localized("Очистить словарь", "Clear Dictionary"), role: .destructive) {
                confirmClearDictionary = true
            }
            .buttonStyle(.borderless)
            .font(.caption.weight(.medium))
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

    private var historySection: some View {
        SurfaceCard(padding: 0) {
            if viewModel.historyEntries.isEmpty {
                Text(
                    localized(
                        "Здесь появятся ваши продиктованные тексты. Поиск работает по ⌘F.",
                        "Your recent dictations will appear here. Press ⌘F to search anytime."
                    )
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(SmoothSayTheme.cardPadding)
            } else if filteredHistoryEntries.isEmpty {
                Text(localized("Ничего не найдено.", "No matching dictations found."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(SmoothSayTheme.cardPadding)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(filteredHistoryEntries.enumerated()), id: \.element.id) { index, entry in
                        HistoryEntryRow(
                            entry: entry,
                            uiLanguage: viewModel.uiLanguage,
                            isCopied: copiedHistoryID == entry.id,
                            isReadOnly: viewModel.isDatabaseReadOnlyDowngrade,
                            onCopy: { copyHistory(entry.finalText, id: entry.id) },
                            onCopyRaw: { copyHistory(entry.rawText, id: entry.id) },
                            onDelete: { Task { await viewModel.deleteHistoryEntry(id: entry.id) } }
                        )
                        if index < filteredHistoryEntries.count - 1 {
                            Divider().padding(.leading, 16)
                        }
                    }
                }
            }
        }
    }
}

private extension DictionaryAndHistoryView {
    var dictionarySection: some View {
        VStack(alignment: .leading, spacing: SmoothSayTheme.sectionSpacing) {
            SurfaceCard {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(
                        editingEntry == nil
                            ? localized("Добавить термин или голосовой сниппет", "Add Term or Voice Snippet")
                            : localized("Редактирование записи", "Editing Entry"),
                        subtitle: localized(
                            "Например: «моя почта» → name@domain.com — подставляется автоматически после диктовки.",
                            "Example: \"my email\" → name@domain.com — expanded automatically after dictation."
                        )
                    )

                    HStack(spacing: 8) {
                        TextField(
                            localized("Термин (SmoothSay, Kubernetes)", "Term (SmoothSay, Kubernetes)"),
                            text: $termInput
                        )
                        .textFieldStyle(.roundedBorder)
                        .focused($isTermFieldFocused)
                        .onSubmit { submitDictionaryEntry() }
                        .disabled(viewModel.isDatabaseReadOnlyDowngrade)

                        TextField(
                            localized("Замена (необязательно)", "Replacement (optional)"),
                            text: $replacementInput
                        )
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { submitDictionaryEntry() }
                        .disabled(viewModel.isDatabaseReadOnlyDowngrade)
                    }

                    HStack(spacing: 8) {
                        Button(editingEntry == nil ? localized("Добавить", "Add") : localized("Сохранить", "Save")) {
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
                }
            }

            SurfaceCard(padding: 0) {
                if viewModel.dictionaryEntries.isEmpty {
                    Text(
                        localized(
                            "Словарь пуст. Добавляйте редкие имена, термины и фразы-сниппеты.",
                            "No dictionary entries yet. Add custom names, jargon, or voice snippets."
                        )
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(SmoothSayTheme.cardPadding)
                } else if filteredDictionaryEntries.isEmpty {
                    Text(localized("Ничего не найдено.", "No matching terms found."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(SmoothSayTheme.cardPadding)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(filteredDictionaryEntries.enumerated()), id: \.element.id) { index, entry in
                            dictionaryRow(entry)
                            if index < filteredDictionaryEntries.count - 1 {
                                Divider().padding(.leading, 16)
                            }
                        }
                    }
                }
            }
        }
    }

    private func dictionaryRow(_ entry: DictionaryEntry) -> some View {
        let isEditing = editingEntry?.id == entry.id
        return HStack(spacing: 10) {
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
                isTermFieldFocused = true
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.isDatabaseReadOnlyDowngrade)
            .help(localized("Изменить запись", "Edit entry"))

            Button(role: .destructive) {
                Task {
                    if editingEntry?.id == entry.id { cancelEditing() }
                    await viewModel.deleteDictionaryEntry(id: entry.id)
                }
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.isDatabaseReadOnlyDowngrade)
            .help(localized("Удалить запись", "Delete entry"))
            .accessibilityLabel(localized("Удалить запись словаря", "Delete dictionary entry"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(isEditing ? SmoothSayTheme.brandEmeraldSoft : .clear)
    }

    private func copyHistory(_ text: String, id: UUID) {
        viewModel.copyHistoryText(text)
        copiedHistoryID = id
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            if copiedHistoryID == id { copiedHistoryID = nil }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            Text(message).font(.callout)
            Spacer()
            Button(localized("Скрыть", "Dismiss")) { viewModel.storageError = nil }
                .buttonStyle(.borderless)
        }
        .padding(12)
        .background(
            Color.red.opacity(0.10),
            in: RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
        )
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
