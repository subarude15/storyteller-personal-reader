//
//  BookSearchAndLinkSheet.swift
//  SilveranAppleKit
//
//  Phone-first Search & Link sheet for Storyteller library books: search
//  Open Library, Apple Books, Audnexus, and Hardcover by title/author/ISBN,
//  preview cover & synopsis, and link selected fields onto the server book.
//
//  SPDX-License-Identifier: AGPL-3.0-only
//

#if os(iOS)
import SilveranKit
import SwiftUI

struct BookSearchAndLinkSheet: View {
    private enum FillMode: String, CaseIterable, Identifiable {
        case fillMissing
        case overwriteSelected

        var id: String { rawValue }

        var title: String {
            switch self {
                case .fillMissing: return "Fill missing + Cover"
                case .overwriteSelected: return "Overwrite selected"
            }
        }
    }

    let bookID: BookID

    @Environment(MediaViewModel.self) private var mediaViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var query = ""
    @State private var hasAutoSearched = false
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var results: [BookLookupCandidate] = []
    @State private var searchError: String?

    @State private var selectedCandidate: BookLookupCandidate?
    @State private var isEnriching = false
    @State private var isSaving = false
    @State private var saveError: String?

    @State private var fillMode: FillMode = .fillMissing
    @State private var includeCover = true
    @State private var includeTitleAndSubtitle = false
    @State private var includeCreators = false
    @State private var includeSeries = true
    @State private var includeDescription = true
    @State private var includeTags = true
    @State private var includeReleaseDate = true

    private var theme: InkAmpAppTheme {
        .resolve(for: colorScheme)
    }

    private var currentBook: BookMetadata? {
        mediaViewModel.library.bookMetaData.first { $0.id == bookID }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let selectedCandidate {
                    confirmView(selectedCandidate)
                } else {
                    searchView
                }
            }
            .background(theme.background)
            .navigationTitle(selectedCandidate != nil ? "Link Details" : "Search & Link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if selectedCandidate != nil {
                        Button("Back") {
                            self.selectedCandidate = nil
                            saveError = nil
                        }
                        .disabled(isSaving)
                    } else {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
            .task {
                guard !hasAutoSearched else { return }
                hasAutoSearched = true
                if let book = currentBook {
                    query = BookLookupService.cleanDefaultQuery(
                        title: book.title,
                        author: book.authors?.first?.name,
                    )
                }
                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    await runSearch()
                }
            }
        }
        .punkRallyMiniPlayerInset()
    }

    // MARK: - Search View

    private var searchView: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(theme.secondaryText)
                    TextField("Title, author, or ISBN", text: $query)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.search)
                        .onSubmit {
                            Task { await runSearch() }
                        }
                    if !query.isEmpty {
                        Button {
                            query = ""
                            results = []
                            hasSearched = false
                            searchError = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(theme.tertiaryText)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(theme.border, lineWidth: 1)
                )

                Button {
                    Task { await runSearch() }
                } label: {
                    Text("Search")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onAccentLabel)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(theme.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)

            if isSearching {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Searching Open Library, Apple Books & Audnexus…")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let searchError {
                ContentUnavailableView {
                    Label("Search Unavailable", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(searchError)
                } actions: {
                    Button("Retry") {
                        Task { await runSearch() }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                ContentUnavailableView {
                    Label(
                        hasSearched ? "No Matches Found" : "Search Book Details",
                        systemImage: hasSearched ? "book.closed" : "magnifyingglass",
                    )
                } description: {
                    Text(
                        hasSearched
                            ? "Try a shorter title, author last name, or ISBN."
                            : "Search by title, author, or ISBN to link cover art, synopsis, and series details."
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(results) { item in
                            Button {
                                selectCandidate(item)
                            } label: {
                                resultRow(item)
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

    private func resultRow(_ item: BookLookupCandidate) -> some View {
        HStack(spacing: 12) {
            remoteCover(item.bestCoverURL, width: 52, height: 78)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                }

                if let author = item.authorLine {
                    Text(author)
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                }

                if let series = item.seriesSummary {
                    Text(series)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(theme.accent)
                        .lineLimit(1)
                }

                HStack(spacing: 8) {
                    if let pages = item.totalPages {
                        Text("\(pages) pp.")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(theme.secondaryText)
                    }
                    if let year = item.publishYear {
                        Text(String(year))
                            .font(.caption2)
                            .foregroundStyle(theme.tertiaryText)
                    }
                    Text(item.sourceSummary)
                        .font(.caption2)
                        .foregroundStyle(theme.tertiaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(theme.tertiaryText)
        }
        .padding(10)
        .background(theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        )
    }

    // MARK: - Confirm & Link View

    private func confirmView(_ candidate: BookLookupCandidate) -> some View {
        Form {
            Section {
                HStack(alignment: .top, spacing: 14) {
                    remoteCover(candidate.bestCoverURL, width: 72, height: 108)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(candidate.title)
                            .font(.headline)
                        if let subtitle = candidate.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        if let author = candidate.authorLine {
                            Text(author)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        if let series = candidate.seriesSummary {
                            Text(series)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.accent)
                        }
                        Text(candidate.sourceSummary)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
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
                .padding(.vertical, 4)
            }

            Section {
                Picker("Update mode", selection: $fillMode) {
                    ForEach(FillMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: fillMode) { _, newMode in
                    applyDefaultToggles(for: candidate, mode: newMode)
                }
            } header: {
                Text("Mode")
            } footer: {
                Text(
                    fillMode == .fillMissing
                        ? "Updates cover art and fills only fields that are currently empty on this book."
                        : "Replaces every toggled field below with the matched book details."
                )
            }

            Section("Fields to link") {
                if candidate.bestCoverURL != nil {
                    Toggle(isOn: $includeCover) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Cover Art")
                            Text(coverTargetSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if !candidate.title.isEmpty || candidate.subtitle != nil {
                    Toggle(isOn: $includeTitleAndSubtitle) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Title & Subtitle")
                            Text(
                                [candidate.title, candidate.subtitle]
                                    .compactMap { $0 }
                                    .filter { !$0.isEmpty }
                                    .joined(separator: " — ")
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        }
                    }
                }

                if !candidate.authors.isEmpty || !candidate.narrators.isEmpty {
                    Toggle(isOn: $includeCreators) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Author(s) & Narrator(s)")
                            Text(creatorPreview(candidate))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }

                if let series = candidate.seriesSummary {
                    Toggle(isOn: $includeSeries) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Series & Book #")
                            Text(series)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let desc = candidate.description, !desc.isEmpty {
                    Toggle(isOn: $includeDescription) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Description")
                            Text(BookDescriptionText.attributed(from: desc))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(4)
                        }
                    }
                }

                if !candidate.tags.isEmpty {
                    Toggle(isOn: $includeTags) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Genres & Tags")
                            Text(candidate.tags.prefix(6).joined(separator: ", "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }

                if let date = candidate.releaseDate ?? candidate.publishYear.map(String.init) {
                    Toggle(isOn: $includeReleaseDate) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Release Date")
                            Text(date)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if let saveError {
                Section {
                    Label(saveError, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.subheadline)
                }
            }

            Section {
                Button {
                    Task { await linkToBook(candidate) }
                } label: {
                    HStack {
                        Spacer()
                        if isSaving {
                            ProgressView()
                                .tint(theme.onAccentLabel)
                            Text("Linking…")
                                .font(.headline)
                        } else {
                            Text("Link to Book")
                                .font(.headline)
                        }
                        Spacer()
                    }
                    .foregroundStyle(theme.onAccentLabel)
                }
                .listRowBackground(canSave(candidate) ? theme.accent : Color.secondary.opacity(0.4))
                .disabled(!canSave(candidate) || isSaving)
            }
        }
    }

    // MARK: - Helpers

    private var coverTargetSummary: String {
        guard let book = currentBook else { return "Downloads and uploads cover to Storyteller" }
        let wantsEbook = book.hasAvailableEbook || book.hasAvailableReadaloud || !book.hasAvailableAudiobook
        let wantsAudio = book.hasAvailableAudiobook || book.hasAvailableReadaloud
        switch (wantsEbook, wantsAudio) {
            case (true, true): return "Updates ebook and audiobook covers"
            case (true, false): return "Updates ebook cover"
            case (false, true): return "Updates audiobook cover"
            case (false, false): return "Updates cover art"
        }
    }

    private func creatorPreview(_ candidate: BookLookupCandidate) -> String {
        var parts: [String] = []
        if !candidate.authors.isEmpty {
            parts.append(candidate.authors.joined(separator: ", "))
        }
        if !candidate.narrators.isEmpty {
            parts.append("Narrated by \(candidate.narrators.joined(separator: ", "))")
        }
        return parts.joined(separator: " · ")
    }

    private func canSave(_ candidate: BookLookupCandidate) -> Bool {
        (includeCover && candidate.bestCoverURL != nil)
            || (includeTitleAndSubtitle && (!candidate.title.isEmpty || candidate.subtitle != nil))
            || (includeCreators && (!candidate.authors.isEmpty || !candidate.narrators.isEmpty))
            || (includeSeries && candidate.seriesName != nil)
            || (includeDescription && candidate.description != nil)
            || (includeTags && !candidate.tags.isEmpty)
            || (includeReleaseDate && (candidate.releaseDate != nil || candidate.publishYear != nil))
    }

    private func remoteCover(_ urlString: String?, width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(white: 0.14))
            if let urlString, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                        case .failure:
                            Image(systemName: "book.closed.fill")
                                .foregroundStyle(Color.white.opacity(0.6))
                        default:
                            ProgressView()
                                .tint(.white)
                    }
                }
            } else {
                Image(systemName: "book.closed.fill")
                    .foregroundStyle(Color.white.opacity(0.6))
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Actions

    private func runSearch() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        searchError = nil
        hasSearched = true
        do {
            results = try await BookLookupService.search(query: trimmed)
        } catch {
            results = []
            searchError = (error as? LocalizedError)?.errorDescription
                ?? "Couldn't reach book search. Check your connection and try again."
        }
        isSearching = false
    }

    private func selectCandidate(_ item: BookLookupCandidate) {
        saveError = nil
        selectedCandidate = item
        applyDefaultToggles(for: item, mode: fillMode)
        isEnriching = true
        Task {
            let enriched = await BookLookupService.enrich(item)
            if selectedCandidate?.id == item.id {
                selectedCandidate = enriched
                applyDefaultToggles(for: enriched, mode: fillMode)
            }
            isEnriching = false
        }
    }

    private func applyDefaultToggles(for candidate: BookLookupCandidate, mode: FillMode) {
        guard let book = currentBook else {
            includeCover = candidate.bestCoverURL != nil
            includeTitleAndSubtitle = false
            includeCreators = false
            includeSeries = candidate.seriesName != nil
            includeDescription = candidate.description != nil
            includeTags = !candidate.tags.isEmpty
            includeReleaseDate = candidate.releaseDate != nil || candidate.publishYear != nil
            return
        }

        switch mode {
            case .fillMissing:
                let missingSubtitle = (book.subtitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let missingAuthors = (book.authors ?? []).compactMap(\.name).allSatisfy {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                let missingNarrators = (book.narrators ?? []).compactMap(\.name).allSatisfy {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                let missingSeries = (book.series ?? []).isEmpty
                let missingDesc = (book.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let missingTags = book.tagNames.isEmpty
                let missingDate = (book.publicationDate ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

                includeCover = candidate.bestCoverURL != nil
                includeTitleAndSubtitle =
                    (book.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    || (missingSubtitle && candidate.subtitle != nil)
                includeCreators =
                    (missingAuthors && !candidate.authors.isEmpty)
                    || (missingNarrators && !candidate.narrators.isEmpty)
                includeSeries = missingSeries && candidate.seriesName != nil
                includeDescription = missingDesc && candidate.description != nil
                includeTags = missingTags && !candidate.tags.isEmpty
                includeReleaseDate =
                    missingDate && (candidate.releaseDate != nil || candidate.publishYear != nil)

            case .overwriteSelected:
                includeCover = candidate.bestCoverURL != nil
                includeTitleAndSubtitle = !candidate.title.isEmpty || candidate.subtitle != nil
                includeCreators = !candidate.authors.isEmpty || !candidate.narrators.isEmpty
                includeSeries = candidate.seriesName != nil
                includeDescription = candidate.description != nil
                includeTags = !candidate.tags.isEmpty
                includeReleaseDate = candidate.releaseDate != nil || candidate.publishYear != nil
        }
    }

    private func linkToBook(_ candidate: BookLookupCandidate) async {
        guard let book = currentBook else {
            saveError = "Book is no longer available in your library."
            return
        }

        isSaving = true
        saveError = nil
        defer { isSaving = false }

        let permission = await BookServiceActor.shared.checkBookUpdatePermission(
            sourceID: book.sourceID
        )
        switch permission {
            case .allowed:
                break
            case .denied:
                saveError = "Your account does not have permission to edit metadata on this server."
                return
            case .error(let message):
                saveError = "Couldn't reach Storyteller: \(message)"
                return
        }

        let editorVM = MetadataEditorViewModel()
        editorVM.addBooks(ids: [book.id], from: mediaViewModel.library)
        guard let bookIndex = editorVM.books.firstIndex(where: { $0.id == book.id }) else {
            saveError = "Couldn't prepare this book for editing."
            return
        }

        let metaCandidate = candidate.asBookMetadataCandidate()
        var textFields = Set<String>()
        var audioFields = Set<String>()

        if includeTitleAndSubtitle {
            if fillMode == .overwriteSelected
                || book.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                textFields.insert("title")
            }
            let hasSubtitle = !(book.subtitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if (fillMode == .overwriteSelected || !hasSubtitle), candidate.subtitle != nil {
                textFields.insert("subtitle")
            }
        }
        if includeCreators {
            let hasAuthors = (book.authors ?? []).contains {
                !($0.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            let hasNarrators = (book.narrators ?? []).contains {
                !($0.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            if (fillMode == .overwriteSelected || !hasAuthors), !candidate.authors.isEmpty {
                textFields.insert("authors")
            }
            if (fillMode == .overwriteSelected || !hasNarrators), !candidate.narrators.isEmpty {
                audioFields.insert("narrators")
            }
        }
        if includeSeries, candidate.seriesName != nil {
            if fillMode == .overwriteSelected || (book.series ?? []).isEmpty {
                textFields.insert("series")
            }
        }
        if includeDescription, candidate.description != nil {
            let hasDesc = !(book.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if fillMode == .overwriteSelected || !hasDesc {
                textFields.insert("description")
            }
        }
        if includeTags, !candidate.tags.isEmpty {
            if fillMode == .overwriteSelected || book.tagNames.isEmpty {
                textFields.insert("tags")
            }
        }
        if includeReleaseDate, metaCandidate.releaseDate != nil {
            let hasDate = !(book.publicationDate ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if fillMode == .overwriteSelected || !hasDate {
                textFields.insert("publicationDate")
            }
        }

        if !textFields.isEmpty {
            editorVM.applyImport(
                details: metaCandidate,
                source: .text,
                fields: textFields,
                for: book.id,
            )
        }
        if !audioFields.isEmpty {
            editorVM.applyImport(
                details: metaCandidate,
                source: .audiobook,
                fields: audioFields,
                for: book.id,
            )
        }

        var uploadedCover = false
        if includeCover, let fallbackURLString = candidate.bestCoverURL {
            let wantsEbook = book.hasAvailableEbook || book.hasAvailableReadaloud || !book.hasAvailableAudiobook
            let wantsAudio = book.hasAvailableAudiobook || book.hasAvailableReadaloud
            let ebookURLString = candidate.ebookCoverURL ?? fallbackURLString
            let audioURLString = candidate.audiobookCoverURL ?? fallbackURLString

            if wantsEbook, let url = URL(string: ebookURLString) {
                do {
                    let cover = try await CoverDownload.fetch(url: url, fallbackFilename: "ebook-cover.jpg")
                    editorVM.books[bookIndex].replacementEbookCover = (
                        data: cover.data, filename: cover.filename,
                    )
                    uploadedCover = true
                } catch {
                    saveError = "Couldn't download cover image: \(error.localizedDescription)"
                    return
                }
            }

            if wantsAudio, let url = URL(string: audioURLString) {
                if wantsEbook && audioURLString == ebookURLString,
                    let existing = editorVM.books[bookIndex].replacementEbookCover
                {
                    editorVM.books[bookIndex].replacementAudiobookCover = existing
                    uploadedCover = true
                } else {
                    do {
                        let cover = try await CoverDownload.fetch(url: url, fallbackFilename: "audio-cover.jpg")
                        editorVM.books[bookIndex].replacementAudiobookCover = (
                            data: cover.data, filename: cover.filename,
                        )
                        uploadedCover = true
                    } catch {
                        if !wantsEbook {
                            saveError = "Couldn't download cover image: \(error.localizedDescription)"
                            return
                        }
                    }
                }
            }
        }

        guard editorVM.books[bookIndex].hasDirtyFields else {
            saveError = "Nothing new to update — try switching to Overwrite selected."
            return
        }

        await editorVM.saveSingle(book.id, mediaViewModel: mediaViewModel)
        if let err = editorVM.saveError {
            saveError = err
            return
        }

        if uploadedCover {
            await mediaViewModel.invalidateCoverCache(for: book.id)
        }
        if let refreshed = mediaViewModel.library.bookMetaData.first(where: { $0.id == book.id }) {
            mediaViewModel.ensureCoverLoaded(for: refreshed, variant: .standard)
            mediaViewModel.ensureCoverLoaded(for: refreshed, variant: .audioSquare)
        }
        NotificationCenter.default.post(name: .punkRallyHomeQueueDidChange, object: nil)
        dismiss()
    }
}
#endif
