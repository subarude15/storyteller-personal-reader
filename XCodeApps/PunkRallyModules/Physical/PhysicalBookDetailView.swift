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

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var store = PhysicalBookStore.shared
    @State private var timerStore = PhysicalTimerStore.shared

    @State private var logSheetMode: PhysicalLogReadingSheet.Mode?
    @State private var editingSession: PhysicalReadingSession?
    @State private var pendingDeleteSession: PhysicalReadingSession?
    @State private var showEditBookSheet = false
    @State private var showDeleteBookConfirm = false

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
        .toolbar {
            if book != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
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
                EditPhysicalBookSheet(book: book)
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

        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerCard(book)
                actionButtons(book)
                insightsCard(book: book, pace: pace, projection: projection)
                historySection(sessions)
            }
            .padding(.horizontal, PunkRallyTheme.Metric.screenInset)
            .padding(.vertical, 16)
        }
    }

    // MARK: - Header

    private func headerCard(_ book: PhysicalBookRecord) -> some View {
        VStack(alignment: .leading, spacing: 14) {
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

                    if let author = book.authorLine {
                        Text(author)
                            .font(.subheadline)
                            .foregroundStyle(chrome.textMuted)
                            .lineLimit(2)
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

    @Environment(\.dismiss) private var dismiss
    @State private var titleText: String
    @State private var authorsText: String
    @State private var totalPagesText: String
    @State private var currentPageText: String
    @State private var status: PhysicalBookStatus

    init(book: PhysicalBookRecord) {
        self.book = book
        _titleText = State(initialValue: book.title)
        _authorsText = State(initialValue: book.authorLine ?? "")
        _totalPagesText = State(initialValue: book.totalPages.map(String.init) ?? "")
        _currentPageText = State(initialValue: String(book.currentPage))
        _status = State(initialValue: book.status)
    }

    var body: some View {
        NavigationStack {
            Form {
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
    }
}
#endif
