//
//  PhysicalBookSyncMerge.swift
//  SilveranKit
//
//  Cross-device perpetual sync for physical books and physical reading sessions,
//  stored on Storyteller as private collection `.inkamp.physical.v1`.
//
//  SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Blob stored on Storyteller (private collection description) for phone ↔ iPad
/// physical books and perpetual reading session history.
public struct InkampPhysicalSyncDocument: Codable, Equatable, Sendable {
    public static let schemaVersion = 1
    public static let collectionName = ".inkamp.physical.v1"

    public var schemaVersion: Int
    public var updatedAt: Date
    public var books: [PhysicalBookRecord]
    public var sessions: [PhysicalReadingSession]

    public init(
        schemaVersion: Int = InkampPhysicalSyncDocument.schemaVersion,
        updatedAt: Date = Date(),
        books: [PhysicalBookRecord] = [],
        sessions: [PhysicalReadingSession] = []
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.books = books
        self.sessions = sessions
    }
}

/// Pure merge helpers for physical books and sessions — deterministic LWW by `updatedAt`
/// with tombstone preservation so deletes propagate cleanly across devices.
public enum PhysicalBookSyncMerge {
    public static func mergeBooks(
        local: [PhysicalBookRecord],
        remote: [PhysicalBookRecord]
    ) -> [PhysicalBookRecord] {
        var byID: [UUID: PhysicalBookRecord] = [:]
        for book in local {
            byID[book.id] = book
        }
        for book in remote {
            if let existing = byID[book.id] {
                if shouldPrefer(candidate: book, over: existing) {
                    byID[book.id] = book
                }
            } else {
                byID[book.id] = book
            }
        }
        return byID.values.sorted {
            if $0.updatedAt != $1.updatedAt {
                return $0.updatedAt > $1.updatedAt
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    public static func mergeSessions(
        local: [PhysicalReadingSession],
        remote: [PhysicalReadingSession]
    ) -> [PhysicalReadingSession] {
        var byID: [UUID: PhysicalReadingSession] = [:]
        for session in local {
            byID[session.id] = session
        }
        for session in remote {
            if let existing = byID[session.id] {
                if shouldPrefer(candidate: session, over: existing) {
                    byID[session.id] = session
                }
            } else {
                byID[session.id] = session
            }
        }
        return byID.values.sorted {
            if $0.endedAt != $1.endedAt {
                return $0.endedAt < $1.endedAt
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    public static func mergeDocuments(
        local: InkampPhysicalSyncDocument,
        remote: InkampPhysicalSyncDocument
    ) -> InkampPhysicalSyncDocument {
        InkampPhysicalSyncDocument(
            updatedAt: max(max(local.updatedAt, remote.updatedAt), Date()),
            books: mergeBooks(local: local.books, remote: remote.books),
            sessions: mergeSessions(local: local.sessions, remote: remote.sessions)
        )
    }

    public static func encodeDescription(_ document: InkampPhysicalSyncDocument) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(document)
        guard let string = String(data: data, encoding: .utf8) else {
            throw StatsSyncEncodeError.utf8
        }
        return string
    }

    public static func decodeDescription(_ string: String) throws -> InkampPhysicalSyncDocument {
        guard let data = string.data(using: .utf8) else {
            throw StatsSyncEncodeError.utf8
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(InkampPhysicalSyncDocument.self, from: data)
    }

    private static func shouldPrefer(
        candidate: PhysicalBookRecord,
        over existing: PhysicalBookRecord
    ) -> Bool {
        if candidate.updatedAt != existing.updatedAt {
            return candidate.updatedAt > existing.updatedAt
        }
        // Tie-break: tombstone wins over live record; otherwise higher progress wins.
        if candidate.isDeleted != existing.isDeleted {
            return candidate.isDeleted
        }
        return candidate.currentPage > existing.currentPage
    }

    private static func shouldPrefer(
        candidate: PhysicalReadingSession,
        over existing: PhysicalReadingSession
    ) -> Bool {
        if candidate.updatedAt != existing.updatedAt {
            return candidate.updatedAt > existing.updatedAt
        }
        if candidate.isDeleted != existing.isDeleted {
            return candidate.isDeleted
        }
        return candidate.durationSeconds > existing.durationSeconds
    }
}

public enum InkampPhysicalSyncDefaults {
    public static let lastSuccessfulSyncAtKey = "punkRally.physical.lastSuccessfulSyncAt.v1"
}
