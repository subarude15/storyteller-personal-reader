#if canImport(AVFoundation)
import AVFoundation
import Foundation
#if os(iOS)
import UIKit
#endif

public enum AudioSessionError: Error, LocalizedError {
    case activationFailed

    public var errorDescription: String? {
        switch self {
            case .activationFailed:
                return "Audio session activation returned false"
        }
    }
}

public actor AppleAudioPlayerFactory: AudioPlayerFactory {
    #if os(watchOS)
    private var longFormUnavailable = false
    #endif

    public init() {}

    nonisolated public func makePlayer(profile: AudioPlaybackProfile) -> any AudioPlaying {
        switch profile {
            case .smilSegment:
                return AppleSMILAudioPlayer()
            case .audiobookTrack:
                return AppleAudiobookAudioPlayer()
        }
    }

    public func prepareSession(longForm: Bool) async {
        #if os(watchOS)
        let session = AVAudioSession.sharedInstance()

        if longForm && !longFormUnavailable {
            do {
                // longFormAudio is required for watchOS background playback. Long-form
                // activation is asynchronous and may present a route picker.
                try session.setCategory(
                    .playback,
                    mode: .spokenAudio,
                    policy: .longFormAudio,
                    options: [],
                )
                try await withCheckedThrowingContinuation {
                    (continuation: CheckedContinuation<Void, Error>) in
                    session.activate(options: []) { success, error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else if success {
                            continuation.resume()
                        } else {
                            continuation.resume(throwing: AudioSessionError.activationFailed)
                        }
                    }
                }
                debugLog("[AppleAudioPlayerFactory] Long-form audio session activated")
                return
            } catch {
                // No eligible long-form route (older watch hardware with no Bluetooth
                // device paired). Fall back to the default policy so speaker playback
                // still works, accepting that audio stops when the app backgrounds.
                debugLog(
                    "[AppleAudioPlayerFactory] Long-form activation failed, using default policy: \(error)"
                )
                longFormUnavailable = true
            }
        }

        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.setActive(true)
            debugLog("[AppleAudioPlayerFactory] Audio session activated")
        } catch {
            debugLog("[AppleAudioPlayerFactory] Failed to activate audio session: \(error)")
        }
        #elseif os(iOS) || os(tvOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.setActive(true)
            debugLog("[AppleAudioPlayerFactory] Audio session activated")
        } catch {
            debugLog("[AppleAudioPlayerFactory] Failed to activate audio session: \(error)")
        }
        #endif
    }

    public func deactivateSession() {
        #if os(iOS) || os(watchOS) || os(tvOS)
        do {
            try AVAudioSession.sharedInstance().setActive(
                false,
                options: .notifyOthersOnDeactivation,
            )
        } catch {
            debugLog("[AppleAudioPlayerFactory] Failed to deactivate audio session: \(error)")
        }
        #endif
    }
}

#if os(iOS) || os(watchOS) || os(tvOS)
private func audioInterruptionEvent(from notification: Notification) -> AudioPlayerEvent? {
    guard let userInfo = notification.userInfo,
        let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
        let type = AVAudioSession.InterruptionType(rawValue: typeValue)
    else {
        return nil
    }

    switch type {
        case .began:
            return .interruptionBegan
        case .ended:
            let shouldResume: Bool
            if let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                shouldResume = options.contains(.shouldResume)
            } else {
                shouldResume = false
            }
            return .interruptionEnded(shouldResume: shouldResume)
        @unknown default:
            return nil
    }
}

private func audioRouteChangeEvent(from notification: Notification) -> AudioPlayerEvent? {
    guard let userInfo = notification.userInfo,
        let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
        let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue)
    else {
        return nil
    }

    switch reason {
        case .oldDeviceUnavailable:
            return .routeChanged(shouldPause: true)
        default:
            return nil
    }
}
#endif

#if os(iOS)
/// Keeps the process alive briefly when a route loss (e.g. car turned off) or
/// audio interruption pauses background playback so async progress persistence
/// and background upload enqueueing can finish before iOS suspends the app.
private func extendBackgroundExecutionForAudioPause(
    name: String,
    duration: Duration = .seconds(5),
) {
    Task { @MainActor in
        var taskID: UIBackgroundTaskIdentifier = .invalid
        taskID = UIApplication.shared.beginBackgroundTask(withName: name) {
            if taskID != .invalid {
                UIApplication.shared.endBackgroundTask(taskID)
                taskID = .invalid
            }
        }
        guard taskID != .invalid else { return }
        try? await Task.sleep(for: duration)
        if taskID != .invalid {
            UIApplication.shared.endBackgroundTask(taskID)
            taskID = .invalid
        }
    }
}
#endif

// Notification tokens live here rather than on the player actors because actor
// deinits cannot touch non-Sendable stored state; the bag's own deinit removes
// the observers when the player deallocates.
private final class NotificationObserverBag: @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [NSObjectProtocol] = []

    var isEmpty: Bool {
        lock.lock()
        defer { lock.unlock() }
        return tokens.isEmpty
    }

    func add(_ token: NSObjectProtocol) {
        lock.lock()
        tokens.append(token)
        lock.unlock()
    }

    func removeAll() {
        lock.lock()
        let removed = tokens
        tokens = []
        lock.unlock()
        for token in removed {
            NotificationCenter.default.removeObserver(token)
        }
    }

    deinit {
        removeAll()
    }
}

actor AppleSMILAudioPlayer: AudioPlaying, AVPlayerProvidingPlaying {
    private var player: AVPlayer?
    private let endObserverBag = NotificationObserverBag()
    private var desiredRate: Double = 1.0
    private var desiredVolume: Double = 1.0
    private var isPlaying = false
    private var eventHandler: (@Sendable (AudioPlayerEvent) -> Void)?

    #if os(iOS) || os(watchOS) || os(tvOS)
    private let sessionObserverBag = NotificationObserverBag()
    #endif

    // Keep this path synchronous and install the player item immediately. Awaiting
    // asset metadata here can stall playback at audio-file boundaries while iOS is
    // locked/backgrounded. The duration may therefore be unavailable and return 0.
    func load(url: URL) throws -> TimeInterval {
        teardownPlayer()
        configureSessionObserversIfNeeded()

        if url.isFileURL, !FileManager.default.fileExists(atPath: url.path) {
            debugLog("[AppleSMILAudioPlayer] Missing local file: \(url.lastPathComponent)")
            throw CocoaError(.fileNoSuchFile)
        }

        let playerItem = AVPlayerItem(url: url)
        let newPlayer = AVPlayer(playerItem: playerItem)
        newPlayer.rate = 0  // Start paused
        newPlayer.volume = Float(desiredVolume)
        if #available(iOS 16.0, macOS 13.0, watchOS 9.0, tvOS 16.0, *) {
            newPlayer.defaultRate = Float(desiredRate)
        }

        endObserverBag.add(
            NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: playerItem,
                queue: nil,
            ) { [weak self] _ in
                debugLog("[AppleSMILAudioPlayer] Audio finished playing")
                guard let self else { return }
                Task { await self.emit(.didFinishPlaying) }
            }
        )

        endObserverBag.add(
            NotificationCenter.default.addObserver(
                forName: .AVPlayerItemFailedToPlayToEndTime,
                object: playerItem,
                queue: nil,
            ) { notification in
                let detail =
                    (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?
                    .localizedDescription ?? "unknown"
                debugLog("[AppleSMILAudioPlayer] Failed to play to end: \(detail)")
            }
        )

        player = newPlayer

        let duration = playerItem.duration.seconds
        let normalizedDuration = duration.isFinite && duration > 0 ? duration : 0
        debugLog(
            "[AppleSMILAudioPlayer] Audio loaded, scheme=\(url.scheme ?? "none") host=\(url.host ?? "local") duration: \(normalizedDuration)s"
        )
        return normalizedDuration
    }

    func avPlayer() async -> AVPlayer? {
        player
    }

    /// Video AVPlayer defaults to pausing when the scene backgrounds. Opt into
    /// continued audio on the same item. A system pause while we still intend
    /// to play (lock button, home) is resumed in place; buffering is left alone.
    func continueAudioInBackground() async {
        guard let player else { return }
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        guard isPlaying, player.timeControlStatus == .paused else { return }
        player.rate = Float(desiredRate)
    }

    func play() {
        guard let player else { return }
        if #available(iOS 16.0, macOS 13.0, watchOS 9.0, tvOS 16.0, *) {
            player.defaultRate = Float(desiredRate)
        }
        player.rate = Float(desiredRate)
        isPlaying = true
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    func stop() {
        teardownPlayer()
    }

    func seek(to seconds: TimeInterval) async {
        guard let player else { return }
        await player.seek(to: CMTime(seconds: seconds, preferredTimescale: 1000))
    }

    var currentTime: TimeInterval {
        let seconds = player?.currentTime().seconds ?? 0
        return seconds.isFinite ? seconds : 0
    }

    var duration: TimeInterval {
        let seconds = player?.currentItem?.duration.seconds ?? 0
        return seconds.isFinite ? seconds : 0
    }

    var playbackStatus: AudioPlaybackStatus {
        guard let player else { return .paused }
        if let item = player.currentItem, item.status == .failed {
            let detail = item.error?.localizedDescription ?? "item failed"
            return .failed(detail)
        }
        if player.status == .failed {
            let detail = player.error?.localizedDescription ?? "player failed"
            return .failed(detail)
        }
        switch player.timeControlStatus {
            case .playing:
                return .playing
            case .waitingToPlayAtSpecifiedRate:
                return .buffering
            case .paused:
                return .paused
            @unknown default:
                return .unknown
        }
    }

    func setRate(_ rate: Double) {
        desiredRate = rate
        if #available(iOS 16.0, macOS 13.0, watchOS 9.0, tvOS 16.0, *) {
            player?.defaultRate = Float(rate)
        }
        if isPlaying {
            player?.rate = Float(rate)
        }
    }

    func setVolume(_ volume: Double) {
        desiredVolume = volume
        player?.volume = Float(volume)
    }

    func setEventHandler(_ handler: @escaping @Sendable (AudioPlayerEvent) -> Void) {
        eventHandler = handler
    }

    private func emit(_ event: AudioPlayerEvent) {
        eventHandler?(event)
    }

    private func teardownPlayer() {
        endObserverBag.removeAll()
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        isPlaying = false
    }

    #if os(iOS) || os(watchOS) || os(tvOS)
    private func configureSessionObserversIfNeeded() {
        guard sessionObserverBag.isEmpty else { return }

        let session = AVAudioSession.sharedInstance()

        sessionObserverBag.add(
            NotificationCenter.default.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: session,
                queue: nil,
            ) { [weak self] notification in
                guard let self, let event = audioInterruptionEvent(from: notification) else {
                    return
                }
                #if os(iOS)
                if case .interruptionBegan = event {
                    extendBackgroundExecutionForAudioPause(name: "SMILAudioInterruptionSync")
                }
                #endif
                Task { await self.emit(event) }
            }
        )

        sessionObserverBag.add(
            NotificationCenter.default.addObserver(
                forName: AVAudioSession.routeChangeNotification,
                object: session,
                queue: nil,
            ) { [weak self] notification in
                guard let self, let event = audioRouteChangeEvent(from: notification) else {
                    return
                }
                #if os(iOS)
                if case .routeChanged(let shouldPause) = event, shouldPause {
                    extendBackgroundExecutionForAudioPause(name: "SMILAudioRouteChangeSync")
                }
                #endif
                Task { await self.emit(event) }
            }
        )

        debugLog("[AppleSMILAudioPlayer] Audio session observers registered")
    }
    #else
    private func configureSessionObserversIfNeeded() {}
    #endif
}

private final class AudioPlayerFinishRelay: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    var onFinish: (@Sendable () -> Void)?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        onFinish?()
    }
}

actor AppleAudiobookAudioPlayer: AudioPlaying {
    private var player: AVAudioPlayer?
    private let finishRelay = AudioPlayerFinishRelay()
    private var desiredRate: Float = 1.0
    private var desiredVolume: Float = 1.0
    private var eventHandler: (@Sendable (AudioPlayerEvent) -> Void)?

    #if os(iOS) || os(watchOS) || os(tvOS)
    private let sessionObserverBag = NotificationObserverBag()
    #endif

    func load(url: URL) throws -> TimeInterval {
        player?.stop()
        player = nil
        configureSessionObserversIfNeeded()

        if finishRelay.onFinish == nil {
            finishRelay.onFinish = { [weak self] in
                debugLog("[AppleAudiobookAudioPlayer] Audio finished playing")
                guard let self else { return }
                Task { await self.emit(.didFinishPlaying) }
            }
        }

        let newPlayer = try AVAudioPlayer(contentsOf: url)
        newPlayer.prepareToPlay()
        newPlayer.enableRate = true
        newPlayer.rate = desiredRate
        newPlayer.volume = desiredVolume
        newPlayer.delegate = finishRelay
        player = newPlayer

        return newPlayer.duration
    }

    func play() {
        player?.play()
    }

    func pause() {
        player?.pause()
    }

    func stop() {
        player?.stop()
        player = nil
    }

    func seek(to seconds: TimeInterval) {
        player?.currentTime = max(0, seconds)
    }

    var currentTime: TimeInterval {
        player?.currentTime ?? 0
    }

    var duration: TimeInterval {
        player?.duration ?? 0
    }

    func setRate(_ rate: Double) {
        desiredRate = Float(rate)
        player?.rate = Float(rate)
    }

    func setVolume(_ volume: Double) {
        desiredVolume = Float(volume)
        player?.volume = Float(volume)
    }

    func setEventHandler(_ handler: @escaping @Sendable (AudioPlayerEvent) -> Void) {
        eventHandler = handler
    }

    private func emit(_ event: AudioPlayerEvent) {
        eventHandler?(event)
    }

    #if os(iOS) || os(watchOS) || os(tvOS)
    private func configureSessionObserversIfNeeded() {
        guard sessionObserverBag.isEmpty else { return }

        let session = AVAudioSession.sharedInstance()

        sessionObserverBag.add(
            NotificationCenter.default.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: session,
                queue: nil,
            ) { [weak self] notification in
                guard let self, let event = audioInterruptionEvent(from: notification) else {
                    return
                }
                #if os(iOS)
                if case .interruptionBegan = event {
                    extendBackgroundExecutionForAudioPause(name: "AudiobookInterruptionSync")
                }
                #endif
                Task { await self.emit(event) }
            }
        )

        sessionObserverBag.add(
            NotificationCenter.default.addObserver(
                forName: AVAudioSession.routeChangeNotification,
                object: session,
                queue: nil,
            ) { [weak self] notification in
                guard let self, let event = audioRouteChangeEvent(from: notification) else {
                    return
                }
                #if os(iOS)
                if case .routeChanged(let shouldPause) = event, shouldPause {
                    extendBackgroundExecutionForAudioPause(name: "AudiobookRouteChangeSync")
                }
                #endif
                Task { await self.emit(event) }
            }
        )

        debugLog("[AppleAudiobookAudioPlayer] Audio session observers registered")
    }
    #else
    private func configureSessionObserversIfNeeded() {}
    #endif
}
#endif
