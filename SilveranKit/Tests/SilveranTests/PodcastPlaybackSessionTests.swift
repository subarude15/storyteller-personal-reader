import Foundation
import Testing

@testable import SilveranKit

@Suite("PodcastPlaybackSession", .serialized)
struct PodcastPlaybackSessionTests {
    private actor MockAudioPlayer: AudioPlaying {
        let id: String
        private(set) var loadedURL: URL?
        private(set) var playCount = 0
        private(set) var pauseCount = 0
        private(set) var stopCount = 0
        private var time: TimeInterval = 0
        private var playing = false
        private var status: AudioPlaybackStatus = .paused
        private let advancePerPoll: TimeInterval
        private let failStatusDetail: String?
        private let seekDelayNanoseconds: UInt64
        private let onSeekEntered: (@Sendable () -> Void)?

        init(
            id: String,
            advancePerPoll: TimeInterval = 0.2,
            failStatusDetail: String? = nil,
            seekDelayNanoseconds: UInt64 = 0,
            onSeekEntered: (@Sendable () -> Void)? = nil,
        ) {
            self.id = id
            self.advancePerPoll = advancePerPoll
            self.failStatusDetail = failStatusDetail
            self.seekDelayNanoseconds = seekDelayNanoseconds
            self.onSeekEntered = onSeekEntered
        }

        func load(url: URL) async throws -> TimeInterval {
            loadedURL = url
            status = failStatusDetail.map { .failed($0) } ?? .buffering
            return 120
        }

        func play() async {
            playCount += 1
            playing = true
            if let failStatusDetail {
                status = .failed(failStatusDetail)
            } else {
                status = advancePerPoll > 0 ? .playing : .buffering
            }
        }

        func pause() async {
            pauseCount += 1
            playing = false
            status = .paused
        }

        func stop() async {
            stopCount += 1
            playing = false
            status = .paused
        }

        func seek(to seconds: TimeInterval) async {
            onSeekEntered?()
            if seekDelayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: seekDelayNanoseconds)
            }
            time = seconds
        }

        var currentTime: TimeInterval {
            if playing && advancePerPoll > 0 {
                time += advancePerPoll
            }
            return time
        }

        var duration: TimeInterval {
            120
        }

        var playbackStatus: AudioPlaybackStatus {
            status
        }

        func setRate(_ rate: Double) async {}
        func setVolume(_ volume: Double) async {}
        func setEventHandler(_ handler: @escaping @Sendable (AudioPlayerEvent) -> Void) async {}
    }

    private final class ScriptedAudioPlayerFactory: AudioPlayerFactory, @unchecked Sendable {
        private let lock = NSLock()
        private var queue: [MockAudioPlayer]
        private(set) var created: [MockAudioPlayer] = []

        init(players: [MockAudioPlayer]) {
            self.queue = players
        }

        func makePlayer(profile: AudioPlaybackProfile) -> any AudioPlaying {
            lock.lock()
            defer { lock.unlock() }
            let next = queue.isEmpty ? MockAudioPlayer(id: "fallback") : queue.removeFirst()
            created.append(next)
            return next
        }

        func prepareSession(longForm: Bool) async throws {}
        func deactivateSession() async {}
    }

    private func withFactory<T>(
        _ factory: ScriptedAudioPlayerFactory,
        body: () async throws -> T,
    ) async rethrows -> T {
        let prevFactory = SilveranPlatform.audioPlayerFactory
        let prevNowPlaying = SilveranPlatform.nowPlaying
        let prevMetadata = SilveranPlatform.audioMetadata
        let prevKeychain = SilveranPlatform.keychain
        let prevFont = SilveranPlatform.fontMetadata
        let prevWatcher = SilveranPlatform.folderWatcher
        let prevStorage = SilveranPlatform.applicationStorage
        SilveranPlatform.bootstrap(
            audioPlayerFactory: factory,
            nowPlaying: prevNowPlaying,
            audioMetadata: prevMetadata,
            keychain: prevKeychain,
            fontMetadata: prevFont,
            folderWatcher: prevWatcher,
            applicationStorage: prevStorage,
        )
        defer {
            SilveranPlatform.bootstrap(
                audioPlayerFactory: prevFactory,
                nowPlaying: prevNowPlaying,
                audioMetadata: prevMetadata,
                keychain: prevKeychain,
                fontMetadata: prevFont,
                folderWatcher: prevWatcher,
                applicationStorage: prevStorage,
            )
        }
        return try await body()
    }

    @Test func supersededOpenStopsPreviousPlayerWithoutOverplaying() async throws {
        let (seekStream, seekContinuation) = AsyncStream<Void>.makeStream()
        let firstPlayer = MockAudioPlayer(
            id: "scam-goddess",
            advancePerPoll: 0,
            seekDelayNanoseconds: 300_000_000,
            onSeekEntered: {
                seekContinuation.yield(())
                seekContinuation.finish()
            },
        )
        let secondPlayer = MockAudioPlayer(
            id: "bad-friends-video",
            advancePerPoll: 0.25,
        )
        let factory = ScriptedAudioPlayerFactory(players: [firstPlayer, secondPlayer])

        try await withFactory(factory) {
            await AudioSessionActor.shared.closePodcast()

            let firstTask = Task {
                try await AudioSessionActor.shared.openPodcast(
                    episodeID: "scam-goddess",
                    title: "Scam Goddess",
                    author: "Scam Goddess",
                    audioURL: URL(string: "https://example.com/scam-goddess.mp3")!,
                    duration: 3600,
                    startAtSeconds: 65,
                    isVideo: false,
                    startTimeout: 3.0,
                )
            }

            // Wait deterministically until first open is suspended inside seek.
            for await _ in seekStream { break }

            try await AudioSessionActor.shared.openPodcast(
                episodeID: "bad-friends",
                title: "Bad Friends",
                author: "Bad Friends",
                audioURL: URL(string: "https://example.com/bad-friends.mp4")!,
                duration: 3600,
                isVideo: true,
                startTimeout: 2.0,
            )

            var firstError: Error?
            do {
                try await firstTask.value
            } catch {
                firstError = error
            }

            #expect(firstError is CancellationError)
            #expect(await firstPlayer.stopCount >= 1)
            #expect(await firstPlayer.playCount == 0)
            #expect(await secondPlayer.stopCount == 0)
            #expect(await secondPlayer.playCount == 1)

            let snapshot = await AudioSessionActor.shared.currentSnapshot()
            #expect(snapshot?.kind == .podcast("bad-friends"))
            #expect(snapshot?.isPlaying == true)

            await AudioSessionActor.shared.closePodcast()
        }
    }

    @Test func failedStartStopsPlayerInsteadOfLeakingBackgroundAudio() async throws {
        let stalledPlayer = MockAudioPlayer(id: "stalled", advancePerPoll: 0)
        let factory = ScriptedAudioPlayerFactory(players: [stalledPlayer])

        try await withFactory(factory) {
            await AudioSessionActor.shared.closePodcast()

            var caught: Error?
            do {
                try await AudioSessionActor.shared.openPodcast(
                    episodeID: "stalled-ep",
                    title: "Stalled Episode",
                    author: "Show",
                    audioURL: URL(string: "https://example.com/stalled.mp3")!,
                    duration: 1800,
                    startTimeout: 0.3,
                )
            } catch {
                caught = error
            }

            #expect(caught != nil)
            #expect(await stalledPlayer.stopCount >= 1)
            #expect(await AudioSessionActor.shared.currentSessionKind() == nil)
        }
    }

    @Test func hardPlayerFailureFailsFastWithoutWaitingForFullTimeout() async throws {
        let failedPlayer = MockAudioPlayer(
            id: "dead",
            advancePerPoll: 0,
            failStatusDetail: "HTTP 404",
        )
        let factory = ScriptedAudioPlayerFactory(players: [failedPlayer])

        try await withFactory(factory) {
            await AudioSessionActor.shared.closePodcast()

            let startedAt = ContinuousClock.now
            var caught: Error?
            do {
                try await AudioSessionActor.shared.openPodcast(
                    episodeID: "dead-ep",
                    title: "Dead Episode",
                    author: "Show",
                    audioURL: URL(string: "https://example.com/missing.mp3")!,
                    duration: 1800,
                    startTimeout: 10.0,
                )
            } catch {
                caught = error
            }
            let elapsed = ContinuousClock.now - startedAt

            #expect(caught != nil)
            #expect(elapsed < .seconds(2))
            #expect(await failedPlayer.stopCount >= 1)
            #expect(await AudioSessionActor.shared.currentSessionKind() == nil)
        }
    }

    @Test func sameEpisodeSwitchFromAudioToVideoReplacesPlayer() async throws {
        let audioPlayer = MockAudioPlayer(id: "audio", advancePerPoll: 0.25)
        let videoPlayer = MockAudioPlayer(id: "video", advancePerPoll: 0.25)
        let factory = ScriptedAudioPlayerFactory(players: [audioPlayer, videoPlayer])

        try await withFactory(factory) {
            await AudioSessionActor.shared.closePodcast()

            let audioURL = URL(string: "https://example.com/bad-friends.mp3")!
            let videoURL = URL(string: "https://example.com/bad-friends.mp4")!

            try await AudioSessionActor.shared.openPodcast(
                episodeID: "bad-friends",
                title: "Bad Friends",
                author: "Bad Friends",
                audioURL: audioURL,
                duration: 3600,
                isVideo: false,
                startTimeout: 2.0,
            )
            #expect(await audioPlayer.loadedURL == audioURL)
            #expect(await audioPlayer.stopCount == 0)

            try await AudioSessionActor.shared.openPodcast(
                episodeID: "bad-friends",
                title: "Bad Friends",
                author: "Bad Friends",
                audioURL: videoURL,
                duration: 3600,
                isVideo: true,
                startTimeout: 2.0,
            )
            #expect(await audioPlayer.stopCount >= 1)
            #expect(await videoPlayer.loadedURL == videoURL)
            #expect(await videoPlayer.playCount == 1)

            await AudioSessionActor.shared.closePodcast()
        }
    }
}
