//
//  PhysicalBookSyncCoordinator.swift
//  ink+amp
//
//  Pull/push physical books and perpetual reading sessions via Storyteller
//  private collection `.inkamp.physical.v1`.
//
//  SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Observation
import SilveranAppleKit
import SilveranKit

@MainActor
@Observable
final class PhysicalBookSyncCoordinator {
    static let shared = PhysicalBookSyncCoordinator()

    private static let lastSyncKey = InkampPhysicalSyncDefaults.lastSuccessfulSyncAtKey
    private static let networkTimeoutSeconds: TimeInterval = 8
    private static let overallTimeoutSeconds: TimeInterval = 18

    private(set) var status: StatsSyncStatus = .offlineLocalOnly
    private(set) var lastSuccessfulSyncAt: Date?
    private(set) var revision: Int = 0

    @ObservationIgnored private var inFlight: Task<Void, Never>?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?

    private init() {
        lastSuccessfulSyncAt = UserDefaults.standard.object(forKey: Self.lastSyncKey) as? Date
        if lastSuccessfulSyncAt != nil {
            status = .synced
        }
        publishUI()
    }

    func scheduleSyncAfterLocalChange() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            await self?.syncNow(reason: "localChange")
        }
    }

    func syncNow(reason: String) async {
        status = .syncing
        revision &+= 1
        publishUI()

        if let inFlight {
            await inFlight.value
            publishUI()
            return
        }
        let task = Task { @MainActor in
            await self.performSync(reason: reason)
        }
        inFlight = task
        await task.value
        inFlight = nil
    }

    private func performSync(reason: String) async {
        let finished = await Self.withTimeout(seconds: Self.overallTimeoutSeconds) {
            await Self.runNetworkSync()
        }

        guard let finished else {
            status = .offlineLocalOnly
            revision &+= 1
            publishUI()
            debugLog("[PhysicalSync] reason=\(reason) pushed=false detail=overallTimeout")
            notifySyncFailedIfUserFacing(reason: reason)
            return
        }

        switch finished {
            case .synced(let now, let bookCount, let sessionCount):
                lastSuccessfulSyncAt = now
                UserDefaults.standard.set(now, forKey: Self.lastSyncKey)
                status = .synced
                revision &+= 1
                publishUI()
                debugLog(
                    "[PhysicalSync] reason=\(reason) pushed=true books=\(bookCount) sessions=\(sessionCount)"
                )
            case .offline(let detail):
                status = .offlineLocalOnly
                revision &+= 1
                publishUI()
                debugLog("[PhysicalSync] reason=\(reason) pushed=false detail=\(detail)")
                notifySyncFailedIfUserFacing(reason: reason)
        }
    }

    private func notifySyncFailedIfUserFacing(reason: String) {
        #if os(iOS)
        switch reason {
            case "footerRetry", "settingsRetry":
                NotificationCenter.default.post(name: .punkRallyPhysicalSyncFailed, object: nil)
            default:
                break
        }
        #endif
    }

    private enum SyncOutcome: Sendable {
        case synced(Date, bookCount: Int, sessionCount: Int)
        case offline(String)
    }

    private static func runNetworkSync() async -> SyncOutcome {
        let canReach =
            await withTimeout(seconds: networkTimeoutSeconds) {
                await BookServiceActor.shared.canReachStorytellerForStatsSync()
            }
        guard let canReach else {
            return .offline("reach timeout")
        }
        guard canReach else {
            return .offline("auth/unreachable")
        }

        let localDoc = await MainActor.run {
            PhysicalBookStore.shared.exportSyncDocument()
        }
        let fetch =
            await withTimeout(seconds: networkTimeoutSeconds) {
                await BookServiceActor.shared.fetchInkampPhysicalSyncDocument()
            }
        guard let fetch else {
            return .offline("fetch timeout")
        }

        let merged: InkampPhysicalSyncDocument
        switch fetch {
            case .unavailable(let detail):
                return .offline("fetch unavailable: \(detail)")
            case .empty:
                merged = localDoc
            case .document(let remoteDoc):
                merged = PhysicalBookSyncMerge.mergeDocuments(local: localDoc, remote: remoteDoc)
        }

        await MainActor.run {
            PhysicalBookStore.shared.applyMergedSyncDocument(merged)
        }

        let push =
            await withTimeout(seconds: networkTimeoutSeconds) {
                await BookServiceActor.shared.pushInkampPhysicalSyncDocument(merged)
            }
        guard let push else {
            return .offline("push timeout")
        }
        switch push {
            case .success:
                return .synced(
                    Date(),
                    bookCount: merged.books.filter { !$0.isDeleted }.count,
                    sessionCount: merged.sessions.filter { !$0.isDeleted }.count
                )
            case .failure(let detail):
                return .offline(detail)
        }
    }

    private func publishUI() {
        #if os(iOS)
        var info: [String: Any] = [
            "isSyncing": status == .syncing,
            "footerLabel": status.footerLabel,
        ]
        if let lastSuccessfulSyncAt {
            info["lastSuccessfulSyncAt"] = lastSuccessfulSyncAt
        }
        NotificationCenter.default.post(
            name: .punkRallyPhysicalSyncUIDidChange,
            object: nil,
            userInfo: info
        )
        #endif
    }

    private static func withTimeout<T: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async -> T
    ) async -> T? {
        await withTaskGroup(of: TimeoutRace<T>.self) { group in
            group.addTask { .value(await operation()) }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return .timedOut
            }
            defer { group.cancelAll() }
            guard let first = await group.next() else { return nil }
            switch first {
                case .value(let value):
                    return value
                case .timedOut:
                    return nil
            }
        }
    }

    private enum TimeoutRace<T: Sendable>: Sendable {
        case value(T)
        case timedOut
    }
}
