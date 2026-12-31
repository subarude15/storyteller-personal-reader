//
//  PhysicalBookSearchService.swift
//  ink+amp
//
//  Searches Open Library, Apple Books, Audnexus, and Hardcover (when a token
//  is configured) via shared BookLookupService to add or link physical books
//  with cover art, synopsis, series info, ISBN, and page count.
//
//  SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation
import SilveranKit

struct PhysicalBookSearchResult: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
    let authors: [String]
    let coverURL: String?
    let isbn: String?
    let totalPages: Int?
    let publishYear: Int?
    let bookDescription: String?
    let seriesName: String?
    let seriesPosition: String?
    let openLibraryKey: String?
    let hardcoverID: Int?
    let sourceLabel: String
    let lookupCandidate: BookLookupCandidate?

    init(
        id: String,
        title: String,
        subtitle: String? = nil,
        authors: [String],
        coverURL: String?,
        isbn: String?,
        totalPages: Int?,
        publishYear: Int?,
        bookDescription: String? = nil,
        seriesName: String? = nil,
        seriesPosition: String? = nil,
        openLibraryKey: String?,
        hardcoverID: Int?,
        sourceLabel: String,
        lookupCandidate: BookLookupCandidate? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.authors = authors
        self.coverURL = coverURL
        self.isbn = isbn
        self.totalPages = totalPages
        self.publishYear = publishYear
        self.bookDescription = bookDescription
        self.seriesName = seriesName
        self.seriesPosition = seriesPosition
        self.openLibraryKey = openLibraryKey
        self.hardcoverID = hardcoverID
        self.sourceLabel = sourceLabel
        self.lookupCandidate = lookupCandidate
    }

    init(candidate: BookLookupCandidate) {
        self.id = candidate.id
        self.title = candidate.title
        self.subtitle = candidate.subtitle
        self.authors = candidate.authors
        self.coverURL = candidate.bestCoverURL
        self.isbn = candidate.isbn
        self.totalPages = candidate.totalPages
        self.publishYear = candidate.publishYear
        self.bookDescription = candidate.description
        self.seriesName = candidate.seriesName
        self.seriesPosition = candidate.seriesPosition
        self.openLibraryKey = candidate.openLibraryKey
        self.hardcoverID = candidate.hardcoverID
        self.sourceLabel = candidate.sourceSummary
        self.lookupCandidate = candidate
    }

    var authorLine: String? {
        let cleaned = authors
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return cleaned.isEmpty ? nil : cleaned.joined(separator: ", ")
    }

    var seriesDisplay: String? {
        if let summary = lookupCandidate?.seriesSummary {
            return summary
        }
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
}

enum PhysicalBookSearchService {
    /// Search Open Library, Apple Books, Audnexus, and Hardcover (if token configured) in parallel.
    static func search(query rawQuery: String) async throws -> [PhysicalBookSearchResult] {
        let candidates = try await BookLookupService.search(query: rawQuery)
        return candidates.map(PhysicalBookSearchResult.init(candidate:))
    }

    /// Enrich a selected result with Open Library descriptions, Audnexus metadata, and
    /// Hardcover physical edition page count / ISBN.
    static func enrichIfNeeded(_ result: PhysicalBookSearchResult) async -> PhysicalBookSearchResult {
        guard let candidate = result.lookupCandidate else {
            return result
        }
        let enriched = await BookLookupService.enrich(candidate)
        return PhysicalBookSearchResult(candidate: enriched)
    }
}
