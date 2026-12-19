//
//  PhysicalBookSearchService.swift
//  ink+amp
//
//  Searches Open Library and Hardcover (when a Hardcover token is configured)
//  to add physical books with cover art, ISBN, and page count.
//
//  SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import SilveranKit

struct PhysicalBookSearchResult: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let authors: [String]
    let coverURL: String?
    let isbn: String?
    let totalPages: Int?
    let publishYear: Int?
    let openLibraryKey: String?
    let hardcoverID: Int?
    let sourceLabel: String

    var authorLine: String? {
        let cleaned = authors
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return cleaned.isEmpty ? nil : cleaned.joined(separator: ", ")
    }
}

enum PhysicalBookSearchService {
    /// Search Open Library and Hardcover (if token configured) in parallel.
    static func search(query rawQuery: String) async throws -> [PhysicalBookSearchResult] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }

        let hasHardcover = await HardcoverActor.shared.hasToken

        async let olTask: [PhysicalBookSearchResult] = (try? searchOpenLibrary(query: query)) ?? []
        async let hcTask: [PhysicalBookSearchResult] = {
            guard hasHardcover else { return [] }
            return (try? await searchHardcover(query: query)) ?? []
        }()

        let (olResults, hcResults) = await (olTask, hcTask)
        return mergeAndDeduplicate(hardcover: hcResults, openLibrary: olResults)
    }

    /// When selecting a Hardcover result without a page count, fetch edition details to
    /// populate total pages and ISBN from a physical edition if available.
    static func enrichIfNeeded(_ result: PhysicalBookSearchResult) async -> PhysicalBookSearchResult {
        guard result.totalPages == nil, let hardcoverID = result.hardcoverID else {
            return result
        }
        guard let details = try? await HardcoverActor.shared.fetchBookDetails(id: hardcoverID) else {
            return result
        }
        let preferredEdition =
            details.editions.first(where: {
                let fmt = $0.format.lowercased()
                return (fmt.contains("paper") || fmt.contains("hard") || fmt.contains("physical"))
                    && ($0.pages ?? 0) > 0
            })
            ?? details.editions.first(where: { ($0.pages ?? 0) > 0 })

        guard let preferredEdition else { return result }
        return PhysicalBookSearchResult(
            id: result.id,
            title: result.title,
            authors: result.authors,
            coverURL: result.coverURL ?? preferredEdition.imageUrl ?? details.imageUrl,
            isbn: result.isbn ?? preferredEdition.isbn13 ?? preferredEdition.isbn10,
            totalPages: preferredEdition.pages,
            publishYear: result.publishYear,
            openLibraryKey: result.openLibraryKey,
            hardcoverID: result.hardcoverID,
            sourceLabel: result.sourceLabel
        )
    }

    // MARK: - Open Library

    private struct OpenLibraryResponse: Decodable {
        let docs: [OpenLibraryDoc]
    }

    private struct OpenLibraryDoc: Decodable {
        let key: String?
        let title: String?
        let author_name: [String]?
        let cover_i: Int?
        let isbn: [String]?
        let number_of_pages_median: Int?
        let first_publish_year: Int?
    }

    private static func searchOpenLibrary(query: String) async throws -> [PhysicalBookSearchResult] {
        var components = URLComponents(string: "https://openlibrary.org/search.json")
        components?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: "15"),
            URLQueryItem(
                name: "fields",
                value: "key,title,author_name,cover_i,isbn,number_of_pages_median,first_publish_year"
            ),
        ]
        guard let url = components?.url else { return [] }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("ink+amp iOS Reader", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return []
        }
        let decoded = try JSONDecoder().decode(OpenLibraryResponse.self, from: data)
        return decoded.docs.compactMap { doc -> PhysicalBookSearchResult? in
            guard let rawTitle = doc.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                !rawTitle.isEmpty
            else { return nil }

            let coverURL: String? = doc.cover_i.map {
                "https://covers.openlibrary.org/b/id/\($0)-M.jpg"
            }
            let preferredISBN =
                doc.isbn?.first(where: { $0.count == 13 })
                ?? doc.isbn?.first(where: { $0.count == 10 })
                ?? doc.isbn?.first
            let pages = doc.number_of_pages_median.flatMap { $0 > 0 ? $0 : nil }
            let key = doc.key ?? UUID().uuidString

            return PhysicalBookSearchResult(
                id: "ol:\(key)",
                title: rawTitle,
                authors: doc.author_name ?? [],
                coverURL: coverURL,
                isbn: preferredISBN,
                totalPages: pages,
                publishYear: doc.first_publish_year,
                openLibraryKey: doc.key,
                hardcoverID: nil,
                sourceLabel: "Open Library"
            )
        }
    }

    // MARK: - Hardcover

    private static func searchHardcover(query: String) async throws -> [PhysicalBookSearchResult] {
        let hits = try await HardcoverActor.shared.searchBooks(query: query)
        return hits.prefix(10).map { hit in
            PhysicalBookSearchResult(
                id: "hc:\(hit.id)",
                title: hit.title,
                authors: hit.authors,
                coverURL: hit.imageUrl,
                isbn: nil,
                totalPages: nil,
                publishYear: hit.releaseYear,
                openLibraryKey: nil,
                hardcoverID: hit.id,
                sourceLabel: "Hardcover"
            )
        }
    }

    // MARK: - Merge & Dedupe

    private static func mergeAndDeduplicate(
        hardcover: [PhysicalBookSearchResult],
        openLibrary: [PhysicalBookSearchResult]
    ) -> [PhysicalBookSearchResult] {
        var merged: [PhysicalBookSearchResult] = []
        var indexByKey: [String: Int] = [:]

        func normalizeKey(_ item: PhysicalBookSearchResult) -> String {
            let t = item.title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            let a = (item.authors.first ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(t)|\(a)"
        }

        // Open Library first because it provides median page counts and ISBNs inline.
        for item in openLibrary {
            let key = normalizeKey(item)
            if indexByKey[key] == nil {
                indexByKey[key] = merged.count
                merged.append(item)
            }
        }

        // Enrich matching Open Library rows with Hardcover ID / cover, or append unique Hardcover hits.
        for hc in hardcover {
            let key = normalizeKey(hc)
            if let existingIndex = indexByKey[key] {
                let existing = merged[existingIndex]
                merged[existingIndex] = PhysicalBookSearchResult(
                    id: existing.id,
                    title: existing.title,
                    authors: existing.authors.isEmpty ? hc.authors : existing.authors,
                    coverURL: existing.coverURL ?? hc.coverURL,
                    isbn: existing.isbn,
                    totalPages: existing.totalPages,
                    publishYear: existing.publishYear ?? hc.publishYear,
                    openLibraryKey: existing.openLibraryKey,
                    hardcoverID: hc.hardcoverID,
                    sourceLabel: existing.sourceLabel
                )
            } else {
                indexByKey[key] = merged.count
                merged.append(hc)
            }
        }

        return merged
    }
}
