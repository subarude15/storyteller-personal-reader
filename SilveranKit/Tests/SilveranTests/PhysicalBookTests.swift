import Foundation
import SilveranKit
import Testing

@Suite("PhysicalBookTracking")
struct PhysicalBookTests {
    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        let comps = DateComponents(
            timeZone: TimeZone(secondsFromGMT: 0),
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        )
        return utcCalendar.date(from: comps)!
    }

    // MARK: - 1-Day Backdate Window

    @Test func backdateWindowAllowsTodayAndYesterdayLocksEarlier() {
        // Friday 8:00 PM
        let fridayEvening = date(2026, 12, 18, 20, 0)
        let fridayMorning = date(2026, 12, 18, 8, 30)
        let thursdayNight = date(2026, 12, 17, 22, 15)
        let thursdayMidnight = date(2026, 12, 17, 0, 0)
        let wednesdayLate = date(2026, 12, 16, 23, 59)

        #expect(PhysicalBookLogic.isWithinEditableWindow(date: fridayMorning, now: fridayEvening, calendar: utcCalendar))
        #expect(PhysicalBookLogic.isWithinEditableWindow(date: thursdayNight, now: fridayEvening, calendar: utcCalendar))
        #expect(PhysicalBookLogic.isWithinEditableWindow(date: thursdayMidnight, now: fridayEvening, calendar: utcCalendar))
        #expect(!PhysicalBookLogic.isWithinEditableWindow(date: wednesdayLate, now: fridayEvening, calendar: utcCalendar))

        #expect(PhysicalBookLogic.editableLogDay(for: fridayMorning, now: fridayEvening, calendar: utcCalendar) == .today)
        #expect(PhysicalBookLogic.editableLogDay(for: thursdayNight, now: fridayEvening, calendar: utcCalendar) == .yesterday)
        #expect(PhysicalBookLogic.editableLogDay(for: wednesdayLate, now: fridayEvening, calendar: utcCalendar) == nil)
    }

    @Test func midnightRolloverLocksThursdayOnceSaturdayBegins() {
        let saturdayJustAfterMidnight = date(2026, 12, 19, 0, 1)
        let thursdayLate = date(2026, 12, 17, 23, 59)
        let fridayEvening = date(2026, 12, 18, 20, 0)

        #expect(!PhysicalBookLogic.isWithinEditableWindow(date: thursdayLate, now: saturdayJustAfterMidnight, calendar: utcCalendar))
        #expect(PhysicalBookLogic.isWithinEditableWindow(date: fridayEvening, now: saturdayJustAfterMidnight, calendar: utcCalendar))
    }

    @Test func sessionBoundsStayStrictlyInsideTargetLocalDay() {
        // 12:10 AM today, logging 45 min for today and 30 min for yesterday.
        let earlyMorning = date(2026, 12, 19, 0, 10)
        let todayStart = date(2026, 12, 19, 0, 0)
        let yesterdayStart = date(2026, 12, 18, 0, 0)

        let todayBounds = PhysicalBookLogic.sessionBounds(
            for: .today,
            durationSeconds: 45 * 60,
            now: earlyMorning,
            calendar: utcCalendar
        )
        #expect(todayBounds.startedAt >= todayStart)
        #expect(todayBounds.endedAt.timeIntervalSince(todayBounds.startedAt) == 45 * 60)
        #expect(utcCalendar.isDate(todayBounds.endedAt, inSameDayAs: todayStart))

        let yesterdayBounds = PhysicalBookLogic.sessionBounds(
            for: .yesterday,
            durationSeconds: 30 * 60,
            now: earlyMorning,
            calendar: utcCalendar
        )
        #expect(yesterdayBounds.startedAt >= yesterdayStart)
        #expect(yesterdayBounds.endedAt < todayStart)
        #expect(yesterdayBounds.endedAt.timeIntervalSince(yesterdayBounds.startedAt) == 30 * 60)
        #expect(utcCalendar.isDate(yesterdayBounds.endedAt, inSameDayAs: yesterdayStart))
    }

    // MARK: - Page Resolution

    @Test func resolvePagesHandlesBothModesAndClampsToTotal() {
        let reached = PhysicalBookLogic.resolvePages(
            mode: .pageReached,
            enteredValue: 85,
            previousPage: 50,
            totalPages: 300
        )
        #expect(reached.startPage == 50)
        #expect(reached.endPage == 85)

        let added = PhysicalBookLogic.resolvePages(
            mode: .pagesRead,
            enteredValue: 40,
            previousPage: 280,
            totalPages: 300
        )
        #expect(added.startPage == 280)
        #expect(added.endPage == 300)

        let optional = PhysicalBookLogic.resolvePages(
            mode: .pageReached,
            enteredValue: nil,
            previousPage: 50,
            totalPages: 300
        )
        #expect(optional.startPage == nil)
        #expect(optional.endPage == nil)
    }

    // MARK: - Pace, ETA & Recompute

    @Test func paceSummaryAndFinishTonightProjection() {
        let now = date(2026, 12, 19, 19, 0)
        let book = PhysicalBookRecord(
            title: "Dune",
            authors: ["Frank Herbert"],
            totalPages: 120,
            currentPage: 100,
            status: .reading
        )
        // Session 1: 60 pages in 60 min (60 p/hr)
        // Session 2: 40 pages in 60 min (40 p/hr) -> combined 100 pages in 2 hours = 50 p/hr
        // Session 3: 30 min without pages -> adds to totalSeconds (150 min) without skewing timed pace
        let s1 = PhysicalReadingSession(
            bookID: book.id,
            startedAt: date(2026, 12, 18, 19, 0),
            endedAt: date(2026, 12, 18, 20, 0),
            durationSeconds: 3600,
            startPage: 0,
            endPage: 60
        )
        let s2 = PhysicalReadingSession(
            bookID: book.id,
            startedAt: date(2026, 12, 19, 17, 0),
            endedAt: date(2026, 12, 19, 18, 0),
            durationSeconds: 3600,
            startPage: 60,
            endPage: 100
        )
        let s3 = PhysicalReadingSession(
            bookID: book.id,
            startedAt: date(2026, 12, 19, 18, 0),
            endedAt: date(2026, 12, 19, 18, 30),
            durationSeconds: 1800,
            startPage: nil,
            endPage: nil
        )

        let summary = PhysicalBookLogic.paceSummary(for: book, sessions: [s1, s2, s3])
        #expect(summary.sessionCount == 3)
        #expect(summary.totalSeconds == 9000)
        #expect(summary.totalPagesRead == 100)
        #expect(summary.pagesPerHour == 50.0)
        #expect(summary.minutesPerPage == 1.2)
        // 20 pages left at 50 p/hr = 0.4 hr = 1440s (24 min)
        #expect(summary.estimatedRemainingSeconds == 1440)

        let projection = PhysicalBookLogic.finishProjection(
            for: book,
            sessions: [s1, s2, s3],
            now: now,
            calendar: utcCalendar
        )
        if case .estimate(let projectedDate, _) = projection {
            #expect(utcCalendar.isDate(projectedDate, inSameDayAs: now))
        } else {
            Issue.record("Expected estimate projection for remaining pages")
        }
    }

    @Test func recomputeBookTransitionsStatusAndRecoversAfterDelete() {
        let t1 = date(2026, 12, 18, 20, 0)
        let t2 = date(2026, 12, 19, 20, 0)
        let book = PhysicalBookRecord(
            title: "Project Hail Mary",
            totalPages: 200,
            currentPage: 0,
            status: .wantToRead
        )

        let s1 = PhysicalReadingSession(
            bookID: book.id,
            startedAt: t1.addingTimeInterval(-1800),
            endedAt: t1,
            durationSeconds: 1800,
            startPage: 0,
            endPage: 60
        )
        let afterFirst = PhysicalBookLogic.recomputeBook(book, sessions: [s1], now: t1)
        #expect(afterFirst.status == .reading)
        #expect(afterFirst.currentPage == 60)

        let s2 = PhysicalReadingSession(
            bookID: book.id,
            startedAt: t2.addingTimeInterval(-3600),
            endedAt: t2,
            durationSeconds: 3600,
            startPage: 60,
            endPage: 200
        )
        let afterFinish = PhysicalBookLogic.recomputeBook(afterFirst, sessions: [s1, s2], now: t2)
        #expect(afterFinish.status == .finished)
        #expect(afterFinish.currentPage == 200)

        var deletedS2 = s2
        deletedS2.deletedAt = t2.addingTimeInterval(60)
        let afterDelete = PhysicalBookLogic.recomputeBook(
            afterFinish,
            sessions: [s1, deletedS2],
            now: t2.addingTimeInterval(60),
            preserveExplicitCurrentPageIfNoPageSessions: false
        )
        #expect(afterDelete.currentPage == 60)
    }

    // MARK: - Sync Merge & Tombstones

    @Test func physicalSyncMergeLWWAndTombstoneRoundTrip() throws {
        let bookID = UUID()
        let sessionID = UUID()
        let t1 = date(2026, 12, 18, 12, 0)
        let t2 = date(2026, 12, 18, 13, 0)

        let localBook = PhysicalBookRecord(
            id: bookID,
            title: "The Deep",
            totalPages: 320,
            currentPage: 40,
            status: .reading,
            updatedAt: t1
        )
        let remoteBook = PhysicalBookRecord(
            id: bookID,
            title: "The Deep",
            totalPages: 320,
            currentPage: 95,
            status: .reading,
            updatedAt: t2
        )

        let localSession = PhysicalReadingSession(
            id: sessionID,
            bookID: bookID,
            startedAt: t1.addingTimeInterval(-1800),
            endedAt: t1,
            durationSeconds: 1800,
            startPage: 0,
            endPage: 40,
            updatedAt: t1
        )
        var remoteDeletedSession = localSession
        remoteDeletedSession.deletedAt = t2
        remoteDeletedSession.updatedAt = t2

        let localDoc = InkampPhysicalSyncDocument(
            updatedAt: t1,
            books: [localBook],
            sessions: [localSession]
        )
        let remoteDoc = InkampPhysicalSyncDocument(
            updatedAt: t2,
            books: [remoteBook],
            sessions: [remoteDeletedSession]
        )

        let merged = PhysicalBookSyncMerge.mergeDocuments(local: localDoc, remote: remoteDoc)
        #expect(merged.books.count == 1)
        #expect(merged.books[0].currentPage == 95)
        #expect(merged.sessions.count == 1)
        #expect(merged.sessions[0].isDeleted)

        let encoded = try PhysicalBookSyncMerge.encodeDescription(merged)
        let decoded = try PhysicalBookSyncMerge.decodeDescription(encoded)
        #expect(decoded.books.count == 1)
        #expect(decoded.books[0].currentPage == 95)
        #expect(decoded.sessions.count == 1)
        #expect(decoded.sessions[0].isDeleted)
    }

    @Test func statsSyncMergeRespectsTombstonesAndDecodesLegacyPayload() throws {
        let keptID = UUID()
        let deletedID = UUID()
        let now = date(2026, 12, 19, 10, 0)

        let kept = InkampStatsSessionRecord(
            id: keptID,
            kind: .reading,
            mediaID: "physical:abc",
            mediaTitle: "Print Book",
            startedAt: now.addingTimeInterval(-1800),
            endedAt: now,
            durationSeconds: 1800
        )
        let deleted = InkampStatsSessionRecord(
            id: deletedID,
            kind: .reading,
            mediaID: "physical:abc",
            mediaTitle: "Print Book",
            startedAt: now.addingTimeInterval(-3600),
            endedAt: now.addingTimeInterval(-1800),
            durationSeconds: 1800
        )

        let localDoc = InkampStatsSyncDocument(
            updatedAt: now,
            sessions: [kept],
            finished: [],
            deletedSessionIDs: [deletedID]
        )
        let remoteDoc = InkampStatsSyncDocument(
            updatedAt: now,
            sessions: [kept, deleted],
            finished: [],
            deletedSessionIDs: []
        )

        let merged = StatsSyncMerge.mergeDocuments(local: localDoc, remote: remoteDoc)
        #expect(merged.sessions.map(\.id) == [keptID])
        #expect(merged.deletedSessionIDs == [deletedID])

        // Backward-compatibility: decode legacy JSON without `deletedSessionIDs` key.
        let legacyJSON = """
        {"schemaVersion":1,"updatedAt":"2026-12-19T10:00:00Z","sessions":[],"finished":[]}
        """
        let decodedLegacy = try StatsSyncMerge.decodeDescription(legacyJSON)
        #expect(decodedLegacy.deletedSessionIDs.isEmpty)
    }

    @Test func physicalRecordDecodesLegacyJSONAndRoundTripsRichMetadata() throws {
        let bookID = UUID()
        let legacyJSON = """
        {
          "id": "\(bookID.uuidString)",
          "title": "The Passage",
          "authors": ["Justin Cronin"],
          "currentPage": 120,
          "status": "reading",
          "createdAt": "2026-12-18T12:00:00Z",
          "updatedAt": "2026-12-19T12:00:00Z"
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let legacy = try decoder.decode(PhysicalBookRecord.self, from: Data(legacyJSON.utf8))
        #expect(legacy.id == bookID)
        #expect(legacy.subtitle == nil)
        #expect(legacy.bookDescription == nil)
        #expect(legacy.seriesName == nil)
        #expect(legacy.seriesPosition == nil)
        #expect(legacy.publishYear == nil)
        #expect(legacy.seriesDisplay == nil)

        let rich = PhysicalBookRecord(
            id: bookID,
            title: "The Passage",
            subtitle: "A Novel",
            authors: ["Justin Cronin"],
            coverURL: "https://covers.example.com/passage.jpg",
            isbn: "9780345504968",
            bookDescription: "An epic thriller.",
            seriesName: "The Passage Trilogy",
            seriesPosition: "1",
            publishYear: 2010,
            totalPages: 766,
            currentPage: 120,
            status: .reading,
            createdAt: date(2026, 12, 18, 12, 0),
            updatedAt: date(2026, 12, 19, 13, 0)
        )
        #expect(rich.seriesDisplay == "The Passage Trilogy #1")

        let doc = InkampPhysicalSyncDocument(
            updatedAt: date(2026, 12, 19, 13, 0),
            books: [rich],
            sessions: []
        )
        let encoded = try PhysicalBookSyncMerge.encodeDescription(doc)
        let decoded = try PhysicalBookSyncMerge.decodeDescription(encoded)
        #expect(decoded.books.count == 1)
        let roundTripped = decoded.books[0]
        #expect(roundTripped.subtitle == "A Novel")
        #expect(roundTripped.bookDescription == "An epic thriller.")
        #expect(roundTripped.seriesName == "The Passage Trilogy")
        #expect(roundTripped.seriesPosition == "1")
        #expect(roundTripped.publishYear == 2010)
        #expect(roundTripped.seriesDisplay == "The Passage Trilogy #1")
    }
}
