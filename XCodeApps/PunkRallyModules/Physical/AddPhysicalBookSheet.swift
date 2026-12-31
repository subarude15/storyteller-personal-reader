//
//  AddPhysicalBookSheet.swift
//  ink+amp
//
//  Search Open Library & Hardcover (or enter manually) to add a physical book
//  with editable total pages, optional starting page, and initial status.
//
//  SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import SilveranAppleKit
import SilveranKit
import SwiftUI

struct AddPhysicalBookSheet: View {
    private enum EntryMode: String, CaseIterable, Identifiable {
        case search = "Search"
        case manual = "Manual"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var initialStatus: PhysicalBookStatus = .reading
    var onAdded: ((PhysicalBookRecord) -> Void)?

    @State private var mode: EntryMode = .search
    @State private var query = ""
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var results: [PhysicalBookSearchResult] = []
    @State private var searchError: String?

    @State private var selectedResult: PhysicalBookSearchResult?
    @State private var isEnriching = false

    // Confirm / Manual form fields
    @State private var titleText = ""
    @State private var authorsText = ""
    @State private var totalPagesText = ""
    @State private var currentPageText = ""
    @State private var status: PhysicalBookStatus = .reading

    private var chrome: PunkRallyTheme.Chrome {
        PunkRallyTheme.Chrome(scheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let selectedResult {
                    confirmSelectedView(selectedResult)
                } else {
                    VStack(spacing: 0) {
                        Picker("Entry mode", selection: $mode) {
                            ForEach(EntryMode.allCases) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)

                        switch mode {
                            case .search:
                                searchModeView
                            case .manual:
                                manualFormView
                        }
                    }
                    .background(chrome.bg)
                }
            }
            .navigationTitle(selectedResult != nil ? "Confirm Book" : "Add Physical Book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if selectedResult != nil {
                        Button("Back") {
                            selectedResult = nil
                        }
                    } else {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
            .onAppear {
                status = initialStatus
            }
        }
        .punkRallyMiniPlayerInset()
    }

    // MARK: - Search Mode

    private var searchModeView: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(chrome.textMuted)
                    TextField("Title, author, or ISBN", text: $query)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.search)
                        .onSubmit { runSearch() }
                    if !query.isEmpty {
                        Button {
                            query = ""
                            results = []
                            hasSearched = false
                            searchError = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(chrome.textFaint)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(chrome.surface)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(chrome.border, lineWidth: 1)
                )

                Button {
                    runSearch()
                } label: {
                    Text("Search")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(PunkRallyTheme.Accent.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
            }
            .padding(.horizontal, 16)

            if isSearching {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Searching Open Library, Apple Books & Audnexus…")
                        .font(.caption)
                        .foregroundStyle(chrome.textMuted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let searchError {
                VStack(spacing: 12) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.title2)
                        .foregroundStyle(chrome.textMuted)
                    Text(searchError)
                        .font(.subheadline)
                        .foregroundStyle(chrome.textMuted)
                        .multilineTextAlignment(.center)
                    Button("Add manually instead") {
                        prefillManualFromQuery()
                        mode = .manual
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PunkRallyTheme.Accent.primary)
                }
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: hasSearched ? "book.closed" : "text.book.closed")
                        .font(.system(size: 36))
                        .foregroundStyle(chrome.textFaint)
                    Text(hasSearched ? "No matching books found" : "Search for your physical book")
                        .font(.headline)
                        .foregroundStyle(chrome.text)
                    Text(
                        hasSearched
                            ? "Try another title/ISBN or add the book manually."
                            : "Search by title, author, or ISBN to grab the cover and page count automatically."
                    )
                    .font(.subheadline)
                    .foregroundStyle(chrome.textMuted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)

                    if hasSearched {
                        Button("Add manually") {
                            prefillManualFromQuery()
                            mode = .manual
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PunkRallyTheme.Accent.primary)
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(results) { item in
                            Button {
                                selectSearchResult(item)
                            } label: {
                                searchResultRow(item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
            }
        }
    }

    private func searchResultRow(_ item: PhysicalBookSearchResult) -> some View {
        HStack(spacing: 12) {
            PhysicalBookCoverView(coverURL: item.coverURL, width: 48, height: 72)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(chrome.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if let author = item.authorLine {
                    Text(author)
                        .font(.caption)
                        .foregroundStyle(chrome.textMuted)
                        .lineLimit(1)
                }

                if let series = item.seriesDisplay {
                    Text(series)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(PunkRallyTheme.Accent.primary)
                        .lineLimit(1)
                }

                HStack(spacing: 8) {
                    if let pages = item.totalPages {
                        Text("\(pages) pages")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(PunkRallyTheme.Accent.primary)
                    }
                    if let year = item.publishYear {
                        Text(String(year))
                            .font(.caption2)
                            .foregroundStyle(chrome.textFaint)
                    }
                    Text(item.sourceLabel)
                        .font(.caption2)
                        .foregroundStyle(chrome.textFaint)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(chrome.textFaint)
        }
        .padding(10)
        .background(chrome.surface)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                .stroke(chrome.border, lineWidth: 1)
        )
    }

    // MARK: - Confirm Search Result

    private func confirmSelectedView(_ result: PhysicalBookSearchResult) -> some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 14) {
                        PhysicalBookCoverView(coverURL: result.coverURL, width: 64, height: 96)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(result.title)
                                .font(.headline)
                            if let subtitle = result.subtitle, !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            if let author = result.authorLine {
                                Text(author)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            if let series = result.seriesDisplay {
                                Text(series)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PunkRallyTheme.Accent.primary)
                            }
                            if isEnriching {
                                HStack(spacing: 6) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("Loading full details…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    if let desc = result.bookDescription,
                        !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    {
                        Text(BookDescriptionText.attributed(from: desc))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                TextField("Title", text: $titleText)
                TextField("Author(s)", text: $authorsText)
                HStack {
                    Text("Total pages")
                    Spacer()
                    TextField("e.g. 384", text: $totalPagesText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 110)
                }
                HStack {
                    Text("Starting page")
                    Spacer()
                    TextField("0", text: $currentPageText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 110)
                }
                Picker("Shelf", selection: $status) {
                    ForEach(PhysicalBookStatus.allCases) { item in
                        Text(item.fullLabel).tag(item)
                    }
                }
            } header: {
                Text("Book details")
            } footer: {
                Text("Editions vary — adjust the total page count to match your copy so progress and pace estimates stay accurate.")
            }

            Section {
                Button {
                    saveBook(from: result)
                } label: {
                    Text("Add to Print Library")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(.white)
                }
                .listRowBackground(PunkRallyTheme.Accent.primary)
                .disabled(titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - Manual Mode

    private var manualFormView: some View {
        Form {
            Section("Book details") {
                TextField("Title (required)", text: $titleText)
                    .textInputAutocapitalization(.words)
                TextField("Author(s) (optional)", text: $authorsText)
                    .textInputAutocapitalization(.words)
                HStack {
                    Text("Total pages")
                    Spacer()
                    TextField("Optional", text: $totalPagesText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 110)
                }
                HStack {
                    Text("Current page")
                    Spacer()
                    TextField("0", text: $currentPageText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 110)
                }
                Picker("Shelf", selection: $status) {
                    ForEach(PhysicalBookStatus.allCases) { item in
                        Text(item.fullLabel).tag(item)
                    }
                }
            }

            Section {
                Button {
                    saveBook(from: nil)
                } label: {
                    Text("Add to Print Library")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(.white)
                }
                .listRowBackground(
                    titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? Color.secondary.opacity(0.4)
                        : PunkRallyTheme.Accent.primary
                )
                .disabled(titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - Actions

    private func runSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        searchError = nil
        hasSearched = true
        Task {
            do {
                let hits = try await PhysicalBookSearchService.search(query: trimmed)
                results = hits
            } catch {
                searchError = "Couldn't reach book search. Check your connection or add manually."
            }
            isSearching = false
        }
    }

    private func selectSearchResult(_ item: PhysicalBookSearchResult) {
        selectedResult = item
        titleText = item.title
        authorsText = item.authorLine ?? ""
        totalPagesText = item.totalPages.map(String.init) ?? ""
        currentPageText = ""
        isEnriching = true
        Task {
            let enriched = await PhysicalBookSearchService.enrichIfNeeded(item)
            if selectedResult?.id == item.id {
                selectedResult = enriched
                if totalPagesText.isEmpty, let pages = enriched.totalPages {
                    totalPagesText = String(pages)
                }
            }
            isEnriching = false
        }
    }

    private func prefillManualFromQuery() {
        if titleText.isEmpty {
            titleText = query.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func saveBook(from result: PhysicalBookSearchResult?) {
        let parsedAuthors = authorsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let totalPages = Int(totalPagesText.trimmingCharacters(in: .whitespacesAndNewlines))
        let currentPage = Int(currentPageText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0

        let created = PhysicalBookStore.shared.addBook(
            title: titleText,
            subtitle: result?.subtitle,
            authors: parsedAuthors,
            coverURL: result?.coverURL,
            isbn: result?.isbn,
            openLibraryKey: result?.openLibraryKey,
            hardcoverID: result?.hardcoverID,
            bookDescription: result?.bookDescription,
            seriesName: result?.seriesName,
            seriesPosition: result?.seriesPosition,
            publishYear: result?.publishYear,
            totalPages: totalPages,
            currentPage: currentPage,
            status: status
        )
        onAdded?(created)
        dismiss()
    }
}
#endif
