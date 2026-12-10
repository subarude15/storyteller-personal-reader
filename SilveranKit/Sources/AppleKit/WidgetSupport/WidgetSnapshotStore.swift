import CryptoKit
import Foundation
import OSLog
import SilveranKit

#if canImport(WidgetKit) && (os(iOS) || os(macOS))
import WidgetKit
#endif

public enum SilveranWidgetConstants {
    public static let appGroupInfoKey = AppGroupContainer.appGroupInfoKey
    /// AltStore Classic writes the *resigned* App Group identifiers here for the
    /// app and for every embedded app extension (`ResignAppOperation.prepare`).
    /// AltStore appends the signing team identifier to each declared group
    /// (`<group>.<TEAMID>` in `FetchProvisioningProfilesOperation.updateAppGroups`),
    /// so a hard-coded group id resolves to a container that does not exist on a
    /// sideloaded build. Always read this key first.
    public static let altStoreAppGroupsInfoKey = AppGroupContainer.altStoreAppGroupsInfoKey
    /// Fallback for builds that are not resigned by AltStore (Xcode, TestFlight,
    /// paid team) — Sideload + ink+amp use group.com.punkrally.reader.
    public static let fallbackAppGroupIdentifier = AppGroupContainer.fallbackAppGroupIdentifier
    public static let readingWidgetKind = "SilveranReadingWidget"
    public static let streakWidgetKind = "inkamp.streak.medium.v1"
    public static let continueSmallWidgetKind = "inkamp.continue.compact.small.v1"
    /// Four Continue + Next Up kinds (light/dark × medium/large).
    ///
    /// Medium uses v3. Installed v2 Medium Home Screen tiles stayed on a cached
    /// audiobook timeline even after the gallery picker and Large tiles showed
    /// the current podcast. WidgetKit cannot migrate a kind string; v3 is a new
    /// timeline namespace. Large v1 stays as-is.
    public static let continueWidgetKinds = [
        "inkamp.continue.light.medium.v3",
        "inkamp.continue.light.large.v1",
        "inkamp.continue.dark.medium.v3",
        "inkamp.continue.dark.large.v1",
    ]
    /// Convenience alias — first of `continueWidgetKinds` (light medium).
    public static let continueWidgetKind = continueWidgetKinds[0]
    /// Retired Continue kinds. Never register or reload these — WidgetKit keeps
    /// a Home Screen instance bound to its kind, so a stale tile would linger.
    /// After this build, remove any leftover Medium v1/v2 tile and add Medium
    /// from the gallery once (v3).
    public static let legacySideloadContinueWidgetKinds = [
        "inkamp.continue.v3",
        "inkamp.continue.v4",
        "InkAmpContinueWidget",
        "inkamp.continue.upnext.v1",
        "inkamp.continue.light.medium.v1",
        "inkamp.continue.dark.medium.v1",
        "inkamp.continue.light.medium.v2",
        "inkamp.continue.dark.medium.v2",
    ]
}

public enum SilveranWidgetReadingKind: String, Codable, Sendable, Hashable {
    case ebook
    case audiobook
    case readaloud
}

public struct SilveranWidgetBookSnapshot: Codable, Sendable, Hashable, Identifiable {
    public let bookID: BookID
    public var title: String
    public var authorLine: String
    public var subtitle: String?
    public var summary: String?
    public var sourceName: String?
    public var progress: Double
    public var lastReadAt: Date?
    public var coverFilename: String?
    public var audioCoverFilename: String?
    public var readingKind: SilveranWidgetReadingKind
    public var isCurrentlyReading: Bool
    public var durationSeconds: Double?
    public var pageCount: Int?
    public var statusName: String?
    // Raw server timestamp string; sorts lexically, matching the home view.
    public var createdAt: String?

    public var id: BookID { bookID }

    public init(
        bookID: BookID,
        title: String,
        authorLine: String,
        subtitle: String?,
        summary: String?,
        sourceName: String?,
        progress: Double,
        lastReadAt: Date?,
        coverFilename: String?,
        audioCoverFilename: String?,
        readingKind: SilveranWidgetReadingKind,
        isCurrentlyReading: Bool,
        durationSeconds: Double?,
        pageCount: Int?,
        statusName: String?,
        createdAt: String?,
    ) {
        self.bookID = bookID
        self.title = title
        self.authorLine = authorLine
        self.subtitle = subtitle
        self.summary = summary
        self.sourceName = sourceName
        self.progress = min(max(progress, 0), 1)
        self.lastReadAt = lastReadAt
        self.coverFilename = coverFilename
        self.audioCoverFilename = audioCoverFilename
        self.readingKind = readingKind
        self.isCurrentlyReading = isCurrentlyReading
        self.durationSeconds = durationSeconds
        self.pageCount = pageCount
        self.statusName = statusName
        self.createdAt = createdAt
    }

    public var percentComplete: Int {
        Int((progress * 100).rounded())
    }

    public var remainingLabel: String? {
        guard progress < 1 else { return nil }
        let ordered =
            readingKind == .ebook
            ? [pagesRemainingText, timeRemainingText]
            : [timeRemainingText, pagesRemainingText]
        let parts = ordered.compactMap { $0 }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " · ") + " left"
    }

    private var timeRemainingText: String? {
        guard let durationSeconds, durationSeconds > 0 else { return nil }
        let seconds = Int((durationSeconds * (1 - progress)).rounded())
        guard seconds > 0 else { return nil }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        return hours > 0 ? "\(hours)h \(minutes)m" : "\(minutes)m"
    }

    private var pagesRemainingText: String? {
        guard let pageCount, pageCount > 0 else { return nil }
        let remaining = Int((Double(pageCount) * (1 - progress)).rounded())
        guard remaining > 0 else { return nil }
        return remaining == 1 ? "1 page" : "\(remaining) pages"
    }
}

public struct SilveranWidgetSnapshot: Codable, Sendable, Hashable {
    public var generatedAt: Date
    public var books: [SilveranWidgetBookSnapshot]

    public init(generatedAt: Date = Date(), books: [SilveranWidgetBookSnapshot]) {
        self.generatedAt = generatedAt
        self.books = books
    }

    public static let empty = SilveranWidgetSnapshot(books: [])
}

public enum SilveranWidgetSnapshotStore {
    private static let logger = Logger(subsystem: "com.punkrally.reader", category: "ContinueWidget")

    /// Hidden at the App Group root because AltStore Classic excludes hidden
    /// entries while backing up App Group containers. Widget snapshots and cover
    /// thumbnails are derived data and must never be restored across installs.
    public static let transientStateDirectoryName = ".InkAmpWidgetState"
    private static let snapshotFilename = "currently-reading.json"
    private static let coversDirectoryName = "Covers"

    /// Candidate App Group identifiers for a bundle, most-trusted first.
    /// Delegates to `AppGroupContainer` so Share Extension / intake share the same order.
    public static func appGroupCandidates(bundle: Bundle = .main) -> [String] {
        AppGroupContainer.appGroupCandidates(bundle: bundle)
    }

    /// Pure helper (unit-tested): filters junk and de-duplicates while preserving order.
    public static func groupCandidates(
        altStoreGroups: [String]?,
        configured: String?,
        fallback: String,
    ) -> [String] {
        AppGroupContainer.groupCandidates(
            altStoreGroups: altStoreGroups,
            configured: configured,
            fallback: fallback,
        )
    }

    /// First candidate that resolves a container; otherwise the preferred candidate
    /// (so callers can still log which group id *should* have worked).
    public static func appGroupIdentifier(bundle: Bundle = .main) -> String {
        AppGroupContainer.appGroupIdentifier(bundle: bundle)
    }

    public static func sharedContainerURL(bundle: Bundle = .main) -> URL? {
        AppGroupContainer.sharedContainerURL(bundle: bundle)
    }

    /// One-line Console probe: App Group ids seen + whether a container resolved.
    public static func logAppGroupAvailability(
        source: String,
        bundle: Bundle = .main,
    ) {
        let bundleRole = bundle.bundleURL.pathExtension == "appex" ? "widget" : "app"
        let candidates = appGroupCandidates(bundle: bundle)
        for candidate in candidates {
            let resolved = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: candidate) != nil
            logger.notice("appGroup bundle=\(bundleRole, privacy: .public) candidate=\(candidate, privacy: .public) resolved=\(resolved, privacy: .public)")
        }
        let available = sharedContainerURL(bundle: bundle) != nil
        logger.notice("appGroup source=\(source, privacy: .public) bundle=\(bundleRole, privacy: .public) resolved=\(available, privacy: .public)")
        let altGroups = (bundle.object(
            forInfoDictionaryKey: SilveranWidgetConstants.altStoreAppGroupsInfoKey
        ) as? [String]) ?? []
        print(
            "[ContinueWidget] \(source) altGroups=\(altGroups) candidates=\(candidates) "
                + "resolved=\(available ? "ok" : "nil")"
        )
    }

    public static func loadSnapshot(bundle: Bundle = .main) -> SilveranWidgetSnapshot {
        let bundleRole = bundle.bundleURL.pathExtension == "appex" ? "widget" : "app"
        guard let container = sharedContainerURL(bundle: bundle) else {
            logger.notice("snapshot bundle=\(bundleRole, privacy: .public) container=false")
            return .empty
        }
        let url = snapshotURL(in: container)
        let exists = FileManager.default.fileExists(atPath: url.path)
        logger.notice("snapshot bundle=\(bundleRole, privacy: .public) container=true exists=\(exists, privacy: .public)")
        do {
            let data = try Data(contentsOf: url)
            logger.notice("snapshot bundle=\(bundleRole, privacy: .public) read=success")
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            do {
                let snapshot = try decoder.decode(SilveranWidgetSnapshot.self, from: data)
                logger.notice("snapshot bundle=\(bundleRole, privacy: .public) decode=success")
                return snapshot
            } catch {
                logger.error("snapshot bundle=\(bundleRole, privacy: .public) decode=failure errorType=\(String(describing: type(of: error)), privacy: .public)")
                return .empty
            }
        } catch {
            logger.error("snapshot bundle=\(bundleRole, privacy: .public) read=failure errorType=\(String(describing: type(of: error)), privacy: .public)")
            return .empty
        }
    }

    public static func coverURL(for filename: String, bundle: Bundle = .main) -> URL? {
        guard let container = sharedContainerURL(bundle: bundle) else { return nil }
        return coversDirectory(in: container).appendingPathComponent(filename, isDirectory: false)
    }

    public static func publishSnapshot(
        metadata: [BookMetadata],
        progress: [BookID: BookProgress],
        sources: [BookSourceRecord],
    ) async {
        guard let container = sharedContainerURL() else {
            debugLog("[SilveranWidgetSnapshotStore] App group container unavailable")
            return
        }

        do {
            try ensureDirectoryExists(at: container)
            try prepareTransientState(in: container)
            try ensureDirectoryExists(at: coversDirectory(in: container))
            var snapshot = makeSnapshot(
                metadata: metadata,
                progress: progress,
                sources: sources,
            )
            try await attachCachedCovers(to: &snapshot, container: container)
            try cleanupStaleCovers(keeping: snapshot.books, container: container)
            try saveSnapshot(snapshot, in: container)
            reloadWidgetTimelines()
        } catch {
            debugLog("[SilveranWidgetSnapshotStore] Failed to publish snapshot: \(error)")
        }
    }

    public static func makeSnapshot(
        metadata: [BookMetadata],
        progress: [BookID: BookProgress],
        sources: [BookSourceRecord],
    ) -> SilveranWidgetSnapshot {
        let sourceNames = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0.name) })
        let books = metadata.map { book -> SilveranWidgetBookSnapshot in
            let progressInfo = progress[book.id]
            let effectiveProgress = progressInfo?.progressFraction ?? book.progress
            let statusName = book.status?.name.lowercased() ?? ""
            let isCurrentlyReading =
                statusName == "reading"
                || (statusName != "read" && effectiveProgress > 0 && effectiveProgress < 1)

            return SilveranWidgetBookSnapshot(
                bookID: book.id,
                title: book.title,
                authorLine: creatorLine(for: book),
                subtitle: trimmedNonEmpty(book.subtitle),
                summary: plainSummary(from: book.description),
                sourceName: book.source ?? sourceNames[book.sourceID],
                progress: effectiveProgress,
                lastReadAt: lastReadDate(for: book, progressInfo: progressInfo),
                coverFilename: nil,
                audioCoverFilename: nil,
                readingKind: readingKind(for: book),
                isCurrentlyReading: isCurrentlyReading,
                durationSeconds: book.durationValue,
                pageCount: book.pageCountValue,
                statusName: statusName.isEmpty ? nil : statusName,
                createdAt: trimmedNonEmpty(book.createdAt),
            )
        }
        .sorted { lhs, rhs in
            if lhs.isCurrentlyReading != rhs.isCurrentlyReading {
                return lhs.isCurrentlyReading
            }
            return readingRecencySort(lhs, rhs)
        }

        return SilveranWidgetSnapshot(books: books)
    }

    private static func attachCachedCovers(
        to snapshot: inout SilveranWidgetSnapshot,
        container: URL,
    ) async throws {
        guard !snapshot.books.isEmpty else { return }
        let coversDirectory = coversDirectory(in: container)
        try ensureDirectoryExists(at: coversDirectory)

        for index in snapshot.books.indices {
            let bookID = snapshot.books[index].bookID
            snapshot.books[index].coverFilename = try await writeCachedCover(
                bookID: bookID,
                audio: false,
                coversDirectory: coversDirectory,
            )
            snapshot.books[index].audioCoverFilename = try await writeCachedCover(
                bookID: bookID,
                audio: true,
                coversDirectory: coversDirectory,
            )
        }
    }

    private static func writeCachedCover(
        bookID: BookID,
        audio: Bool,
        coversDirectory: URL,
    ) async throws -> String? {
        guard let data = await BookServiceActor.shared.cachedCoverData(for: bookID, audio: audio)
        else { return nil }
        // The filename carries a content hash, so a replaced cover gets a new
        // file (the old one is swept by cleanupStaleCovers) and an existing
        // file never needs rewriting.
        let filename = try coverFilename(
            for: bookID,
            audio: audio,
            data: data,
        )
        let url = coversDirectory.appendingPathComponent(filename, isDirectory: false)
        if !FileManager.default.fileExists(atPath: url.path) {
            try data.write(to: url, options: [.atomic])
        }
        return filename
    }

    private static func saveSnapshot(_ snapshot: SilveranWidgetSnapshot, in container: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        try data.write(to: snapshotURL(in: container), options: [.atomic])
    }

    private static func cleanupStaleCovers(
        keeping books: [SilveranWidgetBookSnapshot],
        container: URL,
    ) throws {
        let keep = Set(books.compactMap(\.coverFilename) + books.compactMap(\.audioCoverFilename))
        let directory = coversDirectory(in: container)
        let contents = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles],
        )
        for url in contents ?? [] where !keep.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public static func transientStateDirectory(in container: URL) -> URL {
        container.appendingPathComponent(transientStateDirectoryName, isDirectory: true)
    }

    /// Clears any state that could have been reintroduced by an external full
    /// container restore. Durable app data is not stored in this directory.
    public static func resetTransientStateAfterExternalRestore(bundle: Bundle = .main) {
        guard let container = sharedContainerURL(bundle: bundle) else { return }
        do {
            let directory = transientStateDirectory(in: container)
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
            try removeLegacyTopLevelState(in: container)
            try prepareTransientState(in: container)
            reloadWidgetTimelines()
        } catch {
            debugLog("[SilveranWidgetSnapshotStore] Failed to reset transient state: \(error)")
        }
    }

    private static func snapshotURL(in container: URL) -> URL {
        transientStateDirectory(in: container)
            .appendingPathComponent(snapshotFilename, isDirectory: false)
    }

    private static func coversDirectory(in container: URL) -> URL {
        transientStateDirectory(in: container)
            .appendingPathComponent(coversDirectoryName, isDirectory: true)
    }

    public static func prepareTransientState(in container: URL) throws {
        let directory = transientStateDirectory(in: container)
        try ensureDirectoryExists(at: directory)

        // Also tell Apple backup services this directory is cache-like. The
        // leading dot handles AltStore Classic's independent App Group copier.
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        var mutableDirectory = directory
        try mutableDirectory.setResourceValues(resourceValues)

        try removeLegacyTopLevelState(in: container)
    }

    private static func removeLegacyTopLevelState(in container: URL) throws {
        let legacyEntries = [
            container.appendingPathComponent(snapshotFilename, isDirectory: false),
            container.appendingPathComponent(coversDirectoryName, isDirectory: true),
            container.appendingPathComponent("continue-now.json", isDirectory: false),
            container.appendingPathComponent("ContinueCovers", isDirectory: true),
        ]
        for url in legacyEntries where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private static func ensureDirectoryExists(at url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    private static func readingRecencySort(
        _ lhs: SilveranWidgetBookSnapshot,
        _ rhs: SilveranWidgetBookSnapshot,
    ) -> Bool {
        switch (lhs.lastReadAt, rhs.lastReadAt) {
            case (let left?, let right?) where left != right:
                return left > right
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            default:
                if lhs.progress != rhs.progress {
                    return lhs.progress > rhs.progress
                }
                return lhs.title.articleStrippedCompare(rhs.title) == .orderedAscending
        }
    }

    private static func creatorLine(for book: BookMetadata) -> String {
        let authorNames = (book.authors ?? []).compactMap { trimmedNonEmpty($0.name) }
        if !authorNames.isEmpty { return authorNames.joined(separator: ", ") }

        let narratorNames = (book.narrators ?? []).compactMap { trimmedNonEmpty($0.name) }
        if !narratorNames.isEmpty { return narratorNames.joined(separator: ", ") }

        let creatorNames = (book.creators ?? []).compactMap { trimmedNonEmpty($0.name) }
        return creatorNames.joined(separator: ", ")
    }

    private static func plainSummary(from description: String?) -> String? {
        guard let description = trimmedNonEmpty(description) else { return nil }
        let stripped = BookDescriptionText.plain(from: description)
        let collapsed =
            stripped
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return trimmedNonEmpty(collapsed)
    }

    private static func lastReadDate(
        for book: BookMetadata,
        progressInfo: BookProgress?,
    ) -> Date? {
        if let timestamp = progressInfo?.timestamp ?? book.position?.timestamp {
            return Date(timeIntervalSince1970: timestamp / 1000)
        }
        return book.lastReadValue
    }

    private static func readingKind(for book: BookMetadata) -> SilveranWidgetReadingKind {
        if book.hasAvailableReadaloud { return .readaloud }
        if book.hasAvailableEbook { return .ebook }
        return .audiobook
    }

    private static func coverFilename(for bookID: BookID, audio: Bool, data: Data) throws -> String
    {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let identityData = try encoder.encode(bookID)
        let identityToken = SHA256.hash(data: identityData).prefix(12)
            .map { String(format: "%02x", $0) }.joined()
        let contentToken = SHA256.hash(data: data).prefix(8)
            .map { String(format: "%02x", $0) }.joined()
        return "\(identityToken)_\(audio ? "audio" : "text")_\(contentToken).dat"
    }

    private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func reloadWidgetTimelines() {
        #if canImport(WidgetKit) && (os(iOS) || os(macOS))
        WidgetCenter.shared.reloadTimelines(ofKind: SilveranWidgetConstants.readingWidgetKind)
        for kind in SilveranWidgetConstants.continueWidgetKinds {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
        #endif
    }
}
