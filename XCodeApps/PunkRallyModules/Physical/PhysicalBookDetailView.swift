//
//  PhysicalBookDetailView.swift
//  ink+amp
//
//  Detail screen for a physical book: status, progress, Timer & Log Time CTAs,
//  pace & ETA insights, editable book details, and full reading session history.
//
//  SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import SilveranAppleKit
import SilveranKit
import SwiftUI

struct PhysicalBookDetailView: View {
    let bookID: UUID
    let initialOpenSearchAndLink: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var store = PhysicalBookStore.shared
    @State private var timerStore = PhysicalTimerStore.shared

    @State private var logSheetMode: PhysicalLogReadingSheet.Mode?
    @State private var editingSession: PhysicalReadingSession?
    @State private var pendingDeleteSession: PhysicalReadingSession?
    @State private var showEditBookSheet = false
    @State private var showLinkMetadataSheet = false
    @State private var didApplyInitialLinkPrompt = false
    @State private var isDescriptionExpanded = false
    @State private var showDeleteBookConfirm = false

    init(bookID: UUID, initialOpenSearchAndLink: Bool = false) {
        self.bookID = bookID
        self.initialOpenSearchAndLink = initialOpenSearchAndLink
    }

    private var chrome: PunkRallyTheme.Chrome {
        PunkRallyTheme.Chrome(scheme: colorScheme)
    }

    private var book: PhysicalBookRecord? {
        store.book(id: bookID)
    }

    var body: some View {
        let _ = store.revision
        Group {
            if let book {
                detailScroll(book)
            } else {
                ContentUnavailableView(
                    "Book Removed",
                    systemImage: "book.closed",
                    description: Text("This physical book is no longer on your shelf.")
                )
            }
        }
        .background(chrome.bg)
        .navigationTitle(book?.title ?? "Book")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if initialOpenSearchAndLink, !didApplyInitialLinkPrompt {
                didApplyInitialLinkPrompt = true
                showLinkMetadataSheet = true
            }
        }
        .toolbar {
            if book != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showLinkMetadataSheet = true
                        } label: {
                            Label("Search & Link Cover & Details…", systemImage: "magnifyingglass")
                        }
                        Button {
                            showEditBookSheet = true
                        } label: {
                            Label("Edit book details", systemImage: "pencil")
                        }
                        Divider()
                        Button(role: .destructive) {
                            showDeleteBookConfirm = true
                        } label: {
                            Label("Delete book", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Book options")
                }
            }
        }
        .sheet(
            isPresented: Binding(
                get: { logSheetMode != nil },
                set: { if !$0 { logSheetMode = nil } }
            )
        ) {
            if let mode = logSheetMode {
                PhysicalLogReadingSheet(initialBookID: bookID, initialMode: mode)
            }
        }
        .sheet(item: $editingSession) { session in
            PhysicalLogReadingSheet(editingSession: session)
        }
        .sheet(isPresented: $showEditBookSheet) {
            if let book {
                EditPhysicalBookSheet(
                    book: book,
                    onRequestSearchAndLink: {
                        showLinkMetadataSheet = true
                    }
                )
            }
        }
        .sheet(isPresented: $showLinkMetadataSheet) {
            if let book {
                LinkPhysicalBookMetadataSheet(book: book)
            }
        }
        .alert(
            "Delete reading session?",
            isPresented: Binding(
                get: { pendingDeleteSession != nil },
                set: { if !$0 { pendingDeleteSession = nil } }
            )
        ) {
            Button("Delete", role: .destructive) {
                if let session = pendingDeleteSession {
                    store.deleteSession(id: session.id)
                }
                pendingDeleteSession = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteSession = nil
            }
        } message: {
            Text("This removes the session from your book progress, reading streaks, and synced stats.")
        }
        .alert("Delete this physical book?", isPresented: $showDeleteBookConfirm) {
            Button("Delete Book", role: .destructive) {
                store.deleteBook(id: bookID)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the book and all of its logged reading sessions across your devices.")
        }
    }

    private func detailScroll(_ book: PhysicalBookRecord) -> some View {
        let sessions = store.sessions(for: book.id)
        let pace = store.paceSummary(for: book)
        let projection = store.finishProjection(for: book)
        let missingDetails =
            book.coverURL == nil
            || (book.bookDescription ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerCard(book)
                if missingDetails {
                    missingMetadataPromptCard
                }
                actionButtons(book)
                if let desc = book.bookDescription,
                    !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    descriptionCard(desc)
                }
                insightsCard(book: book, pace: pace, projection: projection)
                historySection(sessions)
            }
            .padding(.horizontal, PunkRallyTheme.Metric.screenInset)
            .padding(.vertical, 16)
        }
    }

    private var missingMetadataPromptCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.subheadline)
                .foregroundStyle(PunkRallyTheme.Accent.primary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Missing cover or book details?")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(chrome.text)
                Text("Search Open Library, Apple Books & Audnexus to link them.")
                    .font(.caption2)
                    .foregroundStyle(chrome.textMuted)
            }
            Spacer(minLength: 0)
            Button {
                showLinkMetadataSheet = true
            } label: {
                Text("Search & Link")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(PunkRallyTheme.Accent.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(chrome.surface)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                .stroke(chrome.border, lineWidth: 1)
        )
    }

    private func descriptionCard(_ rawDescription: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("About this book")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(chrome.text)
            Text(BookDescriptionText.attributed(from: rawDescription))
                .font(.subheadline)
                .foregroundStyle(chrome.textMuted)
                .lineLimit(isDescriptionExpanded ? nil : 5)
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isDescriptionExpanded.toggle()
                }
            } label: {
                Text(isDescriptionExpanded ? "Less" : "More")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PunkRallyTheme.Accent.primary)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PunkRallyTheme.Metric.cardPadding)
        .background(chrome.surface)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                .stroke(chrome.border, lineWidth: 1)
        )
    }

    // MARK: - Header

    private func headerCard(_ book: PhysicalBookRecord) -> some View {
        let metaLine = [
            book.publishYear.map(String.init),
            book.isbn.map { "ISBN \($0)" },
        ]
        .compactMap { $0 }
        .joined(separator: " · ")

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                PhysicalBookCoverView(coverURL: book.coverURL, width: 78, height: 118)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        KindBadgeView(kind: .print, scheme: colorScheme)
                        statusMenu(book)
                    }

                    Text(book.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(chrome.text)
                        .lineLimit(3)

                    if let subtitle = book.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(chrome.textMuted)
                            .lineLimit(2)
                    }

                    if let author = book.authorLine {
                        Text(author)
                            .font(.subheadline)
                            .foregroundStyle(chrome.textMuted)
                            .lineLimit(2)
                    }

                    if let series = book.seriesDisplay {
                        Text(series)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PunkRallyTheme.Accent.primary)
                            .lineLimit(1)
                    }

                    if !metaLine.isEmpty {
                        Text(metaLine)
                            .font(.caption2)
                            .foregroundStyle(chrome.textFaint)
                            .lineLimit(1)
                    }

                    if let caption = book.progressCaption {
                        Text(caption)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PunkRallyTheme.Accent.primary)
                            .monospacedDigit()
                    } else {
                        Text("Tap Edit to set total pages")
                            .font(.caption)
                            .foregroundStyle(chrome.textFaint)
                    }
                }
                Spacer(minLength: 0)
            }

            if book.totalPages != nil || book.status == .finished {
                ProgressView(value: book.progressFraction)
                    .tint(
                        book.status == .finished
                            ? PunkRallyTheme.Accent.success
                            : PunkRallyTheme.Accent.primary
                    )
            }
        }
        .padding(PunkRallyTheme.Metric.cardPadding)
        .background(chrome.surface)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                .stroke(chrome.border, lineWidth: 1)
        )
    }

    private func statusMenu(_ book: PhysicalBookRecord) -> some View {
        Menu {
            ForEach(PhysicalBookStatus.allCases) { option in
                Button {
                    store.updateBook(id: book.id, status: option)
                } label: {
                    if option == book.status {
                        Label(option.fullLabel, systemImage: "checkmark")
                    } else {
                        Label(option.fullLabel, systemImage: option.symbolName)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: book.status.symbolName)
                    .font(.caption2)
                Text(book.status.label)
                    .font(.caption2.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(chrome.text)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(chrome.surface2)
            .clipShape(Capsule())
        }
        .accessibilityLabel("Reading status: \(book.status.fullLabel)")
    }

    // MARK: - Actions

    private func actionButtons(_ book: PhysicalBookRecord) -> some View {
        let timerForThisBook = timerStore.activeTimer?.bookID == book.id
        return HStack(spacing: 12) {
            Button {
                logSheetMode = .timer
            } label: {
                Label(
                    timerForThisBook ? "Open Timer" : "Start Timer",
                    systemImage: timerForThisBook ? "timer" : "play.fill"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(PunkRallyTheme.Accent.primary)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)

            Button {
                logSheetMode = .manual
            } label: {
                Label("Log Time", systemImage: "plus.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(chrome.text)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(chrome.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(chrome.border, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Insights

    private func insightsCard(
        book: PhysicalBookRecord,
        pace: PhysicalBookPaceSummary,
        projection: ReadingMotivationFinishProjection?
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Reading insights")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(chrome.text)

            HStack(spacing: 10) {
                insightTile(
                    value: pace.totalSeconds > 0 ? pace.totalSeconds.hoursMinutes : "–",
                    label: "Time logged"
                )
                insightTile(
                    value: pace.totalPagesRead > 0 ? "\(pace.totalPagesRead)" : "–",
                    label: "Pages logged"
                )
                insightTile(
                    value: pace.pagesPerHour.map { "\(Int($0.rounded()))/hr" } ?? "–",
                    label: "Pace"
                )
            }

            if let mpp = pace.minutesPerPage {
                HStack {
                    Text("Average speed")
                        .foregroundStyle(chrome.textMuted)
                    Spacer()
                    Text(String(format: "%.1f min / page", mpp))
                        .foregroundStyle(chrome.text)
                        .fontWeight(.medium)
                        .monospacedDigit()
                }
                .font(.caption)
            }

            if let estRemaining = pace.estimatedRemainingSeconds, estRemaining > 0 {
                HStack {
                    Text("Estimated time left")
                        .foregroundStyle(chrome.textMuted)
                    Spacer()
                    Text(estRemaining.hoursMinutes)
                        .foregroundStyle(PunkRallyTheme.Accent.primary)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                }
                .font(.caption)
            }

            if let projection {
                let tonight = Self.isProjectedTonight(projection)
                HStack(spacing: 6) {
                    Image(systemName: tonight ? "sparkles" : "calendar")
                        .font(.caption)
                        .foregroundStyle(tonight ? PunkRallyTheme.Accent.primary : chrome.textMuted)
                    Text(Self.projectedFinishLabel(projection))
                        .font(tonight ? .caption.weight(.semibold) : .caption)
                        .foregroundStyle(tonight ? PunkRallyTheme.Accent.primary : chrome.textMuted)
                }
            } else if pace.sessionCount == 0 {
                Text("Log a session with pages to unlock reading pace and finish estimates.")
                    .font(.caption)
                    .foregroundStyle(chrome.textFaint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PunkRallyTheme.Metric.cardPadding)
        .background(chrome.surface)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                .stroke(chrome.border, lineWidth: 1)
        )
    }

    private func insightTile(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.headline.weight(.bold))
                .foregroundStyle(chrome.text)
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundStyle(chrome.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(chrome.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - History

    private func historySection(_ sessions: [PhysicalReadingSession]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Session history")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(chrome.text)
                Spacer()
                Text("\(sessions.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(chrome.textMuted)
                    .monospacedDigit()
            }

            if sessions.isEmpty {
                Text("No sessions logged yet. Start the timer or tap Log Time above.")
                    .font(.caption)
                    .foregroundStyle(chrome.textMuted)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(chrome.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                            .stroke(chrome.border, lineWidth: 1)
                    )
            } else {
                VStack(spacing: 10) {
                    ForEach(sessions) { session in
                        sessionRow(session)
                    }
                }
            }
        }
    }

    private func sessionRow(_ session: PhysicalReadingSession) -> some View {
        let isEditable = PhysicalBookLogic.isWithinEditableWindow(date: session.endedAt)

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(Self.sessionDateFormatter.string(from: session.endedAt))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(chrome.text)
                    if !isEditable {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(chrome.textFaint)
                            .accessibilityLabel("Locked from editing")
                    }
                }

                HStack(spacing: 8) {
                    Text(session.durationSeconds.minutesShort)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PunkRallyTheme.Accent.primary)
                        .monospacedDigit()

                    if let start = session.startPage, let end = session.endPage {
                        let delta = max(0, end - start)
                        Text(delta > 0 ? "p. \(start)→\(end) (+\(delta))" : "p. \(end)")
                            .font(.caption)
                            .foregroundStyle(chrome.textMuted)
                            .monospacedDigit()
                    }

                    if let pph = session.pagesPerHour {
                        Text("\(Int(pph.rounded())) p/hr")
                            .font(.caption2)
                            .foregroundStyle(chrome.textFaint)
                            .monospacedDigit()
                    }
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                if isEditable {
                    Button {
                        editingSession = session
                    } label: {
                        Image(systemName: "pencil")
                            .font(.subheadline)
                            .foregroundStyle(chrome.textMuted)
                            .frame(width: 34, height: 34)
                            .background(chrome.surface2)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit session")
                }

                Button {
                    pendingDeleteSession = session
                } label: {
                    Image(systemName: "trash")
                        .font(.subheadline)
                        .foregroundStyle(PunkRallyTheme.Accent.danger)
                        .frame(width: 34, height: 34)
                        .background(PunkRallyTheme.Accent.danger.opacity(0.12))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete session")
            }
        }
        .padding(12)
        .background(chrome.surface)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                .stroke(chrome.border, lineWidth: 1)
        )
    }

    private static func isProjectedTonight(
        _ projection: ReadingMotivationFinishProjection,
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> Bool {
        if case .estimate(let date, _) = projection {
            return calendar.isDate(date, inSameDayAs: now)
        }
        return false
    }

    private static func projectedFinishLabel(
        _ projection: ReadingMotivationFinishProjection,
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> String {
        switch projection {
            case .finished:
                return "Finished"
            case .estimate(let date, let basis):
                if calendar.isDate(date, inSameDayAs: now) {
                    return "Finish tonight · " + basis
                }
                return "Est. "
                    + DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .none)
                    + " · " + basis
        }
    }

    private static let sessionDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.doesRelativeDateFormatting = true
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()
}

// MARK: - Edit Book Details Sheet

private struct EditPhysicalBookSheet: View {
    let book: PhysicalBookRecord
    var onRequestSearchAndLink: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var titleText: String
    @State private var authorsText: String
    @State private var totalPagesText: String
    @State private var currentPageText: String
    @State private var status: PhysicalBookStatus

    init(
        book: PhysicalBookRecord,
        onRequestSearchAndLink: (() -> Void)? = nil
    ) {
        self.book = book
        self.onRequestSearchAndLink = onRequestSearchAndLink
        _titleText = State(initialValue: book.title)
        _authorsText = State(initialValue: book.authorLine ?? "")
        _totalPagesText = State(initialValue: book.totalPages.map(String.init) ?? "")
        _currentPageText = State(initialValue: String(book.currentPage))
        _status = State(initialValue: book.status)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let onRequestSearchAndLink {
                    Section {
                        Button {
                            dismiss()
                            Task { @MainActor in
                                await Task.yield()
                                onRequestSearchAndLink()
                            }
                        } label: {
                            Label("Search & Link Cover & Details…", systemImage: "magnifyingglass")
                        }
                    }
                }

                Section("Book") {
                    TextField("Title", text: $titleText)
                    TextField("Author(s)", text: $authorsText)
                }

                Section("Progress") {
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
                    Picker("Status", selection: $status) {
                        ForEach(PhysicalBookStatus.allCases) { item in
                            Text(item.fullLabel).tag(item)
                        }
                    }
                }
            }
            .navigationTitle("Edit Book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        let parsedAuthors = authorsText
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        let parsedTotal = Int(totalPagesText.trimmingCharacters(in: .whitespacesAndNewlines))
                        let parsedCurrent = Int(currentPageText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0

                        PhysicalBookStore.shared.updateBook(
                            id: book.id,
                            title: titleText,
                            authors: parsedAuthors,
                            totalPages: .some(parsedTotal),
                            currentPage: parsedCurrent,
                            status: status
                        )
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .punkRallyMiniPlayerInset()
    }
}

// MARK: - Search & Link Metadata Sheet

struct LinkPhysicalBookMetadataSheet: View {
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

    let book: PhysicalBookRecord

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

    @State private var fillMode: FillMode = .fillMissing
    @State private var includeCover = true
    @State private var includeTitleAndSubtitle = false
    @State private var includeAuthors = false
    @State private var includeSeries = true
    @State private var includeDescription = true
    @State private var includeTotalPages = false
    @State private var includeYearAndISBN = true

    private var chrome: PunkRallyTheme.Chrome {
        PunkRallyTheme.Chrome(scheme: colorScheme)
    }

    private var liveBook: PhysicalBookRecord {
        PhysicalBookStore.shared.book(id: book.id) ?? book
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
            .background(chrome.bg)
            .navigationTitle(selectedCandidate != nil ? "Link Details" : "Search & Link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if selectedCandidate != nil {
                        Button("Back") {
                            self.selectedCandidate = nil
                        }
                    } else {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
            .task {
                guard !hasAutoSearched else { return }
                hasAutoSearched = true
                query = BookLookupService.cleanDefaultQuery(
                    title: liveBook.title,
                    author: liveBook.authors.first
                )
                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    await runSearch()
                }
            }
        }
        .punkRallyMiniPlayerInset()
    }

    private var searchView: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(chrome.textMuted)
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
                                .foregroundStyle(chrome.textFaint)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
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
                    Task { await runSearch() }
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
            .padding(.top, 10)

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
                        systemImage: hasSearched ? "book.closed" : "magnifyingglass"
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
            PhysicalBookCoverView(coverURL: item.bestCoverURL, width: 52, height: 78)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(chrome.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(chrome.textMuted)
                        .lineLimit(1)
                }

                if let author = item.authorLine {
                    Text(author)
                        .font(.caption)
                        .foregroundStyle(chrome.textMuted)
                        .lineLimit(1)
                }

                if let series = item.seriesSummary {
                    Text(series)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(PunkRallyTheme.Accent.primary)
                        .lineLimit(1)
                }

                HStack(spacing: 8) {
                    if let pages = item.totalPages {
                        Text("\(pages) pp.")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(chrome.textMuted)
                    }
                    if let year = item.publishYear {
                        Text(String(year))
                            .font(.caption2)
                            .foregroundStyle(chrome.textFaint)
                    }
                    Text(item.sourceSummary)
                        .font(.caption2)
                        .foregroundStyle(chrome.textFaint)
                        .lineLimit(1)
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

    private func confirmView(_ candidate: BookLookupCandidate) -> some View {
        Form {
            Section {
                HStack(alignment: .top, spacing: 14) {
                    PhysicalBookCoverView(coverURL: candidate.bestCoverURL, width: 72, height: 108)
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
                                .foregroundStyle(PunkRallyTheme.Accent.primary)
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
                        ? "Updates cover art and fills only empty fields. Your current page, status, and reading sessions stay untouched."
                        : "Replaces every toggled field below. Your current page, status, and reading sessions stay untouched."
                )
            }

            Section("Fields to link") {
                if candidate.bestCoverURL != nil {
                    Toggle(isOn: $includeCover) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Cover Art")
                            Text("Links cover image to this print book")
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

                if !candidate.authors.isEmpty {
                    Toggle(isOn: $includeAuthors) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Author(s)")
                            Text(candidate.authors.joined(separator: ", "))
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

                if let pages = candidate.totalPages, pages > 0 {
                    Toggle(isOn: $includeTotalPages) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Total Pages")
                            Text("\(pages) pages")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if candidate.publishYear != nil || candidate.isbn != nil {
                    let preview = [
                        candidate.publishYear.map(String.init),
                        candidate.isbn.map { "ISBN \($0)" },
                    ]
                    .compactMap { $0 }
                    .joined(separator: " · ")

                    Toggle(isOn: $includeYearAndISBN) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Publication Year & ISBN")
                            Text(preview)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section {
                Button {
                    applyLink(candidate)
                } label: {
                    Text("Link to Book")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(.white)
                }
                .listRowBackground(
                    canSave(candidate) ? PunkRallyTheme.Accent.primary : Color.secondary.opacity(0.4)
                )
                .disabled(!canSave(candidate))
            }
        }
    }

    private func canSave(_ candidate: BookLookupCandidate) -> Bool {
        (includeCover && candidate.bestCoverURL != nil)
            || (includeTitleAndSubtitle && (!candidate.title.isEmpty || candidate.subtitle != nil))
            || (includeAuthors && !candidate.authors.isEmpty)
            || (includeSeries && candidate.seriesName != nil)
            || (includeDescription && candidate.description != nil)
            || (includeTotalPages && (candidate.totalPages ?? 0) > 0)
            || (includeYearAndISBN && (candidate.publishYear != nil || candidate.isbn != nil))
    }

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
        let current = liveBook
        switch mode {
            case .fillMissing:
                let missingSubtitle = (current.subtitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let missingAuthors = current.authors.allSatisfy {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                let missingSeries = (current.seriesName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let missingDesc = (current.bookDescription ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let missingPages = current.totalPages == nil
                let missingYearOrISBN = current.publishYear == nil || current.isbn == nil

                includeCover = candidate.bestCoverURL != nil
                includeTitleAndSubtitle =
                    current.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || (missingSubtitle && candidate.subtitle != nil)
                includeAuthors = missingAuthors && !candidate.authors.isEmpty
                includeSeries = missingSeries && candidate.seriesName != nil
                includeDescription = missingDesc && candidate.description != nil
                includeTotalPages = missingPages && (candidate.totalPages ?? 0) > 0
                includeYearAndISBN = missingYearOrISBN && (candidate.publishYear != nil || candidate.isbn != nil)

            case .overwriteSelected:
                includeCover = candidate.bestCoverURL != nil
                includeTitleAndSubtitle = !candidate.title.isEmpty || candidate.subtitle != nil
                includeAuthors = !candidate.authors.isEmpty
                includeSeries = candidate.seriesName != nil
                includeDescription = candidate.description != nil
                includeTotalPages = (candidate.totalPages ?? 0) > 0
                includeYearAndISBN = candidate.publishYear != nil || candidate.isbn != nil
        }
    }

    private func applyLink(_ candidate: BookLookupCandidate) {
        let current = liveBook

        var nextTitle: String? = nil
        var nextSubtitle: String?? = nil
        if includeTitleAndSubtitle {
            if fillMode == .overwriteSelected
                || current.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                let trimmed = candidate.title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { nextTitle = trimmed }
            }
            let hasSubtitle = !(current.subtitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if (fillMode == .overwriteSelected || !hasSubtitle), let sub = candidate.subtitle {
                nextSubtitle = .some(sub)
            }
        }

        var nextAuthors: [String]? = nil
        if includeAuthors, !candidate.authors.isEmpty {
            let hasAuthors = current.authors.contains {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            if fillMode == .overwriteSelected || !hasAuthors {
                nextAuthors = candidate.authors
            }
        }

        var nextCover: String?? = nil
        if includeCover, let cover = candidate.bestCoverURL {
            nextCover = .some(cover)
        }

        var nextSeriesName: String?? = nil
        var nextSeriesPosition: String?? = nil
        if includeSeries, let seriesName = candidate.seriesName {
            let hasSeries = !(current.seriesName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if fillMode == .overwriteSelected || !hasSeries {
                nextSeriesName = .some(seriesName)
                nextSeriesPosition = .some(candidate.seriesPosition)
            }
        }

        var nextDescription: String?? = nil
        if includeDescription, let desc = candidate.description {
            let hasDesc = !(current.bookDescription ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if fillMode == .overwriteSelected || !hasDesc {
                nextDescription = .some(desc)
            }
        }

        var nextTotalPages: Int?? = nil
        if includeTotalPages, let pages = candidate.totalPages, pages > 0 {
            if fillMode == .overwriteSelected || current.totalPages == nil {
                nextTotalPages = .some(pages)
            }
        }

        var nextYear: Int?? = nil
        var nextISBN: String?? = nil
        if includeYearAndISBN {
            if (fillMode == .overwriteSelected || current.publishYear == nil),
                let year = candidate.publishYear
            {
                nextYear = .some(year)
            }
            if (fillMode == .overwriteSelected || current.isbn == nil),
                let isbn = candidate.isbn
            {
                nextISBN = .some(isbn)
            }
        }

        PhysicalBookStore.shared.updateBook(
            id: current.id,
            title: nextTitle,
            subtitle: nextSubtitle,
            authors: nextAuthors,
            coverURL: nextCover,
            isbn: nextISBN,
            openLibraryKey: candidate.openLibraryKey.map { .some($0) },
            hardcoverID: candidate.hardcoverID.map { .some($0) },
            bookDescription: nextDescription,
            seriesName: nextSeriesName,
            seriesPosition: nextSeriesPosition,
            publishYear: nextYear,
            totalPages: nextTotalPages
        )
        dismiss()
    }
}
#endif
