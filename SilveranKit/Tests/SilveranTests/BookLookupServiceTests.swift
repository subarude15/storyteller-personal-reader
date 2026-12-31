import Foundation
import Testing

@testable import SilveranKit

@Suite("BookLookupService")
struct BookLookupServiceTests {
    @Test func cleanDefaultQueryStripsExtensionsUnderscoresAndTags() {
        let cleaned = BookLookupService.cleanDefaultQuery(
            title: "The_Cronin_Novel_[Unabridged].m4b",
            author: "Justin Cronin"
        )
        #expect(cleaned == "The Cronin Novel Justin Cronin")

        let epubCleaned = BookLookupService.cleanDefaultQuery(
            title: "The Passage (Retail) (EPUB).epub",
            author: nil
        )
        #expect(epubCleaned == "The Passage")

        let alreadyIncludesAuthor = BookLookupService.cleanDefaultQuery(
            title: "Dune - Frank Herbert [Audiobook].mp3",
            author: "Frank Herbert"
        )
        #expect(alreadyIncludesAuthor == "Dune - Frank Herbert")
    }

    @Test func candidateAsBookMetadataCandidateMapsFields() {
        let candidate = BookLookupCandidate(
            id: "test-1",
            title: "The Passage",
            subtitle: "A Novel",
            authors: ["Justin Cronin"],
            narrators: ["Scott Brick"],
            ebookCoverURL: "https://covers.example.com/ebook.jpg",
            audiobookCoverURL: "https://covers.example.com/audio.jpg",
            description: "An epic thriller.",
            seriesName: "The Passage Trilogy",
            seriesPosition: "1",
            tags: ["Fiction", "Sci-Fi"],
            releaseDate: nil,
            publishYear: 2010,
            rating: 4.5,
            language: "en",
            isbn: "9780345504968",
            totalPages: 766,
            sources: ["Apple Books", "Open Library"]
        )

        #expect(candidate.bestCoverURL == "https://covers.example.com/ebook.jpg")
        #expect(candidate.authorLine == "Justin Cronin")
        #expect(candidate.seriesSummary == "The Passage Trilogy #1")
        #expect(candidate.sourceSummary == "Apple Books · Open Library")

        let mapped = candidate.asBookMetadataCandidate()
        #expect(mapped.title == "The Passage")
        #expect(mapped.subtitle == "A Novel")
        #expect(mapped.description == "An epic thriller.")
        #expect(mapped.releaseDate == "2010-01-01")
        #expect(mapped.rating == 4.5)
        #expect(mapped.language == "en")
        #expect(mapped.authors == ["Justin Cronin"])
        #expect(mapped.narrators == ["Scott Brick"])
        #expect(mapped.series.count == 1)
        #expect(mapped.series.first?.name == "The Passage Trilogy")
        #expect(mapped.series.first?.position == 1.0)
        #expect(mapped.series.first?.featured == true)
        #expect(mapped.tags.map(\.name) == ["Fiction", "Sci-Fi"])
        #expect(mapped.imageUrl == "https://covers.example.com/ebook.jpg")
    }

    @Test func mergeAndDeduplicateCombinesComplementaryFieldsAcrossProviders() {
        let apple = BookLookupCandidate(
            id: "apple-1",
            title: "The Passage",
            authors: ["Justin Cronin"],
            ebookCoverURL: "https://covers.openlibrary.org/b/id/1-M.jpg?default=false",
            description: "Short blurb.",
            tags: ["Fiction"],
            sources: ["Apple Books"]
        )
        let audnexus = BookLookupCandidate(
            id: "audnexus-1",
            title: "The Passage (Unabridged)",
            authors: ["Justin Cronin"],
            narrators: ["Scott Brick"],
            audiobookCoverURL: "https://m.media-amazon.com/images/audio.jpg",
            description: "A much longer and richer synopsis from Audnexus.",
            seriesName: "The Passage Trilogy",
            seriesPosition: "1",
            tags: ["Fiction", "Horror"],
            audnexusAsin: "B003O86FMW",
            sources: ["Audnexus"]
        )
        let openLibrary = BookLookupCandidate(
            id: "ol-1",
            title: "The Passage",
            authors: ["Justin Cronin"],
            ebookCoverURL: "https://covers.openlibrary.org/b/id/42-L.jpg",
            publishYear: 2010,
            isbn: "9780345504968",
            totalPages: 766,
            openLibraryKey: "/works/OL123W",
            sources: ["Open Library"]
        )
        let unique = BookLookupCandidate(
            id: "ol-2",
            title: "The Twelve",
            authors: ["Justin Cronin"],
            openLibraryKey: "/works/OL456W",
            sources: ["Open Library"]
        )

        let merged = BookLookupService.mergeAndDeduplicate(
            openLibrary: [openLibrary, unique],
            apple: [apple],
            audnexus: [audnexus],
            hardcover: []
        )

        #expect(merged.count == 2)
        let first = merged[0]
        #expect(first.title == "The Passage")
        #expect(first.ebookCoverURL == "https://covers.openlibrary.org/b/id/42-L.jpg")
        #expect(first.audiobookCoverURL == "https://m.media-amazon.com/images/audio.jpg")
        #expect(first.narrators == ["Scott Brick"])
        #expect(first.seriesName == "The Passage Trilogy")
        #expect(first.seriesPosition == "1")
        #expect(first.description == "A much longer and richer synopsis from Audnexus.")
        #expect(first.isbn == "9780345504968")
        #expect(first.totalPages == 766)
        #expect(first.publishYear == 2010)
        #expect(first.openLibraryKey == "/works/OL123W")
        #expect(first.audnexusAsin == "B003O86FMW")
        #expect(first.tags == ["Fiction", "Horror"])
        #expect(first.sources == ["Apple Books", "Audnexus", "Open Library"])
        #expect(merged[1].title == "The Twelve")
    }
}
