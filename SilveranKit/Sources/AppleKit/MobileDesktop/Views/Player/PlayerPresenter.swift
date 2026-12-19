#if os(iOS)
import SilveranKit
import SwiftUI
import UIKit

public struct PresentedPlayerCard: Identifiable {
    public let data: PlayerBookData
    public var id: String {
        if let resolvedAudiobookID = data.resolvedAudiobookID {
            return "\(data.metadata.id)-\(data.category.rawValue)-\(resolvedAudiobookID)"
        }
        return "\(data.metadata.id)-\(data.category.rawValue)"
    }
}

/// Owns the single full-screen player card and the one-card rule: presenting a
/// new book ends whatever session the previous card (or the mini player) had.
@MainActor
@Observable
public final class PlayerPresenter {
    public static let shared = PlayerPresenter()

    public private(set) var card: PresentedPlayerCard?
    @ObservationIgnored private var dismissalKeepsSession = false

    private init() {}

    public var cardItemBinding: Binding<PresentedPlayerCard?> {
        Binding(
            get: { self.card },
            set: { newValue in
                if newValue == nil, self.card != nil {
                    self.dismissCard()
                }
            },
        )
    }

    public func revealControls() {
        NotificationCenter.default.post(name: .silveranRevealReaderControls, object: nil)
    }

    public func present(_ data: PlayerBookData) {
        if let current = card, current.data == data {
            // Re-opening the currently active book (e.g. from a widget or shortcut)
            // should always make the controls and Back button reachable.
            revealControls()
            return
        }
        debugLog(
            "[PlayerPresenter] Presenting card for \(data.metadata.id) (\(data.category.rawValue))"
        )
        dismissalKeepsSession = false
        let replacingCard = card != nil
        card = PresentedPlayerCard(data: data)
        let isResolved = data.resolvedAudiobookID != nil
        if !isResolved {
            BookRecentStore.shared.record(data.metadata.id)
            NotificationCenter.default.post(name: .punkRallyHomeQueueDidChange, object: nil)
            if data.category != .audio {
                let medium = Self.statsMedium(for: data.category)
                PunkRallyStatsEvents.sessionStart(
                    kind: "reading",
                    mediaID: "\(data.metadata.id)",
                    mediaTitle: data.metadata.title,
                    medium: medium
                )
            }
            // Audiobooks persist immediately; ebooks/readalouds persist once
            // EbookPlayerViewModel confirms the first page rendered so broken books
            // never trap future app launches in an auto-restore loop.
            if data.category == .audio {
                Task { await LastOpenBookStore.save(bookData: data) }
            }
        } else {
            // Don't start a Stats session Continue can't reopen, but stop a previous Read
            // from counting while this stream plays.
            PunkRallyStatsEvents.sessionEnd()
        }
        if !replacingCard {
            // A replaced card ends its own session through its view teardown;
            // a live headless session (mini player, CarPlay) has no view to do
            // that, so end it here.
            Task { await Self.endLiveSession(excluding: data.metadata.id) }
        }
    }

    public func dismissCard() {
        guard let current = card else { return }
        let bookID = current.data.metadata.id
        let cardCategory = current.data.category
        BookRecentStore.shared.record(bookID)
        NotificationCenter.default.post(name: .punkRallyHomeQueueDidChange, object: nil)

        let cachedSnapshot = AudioSessionMonitor.shared.snapshot
        let fallbackKind: AudioSessionKind? =
            cardCategory == .audio ? .audiobook(bookID) : cachedSnapshot?.kind
        let immediateKeeps = MiniPlayerPolicy.shouldKeepSessionOnCardDismiss(
            sessionKind: cachedSnapshot?.kind ?? fallbackKind,
            cardBookID: bookID,
            cardCategory: cardCategory,
            isPlaying: cachedSnapshot?.isPlaying ?? false,
        )
        self.dismissalKeepsSession = immediateKeeps

        Task { @MainActor in
            let kind = await AudioSessionActor.shared.currentSessionKind()
            let snapshot = await AudioSessionActor.shared.currentSnapshot()
            let keepsSession = MiniPlayerPolicy.shouldKeepSessionOnCardDismiss(
                sessionKind: kind,
                cardBookID: bookID,
                cardCategory: cardCategory,
                isPlaying: snapshot?.isPlaying ?? false,
            )
            debugLog(
                "[PlayerPresenter] Dismissing card for \(bookID), keepsSession=\(keepsSession)"
            )
            if self.card != nil {
                self.dismissalKeepsSession = keepsSession
            }
            if !keepsSession, current.data.resolvedAudiobookID == nil {
                LastOpenBookStore.clearIfMatching(
                    bookId: bookID,
                    category: cardCategory,
                )
                PunkRallyStatsEvents.sessionEnd(
                    mediaID: "\(bookID)",
                    progress: snapshot?.bookProgress
                )
            }
            self.card = nil
        }
    }

    /// Read by the card views in onDisappear to pick their close policy; the
    /// flag resets on read so a later replacement defaults to end-session.
    func cardDismissalKeepsSession() -> Bool {
        let value = dismissalKeepsSession
        dismissalKeepsSession = false
        return value
    }

    public func expandMiniPlayer() {
        Task { @MainActor in
            guard let kind = await AudioSessionActor.shared.currentSessionKind() else { return }
            if case .podcast = kind {
                PodcastPlayerPresenter.shared.expandFromMiniPlayer()
                return
            }
            guard
                let data = await Self.loadPlayerBookData(
                    bookID: kind.bookID,
                    category: Self.category(for: kind),
                )
            else {
                debugLog("[PlayerPresenter] Could not build book data to expand mini player")
                return
            }
            self.present(data)
        }
    }

    public func stopSession() {
        Task { @MainActor in
            guard let kind = await AudioSessionActor.shared.currentSessionKind() else { return }
            debugLog("[PlayerPresenter] Stopping session for \(kind.bookID)")
            LiveActivityController.shared.noteUserClosedSession(kind)
            LastOpenBookStore.clearIfMatching(
                bookId: kind.bookID,
                category: Self.category(for: kind),
            )
            PunkRallyStatsEvents.sessionEnd()
            if case .audiobook = kind {
                await AudioSessionActor.shared.clearPausedSessionRestoreEligibility()
            }
            await Self.endLiveSession(excluding: nil)
        }
    }

    private static func category(for kind: AudioSessionKind) -> LocalMediaCategory {
        switch kind {
            case .audiobook:
                return .audio
            case .readaloud:
                return .synced
            case .podcast:
                // Podcasts have no Storyteller media category; callers check
                // the kind directly before using this value.
                return .audio
        }
    }

    private static func endLiveSession(excluding newBookID: BookID?) async {
        guard let kind = await AudioSessionActor.shared.currentSessionKind(),
            kind.bookID != newBookID
        else { return }
        switch kind {
            case .readaloud(let id):
                await ReadingSessionStore.shared.endIfViewDetached(for: id)
                await AudioSessionActor.shared.close(ifOwnedBy: id)
            case .audiobook(let id):
                await AudioSessionActor.shared.close(ifOwnedBy: id)
            case .podcast:
                await PodcastPlayerPresenter.persistPodcastProgress(markFinished: false)
                await AudioSessionActor.shared.closePodcast()
                PodcastPlayerPresenter.shared.clearActiveEpisodeAfterStop()
        }
    }

    private static func loadPlayerBookData(
        bookID: BookID,
        category: LocalMediaCategory,
    ) async -> PlayerBookData? {
        let snapshot = await BookServiceActor.shared.librarySnapshot(policy: .cachedOnly)
        if let liveID = await AudioSessionActor.shared.currentResolvedAudiobookID(),
            let context = await ResolvedAudiobookLaunch.shared.context(for: bookID),
            liveID == "\(context.playback.provider.rawValue):\(context.playback.providerItemID)"
        {
            return PlayerBookData(
                metadata: context.book,
                localMediaPath: nil,
                category: .audio,
                resolvedAudiobookID: liveID,
            )
        }
        guard let metadata = snapshot.books.first(where: { $0.id == bookID }) else { return nil }
        let localMediaPath = await BookServiceActor.shared.resolveLocalMedia(
            for: bookID,
            category: category,
        )?.url

        let hasAudio = metadata.hasAvailableAudiobook
        let audioCover = await loadCachedCover(bookID: bookID, audio: true)
        let standardCover = await loadCachedCover(bookID: bookID, audio: false)
        let primaryCover =
            hasAudio ? (audioCover ?? standardCover) : (standardCover ?? audioCover)

        return PlayerBookData(
            metadata: metadata,
            localMediaPath: localMediaPath,
            category: category,
            coverArt: primaryCover,
            ebookCoverArt: hasAudio ? standardCover : nil,
        )
    }

    private static func loadCachedCover(bookID: BookID, audio: Bool) async -> Image? {
        guard let data = await BookServiceActor.shared.cachedCoverData(for: bookID, audio: audio),
            let uiImage = UIImage(data: data)
        else { return nil }
        return Image(uiImage: uiImage)
    }

    /// Maps a book's local-media category to the Stats timeline medium tag.
    private static func statsMedium(for category: LocalMediaCategory) -> String {
        switch category {
            case .ebook: return "ebook"
            case .audio: return "audiobook"
            case .synced: return "readaloud"
        }
    }
}
#endif
