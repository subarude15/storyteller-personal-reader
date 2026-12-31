//
//  PhysicalBookModels.swift
//  SilveranKit
//
//  Core models, pace calculations, and 1-day backdate rules for tracking
//  physical books read at home alongside digital ebooks and audiobooks.
//
//  SPDX-License-Identifier: AGPL-3.0-only

import Foundation

public enum PhysicalBookStatus: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case reading
    case wantToRead
    case finished
    case dnf

    public var id: String { rawValue }

    public var label: String {
        switch self {
            case .reading: return "Reading"
            case .wantToRead: return "Want to Read"
            case .finished: return "Finished"
            case .dnf: return "DNF"
        }
    }

    public var fullLabel: String {
        switch self {
            case .reading: return "Reading"
            case .wantToRead: return "Want to Read"
            case .finished: return "Finished"
            case .dnf: return "Did Not Finish"
        }
    }

    public var symbolName: String {
        switch self {
            case .reading: return "book.fill"
            case .wantToRead: return "bookmark"
            case .finished: return "checkmark.circle.fill"
            case .dnf: return "xmark.circle"
        }
    }
}

public enum PhysicalBookLogDay: String, Codable, CaseIterable, Identifiable, Sendable {
    case today
    case yesterday

    public var id: String { rawValue }

    public var label: String {
        switch self {
            case .today: return "Today"
            case .yesterday: return "Yesterday"
        }
    }
}

public enum PhysicalPageEntryMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case pageReached
    case pagesRead

    public var id: String { rawValue }

    public var label: String {
        switch self {
            case .pageReached: return "Page reached"
            case .pagesRead: return "+ Pages read"
        }
    }
}

public struct PhysicalBookRecord: Identifiable, Codable, Equatable, Sendable, Hashable {
    public static let mediaIDPrefix = "physical:"

    public var id: UUID
    public var title: String
    public var subtitle: String?
    public var authors: [String]
    public var coverURL: String?
    public var isbn: String?
    public var openLibraryKey: String?
    public var hardcoverID: Int?
    public var bookDescription: String?
    public var seriesName: String?
    public var seriesPosition: String?
    public var publishYear: Int?
    public var totalPages: Int?
    public var currentPage: Int
    public var status: PhysicalBookStatus
    public var createdAt: Date
    public var updatedAt: Date
    public var lastReadAt: Date?
    public var finishedAt: Date?
    public var deletedAt: Date?

    public init(
        id: UUID = UUID(),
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
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        lastReadAt: Date? = nil,
        finishedAt: Date? = nil,
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.authors = authors
        self.coverURL = coverURL
        self.isbn = isbn
        self.openLibraryKey = openLibraryKey
        self.hardcoverID = hardcoverID
        self.bookDescription = bookDescription
        self.seriesName = seriesName
        self.seriesPosition = seriesPosition
        self.publishYear = publishYear
        self.totalPages = totalPages
        self.currentPage = max(0, currentPage)
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastReadAt = lastReadAt
        self.finishedAt = finishedAt
        self.deletedAt = deletedAt
    }

    public var mediaID: String {
        Self.mediaIDPrefix + id.uuidString
    }

    public var isDeleted: Bool {
        deletedAt != nil
    }

    public var authorLine: String? {
        let cleaned = authors
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return cleaned.isEmpty ? nil : cleaned.joined(separator: ", ")
    }

    public var seriesDisplay: String? {
        guard let trimmedName = seriesName?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmedName.isEmpty
        else { return nil }
        if let trimmedPos = seriesPosition?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmedPos.isEmpty
        {
            return "\(trimmedName) #\(trimmedPos)"
        }
        return trimmedName
    }

    public var progressFraction: Double {
        if status == .finished { return 1.0 }
        guard let totalPages, totalPages > 0 else { return 0 }
        return min(max(Double(currentPage) / Double(totalPages), 0), 1)
    }

    public var remainingPages: Int? {
        guard let totalPages, totalPages > 0 else { return nil }
        return max(0, totalPages - currentPage)
    }

    public var progressCaption: String? {
        if let totalPages, totalPages > 0 {
            let pct = Int((progressFraction * 100).rounded())
            return "p. \(currentPage) / \(totalPages) · \(pct)%"
        }
        if currentPage > 0 {
            return "p. \(currentPage)"
        }
        return nil
    }

    public static func bookID(fromMediaID mediaID: String) -> UUID? {
        guard mediaID.hasPrefix(mediaIDPrefix) else { return nil }
        return UUID(uuidString: String(mediaID.dropFirst(mediaIDPrefix.count)))
    }
}

public struct PhysicalReadingSession: Identifiable, Codable, Equatable, Sendable, Hashable {
    public var id: UUID
    public var bookID: UUID
    public var startedAt: Date
    public var endedAt: Date
    public var durationSeconds: TimeInterval
    public var startPage: Int?
    public var endPage: Int?
    public var updatedAt: Date
    public var deletedAt: Date?

    public init(
        id: UUID = UUID(),
        bookID: UUID,
        startedAt: Date,
        endedAt: Date,
        durationSeconds: TimeInterval,
        startPage: Int? = nil,
        endPage: Int? = nil,
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.bookID = bookID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationSeconds = max(0, durationSeconds)
        self.startPage = startPage
        self.endPage = endPage
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    public var isDeleted: Bool {
        deletedAt != nil
    }

    public var pagesRead: Int? {
        guard let startPage, let endPage else { return nil }
        let delta = endPage - startPage
        return delta > 0 ? delta : nil
    }

    public var pagesPerHour: Double? {
        guard let pages = pagesRead, pages > 0, durationSeconds >= 30 else { return nil }
        return Double(pages) / (durationSeconds / 3600.0)
    }

    public var minutesPerPage: Double? {
        guard let pages = pagesRead, pages > 0, durationSeconds >= 30 else { return nil }
        return (durationSeconds / 60.0) / Double(pages)
    }
}

public struct PhysicalBookPaceSummary: Equatable, Sendable {
    public var sessionCount: Int
    public var totalSeconds: TimeInterval
    public var totalPagesRead: Int
    public var timedPagesRead: Int
    public var timedSeconds: TimeInterval
    public var remainingPages: Int?

    public var pagesPerHour: Double? {
        guard timedPagesRead > 0, timedSeconds >= 60 else { return nil }
        return Double(timedPagesRead) / (timedSeconds / 3600.0)
    }

    public var minutesPerPage: Double? {
        guard timedPagesRead > 0, timedSeconds >= 60 else { return nil }
        return (timedSeconds / 60.0) / Double(timedPagesRead)
    }

    public var estimatedRemainingSeconds: TimeInterval? {
        guard let remainingPages, remainingPages > 0, let pph = pagesPerHour, pph > 0 else {
            return nil
        }
        return (Double(remainingPages) / pph) * 3600.0
    }
}

/// Pure, testable business rules for physical book logging, pace, and backdating.
public enum PhysicalBookLogic {
    /// Allowed edit/backdate window: strictly `today` or `yesterday` in local calendar.
    /// Example: on Friday, Friday and Thursday are allowed; once Saturday begins, Thursday is locked.
    public static func isWithinEditableWindow(
        date: Date,
        now: Date = Date(),
        calendar rawCalendar: Calendar = .current
    ) -> Bool {
        let calendar = ReadingMotivationCalculations.normalizedLocalCalendar(from: rawCalendar)
        let todayStart = calendar.startOfDay(for: now)
        guard let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: todayStart),
            let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart)
        else { return false }
        return date >= yesterdayStart && date < tomorrowStart
    }

    /// Maps a chosen log day (`today` or `yesterday`) and duration into `(startedAt, endedAt)`
    /// strictly inside that local calendar day so streaks and daily totals credit the right day.
    public static func sessionBounds(
        for day: PhysicalBookLogDay,
        durationSeconds rawDuration: TimeInterval,
        now: Date = Date(),
        calendar rawCalendar: Calendar = .current
    ) -> (startedAt: Date, endedAt: Date) {
        let calendar = ReadingMotivationCalculations.normalizedLocalCalendar(from: rawCalendar)
        let duration = max(60, min(rawDuration, 12 * 3600))
        let todayStart = calendar.startOfDay(for: now)

        switch day {
            case .today:
                let clampedEnd = max(now, todayStart.addingTimeInterval(min(duration, 60)))
                let proposedStart = clampedEnd.addingTimeInterval(-duration)
                if proposedStart >= todayStart {
                    return (proposedStart, clampedEnd)
                }
                // Early-morning log longer than elapsed time today: anchor at start of today.
                let anchoredStart = todayStart
                let anchoredEnd = min(
                    anchoredStart.addingTimeInterval(duration),
                    calendar.date(byAdding: .day, value: 1, to: todayStart)?.addingTimeInterval(-1)
                        ?? clampedEnd
                )
                return (anchoredStart, anchoredEnd)

            case .yesterday:
                let yesterdayStart =
                    calendar.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart
                // Anchor inside yesterday evening (21:00 local) or latest safe end before midnight.
                let latestEnd = todayStart.addingTimeInterval(-60)
                let preferredEnd = yesterdayStart.addingTimeInterval(21 * 3600)
                let end = min(max(preferredEnd, yesterdayStart.addingTimeInterval(duration)), latestEnd)
                let start = max(yesterdayStart, end.addingTimeInterval(-duration))
                return (start, end)
        }
    }

    /// Returns `.today` or `.yesterday` if `date` falls inside the editable window, else `nil`.
    public static func editableLogDay(
        for date: Date,
        now: Date = Date(),
        calendar rawCalendar: Calendar = .current
    ) -> PhysicalBookLogDay? {
        let calendar = ReadingMotivationCalculations.normalizedLocalCalendar(from: rawCalendar)
        let todayStart = calendar.startOfDay(for: now)
        guard let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: todayStart),
            let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart)
        else { return nil }
        if date >= todayStart && date < tomorrowStart {
            return .today
        }
        if date >= yesterdayStart && date < todayStart {
            return .yesterday
        }
        return nil
    }

    /// Resolves `(startPage, endPage)` from either "Page reached" or "+ Pages read" input.
    public static func resolvePages(
        mode: PhysicalPageEntryMode,
        enteredValue: Int?,
        previousPage: Int,
        totalPages: Int?
    ) -> (startPage: Int?, endPage: Int?) {
        guard let enteredValue, enteredValue > 0 else {
            return (nil, nil)
        }
        let clampMax: (Int) -> Int = { value in
            if let totalPages, totalPages > 0 {
                return min(value, totalPages)
            }
            return value
        }
        switch mode {
            case .pageReached:
                let target = clampMax(enteredValue)
                let start = min(max(0, previousPage), target)
                return (start, target)
            case .pagesRead:
                let start = max(0, previousPage)
                let target = clampMax(start + enteredValue)
                return (start, target)
        }
    }

    /// Computes pace and ETA metrics for a single physical book from its active sessions.
    public static func paceSummary(
        for book: PhysicalBookRecord,
        sessions: [PhysicalReadingSession]
    ) -> PhysicalBookPaceSummary {
        let active = sessions.filter { $0.bookID == book.id && !$0.isDeleted && $0.durationSeconds > 0 }
        var totalSeconds: TimeInterval = 0
        var totalPagesRead = 0
        var timedPagesRead = 0
        var timedSeconds: TimeInterval = 0

        for session in active {
            totalSeconds += session.durationSeconds
            if let pages = session.pagesRead, pages > 0 {
                totalPagesRead += pages
                timedPagesRead += pages
                timedSeconds += session.durationSeconds
            }
        }

        return PhysicalBookPaceSummary(
            sessionCount: active.count,
            totalSeconds: totalSeconds,
            totalPagesRead: totalPagesRead,
            timedPagesRead: timedPagesRead,
            timedSeconds: timedSeconds,
            remainingPages: book.remainingPages
        )
    }

    /// Computes an overall pace summary across all active physical books/sessions.
    public static func overallPaceSummary(
        sessions: [PhysicalReadingSession]
    ) -> PhysicalBookPaceSummary {
        let active = sessions.filter { !$0.isDeleted && $0.durationSeconds > 0 }
        var totalSeconds: TimeInterval = 0
        var totalPagesRead = 0
        var timedPagesRead = 0
        var timedSeconds: TimeInterval = 0

        for session in active {
            totalSeconds += session.durationSeconds
            if let pages = session.pagesRead, pages > 0 {
                totalPagesRead += pages
                timedPagesRead += pages
                timedSeconds += session.durationSeconds
            }
        }

        return PhysicalBookPaceSummary(
            sessionCount: active.count,
            totalSeconds: totalSeconds,
            totalPagesRead: totalPagesRead,
            timedPagesRead: timedPagesRead,
            timedSeconds: timedSeconds,
            remainingPages: nil
        )
    }

    /// Recomputes a book's derived `currentPage`, `lastReadAt`, and automatic status transitions
    /// after adding, editing, or deleting a session.
    public static func recomputeBook(
        _ book: PhysicalBookRecord,
        sessions: [PhysicalReadingSession],
        now: Date = Date(),
        preserveExplicitCurrentPageIfNoPageSessions: Bool = true
    ) -> PhysicalBookRecord {
        var updated = book
        let active = sessions
            .filter { $0.bookID == book.id && !$0.isDeleted }
            .sorted { $0.endedAt < $1.endedAt }

        updated.lastReadAt = active.last?.endedAt

        let highestLoggedEndPage = active.compactMap(\.endPage).max()
        if let highestLoggedEndPage {
            updated.currentPage = highestLoggedEndPage
        } else if !preserveExplicitCurrentPageIfNoPageSessions {
            updated.currentPage = 0
        }

        if let total = updated.totalPages, total > 0, updated.currentPage >= total {
            updated.currentPage = total
            if updated.status != .finished && updated.status != .dnf {
                updated.status = .finished
                updated.finishedAt = updated.lastReadAt ?? now
            }
        } else if !active.isEmpty && updated.status == .wantToRead {
            updated.status = .reading
        } else if updated.status == .finished,
            let total = updated.totalPages,
            total > 0,
            updated.currentPage < total,
            !active.isEmpty
        {
            // Keep finished if user explicitly marked it, unless a deletion pulled pages back
            // below total and finishedAt matched an earlier auto-finish.
            if updated.finishedAt == nil {
                updated.status = .reading
            }
        }

        updated.updatedAt = now
        return updated
    }

    /// Computes a `ReadingMotivationFinishProjection` for a physical book from its actual
    /// logged reading pace (returns `nil` until at least one timed page session exists).
    public static func finishProjection(
        for book: PhysicalBookRecord,
        sessions: [PhysicalReadingSession],
        now: Date = Date(),
        calendar rawCalendar: Calendar = .current
    ) -> ReadingMotivationFinishProjection? {
        guard book.status == .reading else { return nil }
        let summary = paceSummary(for: book, sessions: sessions)
        guard let remainingSeconds = summary.estimatedRemainingSeconds, remainingSeconds > 0 else {
            return nil
        }
        let calendar = ReadingMotivationCalculations.normalizedLocalCalendar(from: rawCalendar)
        let todayStart = calendar.startOfDay(for: now)
        let activeForBook = sessions.filter { $0.bookID == book.id && !$0.isDeleted }
        let sampleMinutes = max(1, Int((summary.timedSeconds / 60.0).rounded()))
        let averageDailySeconds: TimeInterval = {
            let cutoff = calendar.date(byAdding: .day, value: -14, to: todayStart) ?? todayStart
            let recent = sessions.filter { !$0.isDeleted && $0.endedAt >= cutoff }
            let recentTotal = recent.reduce(0.0) { $0 + $1.durationSeconds }
            let distinctDays = Set(recent.map { calendar.startOfDay(for: $0.endedAt) }).count
            guard distinctDays > 0 else { return 30 * 60 }
            return max(10 * 60, recentTotal / Double(distinctDays))
        }()

        let projectedDays = max(1, Int(ceil(remainingSeconds / averageDailySeconds)))
        let projectedDate =
            calendar.date(byAdding: .day, value: max(0, projectedDays - 1), to: todayStart) ?? now

        return .estimate(
            date: projectedDate,
            basis: "Based on \(activeForBook.count) logged session\(activeForBook.count == 1 ? "" : "s") (\(sampleMinutes) min)"
        )
    }
}
