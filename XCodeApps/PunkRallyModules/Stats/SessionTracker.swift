//
//  SessionTracker.swift
//  ink+amp
//
//  Ported from Enve Book Player (AGPL-3.0-only):
//  https://github.com/opisaac9001/Enve-Book-Player
//  Original: ios/enve/Services/ListeningStats/ListeningStatsTracker.swift
//  Modifications: local-only; no Audiobookshelf progress sync; wired to
//  Silveran player/reader via PunkRallyStatsEvents + SessionTrackerWiring.
//
//  SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Observation
import SilveranAppleWidgets
import SilveranKit

/// Tracks reading/listening sessions locally and computes home/Stats aggregates.
/// Local recording always works offline; `StatsSyncCoordinator` merges a shared
/// Storyteller blob (same account as progress sync) so phone ↔ iPad share totals.
@MainActor
@Observable
final class SessionTracker {
    static let shared = SessionTracker()

    private let sessionsKey = "punkRally.stats.sessions.v1"
    private let finishedKey = "punkRally.stats.finished.v1"
    private let streakDaysKey = "punkRally.stats.streakDays.v2"
    private let legacyStreakDaysKey = "punkRally.stats.streakDays.v1"
    private let activeSessionKey = "punkRally.stats.activeSession.v1"
    private let deletedSessionsKey = "punkRally.stats.deletedSessions.v1"

    private var sessions: [PRMediaSession] = []
    private var finished: [PRFinishedBook] = []
    private var archivedActivityDays: Set<ReadingMotivationActivityDay> = []
    private var deletedSessionIDs: Set<UUID> = []

    /// Bumped whenever aggregates change so SwiftUI refreshes.
    private(set) var revision: Int = 0

    /// Active (unclosed) session, if any.
    private var activeSession: PRMediaSession?

    private var saveTask: Task<Void, Never>?
    /// Session-owned motivation cadence (streak publish + optional reminders).
    /// Not Home-owned. Cancelled on end, including under-30s short sessions.
    private var motivationReconcileTask: Task<Void, Never>?
    /// Last streak & goal values pushed to the Continue/Streak widgets from this process.
    private var lastPublishedWidgetStreakDays: Int?
    private var lastPublishedWidgetStreakDayKey: String?
    private var lastPublishedWidgetTodayMinutes: Int?
    private var lastPublishedWidgetGoalMinutes: Int?

    private init() {
        load()
    }

    // MARK: - Public API

    var activeSessionKind: PRMediaSession.Kind? {
        activeSession?.kind
    }

    var allSessions: [PRMediaSession] {
        sessions
    }

    var allFinished: [PRFinishedBook] {
        finished
    }

    /// Shared calculation input, including the active session's real elapsed time.
    func motivationSessionRecords(at now: Date = Date()) -> [InkampStatsSessionRecord] {
        var records = sessions.map(Self.toSyncSession)
        if let activeSession, ReadingMotivationCalculations.isRecordableSession(
            duration: now.timeIntervalSince(activeSession.startedAt)
        ) {
            records.append(
                InkampStatsSessionRecord(
                    id: activeSession.id,
                    kind: activeSession.kind == .reading ? .reading : .listening,
                    mediaID: activeSession.mediaID,
                    mediaTitle: activeSession.mediaTitle,
                    startedAt: activeSession.startedAt,
                    endedAt: now,
                    durationSeconds: now.timeIntervalSince(activeSession.startedAt),
                    endProgress: activeSession.endProgress,
                    medium: activeSession.medium
                )
            )
        }
        return records
    }

    func motivationArchivedActivityDays() -> [ReadingMotivationActivityDay] {
        archivedActivityDays.sorted { $0.id < $1.id }
    }

    /// Begin a session for a media item.
    func startSession(
        kind: PRMediaSession.Kind,
        mediaID: String,
        mediaTitle: String,
        medium: String? = nil
    ) {
        if let active = activeSession, active.mediaID == mediaID, active.kind == kind {
            return
        }
        closeActiveIfNeeded()
        activeSession = PRMediaSession(
            kind: kind,
            mediaID: mediaID,
            mediaTitle: mediaTitle,
            startedAt: Date(),
            medium: medium
        )
        revision &+= 1
        startMotivationCadenceLoopIfNeeded()
    }

    /// End the active session and record its duration.
    /// When `mediaID` is set, only ends if it matches the active session (avoids
    /// races when a book card dismiss overlaps a newly started podcast).
    func endSession(mediaID: String? = nil, progress: Double? = nil) {
        guard let active = activeSession else { return }
        if let mediaID, active.mediaID != mediaID { return }
        let ended = Date()
        let duration = ended.timeIntervalSince(active.startedAt)

        // Only record sessions of meaningful length (≥ 30 seconds).
        guard ReadingMotivationCalculations.isRecordableSession(duration: duration) else {
            activeSession = nil
            clearActiveSessionCheckpoint()
            revision &+= 1
            stopMotivationCadenceLoopAndRefresh(publishStreak: false)
            return
        }

        var session = active
        session.endedAt = ended
        session.durationSeconds = duration
        session.endProgress = progress
        sessions.append(session)
        activeSession = nil
        clearActiveSessionCheckpoint()

        if let progress, progress >= 0.95 {
            recordFinished(mediaID: session.mediaID, mediaTitle: session.mediaTitle)
        }
        revision &+= 1
        saveTask?.cancel()
        persist()
        StatsSyncCoordinator.shared.scheduleSyncAfterLocalChange()
        stopMotivationCadenceLoopAndRefresh(publishStreak: true)
    }

    /// Persist a crash/termination recovery checkpoint for the live session.
    /// Recovered into `sessions` on next launch if iOS kills the app before `endSession()`.
    func checkpointActiveSession(now: Date = Date()) {
        guard let active = activeSession else { return }
        let duration = now.timeIntervalSince(active.startedAt)
        guard ReadingMotivationCalculations.isRecordableSession(duration: duration) else {
            return
        }
        var checkpoint = active
        checkpoint.endedAt = now
        checkpoint.durationSeconds = duration
        if let data = try? JSONEncoder().encode(checkpoint) {
            UserDefaults.standard.set(data, forKey: activeSessionKey)
        }
    }

    /// Insert or update a completed session (e.g. physical book reading logs or edits).
    func upsertSession(_ session: PRMediaSession, markFinishedIfComplete: Bool = true) {
        guard ReadingMotivationCalculations.isRecordableSession(duration: session.durationSeconds) else {
            return
        }
        deletedSessionIDs.remove(session.id)
        if let idx = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[idx] = session
        } else {
            sessions.append(session)
        }
        if markFinishedIfComplete, let progress = session.endProgress, progress >= 0.95,
            !finished.contains(where: { $0.mediaID == session.mediaID })
        {
            finished.append(
                PRFinishedBook(
                    mediaID: session.mediaID,
                    mediaTitle: session.mediaTitle,
                    finishedAt: session.endedAt
                )
            )
        }
        revision &+= 1
        scheduleSave()
        StatsSyncCoordinator.shared.scheduleSyncAfterLocalChange()
        publishAuthoritativeStreakIfNeeded(force: true)
        Task { await ReadingMotivationStore.shared.refreshNotifications() }
    }

    /// Delete a previously recorded session and record a sync tombstone so remote
    /// devices don't resurrect it on the next merge.
    func deleteSession(id: UUID) {
        let removed = sessions.contains(where: { $0.id == id })
        sessions.removeAll { $0.id == id }
        let insertedTombstone = deletedSessionIDs.insert(id).inserted
        guard removed || insertedTombstone else { return }
        revision &+= 1
        scheduleSave()
        StatsSyncCoordinator.shared.scheduleSyncAfterLocalChange()
        publishAuthoritativeStreakIfNeeded(force: true)
        Task { await ReadingMotivationStore.shared.refreshNotifications() }
    }

    /// Remove a finished record if a mistaken session deletion or manual status change
    /// moves a physical book back out of `.finished`.
    func removeFinished(mediaID: String) {
        guard finished.contains(where: { $0.mediaID == mediaID }) else { return }
        finished.removeAll { $0.mediaID == mediaID }
        revision &+= 1
        scheduleSave()
        StatsSyncCoordinator.shared.scheduleSyncAfterLocalChange()
        Task { await ReadingMotivationStore.shared.refreshNotifications() }
    }

    /// Reconcile mirrored physical book sessions into the Stats ledger after a remote
    /// `.inkamp.physical.v1` sync merge without double-counting (matched by session UUID).
    func reconcilePhysicalSessions(
        _ physicalSessions: [PhysicalReadingSession],
        booksByID: [UUID: PhysicalBookRecord]
    ) {
        var changed = false

        for item in physicalSessions {
            let book = booksByID[item.bookID]
            let isRemoved = item.isDeleted || (book?.isDeleted ?? false)
            if isRemoved || !ReadingMotivationCalculations.isRecordableSession(duration: item.durationSeconds) {
                if sessions.contains(where: { $0.id == item.id }) {
                    sessions.removeAll { $0.id == item.id }
                    changed = true
                }
                if isRemoved && deletedSessionIDs.insert(item.id).inserted {
                    changed = true
                }
                continue
            }

            guard let book else { continue }
            let endProgress: Double? = {
                if let endPage = item.endPage, let total = book.totalPages, total > 0 {
                    return min(max(Double(endPage) / Double(total), 0), 1)
                }
                return nil
            }()
            let mirrored = PRMediaSession(
                id: item.id,
                kind: .reading,
                mediaID: book.mediaID,
                mediaTitle: book.title,
                startedAt: item.startedAt,
                endedAt: item.endedAt,
                durationSeconds: item.durationSeconds,
                endProgress: endProgress
            )
            if deletedSessionIDs.remove(item.id) != nil {
                changed = true
            }
            if let idx = sessions.firstIndex(where: { $0.id == item.id }) {
                if sessions[idx] != mirrored {
                    sessions[idx] = mirrored
                    changed = true
                }
            } else {
                sessions.append(mirrored)
                changed = true
            }
        }

        for book in booksByID.values {
            if !book.isDeleted && book.status == .finished {
                if !finished.contains(where: { $0.mediaID == book.mediaID }) {
                    finished.append(
                        PRFinishedBook(
                            mediaID: book.mediaID,
                            mediaTitle: book.title,
                            finishedAt: book.finishedAt ?? book.updatedAt
                        )
                    )
                    changed = true
                }
            } else if book.isDeleted || book.status != .finished {
                if finished.contains(where: { $0.mediaID == book.mediaID }) {
                    finished.removeAll { $0.mediaID == book.mediaID }
                    changed = true
                }
            }
        }

        guard changed else { return }
        revision &+= 1
        persist()
        publishAuthoritativeStreakIfNeeded(force: true)
        StatsSyncCoordinator.shared.scheduleSyncAfterLocalChange()
        Task { await ReadingMotivationStore.shared.refreshNotifications() }
    }

    /// Restart periodic motivation cadence when an active session survives
    /// foreground restore or notification opt-in mid-session.
    func syncMotivationReconcileLoop() {
        if activeSession != nil {
            startMotivationCadenceLoopIfNeeded()
            checkpointActiveSession()
            // Foreground restore: publish immediately if already retained.
            publishAuthoritativeStreakIfNeeded()
        } else {
            motivationReconcileTask?.cancel()
            motivationReconcileTask = nil
        }
    }

    /// Title for an in-flight or recent session (podcast finish labeling).
    func activeMediaTitle(for mediaID: String) -> String? {
        if let active = activeSession, active.mediaID == mediaID {
            return active.mediaTitle
        }
        return sessions.last(where: { $0.mediaID == mediaID })?.mediaTitle
    }

    /// Note that a book finished (progress hit 100%).
    func recordFinished(mediaID: String, mediaTitle: String) {
        guard !finished.contains(where: { $0.mediaID == mediaID }) else { return }
        finished.append(PRFinishedBook(mediaID: mediaID, mediaTitle: mediaTitle, finishedAt: Date()))
        revision &+= 1
        scheduleSave()
        StatsSyncCoordinator.shared.scheduleSyncAfterLocalChange()
        Task { await ReadingMotivationStore.shared.refreshNotifications() }
    }

    /// Export local ledger for Storyteller Stats blob.
    func exportSyncDocument() -> InkampStatsSyncDocument {
        InkampStatsSyncDocument(
            updatedAt: Date(),
            sessions: sessions.map(Self.toSyncSession),
            finished: finished.map(Self.toSyncFinished),
            deletedSessionIDs: deletedSessionIDs.sorted { $0.uuidString < $1.uuidString }
        )
    }

    /// Apply merged remote∪local document. Caller already ran StatsSyncMerge.
    func applyMergedSyncDocument(_ document: InkampStatsSyncDocument) {
        deletedSessionIDs = Set(document.deletedSessionIDs)
        sessions = document.sessions
            .filter { !deletedSessionIDs.contains($0.id) }
            .map(Self.fromSyncSession)
        finished = document.finished.map(Self.fromSyncFinished)
        revision &+= 1
        persist()
        publishAuthoritativeStreakIfNeeded(force: true)
        Task { await ReadingMotivationStore.shared.refreshNotifications() }
    }

    /// Prune sessions older than 1 year to keep storage small.
    func pruneOldSessions() {
        let now = Date()
        let calendar = ReadingMotivationCalculations.normalizedLocalCalendar(from: .current)
        let cutoff = calendar.date(byAdding: .year, value: -1, to: now) ?? now
        archivedActivityDays = ReadingMotivationCalculations.archiveExpiredActivityDays(
            sessions: sessions.map(Self.toSyncSession),
            before: cutoff,
            existing: archivedActivityDays,
            calendar: calendar,
            now: now
        )
        sessions.removeAll { $0.endedAt < cutoff }
        persist()
    }

    /// Compute the full stats snapshot (includes live active session time).
    var snapshot: PRStatsSnapshot {
        let calendar = ReadingMotivationCalculations.normalizedLocalCalendar(from: .current)
        let now = Date()
        let records = motivationSessionRecords(at: now)
        let days = ReadingMotivationCalculations.dailyTotals(
            sessions: records, calendar: calendar, now: now
        )
        let today = calendar.startOfDay(for: now)
        let todaySeconds = days.first(where: { $0.day == today })?.seconds ?? 0
        let weekSeconds = ReadingMotivationCalculations.weeklyReceipt(
            sessions: records,
            finished: finished.map(Self.toSyncFinished),
            weekOffset: 0,
            calendar: calendar,
            now: now
        ).seconds
        let streaks = ReadingMotivationCalculations.streaks(
            sessions: records,
            calendar: calendar,
            now: now,
            archivedActivityDays: motivationArchivedActivityDays()
        )
        let streakDays = streaks.current
        let longestStreakDays = streaks.longest

        let thirtyDaysAgo = calendar.date(byAdding: .day, value: -30, to: now) ?? now
        let finished30d = finished.filter { $0.finishedAt >= thirtyDaysAgo }.count

        let monthStart = calendar.startOfDay(for: thirtyDaysAgo)
        let monthSeconds = days.filter { $0.day >= monthStart }.reduce(0) { $0 + $1.seconds }
        let activeBooks30d = Set(records.filter { $0.endedAt >= thirtyDaysAgo }.map(\.mediaID)).count

        let allDurations = records.compactMap { session -> TimeInterval? in
            let span = session.endedAt.timeIntervalSince(session.startedAt)
            guard session.durationSeconds.isFinite, session.durationSeconds > 0, span > 0 else { return nil }
            return min(session.durationSeconds, span)
        }
        let avgSession = allDurations.isEmpty
            ? 0
            : allDurations.reduce(0, +) / Double(allDurations.count)

        let recentDays = (0..<7).reversed().map { offset -> PRDailyAggregate in
            let day = calendar.date(byAdding: .day, value: -offset, to: today) ?? today
            let activity = days.first(where: { $0.day == day })
            return PRDailyAggregate(
                day: day,
                listenSeconds: activity?.listeningSeconds ?? 0,
                readSeconds: activity?.readingSeconds ?? 0
            )
        }

        return PRStatsSnapshot(
            todaySeconds: todaySeconds,
            weekSeconds: weekSeconds,
            monthSeconds: monthSeconds,
            streakDays: streakDays,
            longestStreakDays: longestStreakDays,
            finishedBooks30d: finished30d,
            activeBooks30d: activeBooks30d,
            averageSessionSeconds: avgSession,
            recentDays: recentDays
        )
    }

    // MARK: - Persistence

    private func load() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: sessionsKey),
            let decoded = try? JSONDecoder().decode([PRMediaSession].self, from: data)
        {
            sessions = decoded
        }
        if let data = defaults.data(forKey: finishedKey),
            let decoded = try? JSONDecoder().decode([PRFinishedBook].self, from: data)
        {
            finished = decoded
        }
        if let data = defaults.data(forKey: deletedSessionsKey),
            let decoded = try? JSONDecoder().decode(Set<UUID>.self, from: data)
        {
            deletedSessionIDs = decoded
        }
        if let data = defaults.data(forKey: streakDaysKey),
            let decoded = try? JSONDecoder().decode(Set<ReadingMotivationActivityDay>.self, from: data)
        {
            archivedActivityDays = decoded
        } else if let data = defaults.data(forKey: legacyStreakDaysKey),
            let legacy = try? JSONDecoder().decode(Set<Date>.self, from: data)
        {
            let now = Date()
            let calendar = ReadingMotivationCalculations.normalizedLocalCalendar(from: .current)
            let cutoff = calendar.date(byAdding: .year, value: -1, to: now) ?? now
            archivedActivityDays = ReadingMotivationCalculations.migrateLegacyActivityDays(
                staleDates: legacy,
                sessions: sessions.map(Self.toSyncSession),
                before: cutoff,
                calendar: calendar,
                now: now
            )
            persist()
            defaults.removeObject(forKey: legacyStreakDaysKey)
        }
        // Recover any session that was in progress when iOS suspended/terminated the app.
        if let data = defaults.data(forKey: activeSessionKey) {
            defaults.removeObject(forKey: activeSessionKey)
            if let recovered = try? JSONDecoder().decode(PRMediaSession.self, from: data),
                ReadingMotivationCalculations.isRecordableSession(
                    duration: recovered.durationSeconds
                ),
                !sessions.contains(where: { $0.id == recovered.id })
            {
                sessions.append(recovered)
                persist()
            }
        }
    }

    private func clearActiveSessionCheckpoint() {
        UserDefaults.standard.removeObject(forKey: activeSessionKey)
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.25))
            self?.persist()
        }
    }

    private func persist() {
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(sessions) {
            defaults.set(data, forKey: sessionsKey)
        }
        if let data = try? JSONEncoder().encode(finished) {
            defaults.set(data, forKey: finishedKey)
        }
        if let data = try? JSONEncoder().encode(archivedActivityDays) {
            defaults.set(data, forKey: streakDaysKey)
        }
        if let data = try? JSONEncoder().encode(deletedSessionIDs) {
            defaults.set(data, forKey: deletedSessionsKey)
        }
    }

    // MARK: - Helpers

    private func closeActiveIfNeeded() {
        guard activeSession != nil else { return }
        endSession()
    }

    private func startMotivationCadenceLoopIfNeeded() {
        motivationReconcileTask?.cancel()
        guard ReadingMotivationActiveSessionReconcilePolicy.shouldRunCadence(
            hasActiveSession: activeSession != nil
        ) else {
            motivationReconcileTask = nil
            return
        }
        motivationReconcileTask = Task { @MainActor [weak self] in
            let interval = ReadingMotivationActiveSessionReconcilePolicy.tickIntervalSeconds
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard let self, !Task.isCancelled else { return }
                guard ReadingMotivationActiveSessionReconcilePolicy.shouldRunCadence(
                    hasActiveSession: self.activeSession != nil
                ) else { return }
                self.checkpointActiveSession()
                self.revision &+= 1
                // Authoritative streak at retention / day change — independent of reminders.
                self.publishAuthoritativeStreakIfNeeded()
                if ReadingMotivationActiveSessionReconcilePolicy.shouldReconcileNotificationsOnTick(
                    notificationsEnabled: ReadingMotivationStore.shared.settings.notificationsEnabled
                ) {
                    // Uses motivationSessionRecords(at:) live elapsed via refresh path.
                    await ReadingMotivationStore.shared.refreshNotifications()
                }
            }
        }
    }

    private func stopMotivationCadenceLoopAndRefresh(publishStreak: Bool) {
        motivationReconcileTask?.cancel()
        motivationReconcileTask = nil
        if publishStreak {
            publishAuthoritativeStreakIfNeeded()
        }
        Task { await ReadingMotivationStore.shared.refreshNotifications() }
    }

    func currentWidgetMotivationValues(at now: Date = Date()) -> (
        streakDays: Int,
        activityDayKey: String,
        todayActiveSeconds: Double,
        dailyGoalMinutes: Int,
        todayGoalDayKey: String,
        longestStreakDays: Int
    ) {
        let calendar = ReadingMotivationCalculations.normalizedLocalCalendar(from: .current)
        let records = motivationSessionRecords(at: now)
        let archived = motivationArchivedActivityDays()
        let streaks = ReadingMotivationCalculations.streaks(
            sessions: records,
            calendar: calendar,
            now: now,
            archivedActivityDays: archived
        )
        let activityDayKey = ReadingMotivationCalculations.streakActivityDayKey(
            sessions: records,
            calendar: calendar,
            now: now,
            archivedActivityDays: archived
        )
        let todayStart = calendar.startOfDay(for: now)
        let todayProgress = ReadingMotivationCalculations.dailyTotals(
            sessions: records,
            calendar: calendar,
            now: now
        ).first(where: { $0.day == todayStart })
            ?? ReadingMotivationDay(day: todayStart, readingSeconds: 0, listeningSeconds: 0)
        return (
            streakDays: streaks.current,
            activityDayKey: activityDayKey,
            todayActiveSeconds: todayProgress.seconds,
            dailyGoalMinutes: ReadingMotivationStore.shared.settings.dailyReadingGoalMinutes,
            todayGoalDayKey: ReadingMotivationCalculations.localDayKey(now, calendar: calendar),
            longestStreakDays: streaks.longest
        )
    }

    func publishMotivationWidgetSnapshotNow(now: Date = Date()) {
        publishAuthoritativeStreakIfNeeded(now: now, force: true)
    }

    /// Push current streak+activity anchor and today's goal progress into the shared widget snapshot.
    /// Runs from SessionTracker lifecycle (not a Home-only timer) so the widget
    /// stays honest while Home is off-screen. Arbitrary iOS suspension can still
    /// delay ticks until foreground restore.
    private func publishAuthoritativeStreakIfNeeded(now: Date = Date(), force: Bool = false) {
        let effectiveElapsed: TimeInterval
        if let active = activeSession {
            effectiveElapsed = now.timeIntervalSince(active.startedAt)
        } else if let last = sessions.last {
            // Retained end path: closed session already appended.
            effectiveElapsed = last.durationSeconds
        } else {
            effectiveElapsed = 0
        }
        let values = currentWidgetMotivationValues(at: now)
        let todayMinutes = ReadingMotivationCalculations.wholeMinutes(values.todayActiveSeconds) ?? 0
        // Sync imports can increase OR decrease activity with no live session.
        // The shared store still no-ops identical authoritative data.
        guard force || ReadingMotivationActiveSessionReconcilePolicy.shouldPublishAuthoritativeStreak(
            sessionElapsed: effectiveElapsed,
            streakDays: values.streakDays,
            activityDayKey: values.activityDayKey,
            lastPublishedStreakDays: lastPublishedWidgetStreakDays,
            lastPublishedActivityDayKey: lastPublishedWidgetStreakDayKey,
            todayActiveMinutes: todayMinutes,
            lastPublishedTodayActiveMinutes: lastPublishedWidgetTodayMinutes,
            dailyGoalMinutes: values.dailyGoalMinutes,
            lastPublishedDailyGoalMinutes: lastPublishedWidgetGoalMinutes
        ) else { return }
        guard ContinueWidgetSnapshotStore.updateAuthoritativeStreak(
            streakDays: values.streakDays,
            streakActivityDayKey: values.activityDayKey,
            todayActiveSeconds: values.todayActiveSeconds,
            dailyGoalMinutes: values.dailyGoalMinutes,
            todayGoalDayKey: values.todayGoalDayKey,
            longestStreakDays: values.longestStreakDays
        ) else { return }
        lastPublishedWidgetStreakDays = values.streakDays
        lastPublishedWidgetStreakDayKey = values.activityDayKey
        lastPublishedWidgetTodayMinutes = todayMinutes
        lastPublishedWidgetGoalMinutes = values.dailyGoalMinutes
    }

    private static func toSyncSession(_ session: PRMediaSession) -> InkampStatsSessionRecord {
        InkampStatsSessionRecord(
            id: session.id,
            kind: session.kind == .reading ? .reading : .listening,
            mediaID: session.mediaID,
            mediaTitle: session.mediaTitle,
            startedAt: session.startedAt,
            endedAt: session.endedAt,
            durationSeconds: session.durationSeconds,
            endProgress: session.endProgress,
            medium: session.medium
        )
    }

    private static func fromSyncSession(_ record: InkampStatsSessionRecord) -> PRMediaSession {
        PRMediaSession(
            id: record.id,
            kind: record.kind == .reading ? .reading : .listening,
            mediaID: record.mediaID,
            mediaTitle: record.mediaTitle,
            startedAt: record.startedAt,
            endedAt: record.endedAt,
            durationSeconds: record.durationSeconds,
            endProgress: record.endProgress,
            medium: record.medium
        )
    }

    private static func toSyncFinished(_ book: PRFinishedBook) -> InkampStatsFinishedRecord {
        InkampStatsFinishedRecord(
            mediaID: book.mediaID,
            mediaTitle: book.mediaTitle,
            finishedAt: book.finishedAt
        )
    }

    private static func fromSyncFinished(_ record: InkampStatsFinishedRecord) -> PRFinishedBook {
        PRFinishedBook(
            mediaID: record.mediaID,
            mediaTitle: record.mediaTitle,
            finishedAt: record.finishedAt
        )
    }
}
