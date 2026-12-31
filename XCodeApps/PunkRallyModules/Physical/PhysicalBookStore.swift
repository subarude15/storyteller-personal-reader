//
//  PhysicalBookStore.swift
//  ink+amp
//
//  Local persistent store for physical books and reading sessions, mirrored into
//  SessionTracker so streaks, daily Reading goals, weekly receipts, and Home
//  Continue update immediately.
//
//  SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Observation
import SilveranAppleKit
import SilveranKit

enum PhysicalBookLogError: LocalizedError, Equatable {
    case bookNotFound
    case sessionNotFound
    case outsideEditableWindow
    case durationTooShort

    var errorDescription: String? {
        switch self {
            case .bookNotFound:
                return "Book could not be found."
            case .sessionNotFound:
                return "Reading session could not be found."
            case .outsideEditableWindow:
                return "Sessions older than yesterday are locked and cannot be edited. You can still delete mistaken entries."
            case .durationTooShort:
                return "Log at least 1 minute of reading time."
        }
    }
}

@MainActor
@Observable
final class PhysicalBookStore {
    static let shared = PhysicalBookStore()

    private let booksKey = "punkRally.physical.books.v1"
    private let sessionsKey = "punkRally.physical.sessions.v1"

    private(set) var books: [PhysicalBookRecord] = []
    private(set) var sessions: [PhysicalReadingSession] = []
    private(set) var revision: Int = 0

    private init() {
        load()
    }

    // MARK: - Queries

    var activeBooks: [PhysicalBookRecord] {
        books
            .filter { !$0.isDeleted }
            .sorted { ($0.lastReadAt ?? $0.updatedAt) > ($1.lastReadAt ?? $1.updatedAt) }
    }

    var readingBooks: [PhysicalBookRecord] {
        activeBooks.filter { $0.status == .reading }
    }

    func books(with status: PhysicalBookStatus) -> [PhysicalBookRecord] {
        activeBooks.filter { $0.status == status }
    }

    func count(for status: PhysicalBookStatus) -> Int {
        activeBooks.filter { $0.status == status }.count
    }

    func book(id: UUID) -> PhysicalBookRecord? {
        books.first { $0.id == id && !$0.isDeleted }
    }

    func sessions(for bookID: UUID) -> [PhysicalReadingSession] {
        sessions
            .filter { $0.bookID == bookID && !$0.isDeleted }
            .sorted { $0.endedAt > $1.endedAt }
    }

    var activeSessions: [PhysicalReadingSession] {
        sessions
            .filter { !$0.isDeleted }
            .sorted { $0.endedAt > $1.endedAt }
    }

    func paceSummary(for book: PhysicalBookRecord) -> PhysicalBookPaceSummary {
        PhysicalBookLogic.paceSummary(for: book, sessions: sessions)
    }

    var overallPaceSummary: PhysicalBookPaceSummary {
        PhysicalBookLogic.overallPaceSummary(sessions: sessions)
    }

    func finishProjection(for book: PhysicalBookRecord, now: Date = Date()) -> ReadingMotivationFinishProjection? {
        PhysicalBookLogic.finishProjection(for: book, sessions: sessions, now: now)
    }

    // MARK: - Book CRUD

    @discardableResult
    func addBook(
        title: String,
        subtitle: String? = nil,
        authors: [String] = [],
        coverURL: String? = nil,
        isbn: String? = nil,
        openLibraryKey: String? = nil,
        hardcoverID: Int? = nil,
        bookDescription: String? = nil,
        seriesName: String? = nil,
        seriesPosition: String? = nil,
        publishYear: Int? = nil,
        totalPages: Int? = nil,
        currentPage: Int = 0,
        status: PhysicalBookStatus = .reading,
        now: Date = Date()
    ) -> PhysicalBookRecord {
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedAuthors = authors
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let normalizedTotal = totalPages.flatMap { $0 > 0 ? $0 : nil }
        let clampedCurrent: Int = {
            if let normalizedTotal {
                if status == .finished && currentPage == 0 {
                    return normalizedTotal
                }
                return min(max(0, currentPage), normalizedTotal)
            }
            return max(0, currentPage)
        }()

        let record = PhysicalBookRecord(
            title: cleanedTitle.isEmpty ? "Untitled Book" : cleanedTitle,
            subtitle: Self.trimmedNonEmpty(subtitle),
            authors: cleanedAuthors,
            coverURL: Self.trimmedNonEmpty(coverURL),
            isbn: Self.trimmedNonEmpty(isbn),
            openLibraryKey: Self.trimmedNonEmpty(openLibraryKey),
            hardcoverID: hardcoverID,
            bookDescription: Self.trimmedNonEmpty(bookDescription),
            seriesName: Self.trimmedNonEmpty(seriesName),
            seriesPosition: Self.trimmedNonEmpty(seriesPosition),
            publishYear: publishYear,
            totalPages: normalizedTotal,
            currentPage: clampedCurrent,
            status: status,
            createdAt: now,
            updatedAt: now,
            lastReadAt: status == .reading ? now : nil,
            finishedAt: status == .finished ? now : nil
        )
        books.insert(record, at: 0)
        if record.status == .finished {
            SessionTracker.shared.recordFinished(mediaID: record.mediaID, mediaTitle: record.title)
        }
        commitChange()
        return record
    }

    func updateBook(
        id: UUID,
        title: String? = nil,
        subtitle: String?? = nil,
        authors: [String]? = nil,
        coverURL: String?? = nil,
        isbn: String?? = nil,
        openLibraryKey: String?? = nil,
        hardcoverID: Int?? = nil,
        bookDescription: String?? = nil,
        seriesName: String?? = nil,
        seriesPosition: String?? = nil,
        publishYear: Int?? = nil,
        totalPages: Int?? = nil,
        currentPage: Int? = nil,
        status: PhysicalBookStatus? = nil,
        now: Date = Date()
    ) {
        guard let idx = books.firstIndex(where: { $0.id == id && !$0.isDeleted }) else { return }
        var book = books[idx]
        if let title {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { book.title = trimmed }
        }
        if let subtitle {
            book.subtitle = Self.trimmedNonEmpty(subtitle)
        }
        if let authors {
            book.authors = authors
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        if let coverURL {
            book.coverURL = Self.trimmedNonEmpty(coverURL)
        }
        if let isbn {
            book.isbn = Self.trimmedNonEmpty(isbn)
        }
        if let openLibraryKey {
            book.openLibraryKey = Self.trimmedNonEmpty(openLibraryKey)
        }
        if let hardcoverID {
            book.hardcoverID = hardcoverID
        }
        if let bookDescription {
            book.bookDescription = Self.trimmedNonEmpty(bookDescription)
        }
        if let seriesName {
            book.seriesName = Self.trimmedNonEmpty(seriesName)
        }
        if let seriesPosition {
            book.seriesPosition = Self.trimmedNonEmpty(seriesPosition)
        }
        if let publishYear {
            book.publishYear = publishYear
        }
        if let totalPages {
            book.totalPages = totalPages.flatMap { $0 > 0 ? $0 : nil }
        }
        if let currentPage {
            if let total = book.totalPages, total > 0 {
                book.currentPage = min(max(0, currentPage), total)
            } else {
                book.currentPage = max(0, currentPage)
            }
        }
        if let status {
            book.status = status
            if status == .finished {
                book.finishedAt = book.finishedAt ?? now
                if let total = book.totalPages, total > 0 {
                    book.currentPage = total
                }
            } else {
                book.finishedAt = nil
            }
        } else if totalPages != nil || currentPage != nil,
            let total = book.totalPages,
            total > 0,
            book.currentPage >= total
        {
            book.currentPage = total
            if book.status == .reading {
                book.status = .finished
                book.finishedAt = now
            }
        }

        book.updatedAt = now
        books[idx] = book

        if book.status == .finished {
            SessionTracker.shared.recordFinished(mediaID: book.mediaID, mediaTitle: book.title)
        } else {
            SessionTracker.shared.removeFinished(mediaID: book.mediaID)
        }
        commitChange()
    }

    private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty
        else { return nil }
        return trimmed
    }

    func deleteBook(id: UUID, now: Date = Date()) {
        guard let idx = books.firstIndex(where: { $0.id == id && !$0.isDeleted }) else { return }
        books[idx].deletedAt = now
        books[idx].updatedAt = now
        let mediaID = books[idx].mediaID

        for sIdx in sessions.indices where sessions[sIdx].bookID == id && !sessions[sIdx].isDeleted {
            sessions[sIdx].deletedAt = now
            sessions[sIdx].updatedAt = now
            SessionTracker.shared.deleteSession(id: sessions[sIdx].id)
        }
        SessionTracker.shared.removeFinished(mediaID: mediaID)

        if PhysicalTimerStore.shared.activeTimer?.bookID == id {
            PhysicalTimerStore.shared.discard()
        }
        commitChange()
    }

    // MARK: - Reading Sessions

    @discardableResult
    func logManualSession(
        bookID: UUID,
        day: PhysicalBookLogDay,
        durationSeconds: TimeInterval,
        pageMode: PhysicalPageEntryMode,
        pageValue: Int?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> PhysicalReadingSession {
        guard durationSeconds >= 30 else {
            throw PhysicalBookLogError.durationTooShort
        }
        guard let bookIdx = books.firstIndex(where: { $0.id == bookID && !$0.isDeleted }) else {
            throw PhysicalBookLogError.bookNotFound
        }
        let book = books[bookIdx]
        let bounds = PhysicalBookLogic.sessionBounds(
            for: day,
            durationSeconds: durationSeconds,
            now: now,
            calendar: calendar
        )
        guard PhysicalBookLogic.isWithinEditableWindow(date: bounds.endedAt, now: now, calendar: calendar) else {
            throw PhysicalBookLogError.outsideEditableWindow
        }

        let pages = PhysicalBookLogic.resolvePages(
            mode: pageMode,
            enteredValue: pageValue,
            previousPage: book.currentPage,
            totalPages: book.totalPages
        )
        let session = PhysicalReadingSession(
            bookID: bookID,
            startedAt: bounds.startedAt,
            endedAt: bounds.endedAt,
            durationSeconds: bounds.endedAt.timeIntervalSince(bounds.startedAt),
            startPage: pages.startPage,
            endPage: pages.endPage,
            updatedAt: now
        )
        sessions.append(session)
        applySessionAndRecomputeBook(bookIndex: bookIdx, session: session, now: now)
        commitChange()
        return session
    }

    @discardableResult
    func logTimedSession(
        bookID: UUID,
        endedAt: Date = Date(),
        durationSeconds: TimeInterval,
        pageMode: PhysicalPageEntryMode,
        pageValue: Int?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> PhysicalReadingSession {
        guard durationSeconds >= 30 else {
            throw PhysicalBookLogError.durationTooShort
        }
        guard let bookIdx = books.firstIndex(where: { $0.id == bookID && !$0.isDeleted }) else {
            throw PhysicalBookLogError.bookNotFound
        }
        let book = books[bookIdx]
        let clampedDuration = min(durationSeconds, 12 * 3600)
        // Anchor startedAt directly before endedAt by the active (non-paused) reading duration
        // so paused gaps don't distort daily attribution or average session math.
        let startedAt = endedAt.addingTimeInterval(-clampedDuration)

        guard PhysicalBookLogic.isWithinEditableWindow(date: endedAt, now: now, calendar: calendar) else {
            throw PhysicalBookLogError.outsideEditableWindow
        }

        let pages = PhysicalBookLogic.resolvePages(
            mode: pageMode,
            enteredValue: pageValue,
            previousPage: book.currentPage,
            totalPages: book.totalPages
        )
        let session = PhysicalReadingSession(
            bookID: bookID,
            startedAt: startedAt,
            endedAt: endedAt,
            durationSeconds: clampedDuration,
            startPage: pages.startPage,
            endPage: pages.endPage,
            updatedAt: now
        )
        sessions.append(session)
        applySessionAndRecomputeBook(bookIndex: bookIdx, session: session, now: now)
        commitChange()
        return session
    }

    func editSession(
        id: UUID,
        day: PhysicalBookLogDay,
        durationSeconds: TimeInterval,
        pageMode: PhysicalPageEntryMode,
        pageValue: Int?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws {
        guard durationSeconds >= 30 else {
            throw PhysicalBookLogError.durationTooShort
        }
        guard let sessionIdx = sessions.firstIndex(where: { $0.id == id && !$0.isDeleted }) else {
            throw PhysicalBookLogError.sessionNotFound
        }
        let existing = sessions[sessionIdx]
        // Strict 1-day edit window: only Today or Yesterday sessions may be edited.
        guard PhysicalBookLogic.isWithinEditableWindow(date: existing.endedAt, now: now, calendar: calendar) else {
            throw PhysicalBookLogError.outsideEditableWindow
        }
        guard let bookIdx = books.firstIndex(where: { $0.id == existing.bookID && !$0.isDeleted }) else {
            throw PhysicalBookLogError.bookNotFound
        }
        let book = books[bookIdx]
        let bounds = PhysicalBookLogic.sessionBounds(
            for: day,
            durationSeconds: durationSeconds,
            now: now,
            calendar: calendar
        )

        let baselinePage: Int = {
            if let existingStart = existing.startPage {
                return existingStart
            }
            let earlierEndPages = sessions
                .filter { $0.bookID == book.id && !$0.isDeleted && $0.id != existing.id && $0.endedAt <= existing.endedAt }
                .compactMap(\.endPage)
            return earlierEndPages.max() ?? 0
        }()

        let pages = PhysicalBookLogic.resolvePages(
            mode: pageMode,
            enteredValue: pageValue,
            previousPage: baselinePage,
            totalPages: book.totalPages
        )

        var updated = existing
        updated.startedAt = bounds.startedAt
        updated.endedAt = bounds.endedAt
        updated.durationSeconds = bounds.endedAt.timeIntervalSince(bounds.startedAt)
        updated.startPage = pages.startPage
        updated.endPage = pages.endPage
        updated.updatedAt = now
        sessions[sessionIdx] = updated

        applySessionAndRecomputeBook(
            bookIndex: bookIdx,
            session: updated,
            now: now,
            preserveExplicitCurrentPageIfNoPageSessions: false
        )
        commitChange()
    }

    /// Deleting a mistaken session is allowed anytime (even beyond the 1-day edit window).
    func deleteSession(id: UUID, now: Date = Date()) {
        guard let sessionIdx = sessions.firstIndex(where: { $0.id == id && !$0.isDeleted }) else {
            return
        }
        let bookID = sessions[sessionIdx].bookID
        sessions[sessionIdx].deletedAt = now
        sessions[sessionIdx].updatedAt = now

        SessionTracker.shared.deleteSession(id: id)

        if let bookIdx = books.firstIndex(where: { $0.id == bookID && !$0.isDeleted }) {
            let previousStatus = books[bookIdx].status
            var recomputed = PhysicalBookLogic.recomputeBook(
                books[bookIdx],
                sessions: sessions,
                now: now,
                preserveExplicitCurrentPageIfNoPageSessions: false
            )
            // If deleting this session dropped pages below totalPages on an auto-finished book,
            // move it back to Reading and clear the finished record.
            if previousStatus == .finished,
                let total = recomputed.totalPages,
                total > 0,
                recomputed.currentPage < total
            {
                recomputed.status = .reading
                recomputed.finishedAt = nil
                SessionTracker.shared.removeFinished(mediaID: recomputed.mediaID)
            }
            books[bookIdx] = recomputed
        }
        commitChange()
    }

    // MARK: - Sync Hooks

    func exportSyncDocument() -> InkampPhysicalSyncDocument {
        InkampPhysicalSyncDocument(
            updatedAt: Date(),
            books: books,
            sessions: sessions
        )
    }

    func applyMergedSyncDocument(_ document: InkampPhysicalSyncDocument) {
        books = document.books
        sessions = document.sessions
        revision &+= 1
        persist()

        let booksByID = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) })
        SessionTracker.shared.reconcilePhysicalSessions(sessions, booksByID: booksByID)
        postChangeNotifications()
    }

    // MARK: - Internal Helpers

    private func applySessionAndRecomputeBook(
        bookIndex: Int,
        session: PhysicalReadingSession,
        now: Date,
        preserveExplicitCurrentPageIfNoPageSessions: Bool = true
    ) {
        let updatedBook = PhysicalBookLogic.recomputeBook(
            books[bookIndex],
            sessions: sessions,
            now: now,
            preserveExplicitCurrentPageIfNoPageSessions: preserveExplicitCurrentPageIfNoPageSessions
        )
        books[bookIndex] = updatedBook

        let endProgress: Double? = {
            if let endPage = session.endPage, let total = updatedBook.totalPages, total > 0 {
                return min(max(Double(endPage) / Double(total), 0), 1)
            }
            return nil
        }()
        let mirrored = PRMediaSession(
            id: session.id,
            kind: .reading,
            mediaID: updatedBook.mediaID,
            mediaTitle: updatedBook.title,
            startedAt: session.startedAt,
            endedAt: session.endedAt,
            durationSeconds: session.durationSeconds,
            endProgress: endProgress
        )
        SessionTracker.shared.upsertSession(
            mirrored,
            markFinishedIfComplete: updatedBook.status == .finished
        )
        if updatedBook.status == .finished {
            SessionTracker.shared.recordFinished(
                mediaID: updatedBook.mediaID,
                mediaTitle: updatedBook.title
            )
        }
    }

    private func commitChange() {
        revision &+= 1
        persist()
        postChangeNotifications()
        PhysicalBookSyncCoordinator.shared.scheduleSyncAfterLocalChange()
    }

    private func postChangeNotifications() {
        #if os(iOS)
        NotificationCenter.default.post(name: .punkRallyPhysicalBooksDidChange, object: nil)
        NotificationCenter.default.post(name: .punkRallyHomeQueueDidChange, object: nil)
        #endif
    }

    private func load() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: booksKey),
            let decoded = try? JSONDecoder().decode([PhysicalBookRecord].self, from: data)
        {
            books = decoded
        }
        if let data = defaults.data(forKey: sessionsKey),
            let decoded = try? JSONDecoder().decode([PhysicalReadingSession].self, from: data)
        {
            sessions = decoded
        }
    }

    private func persist() {
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(books) {
            defaults.set(data, forKey: booksKey)
        }
        if let data = try? JSONEncoder().encode(sessions) {
            defaults.set(data, forKey: sessionsKey)
        }
    }
}
