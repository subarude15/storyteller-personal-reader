//
//  BookLookupService.swift
//  SilveranKit
//
//  Multi-provider book lookup and enrichment across Open Library, Apple Books
//  (iTunes), Audnexus/Audible, and Hardcover (when a token is configured).
//  Designed so both Storyteller Library books and Print shelf entries share
//  one zero-key-friendly Search & Link pipeline.
//
//  SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum BookLookupError: Error, LocalizedError, Equatable {
    case networkUnavailable

    public var errorDescription: String? {
        switch self {
            case .networkUnavailable:
                return "Couldn't reach book search providers. Check your connection and try again."
        }
    }
}

public struct BookLookupCandidate: Identifiable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var subtitle: String?
    public var authors: [String]
    public var narrators: [String]
    public var ebookCoverURL: String?
    public var audiobookCoverURL: String?
    public var description: String?
    public var seriesName: String?
    public var seriesPosition: String?
    public var tags: [String]
    public var releaseDate: String?
    public var publishYear: Int?
    public var rating: Double?
    public var language: String?
    public var isbn: String?
    public var totalPages: Int?
    public var openLibraryKey: String?
    public var audnexusAsin: String?
    public var hardcoverID: Int?
    public var sources: [String]

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        authors: [String] = [],
        narrators: [String] = [],
        ebookCoverURL: String? = nil,
        audiobookCoverURL: String? = nil,
        description: String? = nil,
        seriesName: String? = nil,
        seriesPosition: String? = nil,
        tags: [String] = [],
        releaseDate: String? = nil,
        publishYear: Int? = nil,
        rating: Double? = nil,
        language: String? = nil,
        isbn: String? = nil,
        totalPages: Int? = nil,
        openLibraryKey: String? = nil,
        audnexusAsin: String? = nil,
        hardcoverID: Int? = nil,
        sources: [String] = [],
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.authors = authors
        self.narrators = narrators
        self.ebookCoverURL = ebookCoverURL
        self.audiobookCoverURL = audiobookCoverURL
        self.description = description
        self.seriesName = seriesName
        self.seriesPosition = seriesPosition
        self.tags = tags
        self.releaseDate = releaseDate
        self.publishYear = publishYear
        self.rating = rating
        self.language = language
        self.isbn = isbn
        self.totalPages = totalPages
        self.openLibraryKey = openLibraryKey
        self.audnexusAsin = audnexusAsin
        self.hardcoverID = hardcoverID
        self.sources = sources
    }

    public var bestCoverURL: String? {
        ebookCoverURL ?? audiobookCoverURL
    }

    public var authorLine: String? {
        let cleaned = authors
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return cleaned.isEmpty ? nil : cleaned.joined(separator: ", ")
    }

    public var seriesSummary: String? {
        guard let seriesName = seriesName?.trimmingCharacters(in: .whitespacesAndNewlines),
            !seriesName.isEmpty
        else { return nil }
        if let pos = seriesPosition?.trimmingCharacters(in: .whitespacesAndNewlines),
            !pos.isEmpty
        {
            return "\(seriesName) #\(pos)"
        }
        return seriesName
    }

    public var sourceSummary: String {
        sources.joined(separator: " · ")
    }

    public func asBookMetadataCandidate() -> BookMetadataCandidate {
        let seriesRefs: [BookMetadataSeriesRef] = {
            guard let seriesName = seriesName?.trimmingCharacters(in: .whitespacesAndNewlines),
                !seriesName.isEmpty
            else { return [] }
            let parsedPos = seriesPosition.flatMap {
                Double($0.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return [
                BookMetadataSeriesRef(
                    name: seriesName,
                    position: parsedPos,
                    featured: true,
                )
            ]
        }()

        let effectiveReleaseDate = releaseDate ?? publishYear.map { "\($0)-01-01" }
        let tagModels = tags.map { BookMetadataTag(name: $0, count: 0, category: nil) }

        return BookMetadataCandidate(
            title: title,
            subtitle: subtitle,
            description: description,
            releaseDate: effectiveReleaseDate,
            rating: rating,
            language: language,
            authors: authors,
            narrators: narrators,
            creators: [],
            series: seriesRefs,
            tags: tagModels,
            editions: [],
            imageUrl: bestCoverURL,
        )
    }
}

public enum BookLookupService {
    private static let genericAppleGenres: Set<String> = [
        "books",
        "audiobooks",
        "book",
        "audiobook",
    ]

    /// Strips file extensions, underscores, and common bracketed tags from a raw
    /// library title (e.g. `"The_Cronin_Novel_[Unabridged].m4b"`) and appends the
    /// author if not already present.
    public static func cleanDefaultQuery(title: String, author: String?) -> String {
        var cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip common ebook / audiobook file extensions at the end of the title.
        cleaned = cleaned.replacingOccurrences(
            of: #"(?i)\.(epub|m4b|mp3|m4a|cbz|cbr|pdf)$"#,
            with: "",
            options: .regularExpression,
        )

        // Replace underscores with spaces.
        cleaned = cleaned.replacingOccurrences(of: "_", with: " ")

        // Strip bracketed or parenthetical media noise.
        cleaned = cleaned.replacingOccurrences(
            of: #"(?i)[\[\(]\s*(unabridged|abridged|audiobook|audio\s*book|retail|epub|m4b|mp3|readaloud|read-aloud|fixed\s*layout|azw3?|mobi|pdf|v\d+(?:\.\d+)*)\s*[\]\)]"#,
            with: " ",
            options: .regularExpression,
        )

        // Collapse repeated whitespace.
        cleaned = cleaned
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let rawAuthor = author?.trimmingCharacters(in: .whitespacesAndNewlines),
            !rawAuthor.isEmpty
        {
            let cleanedAuthor = rawAuthor
                .replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanedAuthor.isEmpty,
                !cleaned.localizedCaseInsensitiveContains(cleanedAuthor)
            {
                return cleaned.isEmpty ? cleanedAuthor : "\(cleaned) \(cleanedAuthor)"
            }
        }

        return cleaned
    }

    /// Searches Open Library, Apple Books/iTunes, Audnexus/Audible, and (when a token
    /// is configured) Hardcover concurrently, merging matching entries across sources.
    public static func search(query rawQuery: String) async throws -> [BookLookupCandidate] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }

        let hasHardcover = await HardcoverActor.shared.hasToken

        async let olResult = fetchOutcome { try await searchOpenLibrary(query: query) }
        async let appleResult = fetchOutcome { try await searchApple(query: query) }
        async let audnexusResult = fetchOutcome { try await searchAudnexus(query: query) }
        async let hardcoverResult: ProviderOutcome = {
            guard hasHardcover else { return .skipped }
            return await fetchOutcome { try await searchHardcover(query: query) }
        }()

        let (ol, apple, audnexus, hc) = await (olResult, appleResult, audnexusResult, hardcoverResult)

        let outcomes = [ol, apple, audnexus, hc]
        let anySucceeded = outcomes.contains { if case .success = $0 { return true }; return false }
        let anyFailed = outcomes.contains { if case .failure = $0 { return true }; return false }

        let olItems = ol.items
        let appleItems = apple.items
        let audnexusItems = audnexus.items
        let hcItems = hc.items

        if !anySucceeded && anyFailed {
            throw BookLookupError.networkUnavailable
        }

        return mergeAndDeduplicate(
            openLibrary: olItems,
            apple: appleItems,
            audnexus: audnexusItems,
            hardcover: hcItems,
        )
    }

    /// Fetches deeper details (full HTML/text description, series, narrators, genres,
    /// edition page count, ISBN, and high-res cover) for a selected candidate.
    public static func enrich(_ candidate: BookLookupCandidate) async -> BookLookupCandidate {
        var enriched = candidate

        if let asin = enriched.audnexusAsin,
            let details = try? await AudnexusActor.shared.fetchBookDetails(asin: asin)
        {
            if let desc = details.description?.nilIfBlank {
                // Prefer full Audnexus publisher summary when description is absent or shorter.
                if enriched.description == nil || desc.count > (enriched.description?.count ?? 0) {
                    enriched.description = desc
                }
            }
            if enriched.subtitle == nil {
                enriched.subtitle = details.subtitle?.nilIfBlank
            }
            if enriched.seriesName == nil, let primary = details.seriesPrimary,
                !primary.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                enriched.seriesName = primary.name.trimmingCharacters(in: .whitespacesAndNewlines)
                enriched.seriesPosition = primary.position?.nilIfBlank
            }
            if enriched.narrators.isEmpty && !details.narrators.isEmpty {
                enriched.narrators = details.narrators
            }
            if enriched.authors.isEmpty && !details.authors.isEmpty {
                enriched.authors = details.authors
            }
            let genreNames = details.genres
                .map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !genreNames.isEmpty {
                enriched.tags = mergeUniqueStrings(existing: enriched.tags, additions: genreNames, limit: 12)
            }
            if enriched.releaseDate == nil {
                enriched.releaseDate = normalizeISODate(details.releaseDate)
            }
            if enriched.publishYear == nil {
                enriched.publishYear = extractYear(from: enriched.releaseDate)
            }
            if enriched.language == nil {
                enriched.language = details.language?.nilIfBlank
            }
            if enriched.rating == nil {
                enriched.rating = details.rating
            }
            if enriched.isbn == nil {
                enriched.isbn = details.isbn?.nilIfBlank
            }
            if let img = details.imageUrl?.nilIfBlank {
                enriched.audiobookCoverURL = enriched.audiobookCoverURL ?? img
            }
            enriched.sources = mergeUniqueStrings(existing: enriched.sources, additions: ["Audnexus"])
        }

        if let hcID = enriched.hardcoverID,
            let details = try? await HardcoverActor.shared.fetchBookDetails(id: hcID)
        {
            if let desc = details.description?.nilIfBlank {
                if enriched.description == nil || desc.count > (enriched.description?.count ?? 0) {
                    enriched.description = desc
                }
            }
            if enriched.subtitle == nil {
                enriched.subtitle = details.subtitle?.nilIfBlank
            }
            if enriched.seriesName == nil, let firstSeries = details.series.first,
                !firstSeries.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                enriched.seriesName = firstSeries.name
                if let pos = firstSeries.position {
                    enriched.seriesPosition = pos.truncatingRemainder(dividingBy: 1) == 0
                        ? String(Int(pos))
                        : String(pos)
                }
            }
            if enriched.authors.isEmpty && !details.authors.isEmpty {
                enriched.authors = details.authors
            }
            if enriched.narrators.isEmpty && !details.narrators.isEmpty {
                enriched.narrators = details.narrators
            }
            let hcTags = details.tags
                .map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !hcTags.isEmpty {
                enriched.tags = mergeUniqueStrings(existing: enriched.tags, additions: hcTags, limit: 12)
            }
            if enriched.releaseDate == nil {
                enriched.releaseDate = normalizeISODate(details.releaseDate)
            }
            if enriched.publishYear == nil {
                enriched.publishYear = extractYear(from: enriched.releaseDate)
            }
            if enriched.language == nil {
                enriched.language = details.language?.nilIfBlank
            }
            if enriched.rating == nil {
                enriched.rating = details.rating
            }
            if let img = details.imageUrl?.nilIfBlank {
                enriched.ebookCoverURL = enriched.ebookCoverURL ?? img
            }

            let preferredEdition =
                details.editions.first(where: {
                    let fmt = $0.format.lowercased()
                    return (fmt.contains("paper") || fmt.contains("hard") || fmt.contains("physical"))
                        && ($0.pages ?? 0) > 0
                })
                ?? details.editions.first(where: { ($0.pages ?? 0) > 0 })

            if let edition = preferredEdition {
                if enriched.totalPages == nil, let pages = edition.pages, pages > 0 {
                    enriched.totalPages = pages
                }
                if enriched.isbn == nil {
                    enriched.isbn = edition.isbn13?.nilIfBlank ?? edition.isbn10?.nilIfBlank
                }
                if enriched.ebookCoverURL == nil, let img = edition.imageUrl?.nilIfBlank {
                    enriched.ebookCoverURL = img
                }
            }
            enriched.sources = mergeUniqueStrings(existing: enriched.sources, additions: ["Hardcover"])
        }

        if enriched.description == nil,
            let olKey = enriched.openLibraryKey,
            olKey.hasPrefix("/works/")
        {
            if let work = try? await fetchOpenLibraryWork(key: olKey) {
                if let desc = work.descriptionText?.nilIfBlank {
                    enriched.description = desc
                }
                if enriched.tags.isEmpty, let subjects = work.subjects {
                    let cleaned = subjects
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty && $0.count <= 40 }
                    enriched.tags = Array(cleaned.prefix(8))
                }
            }
        }

        return enriched
    }

    // MARK: - Provider Helpers

    private enum ProviderOutcome {
        case skipped
        case success([BookLookupCandidate])
        case failure

        var items: [BookLookupCandidate] {
            if case .success(let list) = self { return list }
            return []
        }
    }

    private static func fetchOutcome(
        _ work: @Sendable () async throws -> [BookLookupCandidate]
    ) async -> ProviderOutcome {
        do {
            return .success(try await work())
        } catch {
            return .failure
        }
    }

    // MARK: - Open Library

    private struct OpenLibrarySearchResponse: Decodable {
        let docs: [OpenLibraryDoc]
    }

    private struct OpenLibraryDoc: Decodable {
        let key: String?
        let title: String?
        let subtitle: String?
        let author_name: [String]?
        let cover_i: Int?
        let isbn: [String]?
        let number_of_pages_median: Int?
        let first_publish_year: Int?
        let subject: [String]?
        let language: [String]?
    }

    private struct OpenLibraryWorkDetails: Decodable {
        let description: DescriptionField?
        let subjects: [String]?

        var descriptionText: String? {
            description?.text
        }

        enum DescriptionField: Decodable {
            case string(String)
            case object(String)

            var text: String {
                switch self {
                    case .string(let value), .object(let value):
                        return value
                }
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let str = try? container.decode(String.self) {
                    self = .string(str)
                    return
                }
                let dict = try container.decode([String: String].self)
                if let val = dict["value"] {
                    self = .object(val)
                    return
                }
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Open Library description missing value field",
                )
            }
        }
    }

    private static func searchOpenLibrary(query: String) async throws -> [BookLookupCandidate] {
        let response = try await httpGet(
            "https://openlibrary.org/search.json",
            headers: ["User-Agent": "ink+amp iOS Reader"],
            queryParameters: [
                "q": query,
                "limit": "15",
                "fields": "key,title,subtitle,author_name,cover_i,isbn,number_of_pages_median,first_publish_year,subject,language",
            ],
        )
        let decoded = try JSONDecoder().decode(OpenLibrarySearchResponse.self, from: response.data)
        return decoded.docs.compactMap { doc -> BookLookupCandidate? in
            guard let rawTitle = doc.title?.nilIfBlank else { return nil }

            let preferredISBN =
                doc.isbn?.first(where: { $0.count == 13 })
                ?? doc.isbn?.first(where: { $0.count == 10 })
                ?? doc.isbn?.first

            let coverURL: String? = {
                if let coverID = doc.cover_i {
                    return "https://covers.openlibrary.org/b/id/\(coverID)-L.jpg"
                }
                if let isbn = preferredISBN {
                    return "https://covers.openlibrary.org/b/isbn/\(isbn)-L.jpg?default=false"
                }
                return nil
            }()

            let pages = doc.number_of_pages_median.flatMap { $0 > 0 ? $0 : nil }
            let tags = (doc.subject ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0.count <= 40 }
                .prefix(8)
            let key = doc.key ?? UUID().uuidString

            return BookLookupCandidate(
                id: "ol:\(key)",
                title: rawTitle,
                subtitle: doc.subtitle?.nilIfBlank,
                authors: doc.author_name ?? [],
                ebookCoverURL: coverURL,
                tags: Array(tags),
                publishYear: doc.first_publish_year,
                language: doc.language?.first?.nilIfBlank,
                isbn: preferredISBN,
                totalPages: pages,
                openLibraryKey: doc.key,
                sources: ["Open Library"],
            )
        }
    }

    private static func fetchOpenLibraryWork(key: String) async throws -> OpenLibraryWorkDetails {
        let response = try await httpGet(
            "https://openlibrary.org\(key).json",
            headers: ["User-Agent": "ink+amp iOS Reader"],
        )
        return try JSONDecoder().decode(OpenLibraryWorkDetails.self, from: response.data)
    }

    // MARK: - Apple Books / iTunes

    private static func searchApple(query: String) async throws -> [BookLookupCandidate] {
        let results = try await ITunesSearchActor.search(query: query)
        return results.compactMap { item in
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            let isAudio = item.mediaType == "audiobook"
            let authors = item.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? []
                : [item.artist.trimmingCharacters(in: .whitespacesAndNewlines)]
            let cleanedGenres = item.genres
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && !genericAppleGenres.contains($0.lowercased()) }
            let releaseDate = normalizeISODate(item.releaseDate)
            let artwork = item.hiresUrl.absoluteString

            return BookLookupCandidate(
                id: "apple:\(item.id)",
                title: title,
                authors: authors,
                ebookCoverURL: isAudio ? nil : artwork,
                audiobookCoverURL: isAudio ? artwork : nil,
                description: item.description?.nilIfBlank,
                tags: Array(cleanedGenres.prefix(8)),
                releaseDate: releaseDate,
                publishYear: extractYear(from: releaseDate),
                rating: item.rating,
                sources: ["Apple Books"],
            )
        }
    }

    // MARK: - Audnexus / Audible

    private static func searchAudnexus(query: String) async throws -> [BookLookupCandidate] {
        let hits = try await AudnexusActor.shared.searchBooks(title: query, author: nil)
        return hits.map { hit in
            let releaseDate = normalizeISODate(hit.releaseDate)
            return BookLookupCandidate(
                id: "audnexus:\(hit.asin)",
                title: hit.title,
                subtitle: hit.subtitle?.nilIfBlank,
                authors: hit.authors,
                narrators: hit.narrators,
                audiobookCoverURL: hit.coverUrl?.nilIfBlank,
                seriesName: hit.seriesName?.nilIfBlank,
                seriesPosition: hit.seriesPosition?.nilIfBlank,
                releaseDate: releaseDate,
                publishYear: hit.releaseYear ?? extractYear(from: releaseDate),
                audnexusAsin: hit.asin,
                sources: ["Audnexus"],
            )
        }
    }

    // MARK: - Hardcover

    private static func searchHardcover(query: String) async throws -> [BookLookupCandidate] {
        let hits = try await HardcoverActor.shared.searchBooks(query: query)
        return hits.prefix(10).map { hit in
            BookLookupCandidate(
                id: "hc:\(hit.id)",
                title: hit.title,
                subtitle: hit.subtitle?.nilIfBlank,
                authors: hit.authors,
                ebookCoverURL: hit.imageUrl?.nilIfBlank,
                seriesName: hit.seriesName?.nilIfBlank,
                seriesPosition: hit.seriesPosition?.nilIfBlank,
                publishYear: hit.releaseYear,
                hardcoverID: hit.id,
                sources: ["Hardcover"],
            )
        }
    }

    // MARK: - Merge & Dedupe

    public static func mergeAndDeduplicate(
        openLibrary: [BookLookupCandidate],
        apple: [BookLookupCandidate],
        audnexus: [BookLookupCandidate],
        hardcover: [BookLookupCandidate],
    ) -> [BookLookupCandidate] {
        var merged: [BookLookupCandidate] = []
        var indexByKey: [String: Int] = [:]

        // Put Apple Books & Hardcover ahead for rich artwork/descriptions, then Audnexus for
        // series/narrators, then Open Library for ISBN/page counts — merging matching hits.
        let ordered = apple + hardcover + audnexus + openLibrary

        for candidate in ordered {
            let key = normalizedDedupeKey(title: candidate.title, author: candidate.authors.first)
            if let existingIndex = indexByKey[key] {
                merged[existingIndex] = mergeCandidate(merged[existingIndex], with: candidate)
            } else {
                indexByKey[key] = merged.count
                merged.append(candidate)
            }
        }

        return merged
    }

    private static func mergeCandidate(
        _ base: BookLookupCandidate,
        with extra: BookLookupCandidate,
    ) -> BookLookupCandidate {
        var result = base
        if result.subtitle == nil { result.subtitle = extra.subtitle }
        if result.authors.isEmpty { result.authors = extra.authors }
        if result.narrators.isEmpty { result.narrators = extra.narrators }
        if result.ebookCoverURL == nil {
            result.ebookCoverURL = extra.ebookCoverURL
        } else if let existing = result.ebookCoverURL,
            existing.contains("default=false"),
            let better = extra.ebookCoverURL,
            !better.contains("default=false")
        {
            result.ebookCoverURL = better
        }
        if result.audiobookCoverURL == nil { result.audiobookCoverURL = extra.audiobookCoverURL }
        if result.description == nil
            || ((extra.description?.count ?? 0) > (result.description?.count ?? 0))
        {
            result.description = extra.description ?? result.description
        }
        if result.seriesName == nil {
            result.seriesName = extra.seriesName
            result.seriesPosition = extra.seriesPosition
        } else if result.seriesPosition == nil {
            result.seriesPosition = extra.seriesPosition
        }
        if !extra.tags.isEmpty {
            result.tags = mergeUniqueStrings(existing: result.tags, additions: extra.tags, limit: 12)
        }
        if result.releaseDate == nil { result.releaseDate = extra.releaseDate }
        if result.publishYear == nil { result.publishYear = extra.publishYear }
        if result.rating == nil { result.rating = extra.rating }
        if result.language == nil { result.language = extra.language }
        if result.isbn == nil { result.isbn = extra.isbn }
        if result.totalPages == nil { result.totalPages = extra.totalPages }
        if result.openLibraryKey == nil { result.openLibraryKey = extra.openLibraryKey }
        if result.audnexusAsin == nil { result.audnexusAsin = extra.audnexusAsin }
        if result.hardcoverID == nil { result.hardcoverID = extra.hardcoverID }
        result.sources = mergeUniqueStrings(existing: result.sources, additions: extra.sources)
        return result
    }

    private static func normalizedDedupeKey(title: String, author: String?) -> String {
        let normalizedTitle = title
            .lowercased()
            .replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedAuthor = (author ?? "")
            .lowercased()
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(normalizedTitle)|\(normalizedAuthor)"
    }

    private static func mergeUniqueStrings(
        existing: [String],
        additions: [String],
        limit: Int? = nil,
    ) -> [String] {
        var seen = Set<String>()
        var combined: [String] = []
        for item in existing + additions {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                combined.append(trimmed)
                if let limit, combined.count >= limit { break }
            }
        }
        return combined
    }

    private static func normalizeISODate(_ raw: String?) -> String? {
        guard let trimmed = raw?.nilIfBlank else { return nil }
        if let idx = trimmed.firstIndex(of: "T") {
            return String(trimmed[..<idx])
        }
        return trimmed
    }

    private static func extractYear(from isoDate: String?) -> Int? {
        guard let isoDate, isoDate.count >= 4 else { return nil }
        return Int(isoDate.prefix(4))
    }
}

private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
