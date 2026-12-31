import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif

public struct AudiobookSessionChapter: Sendable, Codable, Hashable {
    public let id: String
    public let title: String
    public let duration: TimeInterval

    public init(id: String, title: String, duration: TimeInterval) {
        self.id = id
        self.title = title
        self.duration = duration
    }
}

public struct AudiobookSessionServerPosition: Sendable, Codable, Hashable {
    public let title: String?
    public let totalProgression: Double?

    public init(title: String?, totalProgression: Double?) {
        self.title = title
        self.totalProgression = totalProgression
    }
}

public enum AudiobookSessionSleepTimerMode: String, Sendable, Codable {
    case duration
    case endOfChapter
}

public struct AudiobookSessionState: Sendable, Codable, Hashable {
    public let bookID: String
    public let sourceID: String
    public let title: String
    public let author: String
    public let isPlaying: Bool
    public let currentTime: TimeInterval
    public let duration: TimeInterval
    public let bookProgress: Double
    public let currentChapterID: String?
    public let currentChapterIndex: Int?
    public let chapterElapsed: TimeInterval
    public let chapterDuration: TimeInterval
    public let chapterProgress: Double
    public let playbackRate: Double
    public let volume: Double
    public let chapters: [AudiobookSessionChapter]
    public let sleepTimerMode: AudiobookSessionSleepTimerMode?
    public let sleepTimerRemaining: TimeInterval?
    public let pendingServerPosition: AudiobookSessionServerPosition?
}

public enum AudiobookSessionCommand: Sendable {
    case togglePlayPause
    case skipBackward
    case skipForward
    case previousChapter
    case nextChapter
    case seekChapterFraction(Double)
    case selectChapter(String)
    case setPlaybackRate(Double)
    case setVolume(Double)
    case startSleepTimer(TimeInterval)
    case startEndOfChapterSleepTimer
    case cancelSleepTimer
    case acceptServerPosition
    case declineServerPosition
}

public enum AudiobookSessionError: Error, LocalizedError, Sendable {
    case bookNotFound(String)
    case localMediaUnavailable(String)
    case audiobookNotOpen
    case podcastStartFailed(String)

    public var errorDescription: String? {
        switch self {
            case .bookNotFound(let id):
                return "Book not found: \(id)"
            case .localMediaUnavailable(let id):
                return "No downloaded audiobook is available for \(id)."
            case .audiobookNotOpen:
                return "No audiobook is open."
            case .podcastStartFailed:
                return "Couldn't start podcast playback."
        }
    }
}

public enum AudioSessionKind: Sendable, Equatable {
    case audiobook(BookID)
    case readaloud(BookID)
    /// RSS podcast episode playing through the shared player. Podcasts are not
    /// Storyteller books, so the id is the episode's stable string id and the
    /// media is a remote URL rather than local downloaded media.
    case podcast(String)

    public var bookID: BookID {
        switch self {
            case .audiobook(let id), .readaloud(let id):
                return id
            case .podcast(let episodeID):
                return BookID(sourceID: "podcast", uuid: episodeID)
        }
    }

    /// Stable identity for the session, used where a BookID is not meaningful.
    public var sessionID: String {
        switch self {
            case .audiobook(let id), .readaloud(let id):
                return "\(id.sourceID)/\(id.uuid)"
            case .podcast(let episodeID):
                return "podcast/\(episodeID)"
        }
    }
}

public enum ReadaloudOpenResult: Sendable, Equatable {
    case joinedLiveSession
    case openedFresh
}

public struct AudioSessionSnapshot: Sendable {
    public let kind: AudioSessionKind
    public let title: String?
    public let author: String?
    public let isPlaying: Bool
    public let chapterLabel: String?
    public let bookProgress: Double
    public let playbackRate: Double
    /// Absolute position within the current item (episode / book / SMIL book).
    public let elapsedSeconds: TimeInterval
    /// Total duration of the current item; 0 when unknown.
    public let durationSeconds: TimeInterval
    /// Media time left in the current chapter; nil when the item has no chapters.
    public let chapterRemainingSeconds: TimeInterval?

    public init(
        kind: AudioSessionKind,
        title: String?,
        author: String?,
        isPlaying: Bool,
        chapterLabel: String?,
        bookProgress: Double,
        playbackRate: Double,
        elapsedSeconds: TimeInterval = 0,
        durationSeconds: TimeInterval = 0,
        chapterRemainingSeconds: TimeInterval? = nil
    ) {
        self.chapterRemainingSeconds = chapterRemainingSeconds
        self.kind = kind
        self.title = title
        self.author = author
        self.isPlaying = isPlaying
        self.chapterLabel = chapterLabel
        self.bookProgress = bookProgress
        self.playbackRate = playbackRate
        self.elapsedSeconds = elapsedSeconds
        self.durationSeconds = durationSeconds
    }

    public var remainingSeconds: TimeInterval {
        max(0, durationSeconds - elapsedSeconds)
    }
}

public enum AudioSessionTransportCommand: Sendable {
    case play
    case pause
    case togglePlayPause
}

/// The one app-wide audio session.
///
/// `AudiobookActor` and `SMILPlayerActor` remain the low-level engines. This
/// actor owns which book currently holds the audio pipeline (audiobook or
/// readaloud) and, for audiobooks, the user-visible session lifecycle,
/// progress restoration and synchronization, semantic controls, sleep timers,
/// and the state rendered by platform UIs. For readaloud, position/nav
/// authority stays with the reading session; this actor only owns the
/// engine's lifetime and exclusivity.
@globalActor
public actor AudioSessionActor {
    public static let shared = AudioSessionActor()

    public static let playbackRateSteps: [Double] = [
        0.75, 1.0, 1.1, 1.2, 1.3, 1.5, 2.0, 5.0,
    ]

    /// Shared −/+ skip used by in-app podcast controls and Lock Screen / CC.
    public static let podcastSkipInterval: TimeInterval = 15

    private var currentKind: AudioSessionKind?
    private var artworkData: Data?
    private var readaloudTitle: String?
    private var readaloudAuthor: String?
    private var smilObserverID: UUID?
    private var attachments: Set<UUID> = []
    private var snapshotObservers: [UUID: @Sendable (AudioSessionSnapshot?) -> Void] = [:]
    private var remoteSkipInterval: TimeInterval = AudioSessionActor.podcastSkipInterval

    private var book: BookMetadata?
    private var mediaURL: URL?
    private var metadata: AudiobookMetadata?
    /// Set only for a user-chosen provider stream. Local books keep Storyteller sync.
    private var resolvedPlayback: ResolvedAudiobookPlayback?
    private var lastResumeWrite = Date.distantPast
    private var activeSessionID: UUID?
    private var playbackObserverID: UUID?
    private var playbackEventContinuation: AsyncStream<AudiobookPlaybackState>.Continuation?
    private var playbackEventTask: Task<Void, Never>?
    private var incomingPositionObserverID: UUID?
    private var refreshTask: Task<Void, Never>?
    private var coverTask: Task<Void, Never>?
    private var observers: [UUID: @Sendable (AudiobookSessionState?) -> Void] = [:]

    private var lastObservedIsPlaying = false
    private var lastSyncedLocator: BookLocator?
    private var nextPeriodicSync = Date.distantFuture
    private var syncInterval: TimeInterval = 60
    private var pendingServerPosition: IncomingServerPosition?
    private var lastRestartTime: Date?

    /// Bumps on every Storyteller audiobook open so delayed async work cannot
    /// apply to a superseded session.
    private var storytellerSessionGeneration: UInt64 = 0
    /// True only after duration is known and the initial restore seek finished.
    private var playheadInitialized = false
    private var lastCheckpointWrite = Date.distantPast
    private var lastUserActionTimestampMs: Double = 0

    private var sleepTimerMode: AudiobookSessionSleepTimerMode?
    private var sleepTimerRemaining: TimeInterval?
    private var sleepTimerChapterID: String?
    private var lastSleepTimerUpdate = Date()

    // MARK: - Podcast arm (RSS rail)

    /// Dedicated player for a streamed RSS episode. Podcasts are not
    /// Storyteller books and have no local media, so they cannot go through
    /// `AudiobookActor` (which requires a downloaded package on disk).
    private var podcastPlayer: (any AudioPlaying)?
    private var podcastEpisodeID: String?
    private var podcastTitle: String?
    private var podcastAuthor: String?
    private var podcastMediaURL: URL?
    private var podcastIsVideo = false
    private var podcastDuration: TimeInterval = 0
    private var podcastRate: Double = 1.0
    private var podcastIsPlaying = false
    /// Monotonic token invalidated on every podcast open/close or switch to a book arm.
    /// Prevents reentrant `openPodcast` calls from leaking or overplaying a newer player.
    private var podcastSessionGeneration: UInt64 = 0
    /// Monotonic token bumped on explicit pause so in-flight play waits abort immediately.
    private var podcastPauseToken: UInt64 = 0
    /// When set, this podcast arm is in-app YouTube (playhead keyed by video id).
    private var podcastYouTubeVideoID: String?
    private var youtubePlayheadTask: Task<Void, Never>?
    /// Keeps MPNowPlayingInfoCenter elapsed/rate fresh while a podcast/YouTube session is live.
    private var podcastNowPlayingTask: Task<Void, Never>?
    /// SponsorBlock segments for the live in-app YouTube id (empty = no skip / soft-fail).
    private var sponsorBlockSegments: [SponsorBlockSegment] = []
    private var sponsorBlockSkipTask: Task<Void, Never>?
    /// One toast per YouTube open — don't spam across multiple segments.
    private var sponsorBlockDidToastThisSession = false
    private var sponsorBlockSeekInFlight = false

    private init() {}

    public func openAudiobook(bookID: BookID) async throws {
        let snapshot = await BookServiceActor.shared.librarySnapshot(policy: .cachedOnly)
        guard let book = snapshot.books.first(where: { $0.id == bookID }) else {
            throw AudiobookSessionError.bookNotFound(bookID.uuid)
        }
        guard
            let media = await BookServiceActor.shared.resolveLocalMedia(
                for: bookID,
                category: .audio,
            )
        else {
            throw AudiobookSessionError.localMediaUnavailable(bookID.uuid)
        }

        try await openAudiobook(book: book, mediaURL: media.url)
    }

    /// Opens a streamed RSS podcast episode on the shared player. Ends any
    /// book session first (one audio session app-wide), then streams the
    /// episode through a dedicated player. Speed comes from the same
    /// `playback.defaultPlaybackSpeed` setting the audiobook arm uses, and
    /// `setPlaybackRate` (PlaybackRateButton / Now Playing) drives this arm
    /// exactly like the others.
    public func openPodcast(
        episodeID: String,
        title: String,
        author: String?,
        audioURL: URL,
        duration: TimeInterval? = nil,
        startAtSeconds: TimeInterval? = nil,
        youtubeVideoID: String? = nil,
        isVideo: Bool = false,
        startTimeout: TimeInterval = 15.0,
    ) async throws {
        guard let factory = SilveranPlatform.audioPlayerFactory else {
            throw AudiobookSessionError.audiobookNotOpen
        }

        // Invalidate any earlier in-flight openPodcast immediately before the first await.
        podcastSessionGeneration &+= 1
        let generation = podcastSessionGeneration

        if case .podcast(let currentID) = currentKind,
            currentID == episodeID,
            podcastMediaURL == audioURL,
            podcastIsVideo == isVideo,
            let existingPlayer = podcastPlayer
        {
            // Same episode & media stream still attached — only keep it if transport actually
            // progresses. A stalled player (Pause icon, playhead stuck at 0:00)
            // must tear down and reload the URL instead of a no-op .play.
            let currentTime = await existingPlayer.currentTime
            guard podcastSessionGeneration == generation else {
                throw CancellationError()
            }
            if !Self.podcastLooksStalled(
                isPlaying: podcastIsPlaying,
                currentTime: currentTime,
                rate: podcastRate
            ) {
                await configurePodcastBackgroundAudio()
                guard podcastSessionGeneration == generation else {
                    throw CancellationError()
                }
                let pauseToken = podcastPauseToken
                await existingPlayer.play()
                let reuseResult = await waitForPodcastTimeProgress(
                    player: existingPlayer,
                    generation: generation,
                    pauseToken: pauseToken,
                    timeout: min(startTimeout, 5.0)
                )
                switch reuseResult {
                    case .progressed:
                        startPodcastNowPlayingTicker()
                        return
                    case .superseded:
                        throw CancellationError()
                    case .failed, .timedOut:
                        break
                }
            }
            guard podcastSessionGeneration == generation else {
                throw CancellationError()
            }
            await teardownPodcastPlayerState()
        } else {
            await closePreviousSessionForPodcastOpen()
        }

        guard podcastSessionGeneration == generation else {
            throw CancellationError()
        }

        let config = await SettingsActor.shared.config
        guard podcastSessionGeneration == generation else {
            throw CancellationError()
        }
        let rate = min(max(config.playback.defaultPlaybackSpeed, 0.5), 10)

        try? await factory.prepareSession(longForm: true)
        guard podcastSessionGeneration == generation else {
            throw CancellationError()
        }
        if isVideo {
            useMoviePlaybackSession()
        }
        let player = factory.makePlayer(profile: .smilSegment)
        let loadedDuration: TimeInterval
        do {
            loadedDuration = try await player.load(url: audioURL)
        } catch {
            await player.stop()
            throw AudiobookSessionError.localMediaUnavailable(episodeID)
        }
        guard podcastSessionGeneration == generation else {
            await player.stop()
            throw CancellationError()
        }

        await player.setRate(rate)
        await player.setEventHandler { event in
            Task { await AudioSessionActor.shared.handlePodcastEvent(event, generation: generation) }
        }
        guard podcastSessionGeneration == generation else {
            await player.stop()
            throw CancellationError()
        }

        // Defensive: ensure no prior podcastPlayer survives before installing the new one.
        if let previous = podcastPlayer {
            await previous.stop()
            guard podcastSessionGeneration == generation else {
                await player.stop()
                throw CancellationError()
            }
        }

        podcastDuration = duration ?? loadedDuration
        podcastPlayer = player
        podcastEpisodeID = episodeID
        podcastTitle = title
        podcastAuthor = author
        podcastMediaURL = audioURL
        podcastIsVideo = isVideo
        podcastRate = rate
        podcastIsPlaying = false
        podcastYouTubeVideoID = youtubeVideoID
        currentKind = .podcast(episodeID)

        if let startAtSeconds, startAtSeconds > 1 {
            let durationCap = podcastDuration
            let capped =
                durationCap > 0
                ? min(startAtSeconds, max(0, durationCap - 1))
                : startAtSeconds
            await player.seek(to: capped)
            guard podcastSessionGeneration == generation else {
                await player.stop()
                throw CancellationError()
            }
        }

        await configureNowPlayingCommands(for: .podcast(episodeID))
        await configurePodcastBackgroundAudio()
        guard podcastSessionGeneration == generation else {
            await player.stop()
            throw CancellationError()
        }

        await publishPodcastState()
        let pauseToken = podcastPauseToken
        await player.play()
        let progressResult = await waitForPodcastTimeProgress(
            player: player,
            generation: generation,
            pauseToken: pauseToken,
            timeout: startTimeout
        )
        switch progressResult {
            case .progressed:
                break
            case .superseded:
                await player.stop()
                throw CancellationError()
            case .failed, .timedOut:
                if podcastSessionGeneration == generation {
                    await teardownPodcastPlayerState()
                } else {
                    await player.stop()
                }
                throw AudiobookSessionError.podcastStartFailed(episodeID)
        }

        guard podcastSessionGeneration == generation else {
            await player.stop()
            throw CancellationError()
        }
        startPodcastNowPlayingTicker()
        startYouTubePlayheadTickerIfNeeded()
        startSponsorBlockSkipIfNeeded()
    }

    /// Video id for the live in-app YouTube session (nil for RSS audio/video).
    public func currentYouTubeVideoID() -> String? {
        podcastYouTubeVideoID
    }

    /// True when the shared session is this episode and the playhead is moving.
    public func podcastIsActivelyProgressing(episodeID: String) async -> Bool {
        guard case .podcast(let currentID) = currentKind, currentID == episodeID,
            let player = podcastPlayer
        else { return false }
        let generation = podcastSessionGeneration
        let pauseToken = podcastPauseToken
        let result = await waitForPodcastTimeProgress(
            player: player,
            generation: generation,
            pauseToken: pauseToken,
            timeout: 0.9
        )
        return result == .progressed
    }

    /// Stalled same-episode session: claims playing (or odd rate) but playhead ~0.
    private static func podcastLooksStalled(
        isPlaying: Bool,
        currentTime: TimeInterval,
        rate: Double
    ) -> Bool {
        if rate > 0.01 && rate < 0.4 { return true }
        if isPlaying && currentTime < 0.35 { return true }
        if isPlaying && rate < 0.01 { return true }
        return false
    }

    private enum PodcastProgressWaitResult: Equatable {
        case progressed
        case superseded
        case failed(String)
        case timedOut
    }

    /// Poll a specific player until `currentTime` advances past the observed baseline,
    /// the player reports a hard failure, a newer session supersedes this one, or timeout.
    private func waitForPodcastTimeProgress(
        player: any AudioPlaying,
        generation: UInt64,
        pauseToken: UInt64,
        timeout: TimeInterval
    ) async -> PodcastProgressWaitResult {
        guard podcastSessionGeneration == generation, podcastPauseToken == pauseToken else {
            return .superseded
        }
        let baseline = await player.currentTime
        var minObserved = baseline
        let deadline = ContinuousClock.now + .seconds(timeout)
        while ContinuousClock.now < deadline {
            guard podcastSessionGeneration == generation, podcastPauseToken == pauseToken else {
                return .superseded
            }
            let status = await player.playbackStatus
            if case .failed(let detail) = status {
                debugLog("[AudioSessionActor] podcast playback failed: \(detail)")
                return .failed(detail)
            }
            let now = await player.currentTime
            if now < minObserved {
                minObserved = now
            }
            if now > minObserved + 0.05 {
                guard podcastSessionGeneration == generation, podcastPauseToken == pauseToken else {
                    return .superseded
                }
                podcastIsPlaying = true
                await publishPodcastState()
                return .progressed
            }
            try? await Task.sleep(for: .milliseconds(120))
        }
        guard podcastSessionGeneration == generation, podcastPauseToken == pauseToken else {
            return .superseded
        }
        let finalStatus = await player.playbackStatus
        let finalTime = await player.currentTime
        debugLog(
            "[AudioSessionActor] podcast start timed out after \(timeout)s status=\(finalStatus) baseline=\(baseline) current=\(finalTime)"
        )
        return .timedOut
    }

    public func closePodcast() async {
        podcastSessionGeneration &+= 1
        await teardownPodcastPlayerState()
    }

    private func closePreviousSessionForPodcastOpen() async {
        switch currentKind {
            case .audiobook:
                await closeAudiobook()
            case .readaloud:
                await closeReadaloudArm()
            case .podcast:
                await teardownPodcastPlayerState()
            case nil:
                if podcastPlayer != nil {
                    await teardownPodcastPlayerState()
                }
        }
    }

    private func teardownPodcastPlayerState() async {
        let hadPodcastState: Bool
        if case .podcast = currentKind {
            hadPodcastState = true
        } else {
            hadPodcastState = podcastPlayer != nil || podcastEpisodeID != nil
        }
        guard hadPodcastState else { return }
        youtubePlayheadTask?.cancel()
        youtubePlayheadTask = nil
        podcastNowPlayingTask?.cancel()
        podcastNowPlayingTask = nil
        sponsorBlockSkipTask?.cancel()
        sponsorBlockSkipTask = nil
        sponsorBlockSegments = []
        sponsorBlockDidToastThisSession = false
        sponsorBlockSeekInFlight = false
        let generationBeforeAwait = podcastSessionGeneration
        let playerToStop = podcastPlayer
        podcastPlayer = nil
        podcastEpisodeID = nil
        podcastTitle = nil
        podcastAuthor = nil
        podcastMediaURL = nil
        podcastIsVideo = false
        podcastDuration = 0
        podcastIsPlaying = false
        podcastYouTubeVideoID = nil
        if case .podcast = currentKind {
            currentKind = nil
        }
        artworkData = nil
        await playerToStop?.stop()
        guard podcastSessionGeneration == generationBeforeAwait else { return }
        useSpokenAudioSession()
        notifyObservers(nil)
        notifySnapshotObservers(nil)
        await updateNowPlaying(nil)
        await teardownNowPlayingCommands()
    }

    /// Video sessions need movie-playback mode so PiP and lock-screen audio
    /// stay on the shared session. Audio-only keeps the spoken session from
    /// `prepareSession`. No-op off iOS.
    private func useMoviePlaybackSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            debugLog(
                "[AudioSessionActor] movie playback session failed: \(error.localizedDescription)"
            )
        }
        #endif
    }

    /// Drop back to spoken audio after a podcast session ends. Does not
    /// deactivate the session — the next opener activates its own category.
    private func useSpokenAudioSession() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(
            .playback,
            mode: .spokenAudio,
            options: []
        )
        #endif
    }

    private func configurePodcastBackgroundAudio() async {
        #if canImport(AVFoundation)
        guard let provider = podcastPlayer as? any AVPlayerProvidingPlaying else { return }
        await provider.continueAudioInBackground()
        #endif
    }

    #if canImport(AVFoundation)
    /// Shared AVPlayer for RSS video surface in full Now Playing (nil for audio-only).
    public func podcastAVPlayer() async -> AVPlayer? {
        guard case .podcast = currentKind else { return nil }
        guard let provider = podcastPlayer as? any AVPlayerProvidingPlaying else { return nil }
        return await provider.avPlayer()
    }
    #endif

    /// Progress snapshot for the podcast download ledger / Shelf prune.
    public func podcastPlaybackProgress() async -> (
        episodeID: String,
        position: TimeInterval,
        duration: TimeInterval,
        isFinished: Bool
    )? {
        guard case .podcast(let episodeID) = currentKind else { return nil }
        let position = await podcastPlayer?.currentTime ?? 0
        let duration = podcastDuration
        let finished = duration > 0
            ? position / duration >= 0.95
            : false
        return (episodeID, position, duration, finished)
    }

    private func handlePodcastEvent(_ event: AudioPlayerEvent, generation: UInt64) async {
        guard podcastSessionGeneration == generation else { return }
        switch event {
            case .didFinishPlaying:
                podcastIsPlaying = false
                podcastNowPlayingTask?.cancel()
                podcastNowPlayingTask = nil
                await publishPodcastState()
                NotificationCenter.default.post(
                    name: Notification.Name("punkRallyPodcastDidFinish"),
                    object: nil,
                    userInfo: ["episodeID": podcastEpisodeID as Any]
                )
            case .interruptionBegan, .routeChanged:
                podcastPauseToken &+= 1
                podcastIsPlaying = false
                podcastNowPlayingTask?.cancel()
                podcastNowPlayingTask = nil
                await publishPodcastState()
                NotificationCenter.default.post(
                    name: Notification.Name("punkRallyPodcastShouldPersistProgress"),
                    object: nil
                )
            case .interruptionEnded:
                break
        }
    }

    /// Periodic local playhead for in-app YouTube (~15s while playing).
    private func startYouTubePlayheadTickerIfNeeded() {
        youtubePlayheadTask?.cancel()
        guard podcastYouTubeVideoID != nil else {
            youtubePlayheadTask = nil
            return
        }
        youtubePlayheadTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled, let self else { return }
                guard await self.podcastYouTubeVideoID != nil, await self.podcastIsPlaying else {
                    continue
                }
                NotificationCenter.default.post(
                    name: Notification.Name("punkRallyPodcastShouldPersistProgress"),
                    object: nil
                )
            }
        }
    }

    /// Fetch SponsorBlock segments + poll playhead; auto-seek shared player (YouTube video only).
    private func startSponsorBlockSkipIfNeeded() {
        sponsorBlockSkipTask?.cancel()
        sponsorBlockSegments = []
        sponsorBlockDidToastThisSession = false
        sponsorBlockSeekInFlight = false
        guard podcastIsVideo, let videoID = podcastYouTubeVideoID, !videoID.isEmpty else {
            sponsorBlockSkipTask = nil
            return
        }
        sponsorBlockSkipTask = Task { [weak self] in
            // Fetch all v1 categories once; filter by Settings each tick so toggles apply live.
            let allCats = Set(SponsorBlockCategory.allCases.map(\.rawValue))
            let segments = await SponsorBlockClient.shared.fetchSegments(
                videoID: videoID,
                categories: allCats
            )
            guard !Task.isCancelled, let self else { return }
            guard await self.podcastIsVideo, await self.podcastYouTubeVideoID == videoID else { return }
            await self.setSponsorBlockSegments(segments)

            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                await self.tickSponsorBlockSkip()
            }
        }
    }

    private func setSponsorBlockSegments(_ segments: [SponsorBlockSegment]) {
        sponsorBlockSegments = segments
    }

    private func tickSponsorBlockSkip() async {
        guard podcastYouTubeVideoID != nil else { return }
        guard SponsorBlockSettings.isEnabled else { return }
        guard podcastIsPlaying, !sponsorBlockSeekInFlight else { return }
        guard let player = podcastPlayer else { return }
        let segments = sponsorBlockSegments
        guard !segments.isEmpty else { return }

        let time = await player.currentTime
        guard
            let hit = SponsorBlockSkipLogic.activeSegment(
                at: time,
                in: segments,
                allowedCategories: SponsorBlockSettings.enabledCategories
            )
        else { return }

        sponsorBlockSeekInFlight = true
        defer { sponsorBlockSeekInFlight = false }

        await player.seek(to: hit.end)
        await publishPodcastState()
        NotificationCenter.default.post(
            name: Notification.Name("punkRallyPodcastShouldPersistProgress"),
            object: nil
        )

        if SponsorBlockSettings.showSkipToast, !sponsorBlockDidToastThisSession {
            sponsorBlockDidToastThisSession = true
            let label = SponsorBlockCategory(rawValue: hit.category)?.settingsTitle
                ?? hit.category
            NotificationCenter.default.post(
                name: Notification.Name("punkRallySponsorBlockSkipped"),
                object: nil,
                userInfo: ["category": hit.category, "label": label]
            )
        }
    }

    /// Push elapsed/rate to the system Now Playing center and snapshot observers while podcast/YouTube plays.
    private func startPodcastNowPlayingTicker() {
        podcastNowPlayingTask?.cancel()
        podcastNowPlayingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { return }
                guard case .podcast = await self.currentKind else { return }
                guard await self.podcastIsPlaying else { continue }
                await self.publishPodcastState()
            }
        }
    }

    private func publishPodcastState() async {
        // Streams (YouTube / some RSS video) often report duration 0 at open;
        // refresh from the live AVPlayer so scrub/seek have a real total.
        if podcastDuration <= 0, let player = podcastPlayer {
            let live = await player.duration
            if live.isFinite, live > 0 {
                podcastDuration = live
            }
        }
        notifySnapshotObservers(await podcastSnapshot())
        await updateNowPlaying(await podcastNowPlaying())
    }

    private func podcastSnapshot() async -> AudioSessionSnapshot? {
        guard let episodeID = podcastEpisodeID else { return nil }
        let current = await podcastPlayer?.currentTime ?? 0
        let total = podcastDuration
        return AudioSessionSnapshot(
            kind: .podcast(episodeID),
            title: podcastTitle,
            author: podcastAuthor,
            isPlaying: podcastIsPlaying,
            chapterLabel: nil,
            bookProgress: total > 0 ? min(max(current / total, 0), 1) : 0,
            playbackRate: podcastRate,
            elapsedSeconds: current,
            durationSeconds: total
        )
    }

    /// Skips the current podcast episode by `seconds` (negative rewinds).
    public func skipPodcast(by seconds: TimeInterval) async {
        guard let player = podcastPlayer else { return }
        let current = await player.currentTime
        let target = podcastDuration > 0
            ? min(max(current + seconds, 0), podcastDuration)
            : max(current + seconds, 0)
        await player.seek(to: target)
        await publishPodcastState()
        if podcastYouTubeVideoID != nil {
            NotificationCenter.default.post(
                name: Notification.Name("punkRallyPodcastShouldPersistProgress"),
                object: nil
            )
        }
    }

    /// −15 / +15 (and any interval) for the active shared session.
    public func skipPlayback(by seconds: TimeInterval) async {
        switch currentKind {
            case .podcast:
                await skipPodcast(by: seconds)
            case .audiobook:
                if seconds >= 0 {
                    await AudiobookActor.shared.skipForward(seconds)
                } else {
                    await AudiobookActor.shared.skipBackward(-seconds)
                }
                notifySnapshotObservers(await currentSnapshot())
            case .readaloud:
                if seconds >= 0 {
                    await SMILPlayerActor.shared.skipForward(seconds: seconds)
                } else {
                    await SMILPlayerActor.shared.skipBackward(seconds: -seconds)
                }
                notifySnapshotObservers(await currentSnapshot())
            case nil:
                break
        }
    }

    /// Scrub to a 0...1 fraction of the current item.
    public func seekPlayback(toFraction fraction: Double) async {
        let clamped = min(max(fraction, 0), 1)
        switch currentKind {
            case .podcast:
                guard let player = podcastPlayer else { return }
                var total = podcastDuration
                if total <= 0 {
                    let live = await player.duration
                    if live.isFinite, live > 0 {
                        podcastDuration = live
                        total = live
                    }
                }
                guard total > 0 else { return }
                await player.seek(to: total * clamped)
                await publishPodcastState()
                if podcastYouTubeVideoID != nil {
                    NotificationCenter.default.post(
                        name: Notification.Name("punkRallyPodcastShouldPersistProgress"),
                        object: nil
                    )
                }
            case .audiobook:
                await AudiobookActor.shared.seekToFraction(clamped)
                notifySnapshotObservers(await currentSnapshot())
            case .readaloud:
                // SMIL uses book-relative progress via MediaOverlay; skip if no seek API.
                if let state = await SMILPlayerActor.shared.getCurrentState(),
                    state.bookTotal > 0
                {
                    // No public seek-to-fraction on SMIL in this tree — leave progress visual only.
                    _ = state
                }
                notifySnapshotObservers(await currentSnapshot())
            case nil:
                break
        }
    }

    private func podcastNowPlaying() async -> NowPlayingInfo? {
        guard podcastEpisodeID != nil else { return nil }
        let current = await podcastPlayer?.currentTime ?? 0
        let total = podcastDuration
        return NowPlayingInfo(
            title: podcastTitle ?? "Podcast",
            artist: podcastAuthor ?? "Podcast",
            albumTitle: podcastAuthor ?? "",
            duration: total,
            elapsedTime: current,
            playbackRate: podcastRate,
            isPlaying: podcastIsPlaying,
            artwork: artworkData,
        )
    }

    public func openAudiobook(book: BookMetadata, mediaURL: URL) async throws {
        if self.book?.id == book.id,
            self.mediaURL?.standardizedFileURL == mediaURL.standardizedFileURL,
            metadata != nil
        {
            await publishState()
            return
        }

        await closePodcast()
        await teardown(syncReason: self.book == nil ? nil : .userClosedBook)

        let sessionID = UUID()
        activeSessionID = sessionID
        storytellerSessionGeneration &+= 1
        let generation = storytellerSessionGeneration
        playheadInitialized = false
        lastCheckpointWrite = .distantPast
        lastUserActionTimestampMs = 0
        self.book = book
        self.mediaURL = mediaURL
        self.resolvedPlayback = nil
        currentKind = .audiobook(book.id)

        do {
            await closeReadaloudArm(onlyIfEngineActive: true)
            await AudiobookActor.shared.cleanup()

            let loadedMetadata = try await AudiobookActor.shared.validateAndLoadAudiobook(
                url: mediaURL
            )
            guard activeSessionID == sessionID else { return }
            metadata = loadedMetadata

            let config = await SettingsActor.shared.config
            syncInterval = config.sync.progressSyncIntervalSeconds
            await AudiobookActor.shared.setPlaybackRate(config.playback.defaultPlaybackSpeed)
            await AudiobookActor.shared.setVolume(config.playback.defaultVolume)

            // Intentional format-switch handoff wins over PSA / metadata restore.
            let progression: Double
            if let handoff = await FormatSwitchHandoffStore.shared.consume(
                bookID: book.id,
                category: .audio,
            ) {
                progression = min(max(handoff.progression, 0), 1)
                debugLog(
                    "[AudioSessionActor] openAudiobook format-switch handoff progress=\(progression) precision=\(handoff.precision.rawValue) gen=\(generation)"
                )
            } else {
                let restore = await ProgressSyncActor.shared.bestRestorePosition(
                    for: book.id,
                    bookMetadataPosition: book.position,
                )
                progression = min(max(restore?.progression ?? 0, 0), 1)
                debugLog(
                    "[AudioSessionActor] openAudiobook restore source=\(restore?.source.rawValue ?? "none") progress=\(progression) gen=\(generation)"
                )
            }

            // Prepare media before publishing Now Playing so artwork/duration are valid.
            if progression > AudiobookProgressConflict.zeroEpsilon,
                loadedMetadata.totalDuration > 0
            {
                try await AudiobookActor.shared.preparePlayer(
                    at: loadedMetadata.totalDuration * progression
                )
            } else {
                try await AudiobookActor.shared.preparePlayer()
            }
            guard activeSessionID == sessionID else { return }

            if loadedMetadata.totalDuration > 0 {
                playheadInitialized = true
            }
            if let state = await AudiobookActor.shared.getCurrentState() {
                lastObservedIsPlaying = state.isPlaying
                lastSyncedLocator = makeLocator(state: state, metadata: loadedMetadata)
            }

            await installPlaybackObserver(for: sessionID)
            incomingPositionObserverID = await ProgressSyncActor.shared
                .addIncomingPositionObserver(for: book.id) { position in
                    Task {
                        await AudioSessionActor.shared.handleIncomingPosition(
                            position,
                            sessionID: sessionID,
                        )
                    }
                }

            nextPeriodicSync =
                syncInterval > 0 ? Date().addingTimeInterval(syncInterval) : .distantFuture
            if lastObservedIsPlaying {
                startRefreshTask()
            }
            await configureNowPlayingCommands(for: .audiobook(book.id))
            await publishState()
            startCoverTask(for: book, sessionID: sessionID)
            // Hydrate durable user-action clock so relaunch still protects rewinds.
            if let stored = await ProgressSyncActor.shared.lastAuthoritativeUserActionTimestamp(
                for: book.id
            ) {
                lastUserActionTimestampMs = max(lastUserActionTimestampMs, stored)
            }
            await ProgressSyncActor.shared.savePausedSessionRecord(
                AudiobookPausedSessionRecord(bookID: book.id, eligibleForRestore: true)
            )
        } catch {
            await teardown(syncReason: nil)
            notifyObservers(nil)
            throw error
        }
    }

    /// Plays a matched provider audiobook through the existing audiobook session.
    /// Position stays on device. This does not write Storyteller progress.
    public func openResolvedAudiobook(
        book: BookMetadata,
        prepared: AudiobookMetadata,
        playback: ResolvedAudiobookPlayback,
        startAt: TimeInterval?,
    ) async throws {
        let preparedIsLocal = prepared.tracks.contains { $0.url.isFileURL }
        let currentIsLocal = metadata?.tracks.contains { $0.url.isFileURL } ?? false
        if self.book?.id == book.id,
            resolvedPlayback?.provider == playback.provider,
            resolvedPlayback?.providerItemID == playback.providerItemID,
            metadata != nil,
            preparedIsLocal == currentIsLocal
        {
            await publishState()
            return
        }

        await closePodcast()
        await teardown(syncReason: self.book == nil ? nil : .userClosedBook)

        let sessionID = UUID()
        activeSessionID = sessionID
        self.book = book
        self.mediaURL = prepared.tracks.first?.url
        self.resolvedPlayback = playback
        currentKind = .audiobook(book.id)
        lastResumeWrite = .distantPast

        do {
            await closeReadaloudArm(onlyIfEngineActive: true)
            await AudiobookActor.shared.cleanup()
            metadata = try await AudiobookActor.shared.loadPreparedAudiobook(prepared)

            let config = await SettingsActor.shared.config
            syncInterval = config.sync.progressSyncIntervalSeconds
            await AudiobookActor.shared.setPlaybackRate(config.playback.defaultPlaybackSpeed)
            await AudiobookActor.shared.setVolume(config.playback.defaultVolume)

            if let startAt, startAt > 1 {
                try await AudiobookActor.shared.preparePlayer(at: startAt)
            } else {
                try await AudiobookActor.shared.preparePlayer()
            }
            if let state = await AudiobookActor.shared.getCurrentState() {
                lastObservedIsPlaying = state.isPlaying
            }

            await installPlaybackObserver(for: sessionID)
            nextPeriodicSync = .distantFuture
            if lastObservedIsPlaying {
                startRefreshTask()
            }
            await configureNowPlayingCommands(for: .audiobook(book.id))
            await publishState()
            if let artworkURL = playback.artworkURL {
                startRemoteCoverTask(url: artworkURL, sessionID: sessionID)
            } else {
                startCoverTask(for: book, sessionID: sessionID)
            }
        } catch {
            await teardown(syncReason: nil)
            notifyObservers(nil)
            throw error
        }
    }

    public func flushResolvedResume() async {
        guard resolvedPlayback != nil else { return }
        await persistResolvedResume()
    }

    public func currentResolvedAudiobookID() -> String? {
        guard let resolvedPlayback else { return nil }
        return "\(resolvedPlayback.provider.rawValue):\(resolvedPlayback.providerItemID)"
    }

    public func openReadaloud(
        bookID: BookID,
        epubPath: URL,
        title: String?,
        author: String?,
    ) async throws -> ReadaloudOpenResult {
        let loadedBookID = await SMILPlayerActor.shared.getLoadedBookID()
        let isPlaying = await SMILPlayerActor.shared.getCurrentState()?.isPlaying ?? false

        if loadedBookID == bookID && isPlaying {
            currentKind = .readaloud(bookID)
            readaloudTitle = title
            readaloudAuthor = author
            await configureNowPlayingCommands(for: .readaloud(bookID))
            await installSMILObserver()
            return .joinedLiveSession
        }

        await closePodcast()
        await closeAudiobookArmIfActive()

        try await SMILPlayerActor.shared.loadBook(
            epubPath: epubPath,
            bookID: bookID,
            title: title,
            author: author,
        )
        let config = await SettingsActor.shared.config
        await SMILPlayerActor.shared.setPlaybackRate(config.playback.defaultPlaybackSpeed)
        await SMILPlayerActor.shared.setVolume(config.playback.defaultVolume)

        currentKind = .readaloud(bookID)
        readaloudTitle = title
        readaloudAuthor = author
        await configureNowPlayingCommands(for: .readaloud(bookID))
        await installSMILObserver()
        return .openedFresh
    }

    public func setSessionCover(_ data: Data?, for bookID: BookID) async {
        guard let currentKind, currentKind.bookID == bookID else { return }
        artworkData = data
        await refreshNowPlayingForCurrentKind()
    }

    /// Artwork for the live session (podcast/YouTube cover or book cover) → Lock Screen.
    public func setSessionArtwork(_ data: Data?) async {
        guard currentKind != nil else { return }
        artworkData = data
        await refreshNowPlayingForCurrentKind()
    }

    /// Re-publish Now Playing (e.g. on background so Lock Screen shows fresh elapsed).
    public func refreshNowPlaying() async {
        await refreshNowPlayingForCurrentKind()
    }

    /// Lock / background must not tear down a live podcast. Re-assert continued
    /// audio on the existing item when the system pauses a video timebase.
    public func maintainPodcastPlaybackForBackground() async {
        let isPodcast: Bool
        if case .podcast = currentKind {
            isPodcast = true
        } else {
            isPodcast = false
        }
        guard
            InternalVideoPlaybackLifecycle.shouldMaintainPlaybackInBackground(
                hasPodcastSession: isPodcast,
                isPlaying: podcastIsPlaying
            )
        else { return }
        await configurePodcastBackgroundAudio()
    }

    public func closeAudiobook() async {
        // Explicit close: keep progress checkpoints, but do not auto-restore NP.
        if let book {
            await ProgressSyncActor.shared.savePausedSessionRecord(
                AudiobookPausedSessionRecord(bookID: book.id, eligibleForRestore: false)
            )
        }
        await teardown(syncReason: .userClosedBook)
        notifyObservers(nil)
    }

    /// Lifecycle flush for background / terminate. Checkpoints even when Storyteller
    /// upload interval would not fire. Force-quit may never call this — periodic
    /// checkpoints are the safety net.
    public func flushLifecycleProgress(reason: SyncReason) async {
        guard case .audiobook = currentKind, resolvedPlayback == nil else {
            if resolvedPlayback != nil {
                await persistResolvedResume()
            }
            return
        }
        debugLog("[AudioSessionActor] flushLifecycleProgress reason=\(reason.rawValue)")
        await syncProgress(reason: reason)
    }

    /// Restores the last eligible Storyteller audiobook into a paused session
    /// without auto-playing. Media is prepared before Now Playing is published.
    @discardableResult
    public func restorePausedAudiobookSessionIfNeeded() async -> Bool {
        guard currentKind == nil else { return false }
        guard let record = await ProgressSyncActor.shared.loadPausedSessionRecord(),
            record.eligibleForRestore
        else { return false }

        do {
            try await openAudiobook(bookID: record.bookID)
            guard case .audiobook(let openedID) = currentKind, openedID == record.bookID,
                metadata != nil
            else {
                debugLog(
                    "[AudioSessionActor] paused restore incomplete for \(record.bookID)"
                )
                return false
            }
            // Ensure we stay paused after restore — never autoplay across relaunch.
            await AudiobookActor.shared.pause()
            lastObservedIsPlaying = false
            await publishState()
            if let state = await AudiobookActor.shared.getCurrentState(), state.isPlaying {
                debugLog(
                    "[AudioSessionActor] paused restore still playing for \(record.bookID); treating as failure"
                )
                return false
            }
            debugLog(
                "[AudioSessionActor] restored paused session for \(record.bookID) without autoplay"
            )
            return true
        } catch {
            // Keep saved progress; surface a recoverable empty NP state.
            debugLog(
                "[AudioSessionActor] paused restore failed for \(record.bookID): \(error)"
            )
            return false
        }
    }

    /// Explicit Stop / media switch — progress is kept, session is not auto-restored.
    public func clearPausedSessionRestoreEligibility() async {
        if let book {
            await ProgressSyncActor.shared.savePausedSessionRecord(
                AudiobookPausedSessionRecord(bookID: book.id, eligibleForRestore: false)
            )
        } else {
            await ProgressSyncActor.shared.savePausedSessionRecord(nil)
        }
    }

    /// Apply an explicit listening-history restore into the live player + PSA.
    ///
    /// Order is intentional: validate locator → stamp user-action clock (blocks
    /// delayed server navigation) → seek + verify landing → only then persist
    /// authoritative checkpoint / queue Storyteller sync. Failed seeks never
    /// commit progress. Session replacement mid-flight returns `.sessionReplaced`.
    @discardableResult
    public func restoreListeningPosition(
        locator: BookLocator,
        locationDescription: String,
    ) async -> ListeningRestoreResult {
        guard case .audiobook = currentKind,
            let book,
            let metadata,
            let sessionID = activeSessionID
        else {
            return .noActiveBook
        }
        let bookID = book.id
        let generation = storytellerSessionGeneration
        let knownHrefs = Set(metadata.tracks.map(\.href)).union(metadata.chapters.map(\.id))

        guard
            let target = AudiobookProgressConflict.validatedRestoreProgression(
                locator: locator,
                knownHrefs: knownHrefs,
            )
        else {
            debugLog("[AudioSessionActor] restoreListeningPosition invalid locator href=\(locator.href)")
            return .invalidLocator
        }

        // Stamp BEFORE seek so a delayed sync response cannot navigate away
        // while we are mid-restore. Does not yet write a progress checkpoint.
        let timestamp = floor(Date().timeIntervalSince1970 * 1_000)
        lastUserActionTimestampMs = timestamp
        await ProgressSyncActor.shared.noteAuthoritativeUserAction(
            bookID: bookID,
            timestamp: timestamp,
            persist: true,
        )
        guard isRestoreSessionIntact(sessionID: sessionID, generation: generation, bookID: bookID)
        else {
            return .sessionReplaced
        }

        await AudiobookActor.shared.seekToTotalProgressFraction(target)
        guard isRestoreSessionIntact(sessionID: sessionID, generation: generation, bookID: bookID)
        else {
            return .sessionReplaced
        }

        guard let liveMetadata = self.metadata, liveMetadata.totalDuration > 0,
            let state = await AudiobookActor.shared.getCurrentState()
        else {
            if isRestoreSessionIntact(sessionID: sessionID, generation: generation, bookID: bookID) {
                return .seekFailed
            }
            return .sessionReplaced
        }
        let landed = state.currentTime / liveMetadata.totalDuration
        guard
            AudiobookProgressConflict.seekLandedWithinTolerance(
                targetProgression: target,
                landedProgression: landed,
                durationSeconds: liveMetadata.totalDuration,
            )
        else {
            debugLog(
                "[AudioSessionActor] restoreListeningPosition seek missed target=\(target) landed=\(landed) duration=\(liveMetadata.totalDuration)"
            )
            return .seekFailed
        }

        playheadInitialized = true
        // Persist the verified playhead — not the pre-seek request alone.
        let verifiedLocator = makeLocator(state: state, metadata: liveMetadata)
        let syncResult = await ProgressSyncActor.shared.restorePosition(
            bookID: bookID,
            locator: verifiedLocator,
            locationDescription: locationDescription,
        )
        guard isRestoreSessionIntact(sessionID: sessionID, generation: generation, bookID: bookID)
        else {
            return .sessionReplaced
        }

        switch syncResult {
            case .rejected:
                debugLog("[AudioSessionActor] restoreListeningPosition sync rejected after seek")
                return .syncRejected
            case .failed:
                debugLog("[AudioSessionActor] restoreListeningPosition persistence failed after seek")
                return .syncFailed
            case .success, .queued:
                lastSyncedLocator = verifiedLocator
                await publishState()
                return .success
        }
    }

    /// True while the same Storyteller audiobook session is still active after an await.
    private func isRestoreSessionIntact(
        sessionID: UUID,
        generation: UInt64,
        bookID: BookID,
    ) -> Bool {
        guard activeSessionID == sessionID,
            storytellerSessionGeneration == generation,
            self.book?.id == bookID,
            case .audiobook(let openID) = currentKind,
            openID == bookID
        else {
            return false
        }
        return true
    }

    public func closeAudiobookArmIfActive() async {
        if case .audiobook = currentKind {
            await closeAudiobook()
        } else if await SMILPlayerActor.shared.activeAudioPlayer == .audiobook {
            await AudiobookActor.shared.cleanup()
        }
    }

    public func closeCurrent() async {
        switch currentKind {
            case .audiobook:
                await closeAudiobook()
            case .readaloud:
                await closeReadaloudArm()
            case .podcast:
                await closePodcast()
            case nil:
                break
        }
    }

    public func close(ifOwnedBy bookID: BookID) async {
        switch currentKind {
            case .audiobook(let id) where id == bookID:
                await closeAudiobook()
            case .readaloud(let id) where id == bookID:
                await closeReadaloudArm()
            default:
                if case .podcast = currentKind, currentKind?.bookID == bookID {
                    await closePodcast()
                } else if await SMILPlayerActor.shared.getLoadedBookID() == bookID {
                    await SMILPlayerActor.shared.cleanup()
                }
        }
    }

    public func currentSessionKind() -> AudioSessionKind? {
        currentKind
    }

    @discardableResult
    public func attach(id: UUID = UUID()) -> UUID {
        attachments.insert(id)
        return id
    }

    public func detach(id: UUID) {
        attachments.remove(id)
    }

    public var attachmentCount: Int {
        attachments.count
    }

    public func transport(_ command: AudioSessionTransportCommand) async throws {
        switch currentKind {
            case .audiobook:
                switch command {
                    case .play:
                        try await AudiobookActor.shared.play()
                    case .pause:
                        await AudiobookActor.shared.pause()
                    case .togglePlayPause:
                        try await AudiobookActor.shared.togglePlayPause()
                }
            case .readaloud:
                switch command {
                    case .play:
                        try await SMILPlayerActor.shared.play()
                    case .pause:
                        await SMILPlayerActor.shared.pause()
                    case .togglePlayPause:
                        try await SMILPlayerActor.shared.togglePlayPause()
                }
            case .podcast:
                switch command {
                    case .play:
                        guard let player = podcastPlayer else { break }
                        let generation = podcastSessionGeneration
                        let pauseToken = podcastPauseToken
                        await player.play()
                        // Do not claim Pause/playing until the playhead moves.
                        let result = await waitForPodcastTimeProgress(
                            player: player,
                            generation: generation,
                            pauseToken: pauseToken,
                            timeout: 8.0
                        )
                        switch result {
                            case .progressed:
                                startPodcastNowPlayingTicker()
                            case .superseded:
                                break
                            case .failed, .timedOut:
                                if podcastSessionGeneration == generation,
                                    podcastPauseToken == pauseToken
                                {
                                    await player.pause()
                                    podcastIsPlaying = false
                                    await publishPodcastState()
                                }
                        }
                    case .pause:
                        podcastPauseToken &+= 1
                        await podcastPlayer?.pause()
                        podcastIsPlaying = false
                        podcastNowPlayingTask?.cancel()
                        podcastNowPlayingTask = nil
                        await publishPodcastState()
                        NotificationCenter.default.post(
                            name: Notification.Name("punkRallyPodcastShouldPersistProgress"),
                            object: nil
                        )
                    case .togglePlayPause:
                        if podcastIsPlaying {
                            try await transport(.pause)
                        } else {
                            try await transport(.play)
                        }
                }
            case nil:
                break
        }
    }

    public func setPlaybackRate(_ rate: Double) async {
        let clamped = min(max(rate, 0.5), 10)
        switch currentKind {
            case .audiobook:
                await AudiobookActor.shared.setPlaybackRate(clamped)
                await publishState()
            case .readaloud:
                await SMILPlayerActor.shared.setPlaybackRate(clamped)
            case .podcast:
                podcastRate = clamped
                await podcastPlayer?.setRate(clamped)
                await publishPodcastState()
            case nil:
                return
        }
        try? await SettingsActor.shared.updateConfig(defaultPlaybackSpeed: clamped)
    }

    public func cyclePlaybackRate() async {
        let current = await currentSnapshot()?.playbackRate ?? 1
        let next =
            Self.playbackRateSteps.first { $0 > current + 0.001 }
            ?? Self.playbackRateSteps[0]
        await setPlaybackRate(next)
    }

    public func control(_ command: AudiobookSessionCommand) async throws {
        guard metadata != nil else { throw AudiobookSessionError.audiobookNotOpen }

        var seekReason: SyncReason?
        switch command {
            case .togglePlayPause:
                try await AudiobookActor.shared.togglePlayPause()
            case .skipBackward:
                await AudiobookActor.shared.skipBackward()
                seekReason = .userSkippedBackward
            case .skipForward:
                await AudiobookActor.shared.skipForward()
                seekReason = .userSkippedForward
            case .previousChapter:
                await previousChapter()
                seekReason = .userSelectedChapter
            case .nextChapter:
                await AudiobookActor.shared.skipToNextChapter()
                seekReason = .userSelectedChapter
            case .seekChapterFraction(let fraction):
                await seekWithinCurrentChapter(fraction: fraction)
                seekReason = .userDraggedSeekBar
            case .selectChapter(let chapterID):
                await AudiobookActor.shared.seekToChapter(href: chapterID)
                seekReason = .userSelectedChapter
            case .setPlaybackRate(let value):
                await setPlaybackRate(value)
            case .setVolume(let value):
                let volume = min(max(value, 0), 1)
                await AudiobookActor.shared.setVolume(volume)
                try await SettingsActor.shared.updateConfig(defaultVolume: volume)
            case .startSleepTimer(let seconds):
                startSleepTimer(seconds: seconds)
            case .startEndOfChapterSleepTimer:
                await startEndOfChapterSleepTimer()
            case .cancelSleepTimer:
                cancelSleepTimer()
            case .acceptServerPosition:
                await acceptServerPosition()
            case .declineServerPosition:
                pendingServerPosition = nil
        }

        if let seekReason, let book {
            let timestamp = floor(Date().timeIntervalSince1970 * 1_000)
            lastUserActionTimestampMs = timestamp
            await ProgressSyncActor.shared.noteAuthoritativeUserAction(
                bookID: book.id,
                timestamp: timestamp,
                persist: true,
            )
            await syncProgress(reason: seekReason, isExplicitUserAction: true)
        }

        await publishState()
    }

    @discardableResult
    public func addStateObserver(
        id: UUID = UUID(),
        _ observer: @escaping @Sendable (AudiobookSessionState?) -> Void,
    ) async -> UUID {
        observers[id] = observer
        observer(await makeState())
        return id
    }

    public func removeStateObserver(id: UUID) {
        observers.removeValue(forKey: id)
    }

    /// Duration + track starts for Previous Positions exact timestamps.
    /// Does not mutate playback, checkpoints, or sync state.
    public func listeningHistoryDisplayContext() -> AudiobookListeningHistoryDisplayContext? {
        guard let metadata, metadata.totalDuration > 0 else { return nil }
        var starts: [String: TimeInterval] = [:]
        starts.reserveCapacity(metadata.tracks.count)
        for track in metadata.tracks {
            starts[track.href] = track.startTime
        }
        return AudiobookListeningHistoryDisplayContext(
            totalDuration: metadata.totalDuration,
            trackStartByHref: starts,
        )
    }

    public func currentState() async -> AudiobookSessionState? {
        await makeState()
    }

    @discardableResult
    public func addSnapshotObserver(
        id: UUID = UUID(),
        _ observer: @escaping @Sendable (AudioSessionSnapshot?) -> Void,
    ) async -> UUID {
        snapshotObservers[id] = observer
        observer(await currentSnapshot())
        return id
    }

    public func removeSnapshotObserver(id: UUID) {
        snapshotObservers.removeValue(forKey: id)
    }

    #if DEBUG
    // Local data seam ONLY in the unsigned native geometry host. Publication
    // still traverses the real actor observer/monitor/live-policy pipeline.
    private var geometryLifecycleSnapshot: AudioSessionSnapshot?
    private var usesGeometryLifecycleSnapshot: Bool {
        Bundle.main.bundleIdentifier == "com.punkrally.reader.geometry"
            && ["cover", "async", "launch"].contains(
                ProcessInfo.processInfo.environment["INKAMP_GEOMETRY_LIFECYCLE"] ?? "")
    }
    public func publishGeometryLifecycleSnapshot(_ snapshot: AudioSessionSnapshot?) {
        guard usesGeometryLifecycleSnapshot else { return }
        geometryLifecycleSnapshot = snapshot
        currentKind = snapshot?.kind
        notifySnapshotObservers(snapshot)
    }
    #endif

    public func currentSnapshot() async -> AudioSessionSnapshot? {
        #if DEBUG
        if usesGeometryLifecycleSnapshot { return geometryLifecycleSnapshot }
        #endif
        switch currentKind {
            case .audiobook:
                return (await makeState()).flatMap(audiobookSnapshot(from:))
            case .readaloud(let id):
                guard let state = await SMILPlayerActor.shared.getCurrentState() else {
                    return nil
                }
                return readaloudSnapshot(from: state, fallbackBookID: id)
            case .podcast:
                return await podcastSnapshot()
            case nil:
                return nil
        }
    }

    /// Full audiobook session state (chapters + chapter progress) for format-switch capture.
    public func currentAudiobookSessionState() async -> AudiobookSessionState? {
        guard case .audiobook = currentKind else { return nil }
        return await makeState()
    }

    /// Last locator synced/built for the open audiobook session, if any.
    public func currentAudiobookLocator() async -> BookLocator? {
        if let lastSyncedLocator { return lastSyncedLocator }
        guard let metadata, let state = await AudiobookActor.shared.getCurrentState() else {
            return nil
        }
        return makeLocator(state: state, metadata: metadata)
    }

    private func closeReadaloudArm(onlyIfEngineActive: Bool = false) async {
        if let smilObserverID {
            await SMILPlayerActor.shared.removeStateObserver(id: smilObserverID)
            self.smilObserverID = nil
        }
        if case .readaloud = currentKind {
            currentKind = nil
            readaloudTitle = nil
            readaloudAuthor = nil
            artworkData = nil
            notifySnapshotObservers(nil)
            await teardownNowPlayingCommands()
        }
        if onlyIfEngineActive {
            if await SMILPlayerActor.shared.activeAudioPlayer == .smil {
                await SMILPlayerActor.shared.cleanup()
            }
        } else {
            await SMILPlayerActor.shared.cleanup()
        }
    }

    private func installSMILObserver() async {
        guard smilObserverID == nil else { return }
        smilObserverID = await SMILPlayerActor.shared.addStateObserver { state in
            Task {
                await AudioSessionActor.shared.handleSMILStateChange(state)
            }
        }
    }

    private func handleSMILStateChange(_ state: SMILPlaybackState) async {
        guard case .readaloud(let id) = currentKind else { return }
        guard let bookID = state.bookID else {
            if let smilObserverID {
                await SMILPlayerActor.shared.removeStateObserver(id: smilObserverID)
                self.smilObserverID = nil
            }
            currentKind = nil
            readaloudTitle = nil
            readaloudAuthor = nil
            artworkData = nil
            notifySnapshotObservers(nil)
            await teardownNowPlayingCommands()
            return
        }
        if bookID != id {
            currentKind = .readaloud(bookID)
        }
        notifySnapshotObservers(readaloudSnapshot(from: state, fallbackBookID: bookID))
        await updateNowPlaying(readaloudNowPlaying(from: state))
    }

    private func readaloudSnapshot(
        from state: SMILPlaybackState,
        fallbackBookID: BookID,
    ) -> AudioSessionSnapshot {
        AudioSessionSnapshot(
            kind: .readaloud(state.bookID ?? fallbackBookID),
            title: readaloudTitle,
            author: readaloudAuthor,
            isPlaying: state.isPlaying,
            chapterLabel: state.chapterLabel,
            bookProgress: state.bookTotal > 0 ? state.bookElapsed / state.bookTotal : 0,
            playbackRate: state.playbackRate,
            elapsedSeconds: state.bookElapsed,
            durationSeconds: state.bookTotal,
            chapterRemainingSeconds: state.chapterTotal > 0
                ? max(0, state.chapterTotal - state.chapterElapsed) : nil
        )
    }

    private func audiobookSnapshot(from state: AudiobookSessionState) -> AudioSessionSnapshot? {
        guard case .audiobook(let id) = currentKind else { return nil }
        let chapter = state.currentChapterIndex.flatMap { state.chapters[safe: $0] }
        return AudioSessionSnapshot(
            kind: .audiobook(id),
            title: state.title,
            author: state.author,
            isPlaying: state.isPlaying,
            chapterLabel: chapter?.title,
            bookProgress: state.bookProgress,
            playbackRate: state.playbackRate,
            elapsedSeconds: state.currentTime,
            durationSeconds: state.duration,
            chapterRemainingSeconds: chapter != nil && state.chapterDuration > 0
                ? max(0, state.chapterDuration - state.chapterElapsed) : nil
        )
    }

    private func notifySnapshotObservers(_ snapshot: AudioSessionSnapshot?) {
        for observer in snapshotObservers.values {
            observer(snapshot)
        }
    }

    private func installPlaybackObserver(for sessionID: UUID) async {
        let (stream, continuation) = AsyncStream.makeStream(
            of: AudiobookPlaybackState.self
        )
        playbackEventContinuation = continuation
        playbackEventTask = Task { [weak self] in
            for await state in stream {
                guard !Task.isCancelled, let self else { return }
                await self.handlePlaybackStateChange(state, sessionID: sessionID)
            }
        }
        playbackObserverID = await AudiobookActor.shared.addStateObserver { state in
            continuation.yield(state)
        }
    }

    private func handlePlaybackStateChange(
        _ state: AudiobookPlaybackState,
        sessionID: UUID,
    ) async {
        guard activeSessionID == sessionID else { return }
        let shouldSyncPause = lastObservedIsPlaying && !state.isPlaying
        lastObservedIsPlaying = state.isPlaying

        if state.isPlaying {
            startRefreshTaskIfNeeded()
        } else {
            stopRefreshTask()
        }

        if shouldSyncPause {
            // Covers Bluetooth route loss and AVAudioSession interruptions —
            // AudiobookActor pauses and notifies here.
            await syncProgress(reason: .userPausedPlayback)
            await ProgressUploadManager.shared.enqueuePendingUploads()
        }
        await publishState(using: state)
    }

    private func handleIncomingPosition(
        _ position: IncomingServerPosition,
        sessionID: UUID,
    ) async {
        guard activeSessionID == sessionID, let book else { return }
        let config = await SettingsActor.shared.config
        let storedUserAction =
            await ProgressSyncActor.shared.lastAuthoritativeUserActionTimestamp(for: book.id)
        let shouldNavigate = AudiobookProgressConflict.shouldNavigateToIncomingServer(
            incomingTimestamp: position.timestamp,
            lastUserActionTimestamp: lastUserActionTimestampMs > 0
                ? lastUserActionTimestampMs
                : storedUserAction,
            autoSyncEnabled: config.sync.autoSyncToNewerServerPosition,
        )
        if shouldNavigate {
            debugLog(
                "[AudioSessionActor] accepting server position ts=\(position.timestamp) gen=\(storytellerSessionGeneration)"
            )
            await navigate(to: position)
        } else if config.sync.autoSyncToNewerServerPosition {
            debugLog(
                "[AudioSessionActor] ignoring stale server position ts=\(position.timestamp) vs userAction=\(lastUserActionTimestampMs)"
            )
        } else {
            pendingServerPosition = position
            await publishState()
        }
    }

    private func acceptServerPosition() async {
        guard let position = pendingServerPosition else { return }
        pendingServerPosition = nil
        await navigate(to: position)
    }

    private func navigate(to position: IncomingServerPosition) async {
        guard let progression = position.locator.locations?.totalProgression else { return }
        let clampedProgression = min(max(progression, 0), 1)
        await AudiobookActor.shared.seekToTotalProgressFraction(clampedProgression)
        if let metadata, let state = await AudiobookActor.shared.getCurrentState() {
            lastSyncedLocator = makeLocator(state: state, metadata: metadata)
        }
        pendingServerPosition = nil
    }

    private func previousChapter() async {
        guard let metadata,
            let index = await AudiobookActor.shared.getCurrentChapterIndex(),
            metadata.chapters.indices.contains(index),
            let state = await AudiobookActor.shared.getCurrentState()
        else { return }

        let chapter = metadata.chapters[index]
        let progress =
            chapter.duration > 0
            ? max(0, state.currentTime - chapter.startTime) / chapter.duration
            : 0
        let now = Date()
        let justRestarted = lastRestartTime.map { now.timeIntervalSince($0) < 2 } ?? false

        if progress > 0.01 && !justRestarted {
            await AudiobookActor.shared.seekToChapter(href: chapter.id)
            lastRestartTime = now
        } else if index > 0 {
            await AudiobookActor.shared.seekToChapter(href: metadata.chapters[index - 1].id)
            lastRestartTime = nil
        } else {
            await AudiobookActor.shared.seekToChapter(href: chapter.id)
            lastRestartTime = now
        }
    }

    private func seekWithinCurrentChapter(fraction: Double) async {
        guard let metadata,
            let index = await AudiobookActor.shared.getCurrentChapterIndex(),
            metadata.chapters.indices.contains(index)
        else { return }

        let chapter = metadata.chapters[index]
        let clampedFraction = min(max(fraction, 0), 1)
        await AudiobookActor.shared.seek(
            to: chapter.startTime + chapter.duration * clampedFraction
        )
    }

    private func startSleepTimer(seconds: TimeInterval) {
        guard seconds > 0 else {
            cancelSleepTimer()
            return
        }
        sleepTimerMode = .duration
        sleepTimerRemaining = seconds
        sleepTimerChapterID = nil
        lastSleepTimerUpdate = Date()
    }

    private func startEndOfChapterSleepTimer() async {
        let index = await AudiobookActor.shared.getCurrentChapterIndex()
        sleepTimerMode = .endOfChapter
        sleepTimerRemaining = nil
        sleepTimerChapterID = index.flatMap { metadata?.chapters[safe: $0]?.id }
        lastSleepTimerUpdate = Date()
    }

    private func cancelSleepTimer() {
        sleepTimerMode = nil
        sleepTimerRemaining = nil
        sleepTimerChapterID = nil
    }

    private func startRefreshTaskIfNeeded() {
        guard refreshTask == nil else { return }
        startRefreshTask()
    }

    private func startRefreshTask() {
        refreshTask?.cancel()
        lastSleepTimerUpdate = Date()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                await self.refresh()
            }
        }
    }

    private func stopRefreshTask() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    private func refresh() async {
        guard let state = await AudiobookActor.shared.getCurrentState() else { return }
        await updateSleepTimer(using: state)

        if resolvedPlayback == nil, playheadInitialized, state.isPlaying,
            Date().timeIntervalSince(lastCheckpointWrite)
                >= AudiobookProgressConflict.checkpointIntervalSeconds
        {
            await persistRecoveryCheckpoint(
                reason: "periodicCheckpoint",
                state: state,
                recordMilestone: false,
                isExplicitUserAction: false,
            )
        }

        if state.isPlaying, syncInterval > 0, Date() >= nextPeriodicSync {
            await syncProgress(reason: .periodicDuringActivePlayback)
            nextPeriodicSync = Date().addingTimeInterval(syncInterval)
        } else if resolvedPlayback != nil, state.isPlaying,
            Date().timeIntervalSince(lastResumeWrite) >= 5
        {
            await persistResolvedResume(using: state)
        }
        await publishState(using: state)
    }

    private func updateSleepTimer(using state: AudiobookPlaybackState) async {
        let now = Date()
        defer { lastSleepTimerUpdate = now }
        guard state.isPlaying, let sleepTimerMode else { return }

        switch sleepTimerMode {
            case .duration:
                let remaining = max(
                    0,
                    (sleepTimerRemaining ?? 0) - now.timeIntervalSince(lastSleepTimerUpdate),
                )
                sleepTimerRemaining = remaining
                if remaining <= 0 {
                    cancelSleepTimer()
                    await AudiobookActor.shared.pause()
                }
            case .endOfChapter:
                guard let metadata,
                    let index = state.currentChapterIndex,
                    metadata.chapters.indices.contains(index)
                else { return }
                let chapter = metadata.chapters[index]
                let elapsed = max(0, state.currentTime - chapter.startTime)
                if chapter.id != sleepTimerChapterID || elapsed >= chapter.duration - 0.5 {
                    cancelSleepTimer()
                    await AudiobookActor.shared.pause()
                }
        }
    }

    private func publishState(using suppliedState: AudiobookPlaybackState? = nil) async {
        let state = await makeState(using: suppliedState)
        notifyObservers(state)
        if case .audiobook = currentKind {
            await updateNowPlaying(audiobookNowPlaying(from: state))
        }
    }

    private func makeState(
        using suppliedState: AudiobookPlaybackState? = nil
    ) async -> AudiobookSessionState? {
        guard let book, let metadata else { return nil }

        let state: AudiobookPlaybackState
        if let suppliedState {
            state = suppliedState
        } else if let currentState = await AudiobookActor.shared.getCurrentState() {
            state = currentState
        } else {
            return nil
        }

        let chapter = state.currentChapterIndex.flatMap { metadata.chapters[safe: $0] }
        let rawChapterElapsed = chapter.map { state.currentTime - $0.startTime } ?? 0
        let chapterDuration = chapter?.duration ?? 0
        let chapterElapsed = min(max(rawChapterElapsed, 0), max(chapterDuration, 0))
        let chapterProgress =
            chapterDuration > 0 ? min(max(chapterElapsed / chapterDuration, 0), 1) : 0
        let bookProgress =
            state.duration > 0 ? min(max(state.currentTime / state.duration, 0), 1) : 0

        return AudiobookSessionState(
            bookID: book.uuid,
            sourceID: book.sourceID,
            title: book.title,
            author: book.authors?.first?.name ?? metadata.author ?? "",
            isPlaying: state.isPlaying,
            currentTime: state.currentTime,
            duration: state.duration,
            bookProgress: bookProgress,
            currentChapterID: chapter?.id,
            currentChapterIndex: state.currentChapterIndex,
            chapterElapsed: chapterElapsed,
            chapterDuration: chapterDuration,
            chapterProgress: chapterProgress,
            playbackRate: Double(state.playbackRate),
            volume: Double(state.volume),
            chapters: metadata.chapters.map {
                AudiobookSessionChapter(id: $0.id, title: $0.title, duration: $0.duration)
            },
            sleepTimerMode: sleepTimerMode,
            sleepTimerRemaining: sleepTimerRemaining,
            pendingServerPosition: pendingServerPosition.map {
                AudiobookSessionServerPosition(
                    title: $0.locator.title,
                    totalProgression: $0.locator.locations?.totalProgression,
                )
            },
        )
    }

    private func notifyObservers(_ state: AudiobookSessionState?) {
        for observer in observers.values {
            observer(state)
        }
        if case .audiobook = currentKind {
            notifySnapshotObservers(state.flatMap(audiobookSnapshot(from:)))
        }
    }

    /// Adds the current audiobook position to Previous Positions without changing
    /// playback. Returns false for readaloud/podcast (no Previous Positions) or when the
    /// checkpoint is rejected.
    public func markListeningSpot() async -> Bool {
        guard case .audiobook = currentKind else { return false }
        let result = await persistRecoveryCheckpoint(
            reason: SyncReason.userMarkedSpot.rawValue,
            recordMilestone: true,
        )
        if case .saved = result { return true }
        return false
    }

    private func syncProgress(reason: SyncReason, isExplicitUserAction: Bool = false) async {
        if resolvedPlayback != nil {
            await persistResolvedResume()
            return
        }
        guard let book, let metadata,
            let state = await AudiobookActor.shared.getCurrentState()
        else { return }

        let chapter = state.currentChapterIndex.flatMap { metadata.chapters[safe: $0] }
        let chapterProgress =
            chapter.map {
                $0.duration > 0
                    ? min(max((state.currentTime - $0.startTime) / $0.duration, 0), 1)
                    : 0
            } ?? 0
        let locator = makeLocator(state: state, metadata: metadata)
        let timestamp = floor(Date().timeIntervalSince1970 * 1_000)
        let explicit =
            isExplicitUserAction
            || reason == .userConfirmedRestart
            || reason == .userRestoredFromHistory
            || reason == .userDraggedSeekBar
            || reason == .userSkippedForward
            || reason == .userSkippedBackward
            || reason == .userSelectedChapter
        let initialized = playheadInitialized && metadata.totalDuration > 0

        // Even when the locator is unchanged, checkpoint writes must still pass
        // PSA conflict validation — never bypass via lastSyncedLocator short-circuit.
        if locator != lastSyncedLocator {
            let result = await ProgressSyncActor.shared.syncProgress(
                bookID: book.id,
                locator: locator,
                timestamp: timestamp,
                reason: reason,
                sourceIdentifier: "Audiobook Player",
                locationDescription:
                    "\(chapter?.title ?? "Audiobook"), \(Int(chapterProgress * 100))%",
                playheadInitialized: initialized,
                isExplicitUserAction: explicit,
            )
            switch result {
                case .success, .queued:
                    lastSyncedLocator = locator
                case .rejected:
                    debugLog(
                        "[AudioSessionActor] syncProgress rejected (\(reason.rawValue)); skipping checkpoint"
                    )
                    return
                case .failed:
                    // Network/queue failure — still attempt a validated local checkpoint.
                    break
            }
        }

        await persistRecoveryCheckpoint(
            reason: reason.rawValue,
            state: state,
            recordMilestone: isMilestoneReason(reason),
            isExplicitUserAction: explicit,
            eventTimestamp: timestamp,
        )
    }

    private func isMilestoneReason(_ reason: SyncReason) -> Bool {
        switch reason {
            case .userPausedPlayback, .userClosedBook, .userDraggedSeekBar,
                .userSkippedForward, .userSkippedBackward, .userMarkedSpot, .userSelectedChapter,
                .userConfirmedRestart, .userRestoredFromHistory, .userSwitchedFormat,
                .appBackgrounding, .appTerminating:
                return true
            case .userFlippedPage, .userStartedPlayback, .periodicDuringActivePlayback,
                .periodicWhileReading, .connectionRestored, .watchReconnected,
                .relayedFromWatch, .initialLoad, .appWokeFromSleep:
                return false
        }
    }

    @discardableResult
    private func persistRecoveryCheckpoint(
        reason: String,
        state: AudiobookPlaybackState? = nil,
        recordMilestone: Bool,
        isExplicitUserAction: Bool = false,
        eventTimestamp: Double? = nil,
    ) async -> CheckpointSaveResult {
        guard resolvedPlayback == nil,
            let book, let metadata
        else { return .failed }
        let playbackState: AudiobookPlaybackState
        if let state {
            playbackState = state
        } else if let current = await AudiobookActor.shared.getCurrentState() {
            playbackState = current
        } else {
            return .failed
        }

        let locator = makeLocator(state: playbackState, metadata: metadata)
        let progression = locator.locations?.totalProgression ?? 0
        let timestamp = eventTimestamp ?? floor(Date().timeIntervalSince1970 * 1_000)
        let checkpoint = AudiobookRecoveryCheckpoint(
            bookID: book.id,
            locator: locator,
            totalProgression: progression,
            timestamp: timestamp,
            reason: reason,
            sessionGeneration: storytellerSessionGeneration,
        )
        // Validation lives entirely inside PSA so every path is protected.
        let result = await ProgressSyncActor.shared.saveRecoveryCheckpoint(
            checkpoint,
            playheadInitialized: playheadInitialized && metadata.totalDuration > 0,
            isExplicitUserAction: isExplicitUserAction,
        )
        switch result {
            case .saved:
                lastCheckpointWrite = Date()
                if recordMilestone {
                    let chapter = playbackState.currentChapterIndex.flatMap {
                        metadata.chapters[safe: $0]
                    }
                    let syncReason = SyncReason(rawValue: reason) ?? .periodicDuringActivePlayback
                    await ProgressSyncActor.shared.recordListeningMilestone(
                        AudiobookListeningMilestone(
                            bookID: book.id,
                            locator: locator,
                            totalProgression: progression,
                            timestamp: timestamp,
                            // Percent is rendered separately; keep a chapter/title fallback only.
                            locationDescription: chapter?.title ?? "Audiobook",
                            reason: syncReason,
                        )
                    )
                }
                // Do NOT re-enable paused-session restore here — only openAudiobook
                // marks eligibility true; Stop/Close clear it.
            case .rejected, .rejectedStale, .failed:
                debugLog(
                    "[AudioSessionActor] checkpoint not saved (\(result)) reason=\(reason)"
                )
        }
        return result
    }

    private func makeLocator(
        state: AudiobookPlaybackState,
        metadata: AudiobookMetadata,
    ) -> BookLocator {
        let progress = state.duration > 0 ? state.currentTime / state.duration : 0
        let chapter = state.currentChapterIndex.flatMap { metadata.chapters[safe: $0] }
        let chapterProgress =
            chapter.map {
                $0.duration > 0
                    ? min(max((state.currentTime - $0.startTime) / $0.duration, 0), 1)
                    : 0
            } ?? 0
        return BookLocator(
            href: state.currentTrackHref ?? "audiobook",
            type: state.currentTrackType ?? "audio/mp4",
            title: chapter?.title,
            locations: BookLocator.Locations(
                fragments: ["t=\(state.currentTrackTime)"],
                progression: chapterProgress,
                position: nil,
                totalProgression: progress,
                cssSelector: nil,
                partialCfi: nil,
                domRange: nil,
            ),
            text: nil,
        )
    }

    private func coverData(for book: BookMetadata) async -> Data? {
        if let data = await BookServiceActor.shared.cachedCoverData(for: book.id, audio: true) {
            return data
        }
        if let data = await BookServiceActor.shared.cachedCoverData(for: book.id, audio: false) {
            return data
        }

        for audio in [true, false] {
            let response = await BookServiceActor.shared.loadCover(
                for: book.id,
                audio: audio,
                width: 1_024,
                height: 1_024,
                version: book.updatedAt,
                allowNetwork: true,
                policy: .cachedThenFetch,
            )
            switch response {
                case .cached(let data): return data
                case .fetched(let cover): return cover.data
                case .missing, .skippedOffline: continue
            }
        }
        return nil
    }

    private func persistResolvedResume(using suppliedState: AudiobookPlaybackState? = nil) async {
        guard let playback = resolvedPlayback, let metadata else { return }
        let state: AudiobookPlaybackState?
        if let suppliedState {
            state = suppliedState
        } else {
            state = await AudiobookActor.shared.getCurrentState()
        }
        guard let state else { return }
        let index = state.currentChapterIndex ?? 0
        let chapter = metadata.chapters[safe: index]
        let position = chapter.map { max(0, state.currentTime - $0.startTime) } ?? 0
        let completed = state.duration > 30 && state.currentTime >= max(0, state.duration - 10)
        AudiobookResumeStore.shared.save(
            AudiobookResumeState(
                workID: playback.workID,
                provider: playback.provider,
                providerItemID: playback.providerItemID,
                chapterIndex: index,
                chapterPosition: position,
                completed: completed,
                updatedAt: Date(),
            )
        )
        lastResumeWrite = Date()
    }

    private func startRemoteCoverTask(url: URL, sessionID: UUID) {
        coverTask?.cancel()
        if url.isFileURL {
            coverTask = Task { [weak self] in
                let data = try? Data(contentsOf: url)
                guard let data, !data.isEmpty, !Task.isCancelled else { return }
                await self?.applyCover(data, sessionID: sessionID)
            }
            return
        }
        coverTask = Task { [weak self] in
            var request = URLRequest(url: url, timeoutInterval: 15)
            guard
                let (data, response) = try? await URLSession.shared.data(for: request),
                let http = response as? HTTPURLResponse,
                (200..<300).contains(http.statusCode),
                !Task.isCancelled
            else { return }
            await self?.applyCover(data, sessionID: sessionID)
        }
    }

    private func startCoverTask(for book: BookMetadata, sessionID: UUID) {
        coverTask?.cancel()
        coverTask = Task { [weak self] in
            guard let self, let cover = await self.coverData(for: book), !Task.isCancelled else {
                return
            }
            await self.applyCover(cover, sessionID: sessionID)
        }
    }

    private func applyCover(_ cover: Data, sessionID: UUID) async {
        guard activeSessionID == sessionID else { return }
        artworkData = cover
        await publishState()
    }

    private func teardown(syncReason: SyncReason?) async {
        activeSessionID = nil
        refreshTask?.cancel()
        refreshTask = nil
        coverTask?.cancel()
        coverTask = nil

        if let playbackObserverID {
            await AudiobookActor.shared.removeStateObserver(id: playbackObserverID)
        }
        playbackEventContinuation?.finish()
        playbackEventContinuation = nil
        playbackEventTask?.cancel()
        playbackEventTask = nil
        if let incomingPositionObserverID {
            await ProgressSyncActor.shared.removeIncomingPositionObserver(
                id: incomingPositionObserverID
            )
        }
        if let syncReason {
            await syncProgress(reason: syncReason)
        }
        await AudiobookActor.shared.cleanup()

        book = nil
        mediaURL = nil
        metadata = nil
        resolvedPlayback = nil
        lastResumeWrite = .distantPast
        playbackObserverID = nil
        incomingPositionObserverID = nil
        lastObservedIsPlaying = false
        lastSyncedLocator = nil
        nextPeriodicSync = .distantFuture
        syncInterval = 60
        pendingServerPosition = nil
        lastRestartTime = nil
        playheadInitialized = false
        lastCheckpointWrite = .distantPast
        lastUserActionTimestampMs = 0
        cancelSleepTimer()
        if case .audiobook = currentKind {
            currentKind = nil
            artworkData = nil
            notifySnapshotObservers(nil)
            await teardownNowPlayingCommands()
        }
    }

    /// Remote skip interval (Lock Screen, headphones, CarPlay share one command center).
    /// CarPlay raises it to 30s while connected and restores `podcastSkipInterval` after.
    public func setRemoteSkipInterval(_ seconds: TimeInterval) async {
        guard seconds.isFinite, seconds > 0, seconds != remoteSkipInterval else { return }
        remoteSkipInterval = seconds
        if let currentKind { await configureNowPlayingCommands(for: currentKind) }
    }

    /// Re-applies Now Playing remote command configuration and metadata for the active session
    /// (e.g. after toggling Lock Screen skip & scrub controls in Settings).
    public func reconfigureNowPlayingCommands() async {
        guard let currentKind else { return }
        await configureNowPlayingCommands(for: currentKind)
        await refreshNowPlayingForCurrentKind()
    }

    private func configureNowPlayingCommands(for kind: AudioSessionKind) async {
        guard let presenter = SilveranPlatform.nowPlaying else { return }
        #if os(iOS)
        let seekAndSkipEnabled = LockScreenControlsPreference.isSeekAndSkipEnabled
        #else
        let seekAndSkipEnabled = true
        #endif
        let supportsChangePlaybackPosition: Bool
        switch kind {
            case .audiobook, .podcast:
                supportsChangePlaybackPosition = seekAndSkipEnabled
            case .readaloud:
                supportsChangePlaybackPosition = false
        }
        let skip: TimeInterval = seekAndSkipEnabled ? remoteSkipInterval : 0
        await presenter.configureCommands(
            skipForwardInterval: skip,
            skipBackwardInterval: skip,
            supportsChangePlaybackPosition: supportsChangePlaybackPosition,
            supportsChangePlaybackRate: true,
        ) { command in
            Task { await AudioSessionActor.shared.handleRemoteCommand(command) }
        }
    }

    private func teardownNowPlayingCommands() async {
        guard let presenter = SilveranPlatform.nowPlaying else { return }
        await presenter.clear()
        await presenter.teardownCommands()
    }

    private func updateNowPlaying(_ info: NowPlayingInfo?) async {
        guard let presenter = SilveranPlatform.nowPlaying else { return }
        if let info {
            await presenter.update(info)
        } else {
            await presenter.clear()
        }
    }

    private func refreshNowPlayingForCurrentKind() async {
        switch currentKind {
            case .podcast:
                await updateNowPlaying(await podcastNowPlaying())
            case .audiobook:
                await updateNowPlaying(audiobookNowPlaying(from: await makeState()))
            case .readaloud:
                await updateNowPlaying(
                    readaloudNowPlaying(from: await SMILPlayerActor.shared.getCurrentState())
                )
            case nil:
                await updateNowPlaying(nil)
        }
    }

    private func markRemoteSeekAndPersist(reason: SyncReason) async {
        if let book {
            let timestamp = floor(Date().timeIntervalSince1970 * 1_000)
            lastUserActionTimestampMs = timestamp
            await ProgressSyncActor.shared.noteAuthoritativeUserAction(
                bookID: book.id,
                timestamp: timestamp,
                persist: true,
            )
            await syncProgress(reason: reason, isExplicitUserAction: true)
        }
        await publishState()
    }

    private func handleRemoteCommand(_ command: RemoteCommand) async {
        switch command {
            case .play:
                try? await transport(.play)
            case .togglePlayPause:
                try? await transport(.togglePlayPause)
            case .pause:
                try? await transport(.pause)
            case .skipForward(let interval):
                #if os(iOS)
                guard LockScreenControlsPreference.isSeekAndSkipEnabled else { return }
                #endif
                switch currentKind {
                    case .audiobook:
                        await AudiobookActor.shared.skipForward(interval)
                        await markRemoteSeekAndPersist(reason: .userSkippedForward)
                    case .readaloud:
                        await SMILPlayerActor.shared.skipForward(seconds: interval)
                    case .podcast:
                        await skipPodcast(by: interval)
                    case nil:
                        break
                }
            case .skipBackward(let interval):
                #if os(iOS)
                guard LockScreenControlsPreference.isSeekAndSkipEnabled else { return }
                #endif
                switch currentKind {
                    case .audiobook:
                        await AudiobookActor.shared.skipBackward(interval)
                        await markRemoteSeekAndPersist(reason: .userSkippedBackward)
                    case .readaloud:
                        await SMILPlayerActor.shared.skipBackward(seconds: interval)
                    case .podcast:
                        await skipPodcast(by: -interval)
                    case nil:
                        break
                }
            case .changePlaybackPosition(let position):
                #if os(iOS)
                guard LockScreenControlsPreference.isSeekAndSkipEnabled else { return }
                #endif
                if case .audiobook = currentKind {
                    await AudiobookActor.shared.seekWithinCurrentChapter(to: position)
                    await markRemoteSeekAndPersist(reason: .userDraggedSeekBar)
                } else if case .podcast = currentKind {
                    await podcastPlayer?.seek(to: position)
                    await publishPodcastState()
                    if podcastYouTubeVideoID != nil {
                        NotificationCenter.default.post(
                            name: Notification.Name("punkRallyPodcastShouldPersistProgress"),
                            object: nil
                        )
                    }
                }
            case .changePlaybackRate(let rate):
                await setPlaybackRate(rate)
            case .nextTrack, .previousTrack:
                break
        }
    }

    private func audiobookNowPlaying(from state: AudiobookSessionState?) -> NowPlayingInfo? {
        guard let state else { return nil }
        let chapter = state.currentChapterIndex.flatMap { state.chapters[safe: $0] }
        return NowPlayingInfo(
            title: state.title,
            artist: chapter?.title,
            albumTitle: state.author,
            duration: state.chapterDuration,
            elapsedTime: state.chapterElapsed,
            playbackRate: state.playbackRate,
            isPlaying: state.isPlaying,
            artwork: artworkData,
            chapterNumber: state.currentChapterIndex.map { $0 + 1 },
            chapterCount: state.chapters.isEmpty ? nil : state.chapters.count,
        )
    }

    private func readaloudNowPlaying(from state: SMILPlaybackState?) -> NowPlayingInfo? {
        guard let state else { return nil }
        return NowPlayingInfo(
            title: readaloudTitle ?? "Silveran Reader",
            artist: state.chapterLabel ?? "Playing",
            albumTitle: readaloudAuthor ?? "",
            duration: state.chapterTotal,
            elapsedTime: state.chapterElapsed,
            playbackRate: state.playbackRate,
            isPlaying: state.isPlaying,
            artwork: artworkData,
        )
    }
}
