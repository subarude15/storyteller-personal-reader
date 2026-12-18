#if os(iOS) || os(macOS)
import SilveranKit
import SwiftUI

/// Book search & request sheet: searches RaveBSD first by default, with
/// inline LazyLibrarian request fallback and Manual Search.
struct BookSearchView: View {
    let book: ManualSearchBookContext
    var initialProvider: BookSearchProviderKind? = nil
    var owned: Set<BookRequestFormat> = []
    var autoSearch: Bool = true

    @Environment(\.dismiss) private var dismiss
    @State private var provider: BookSearchProviderKind
    @State private var query: String
    @State private var titleField: String
    @State private var authorField: String
    @State private var mediaMode: RaveBSDMediaMode
    @State private var searching = false
    @State private var hasRunSearch = false
    @State private var results: [RaveBSDSearchResult] = []
    @State private var meta: RaveBSDSearchMeta = RaveBSDSearchMeta()
    @State private var errorMessage: String?
    @State private var activeBaseURL: String?
    @State private var activeRoute: RaveBSDNetworkRoute?
    @State private var pendingDownload: RaveBSDSearchResult?
    @State private var downloadBusy = false
    @State private var downloadMessage: String?
    @State private var browserSession: ManualSearchBrowserSession?
    @State private var searchTask: Task<Void, Never>?
    @State private var lazyLibrarianBusy = false
    @State private var lazyLibrarianMessage: String?
    @State private var trackedRequest: RequestActivityItem?
    @State private var showingMatches = false
    @State private var resolvingMatch = false

    init(
        book: ManualSearchBookContext,
        initialProvider: BookSearchProviderKind? = nil,
        owned: Set<BookRequestFormat> = [],
        autoSearch: Bool = true,
    ) {
        self.book = book
        self.initialProvider = initialProvider
        self.owned = owned
        self.autoSearch = autoSearch
        let preferred = initialProvider
            ?? BookSearchProviderKind.preference(
                from: "" // filled in onAppear from settings
            )
        _provider = State(initialValue: preferred)
        _query = State(initialValue: book.defaultQuery)
        _titleField = State(initialValue: book.title)
        _authorField = State(initialValue: book.authorDisplay)
        if let requested = book.requestedMediaType {
            _mediaMode = State(initialValue: RaveBSDMediaMode(mediaType: requested))
        } else if owned.contains(.ebook), !owned.contains(.audiobook) {
            _mediaMode = State(initialValue: .audiobooks)
        } else {
            _mediaMode = State(initialValue: .ebooks)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Provider", selection: $provider) {
                        ForEach(BookSearchProviderKind.allCases, id: \.self) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("book-search-provider")
                } footer: {
                    Text("Searches RaveBSD first. Switch to LazyLibrarian to queue a server request, or Manual Search.")
                }

                Section {
                    Text(book.title)
                        .font(.headline)
                    if !book.authorDisplay.isEmpty {
                        Text(book.authorDisplay)
                            .foregroundStyle(.secondary)
                    }
                }

                switch provider {
                    case .raveBSD:
                        raveBSDSections
                    case .manual:
                        ManualSearchEmbeddedSection(
                            book: book,
                            query: $query,
                            onOpen: { session in browserSession = session },
                        )
                    case .lazyLibrarian:
                        lazyLibrarianSection
                }
            }
            .navigationTitle("Find & Request")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        searchTask?.cancel()
                        dismiss()
                    }
                }
            }
            .task {
                let config = await SettingsActor.shared.config
                if initialProvider == nil {
                    provider = BookSearchProviderKind.preference(from: config.bookSearchDefaultProvider)
                }
                refreshTrackedRequest()
                if autoSearch, !hasRunSearch, provider == .raveBSD, canSearch {
                    hasRunSearch = true
                    await runSearch()
                }
            }
            // Temporary provider switches must not overwrite Settings → default provider.
            .onChange(of: titleField) { _, newValue in
                query = RaveBSDSearchQueryBuilding.syncedFreeText(title: newValue, author: authorField)
            }
            .onChange(of: authorField) { _, newValue in
                query = RaveBSDSearchQueryBuilding.syncedFreeText(title: titleField, author: newValue)
            }
            .confirmationDialog(
                "Send to NAS download?",
                isPresented: Binding(
                    get: { pendingDownload != nil },
                    set: { if !$0 { pendingDownload = nil } },
                ),
                titleVisibility: .visible,
            ) {
                Button("Start download") {
                    if let pendingDownload {
                        Task { await confirmDownload(pendingDownload) }
                    }
                }
                Button("Cancel", role: .cancel) { pendingDownload = nil }
            } message: {
                if let pendingDownload {
                    Text(downloadConfirmMessage(pendingDownload))
                }
            }
            .sheet(isPresented: $showingMatches) {
                if let trackedRequest {
                    LazyLibrarianMatchReviewSheet(candidates: trackedRequest.matchCandidates ?? []) { candidate in
                        resolveLazyLibrarianMatch(trackedRequest, candidate: candidate)
                    }
                    #if os(iOS)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    #endif
                }
            }
            #if os(iOS)
            .fullScreenCover(item: $browserSession) { session in
                ManualSearchBrowserView(session: session, router: .nasLive())
            }
            #else
            .sheet(item: $browserSession) { session in
                ManualSearchBrowserView(session: session, router: .nasLive())
                    .frame(minWidth: 720, minHeight: 640)
            }
            #endif
        }
    }

    @ViewBuilder
    private var raveBSDSections: some View {
        Section {
            Picker("Format", selection: $mediaMode) {
                ForEach(RaveBSDMediaMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            TextField("Title", text: $titleField)
            TextField("Author", text: $authorField)
            TextField("Or free-text query", text: $query, axis: .vertical)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            Button {
                searchTask?.cancel()
                searchTask = Task { await runSearch() }
            } label: {
                if searching {
                    HStack {
                        ProgressView()
                        Text("Searching RaveBSD…")
                    }
                } else {
                    Label("Search RaveBSD", systemImage: "magnifyingglass")
                }
            }
            .disabled(searching || !canSearch)
            .accessibilityIdentifier("ravebsd-search")
            if let activeRoute, let activeBaseURL {
                Text("\(activeRoute.settingsStatusLabel) · \(ServiceHealthURLSanitizer.sanitize(activeBaseURL) ?? activeBaseURL)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("RaveBSD")
        }

        if let errorMessage {
            Section {
                Text(errorMessage)
                    .foregroundStyle(.red)
                Button("Try Manual Search") {
                    provider = .manual
                }
                Button("Try LazyLibrarian") {
                    provider = .lazyLibrarian
                }
            } header: {
                Text("RaveBSD unavailable")
            } footer: {
                Text("Same query is kept. Providers never switch automatically.")
            }
        }

        if let downloadMessage {
            Section {
                Text(downloadMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }

        if searching && results.isEmpty {
            Section {
                HStack {
                    ProgressView()
                    Text("Waiting for sources…")
                        .foregroundStyle(.secondary)
                }
            }
        }

        if !results.isEmpty {
            Section {
                ForEach(results) { result in
                    RaveBSDResultRow(result: result, busy: downloadBusy) {
                        pendingDownload = result
                    }
                }
            } header: {
                Text("Results (\(results.count))")
            } footer: {
                if meta.totalReported > 0 {
                    Text("Source hits reported: \(meta.totalReported)")
                }
            }
        } else if !searching, errorMessage == nil, activeBaseURL != nil {
            Section {
                Text("No RaveBSD results found.")
                    .foregroundStyle(.secondary)
            }
        }

        if !searching, (hasRunSearch || errorMessage != nil || !results.isEmpty) {
            lazyLibrarianFallbackSection
        }
    }

    @ViewBuilder
    private var lazyLibrarianFallbackSection: some View {
        Section {
            lazyLibrarianFormatRow(.ebook)
            lazyLibrarianFormatRow(.audiobook)
            Button {
                let formats = missingLazyLibrarianFormats(from: [.ebook, .audiobook])
                Task { await submitLazyLibrarian(formats: formats) }
            } label: {
                if lazyLibrarianBusy {
                    HStack {
                        ProgressView()
                        Text("Adding to LazyLibrarian…")
                    }
                } else {
                    Label("Add Both to LazyLibrarian", systemImage: "paperplane")
                }
            }
            .disabled(
                lazyLibrarianBusy
                    || canonicalWork() == nil
                    || missingLazyLibrarianFormats(from: [.ebook, .audiobook]).isEmpty
            )
            if let lazyLibrarianMessage {
                Text(lazyLibrarianMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let trackedRequest {
                LazyLibrarianMatchActionButtons(
                    item: trackedRequest,
                    isBusy: lazyLibrarianBusy || resolvingMatch,
                    resolving: resolvingMatch,
                    onReview: { showingMatches = true },
                    onUseBest: { useBestLazyLibrarianMatch(trackedRequest) },
                )
            }
        } header: {
            Text("Add to LazyLibrarian")
        } footer: {
            Text("Didn't find what you need on RaveBSD? Queue this book on LazyLibrarian to keep searching automatically.")
        }
    }

    @ViewBuilder
    private var lazyLibrarianSection: some View {
        if let trackedRequest, !trackedRequest.formatStatuses.isEmpty {
            Section("Current request") {
                ForEach(trackedRequest.formatStatuses, id: \.format) { format in
                    HStack {
                        Text(format.format.label)
                        Spacer()
                        Text(format.status.label)
                            .foregroundStyle(.secondary)
                    }
                    if let detail = format.detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                LazyLibrarianMatchActionButtons(
                    item: trackedRequest,
                    isBusy: lazyLibrarianBusy || resolvingMatch,
                    resolving: resolvingMatch,
                    onReview: { showingMatches = true },
                    onUseBest: { useBestLazyLibrarianMatch(trackedRequest) },
                )
            }
        }

        Section {
            lazyLibrarianFormatRow(.ebook)
            lazyLibrarianFormatRow(.audiobook)
            Button {
                let formats = missingLazyLibrarianFormats(from: [.ebook, .audiobook])
                Task { await submitLazyLibrarian(formats: formats) }
            } label: {
                if lazyLibrarianBusy {
                    HStack {
                        ProgressView()
                        Text("Sending request…")
                    }
                } else {
                    Label("Request Both", systemImage: "paperplane")
                }
            }
            .disabled(
                lazyLibrarianBusy
                    || canonicalWork() == nil
                    || missingLazyLibrarianFormats(from: [.ebook, .audiobook]).isEmpty
            )
            if let lazyLibrarianMessage {
                Text(lazyLibrarianMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("LazyLibrarian")
        } footer: {
            Text("LazyLibrarian queues a request on your server and searches automatically.")
        }
    }

    private func lazyLibrarianFormatRow(_ format: BookRequestFormat) -> some View {
        HStack {
            Text(format.label)
            Spacer()
            if owned.contains(format) {
                Text("In library")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if let status = trackedRequest?.status(for: format) {
                switch status.status {
                    case .availableInLibrary, .available, .alreadyAvailable, .downloaded,
                        .wanted, .searching, .snatched, .requested, .alreadyRequested:
                        Text(status.status.label)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    case .failed, .needsAttention, .unknown:
                        Button("Add") {
                            Task { await submitLazyLibrarian(formats: [format]) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(lazyLibrarianBusy || canonicalWork() == nil)
                }
            } else {
                Button("Add") {
                    Task { await submitLazyLibrarian(formats: [format]) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(lazyLibrarianBusy || canonicalWork() == nil)
            }
        }
    }

    private func missingLazyLibrarianFormats(from formats: [BookRequestFormat]) -> [BookRequestFormat] {
        formats.filter { format in
            if owned.contains(format) { return false }
            guard let status = trackedRequest?.status(for: format) else { return true }
            switch status.status {
                case .availableInLibrary, .available, .alreadyAvailable, .downloaded,
                    .wanted, .searching, .snatched, .requested, .alreadyRequested:
                    return false
                case .failed, .needsAttention, .unknown:
                    return true
            }
        }
    }

    private func refreshTrackedRequest() {
        let workID = book.openLibraryWorkID ?? canonicalWork()?.workID
        if let workID {
            trackedRequest = RequestActivityStore.shared.item(forWorkID: workID)
        }
    }

    private func submitLazyLibrarian(formats: [BookRequestFormat]) async {
        guard !formats.isEmpty, let work = canonicalWork() else { return }
        lazyLibrarianBusy = true
        defer { lazyLibrarianBusy = false }
        let submission = await BookRequests.submit(
            work: work,
            formats: formats,
            providerOverride: .lazyLibrarian,
        )
        refreshTrackedRequest()
        if let message = submission.message, !message.isEmpty {
            lazyLibrarianMessage = message
        } else if !submission.outcomes.isEmpty {
            lazyLibrarianMessage = submission.outcomes
                .map { "\($0.format.label): \($0.detail)" }
                .joined(separator: "\n")
        } else {
            lazyLibrarianMessage = "Request sent to LazyLibrarian."
        }
    }

    private func useBestLazyLibrarianMatch(_ item: RequestActivityItem) {
        guard let candidate = LazyLibrarianMatcher.bestResolvable(
            work: item.canonicalWorkForRetry(),
            candidates: item.matchCandidates ?? [],
        ) else { return }
        resolveLazyLibrarianMatch(item, candidate: candidate)
    }

    private func resolveLazyLibrarianMatch(
        _ item: RequestActivityItem,
        candidate: LazyLibrarianCandidate,
    ) {
        guard !resolvingMatch else { return }
        resolvingMatch = true
        Task {
            let result = await BookRequests.resolveLazyLibrarianMatch(item: item, candidate: candidate)
            if let message = result.message, !message.isEmpty {
                lazyLibrarianMessage = message
            } else if let first = result.outcomes.first {
                lazyLibrarianMessage = "\(first.format.label): \(first.detail)"
            }
            trackedRequest = RequestActivityStore.shared.item(id: item.id)
                ?? (book.openLibraryWorkID.flatMap { RequestActivityStore.shared.item(forWorkID: $0) })
            resolvingMatch = false
        }
    }

    private var canSearch: Bool {
        !titleField.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !authorField.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func runSearch() async {
        searching = true
        errorMessage = nil
        downloadMessage = nil
        results = []
        defer { searching = false }

        let config = await SettingsActor.shared.config
        guard config.bookSearchLANEnabled else {
            errorMessage = "RaveBSD is turned off in Settings."
            return
        }
        let apiKey = (try? await AuthenticationActor.shared.loadRaveBSDAPIKey()) ?? ""
        let selection = await RaveBSDEndpointRouting.resolveLive(
            localURL: config.bookSearchLANBaseURL,
            remoteURL: config.raveBSDRemoteURL,
        )
        guard let selection else {
            errorMessage = "RaveBSD local/remote URLs are invalid."
            return
        }
        activeBaseURL = selection.baseURL
        activeRoute = selection.route

        let searchQuery = RaveBSDSearchQueryBuilding.make(
            title: titleField,
            author: authorField,
            freeText: query,
            mode: mediaMode,
        )

        let client = RaveBSDClient()
        do {
            let response = try await client.search(
                baseURL: selection.baseURL,
                query: searchQuery,
                apiKey: apiKey,
            )
            if Task.isCancelled { return }
            results = response.results
            meta = response.meta
            if results.isEmpty {
                downloadMessage = "Search finished with no downloadable rows."
            }
        } catch let error as RaveBSDClientError {
            if case .cancelled = error { return }
            results = []
            meta = RaveBSDSearchMeta()
            errorMessage = error.message
        } catch {
            results = []
            meta = RaveBSDSearchMeta()
            errorMessage = "RaveBSD search failed."
        }
    }

    private func downloadConfirmMessage(_ result: RaveBSDSearchResult) -> String {
        var parts = [result.title]
        if !result.source.isEmpty { parts.append(result.source) }
        if let format = result.formatDisplay { parts.append(format) }
        if let mode = result.searchMode {
            parts.append(mode.label)
        }
        parts.append(result.acquisitionMethod.label)
        return parts.joined(separator: " · ")
    }

    private func confirmDownload(_ result: RaveBSDSearchResult) async {
        pendingDownload = nil
        guard result.canAttemptDownload else {
            downloadMessage = result.warning ?? "This result has no downloadable link."
            return
        }
        guard let activeBaseURL else {
            downloadMessage = "No active RaveBSD endpoint."
            return
        }
        downloadBusy = true
        defer { downloadBusy = false }
        let client = RaveBSDClient()
        var bookContext = book
        // Stamp from the search that produced the row — ignore a later format picker change.
        bookContext.requestedMediaType = result.searchMode?.mediaType ?? mediaMode.mediaType
        do {
            let candidate = try await RaveBSDAcquisition.prepareCandidate(
                result: result,
                book: bookContext,
                baseURL: activeBaseURL,
                client: client,
                preferTorrentFile: false,
            )
            let handoff = await ManualAcquisitionRouter.nasLive().submit(candidate)
            downloadMessage = handoff.message
        } catch let error as RaveBSDAcquisitionError {
            downloadMessage = error.message
        } catch let error as RaveBSDClientError {
            downloadMessage = error.message
        } catch {
            downloadMessage = "Could not start download."
        }
    }

    private func canonicalWork() -> CanonicalBookWork? {
        let title = titleField.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let authors =
            authorField
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let resolvedAuthors = authors.isEmpty ? book.authors : authors
        let workID = book.openLibraryWorkID ?? "search-\(title.lowercased())"
        return CanonicalBookWork(
            workID: workID,
            title: title,
            subtitle: nil,
            authors: resolvedAuthors,
            language: nil,
            isbn: book.isbn,
            openLibraryWorkID: book.openLibraryWorkID,
            openLibraryEditionID: nil,
            publicationYear: nil,
        )
    }
}

private struct RaveBSDResultRow: View {
    let result: RaveBSDSearchResult
    var busy: Bool
    var onDownload: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(result.title)
                .font(.subheadline.weight(.semibold))
            if !result.author.isEmpty {
                Text(result.author)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if let format = result.formatDisplay {
                    Text(format)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
                Text(result.acquisitionMethod.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if let size = result.filesizeDisplay {
                    Text(size)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                if !result.source.isEmpty {
                    Text(result.source)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !result.language.isEmpty {
                    Text(result.language)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Download") { onDownload() }
                    .disabled(busy || !result.canAttemptDownload)
                    .accessibilityIdentifier("ravebsd-download-\(result.id)")
            }
            if let warning = result.warning {
                Text(warning)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Manual Search list embedded so provider switches do not lose the shared query field.
private struct ManualSearchEmbeddedSection: View {
    let book: ManualSearchBookContext
    @Binding var query: String
    var onOpen: (ManualSearchBrowserSession) -> Void

    @State private var providers: [ManualSearchProvider] = []

    var body: some View {
        Section {
            TextField("Custom search query", text: $query, axis: .vertical)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
        } header: {
            Text("Manual Search")
        } footer: {
            Text("Opens one site at a time. Automatic request tools are not used here.")
        }

        Section("Providers") {
            if providers.isEmpty {
                Text("No search providers are enabled.")
                    .foregroundStyle(.secondary)
            }
            ForEach(providers) { provider in
                Button {
                    open(provider: provider)
                } label: {
                    Label(provider.name, systemImage: provider.symbolName)
                }
            }
        }
        .onAppear {
            providers = ManualSearchSettingsStore.shared.enabledProviders
        }
        .onReceive(NotificationCenter.default.publisher(for: .inkampManualSearchSettingsDidChange)) { _ in
            providers = ManualSearchSettingsStore.shared.enabledProviders
        }
    }

    private func open(provider: ManualSearchProvider) {
        let values = ManualSearchQueryValues.make(from: book, customQuery: query)
        switch ManualSearchQueryTemplate.url(template: provider.searchURLTemplate, values: values) {
            case .success(let url):
                onOpen(
                    ManualSearchBrowserSession(
                        url: url,
                        book: book,
                        provider: provider,
                    )
                )
            case .failure:
                break
        }
    }
}
#endif
