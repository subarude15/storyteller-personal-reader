//
//  PhysicalTimerStore.swift
//  ink+amp
//
//  Timestamp-based persistent stopwatch for physical book reading sessions.
//  Survives app backgrounding and relaunches without draining battery.
//
//  SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Observation

struct PhysicalActiveTimerState: Codable, Equatable, Sendable {
    var bookID: UUID
    var startedAt: Date
    /// Non-nil while the timer is actively ticking; nil while paused.
    var resumedAt: Date?
    /// Total elapsed active seconds accumulated prior to the current running span.
    var accumulatedSeconds: TimeInterval

    var isRunning: Bool {
        resumedAt != nil
    }

    func elapsedSeconds(at now: Date = Date()) -> TimeInterval {
        guard let resumedAt else {
            return max(0, accumulatedSeconds)
        }
        return max(0, accumulatedSeconds + max(0, now.timeIntervalSince(resumedAt)))
    }
}

@MainActor
@Observable
final class PhysicalTimerStore {
    static let shared = PhysicalTimerStore()

    private let stateKey = "punkRally.physical.activeTimer.v1"

    private(set) var activeTimer: PhysicalActiveTimerState?

    private init() {
        load()
    }

    var isActive: Bool {
        activeTimer != nil
    }

    var isRunning: Bool {
        activeTimer?.isRunning ?? false
    }

    var isPaused: Bool {
        activeTimer != nil && !isRunning
    }

    func elapsedSeconds(at now: Date = Date()) -> TimeInterval {
        activeTimer?.elapsedSeconds(at: now) ?? 0
    }

    func start(bookID: UUID, now: Date = Date()) {
        activeTimer = PhysicalActiveTimerState(
            bookID: bookID,
            startedAt: now,
            resumedAt: now,
            accumulatedSeconds: 0
        )
        persist()
    }

    func switchBook(to bookID: UUID) {
        guard var timer = activeTimer else { return }
        timer.bookID = bookID
        activeTimer = timer
        persist()
    }

    func pause(now: Date = Date()) {
        guard var timer = activeTimer, let resumedAt = timer.resumedAt else { return }
        timer.accumulatedSeconds += max(0, now.timeIntervalSince(resumedAt))
        timer.resumedAt = nil
        activeTimer = timer
        persist()
    }

    func resume(now: Date = Date()) {
        guard var timer = activeTimer, timer.resumedAt == nil else { return }
        timer.resumedAt = now
        activeTimer = timer
        persist()
    }

    func togglePause(now: Date = Date()) {
        if isRunning {
            pause(now: now)
        } else {
            resume(now: now)
        }
    }

    func discard() {
        activeTimer = nil
        UserDefaults.standard.removeObject(forKey: stateKey)
    }

    /// Formats elapsed seconds as `MM:SS` or `H:MM:SS` for live timer displays.
    static func formatStopwatch(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: stateKey),
            let decoded = try? JSONDecoder().decode(PhysicalActiveTimerState.self, from: data)
        else { return }
        activeTimer = decoded
    }

    private func persist() {
        guard let activeTimer, let data = try? JSONEncoder().encode(activeTimer) else { return }
        UserDefaults.standard.set(data, forKey: stateKey)
    }
}
