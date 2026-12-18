#if os(iOS)
import SilveranKit
import SwiftUI

/// Discover surface: curated book suggestions, genre/author browse rails,
/// saved wishlist, and fast Open Library + direct RaveBSD book search.
struct IdeasRootView: View {
    let searchText: String

    private enum DiscoverTab: String, CaseIterable, Identifiable {
        case forYou = "For You"
        case browse = "Browse"
        case saved = "Saved"
        var id: String { rawValue }
    }

    private struct DirectSearchTarget: Identifiable {
        let id = UUID()
        let book: ManualSearchBookContext
    }

    @Environment(MediaViewModel.self) private var mediaViewModel
    @State private var suggestions: [ReadingIdea] = []
    @State private var saved: [ReadingIdea] = []
    @State private var dismissed: Set<String> = []
    @State private var loaded = false
    @State private var mode: DiscoverTab = .forYou
    @State private var rails: [BrowseRail] = []
    @State private var browseLoaded = false
    @State private var searchResults: [ReadingIdea] = []
    @State private var searchOwnedIDs: Set<String> = []
    @State private var searchLoading = false
    @State private var searchTask: Task<Void, Never>?
    @State private var directSearchTarget: DirectSearchTarget?
    @State private var loadedSearchFailed = false

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool {
        !trimmedQuery.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isSearching {
                pillBar
            }

            if isSearching {
                searchContent
            } else {
                switch mode {
                case .forYou:
                    suggestionsContent
                case .browse:
                    browseContent
                case .saved:
                    savedContent
                }
            }
        }
        .task(id: mediaViewModel.libraryVersion) {
            await reload()
        }
        .onChange(of: mode) { _, newMode in
            if newMode == .browse && !browseLoaded {
                Task { await reloadBrowse() }
            }
        }
        .onChange(of: searchText) { _, newValue in
            runSearch(newValue)
        }
        .onDisappear {
            searchTask?.cancel()
        }
        .navigationDestination(for: ReadingIdea.self) { idea in
            IdeaDetailView(
                idea: idea,
                isOwned: searchOwnedIDs.contains(idea.id),
            ) {
                saved = loadSaved()
            } onNotInterested: {
                dismissIdea(idea)
            }
        }
        .sheet(item: $directSearchTarget) { target in
            BookSearchView(book: target.book, initialProvider: .raveBSD)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: Sub-navigation pill bar (avoids double segmented control under Library | Discover)

    private var pillBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(DiscoverTab.allCases) { tab in
                    let selected = mode == tab
                    let label =
                        tab == .saved && !visibleSaved.isEmpty
                        ? "\(tab.rawValue) (\(visibleSaved.count))"
                        : tab.rawValue
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            mode = tab
                        }
                    } label: {
                        Text(label)
                            .font(.subheadline.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                Capsule()
                                    .fill(selected ? Color.accentColor : Color.secondary.opacity(0.14))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    // MARK: For You (Suggestions)

    @ViewBuilder
    private var suggestionsContent: some View {
        if visibleSuggestions.isEmpty {
            Group {
                if loaded {
                    ContentUnavailableView(
                        "Nothing to suggest yet",
                        systemImage: "sparkles",
                        description: Text("Read or rate a few books in your library, or use Search above to find any title."),
                    )
                    .accessibilityIdentifier("ideas-empty")
                } else {
                    ProgressView("Finding picks for you…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            List {
                Section("Inspired by your library") {
                    ForEach(visibleSuggestions) { idea in
                        NavigationLink(value: idea) {
                            DiscoverBookRow(
                                idea: idea,
                                isSaved: false,
                                isOwned: false,
                                showReason: true,
                            )
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                saveIdea(idea)
                            } label: {
                                Label("Save", systemImage: "bookmark")
                            }
                            .tint(.blue)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                dismissIdea(idea)
                            } label: {
                                Label("Not interested", systemImage: "hand.thumbsdown")
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    // MARK: Search (Direct RaveBSD shortcut + Open Library catalog)

    @ViewBuilder
    private var searchContent: some View {
        List {
            Section {
                Button {
                    directSearchTarget = DirectSearchTarget(
                        book: ManualSearchBookContext(title: trimmedQuery)
                    )
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Search RaveBSD for “\(trimmedQuery)”")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("Jump straight to downloads or add to LazyLibrarian")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 2)
                }
                .accessibilityIdentifier("discover-ravebsd-direct")
            }

            if searchLoading && searchResults.isEmpty {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Searching books…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
            } else if searchResults.isEmpty {
                Section {
                    VStack(spacing: 6) {
                        Text("No catalog matches for “\(trimmedQuery)”")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text("Try RaveBSD above to search directly.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .accessibilityIdentifier("search-empty")
                }
            } else {
                Section("Books") {
                    ForEach(searchResults) { idea in
                        let owned = searchOwnedIDs.contains(idea.id)
                        NavigationLink(value: idea) {
                            DiscoverBookRow(
                                idea: idea,
                                isSaved: savedIDs.contains(idea.id),
                                isOwned: owned,
                                showReason: false,
                            )
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            if !owned {
                                Button {
                                    saveIdea(idea)
                                } label: {
                                    Label("Save", systemImage: "bookmark")
                                }
                                .tint(.blue)
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            if !owned {
                                Button {
                                    directSearchTarget = DirectSearchTarget(
                                        book: ManualSearchBookContext.from(CanonicalBookWork.idea(idea))
                                    )
                                } label: {
                                    Label("Find", systemImage: "arrow.down.circle")
                                }
                                .tint(.accentColor)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    /// Debounce ~300ms, then run an Open Library title+author search.
    /// Owned books stay visible with an "In Library" badge so explicit searches
    /// never look broken when you already own the title.
    private func runSearch(_ raw: String) {
        searchTask?.cancel()
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchResults = []
            searchOwnedIDs = []
            searchLoading = false
            return
        }
        searchLoading = true
        searchTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let library = mediaViewModel.library.bookMetaData
            let works = await OpenLibraryIdeaLookup.searchTitles(query)
            guard !Task.isCancelled else { return }
            let ideas = works.compactMap { work -> ReadingIdea? in
                guard !work.key.isEmpty else { return nil }
                return ReadingIdea(
                    id: "ol:\(work.key)",
                    title: work.title,
                    author: work.author,
                    coverURL: work.coverURL,
                    blurb: work.blurb,
                    reason: "",
                    score: 1.0,
                    isbn: work.isbn,
                    subjects: work.subjects,
                    year: work.year,
                )
            }
            let unownedIDs = Set(ReadingHabitIdeas.excludingOwned(ideas, library: library).map(\.id))
            searchOwnedIDs = Set(ideas.map(\.id)).subtracting(unownedIDs)
            searchResults = ideas
            searchLoading = false
        }
    }

    // MARK: Browse

    @ViewBuilder
    private var browseContent: some View {
        if visibleRails.isEmpty {
            Group {
                if browseLoaded {
                    ContentUnavailableView(
                        "No browse shelves yet",
                        systemImage: "books.vertical",
                        description: Text("Pull to refresh or search for a book above."),
                    )
                } else {
                    ProgressView("Loading shelves…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(visibleRails) { rail in
                        BrowseRailView(rail: rail)
                    }
                }
                .padding(.vertical, 10)
            }
        }
    }

    /// Rails with dismissed titles removed (and any rail that became empty dropped).
    private var visibleRails: [BrowseRail] {
        rails.compactMap { rail in
            let ideas = rail.ideas.filter {
                !dismissed.contains(ReadingHabitIdeas.dismissKey(for: $0))
            }
            guard !ideas.isEmpty else { return nil }
            return BrowseRail(id: rail.id, title: rail.title, ideas: ideas)
        }
    }

    private func reloadBrowse() async {
        let library = mediaViewModel.library.bookMetaData
        let fresh = await OpenLibraryBrowseRails.fetch(library: library)
        let failed = fresh.isEmpty
        if failed {
            rails = CachedBrowseRails.load()
        } else {
            CachedBrowseRails.save(fresh)
            rails = fresh
        }
        dismissed = DismissedReadingIdeas.load()
        browseLoaded = true
    }

    // MARK: Saved

    @ViewBuilder
    private var savedContent: some View {
        if visibleSaved.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "bookmark")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text("Nothing saved yet")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("Bookmark books you want to read later.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("saved-empty")
        } else {
            List {
                Section {
                    ForEach(visibleSaved) { idea in
                        NavigationLink(value: idea) {
                            DiscoverBookRow(
                                idea: idea,
                                isSaved: true,
                                isOwned: false,
                                showReason: false,
                            )
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                unsaveIdea(idea)
                            } label: {
                                Label("Remove", systemImage: "bookmark.slash")
                            }
                            Button(role: .destructive) {
                                dismissIdea(idea)
                            } label: {
                                Label("Not interested", systemImage: "hand.thumbsdown")
                            }
                            .tint(.orange)
                        }
                    }
                } header: {
                    HStack {
                        Text("Saved for later")
                        Spacer()
                        Button("Clear all") {
                            clearAllSaved()
                        }
                        .font(.caption.weight(.semibold))
                        .textCase(nil)
                        .foregroundStyle(.tint)
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    // MARK: Derived state

    private var savedIDs: Set<String> { Set(saved.map(\.id)) }

    private var visibleSuggestions: [ReadingIdea] {
        suggestions.filter {
            !savedIDs.contains($0.id)
                && !dismissed.contains(ReadingHabitIdeas.dismissKey(for: $0))
        }
    }

    private var visibleSaved: [ReadingIdea] {
        saved.filter {
            !dismissed.contains(ReadingHabitIdeas.dismissKey(for: $0))
        }
    }

    // MARK: Actions

    private func saveIdea(_ idea: ReadingIdea) {
        SavedReadingIdeas.save(idea)
        saved = loadSaved()
    }

    private func unsaveIdea(_ idea: ReadingIdea) {
        SavedReadingIdeas.remove(idea.id)
        saved = loadSaved()
    }

    private func clearAllSaved() {
        for idea in saved {
            SavedReadingIdeas.remove(idea.id)
        }
        saved = loadSaved()
    }

    private func dismissIdea(_ idea: ReadingIdea) {
        let key = ReadingHabitIdeas.dismissKey(for: idea)
        DismissedReadingIdeas.dismiss(key)
        dismissed = DismissedReadingIdeas.load()
        SavedReadingIdeas.remove(idea.id)
        saved = loadSaved()
        suggestions.removeAll { ReadingHabitIdeas.dismissKey(for: $0) == key }
        searchResults.removeAll { ReadingHabitIdeas.dismissKey(for: $0) == key }
        if suggestions.count < 12, !loadedSearchFailed {
            Task { await reload() }
        }
    }

    private func loadSaved() -> [ReadingIdea] {
        let library = mediaViewModel.library.bookMetaData
        return ReadingHabitIdeas.excludingDismissed(
            ReadingHabitIdeas.excludingOwned(SavedReadingIdeas.load(), library: library),
            dismissed: dismissed,
        )
    }

    // MARK: Reload

    private func reload() async {
        let library = mediaViewModel.library.bookMetaData
        let queries = ReadingHabitIdeas.queries(from: library)
        let works = await OpenLibraryIdeaLookup.works(for: queries)
        let fresh = ReadingHabitIdeas.ideas(
            queries: queries,
            worksByQuery: works,
            owned: library,
        )
        let lookupFailed = !queries.isEmpty && works.allSatisfy(\.isEmpty)
        loadedSearchFailed = lookupFailed
        if !lookupFailed {
            CachedReadingIdeas.save(fresh)
        }
        dismissed = DismissedReadingIdeas.load()
        let presented = ReadingHabitIdeas.present(
            fresh: fresh,
            lookupFailed: lookupFailed,
            cached: CachedReadingIdeas.load(),
            owned: library,
        )
        suggestions = presented
        saved = loadSaved()
        loaded = true
    }
}

struct IdeaDetailView: View {
    let idea: ReadingIdea
    var isOwned: Bool = false
    var onChange: () -> Void = {}
    var onNotInterested: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var isSaved = false
    @State private var fetched: OpenLibraryWorkDetail?
    @State private var loadingSummary = false
    @State private var showingBookSearch = false

    private var description: String? {
        if let fetched, let desc = fetched.description, !desc.isEmpty { return desc }
        return idea.blurb
    }

    private var subjects: [String] {
        if let fetched, !fetched.subjects.isEmpty { return fetched.subjects }
        return idea.subjects
    }

    private var year: Int? {
        fetched?.year ?? idea.year
    }

    private var workKey: String? {
        guard idea.id.hasPrefix("ol:") else { return nil }
        let key = String(idea.id.dropFirst(3))
        return key.isEmpty ? nil : key
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 16) {
                    DiscoverCover(url: idea.coverURL)
                        .frame(width: 112, height: 168)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(idea.title)
                            .font(.title3.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if !idea.author.isEmpty {
                            Text(idea.author)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        if let year {
                            Text(String(year))
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        if isOwned {
                            Label("In Library", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.green.opacity(0.14), in: Capsule())
                        }
                        if !idea.reason.isEmpty {
                            Text(idea.reason)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.secondary.opacity(0.12), in: Capsule())
                        }
                    }
                    Spacer(minLength: 0)
                }

                VStack(spacing: 10) {
                    Button {
                        showingBookSearch = true
                    } label: {
                        Label("Find & Request", systemImage: "magnifyingglass")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("find-and-request")
                    .accessibilityHint("Searches RaveBSD first, with LazyLibrarian and Manual Search options.")

                    HStack(spacing: 10) {
                        Button {
                            if isSaved {
                                SavedReadingIdeas.remove(idea.id)
                            } else {
                                SavedReadingIdeas.save(idea)
                            }
                            isSaved.toggle()
                            onChange()
                        } label: {
                            Label(
                                isSaved ? "Saved" : "Save",
                                systemImage: isSaved ? "bookmark.fill" : "bookmark",
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("save-idea")

                        if let onNotInterested {
                            Button(role: .destructive) {
                                onNotInterested()
                                dismiss()
                            } label: {
                                Label("Not interested", systemImage: "hand.thumbsdown")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("not-interested")
                        }
                    }
                }

                if loadingSummary {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Loading summary…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else if let description, !description.isEmpty {
                    Text(description)
                        .font(.body)
                } else if !subjects.isEmpty {
                    Text(subjects.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text("No summary available on Open Library.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if !subjects.isEmpty {
                    Text(subjects.prefix(4).joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .navigationTitle("Book")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingBookSearch) {
            BookSearchView(
                book: ManualSearchBookContext.from(CanonicalBookWork.idea(idea)),
                initialProvider: .raveBSD,
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .task {
            isSaved = SavedReadingIdeas.contains(idea.id)
            if (idea.blurb ?? "").isEmpty, let workKey {
                loadingSummary = true
                fetched = await OpenLibraryIdeaLookup.fetchDetail(forKey: workKey)
                loadingSummary = false
            }
        }
    }
}

private struct DiscoverBookRow: View {
    let idea: ReadingIdea
    let isSaved: Bool
    let isOwned: Bool
    let showReason: Bool

    private var subtitleLine: String? {
        var parts: [String] = []
        if !idea.author.isEmpty { parts.append(idea.author) }
        if let year = idea.year { parts.append(String(year)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            DiscoverCover(url: idea.coverURL)
                .frame(width: 52, height: 78)
            VStack(alignment: .leading, spacing: 4) {
                Text(idea.title)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                if let subtitleLine {
                    Text(subtitleLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if showReason, !idea.reason.isEmpty {
                    Text(idea.reason)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                } else if !idea.subjects.isEmpty {
                    Text(idea.subjects.prefix(2).joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if isOwned {
                Text("In Library")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.green.opacity(0.14), in: Capsule())
            } else if isSaved {
                Image(systemName: "bookmark.fill")
                    .font(.caption)
                    .foregroundStyle(.blue)
                    .accessibilityLabel("Saved")
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct BrowseRailView: View {
    let rail: BrowseRail

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(rail.title)
                .font(.headline)
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(rail.ideas) { idea in
                        NavigationLink(value: idea) {
                            BrowseCardView(idea: idea)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }
}

private struct BrowseCardView: View {
    let idea: ReadingIdea

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DiscoverCover(url: idea.coverURL)
                .frame(width: 104, height: 156)
            Text(idea.title)
                .font(.caption.weight(.medium))
                .lineLimit(2)
                .frame(width: 104, alignment: .leading)
            if !idea.author.isEmpty {
                Text(idea.author)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: 104, alignment: .leading)
            }
        }
    }
}

private struct DiscoverCover: View {
    let url: URL?

    var body: some View {
        ZStack {
            Color(white: 0.16)
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        Image(systemName: "book.closed.fill")
                            .foregroundStyle(Color.white.opacity(0.5))
                    }
                }
            } else {
                Image(systemName: "book.closed.fill")
                    .foregroundStyle(Color.white.opacity(0.5))
            }
        }
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
#endif
