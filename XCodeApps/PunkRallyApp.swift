//
//  PunkRallyApp.swift
//  ink+amp
//
//  Five-tab root (Home · Library · Shelf · Podcasts · More) per UX-SHELL.md.
//  Wraps Silveran's existing library/player content where available; keeps
//  podcasts local and surfaces Stats/Downloads/Settings from More.
//
//  Library/Shelf surfaces are hosted by SilveranAppleKit's public ink+amp
//  facade (PunkRallyShellSupport.swift): Shelf is downloads-only; Library is a
//  searchable cover grid (no nested Silveran tab chrome). A shared mini-player
//  bar sits above the tab bar, driven by Silveran's audio session monitor.
//

#if os(iOS)
import SwiftUI
import UIKit
import SilveranAppleKit
import SilveranAppleWidgets
import SilveranKit

private struct PhysicalLogSheetRequest: Identifiable {
    let id = UUID()
    let bookID: UUID?
    let mode: PhysicalLogReadingSheet.Mode?
}

/// ink+amp five-tab shell. Library/Shelf reuse Silveran's own views when
/// MediaViewModel is available in the environment (SilveranReaderApp injects it);
/// otherwise show ink+amp placeholders so the shell always builds standalone.
public struct PunkRallyTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: InkAmpPrimaryTab = .home
    @State private var morePath = NavigationPath()
    @State private var showSettings = false
    @State private var shellToastMessage: String?
    @State private var shellToastTask: Task<Void, Never>?
    @State private var pendingPodcastPlayTask: Task<Void, Never>?
    @State private var podcastPresenter = PodcastPlayerPresenter.shared
    @State private var moreTabBadge = 0
    @State private var physicalLogRequest: PhysicalLogSheetRequest?

    public init() {}

    public var body: some View {
        rootShell
            .inkAmpAppThemed()
            .modifier(PunkRallyShellToastModifier(showToast: { showShellToast($0) }))
            .modifier(
                PunkRallyPendingBookLinkModifier(
                    onSelectLibrary: { selectedTab = .library }
                )
            )
            .modifier(
                PunkRallyPodcastBridgeModifier(
                    playPodcast: { playPodcast(from: $0) },
                    recordRecent: { recordPodcastRecent(from: $0) }
                )
            )
            .overlay(alignment: .top) {
                if let shellToastMessage {
                    Label(
                        shellToastMessage,
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        Capsule()
                            .fill(Color.black.opacity(0.82))
                    )
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityLabel(shellToastMessage)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: shellToastMessage)
            // Podcast card is a separate presentation source (the book card above
            // lives on the inner TabView); two fullScreenCovers on one view would
            // collide, so this one attaches to the ZStack.
            .fullScreenCover(item: podcastPresenter.episodeItemBinding) { episode in
                NavigationStack {
                    PodcastPlayerView(
                        episode: episode,
                        onClose: { podcastPresenter.dismiss() }
                    )
                }
            }
            .coverTintEnvironment()
            .sheet(item: $physicalLogRequest) { request in
                PhysicalLogReadingSheet(
                    initialBookID: request.bookID,
                    initialMode: request.mode
                )
            }
    }

    /// Five-tab host only — kept separate so `rootShell` type-checks.
    @ViewBuilder
    private var primaryTabView: some View {
        TabView(selection: $selectedTab) {
            HomeTabView()
                .punkRallyPhysicalTimerInset()
                .tabItem {
                    Label(InkAmpPrimaryTab.home.title, systemImage: InkAmpPrimaryTab.home.systemImage)
                }
                .tag(InkAmpPrimaryTab.home)

            LibraryTabView()
                .punkRallyPhysicalTimerInset()
                .punkRallyMiniPlayerInset()
                .tabItem {
                    Label(InkAmpPrimaryTab.library.title, systemImage: InkAmpPrimaryTab.library.systemImage)
                }
                .tag(InkAmpPrimaryTab.library)

            ShelfTabView()
                .punkRallyPhysicalTimerInset()
                .punkRallyMiniPlayerInset()
                .tabItem {
                    Label(InkAmpPrimaryTab.shelf.title, systemImage: InkAmpPrimaryTab.shelf.systemImage)
                }
                .tag(InkAmpPrimaryTab.shelf)

            PodcastsHomeView()
                .punkRallyPhysicalTimerInset()
                .punkRallyMiniPlayerInset()
                .tabItem {
                    Label(InkAmpPrimaryTab.podcasts.title, systemImage: InkAmpPrimaryTab.podcasts.systemImage)
                }
                .tag(InkAmpPrimaryTab.podcasts)

            MoreTabView(path: $morePath, showSettings: $showSettings)
                .punkRallyPhysicalTimerInset()
                .tabItem {
                    Label(InkAmpPrimaryTab.more.title, systemImage: InkAmpPrimaryTab.more.systemImage)
                }
                .tag(InkAmpPrimaryTab.more)
                .badge(moreTabBadge > 0 ? moreTabBadge : 0)
        }
    }

    private var shellBase: some View {
        primaryTabView
            .modifier(InkAmpTabChromeModifier())
            .punkRallySheets(showSettings: $showSettings)
    }

    /// Navigation / intake lifecycle chain — split from `shellWithLifecycle` so Swift type-checks cleanly.
    private var shellWithNavigationLifecycle: some View {
        shellBase
            .onReceive(NotificationCenter.default.publisher(for: .inkampShowManualDownloads)) { _ in
                openMoreDestination(.downloads)
            }
            .onReceive(NotificationCenter.default.publisher(for: .inkampManualDownloadJobsDidChange)) { _ in
                Task { await reloadMoreBadge() }
            }
            .onAppear {
                SessionTrackerWiring.install()
                ContinueWidgetPublisher.install()
                ContinueWidgetPublisher.consumePendingWidgetCommands()
                #if os(iOS) || os(macOS)
                RequestNotificationTapHandler.install()
                #endif
                ReadingMotivationNotifications.shared.install()
                Task { await ReadingMotivationStore.shared.refreshNotifications() }
                #if os(iOS)
                ManualDownloadIntakeHandoff.installAppObserver {
                    NotificationCenter.default.post(
                        name: .inkampProcessManualDownloadIntake,
                        object: nil
                    )
                }
                #endif
                Task { await reloadMoreBadge() }
                openPendingRequestActivityIfNeeded()
                consumePendingWidgetDeepLinkIfNeeded()
                Task { await processManualDownloadIntake() }
                Task {
                    // Restore last Storyteller audiobook into a paused mini-player /
                    // Now Playing surface without autoplay.
                    _ = await AudioSessionActor.shared.restorePausedAudiobookSessionIfNeeded()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .inkampProcessManualDownloadIntake)) { _ in
                Task { await processManualDownloadIntake() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyShowShelf)) { _ in
                selectedTab = .shelf
            }
            .onReceive(NotificationCenter.default.publisher(for: .silveranShowLibrary)) { _ in
                if PlayerPresenter.shared.card != nil {
                    PlayerPresenter.shared.dismissCard()
                }
                selectedTab = .library
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyShowPrintBooks)) { note in
                let alreadyForwarded = (note.userInfo?["forwarded"] as? Bool) ?? false
                let wasLibrary = selectedTab == .library
                selectedTab = .library
                if !wasLibrary && !alreadyForwarded {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(120))
                        NotificationCenter.default.post(
                            name: .punkRallyShowPrintBooks,
                            object: nil,
                            userInfo: ["forwarded": true]
                        )
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyOpenPhysicalLog)) { note in
                let bookID = note.userInfo?["bookID"] as? UUID
                let modeRaw = note.userInfo?["mode"] as? String
                let mode: PhysicalLogReadingSheet.Mode? = {
                    switch modeRaw {
                        case "timer": return .timer
                        case "manual": return .manual
                        default: return nil
                    }
                }()
                physicalLogRequest = PhysicalLogSheetRequest(bookID: bookID, mode: mode)
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyShowStats)) { _ in
                openMoreDestination(.stats)
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyShowRequestActivity)) { note in
                InkAmpMoreRequestActivityDeepLink.ensurePending(from: note.userInfo)
                selectedTab = .more
                openPendingRequestActivityIfNeeded()
            }
            .onReceive(
                NotificationCenter.default.publisher(
                    for: InkAmpContinueLink.pendingDeepLinkReadyNotification
                )
            ) { _ in
                consumePendingWidgetDeepLinkIfNeeded()
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyShowHome)) { _ in
                // Legacy posters (no store write) — seed then consume once.
                if InkAmpPendingDeepLinkStore.shared.peek() == nil {
                    InkAmpPendingDeepLinkStore.shared.set(.home)
                }
                consumePendingWidgetDeepLinkIfNeeded()
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyShowPodcasts)) { _ in
                selectedTab = .podcasts
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyOpenContinue)) { note in
                if InkAmpPendingDeepLinkStore.shared.peek() == nil {
                    let itemID = note.userInfo?[InkAmpContinueLink.queueItemUserInfoKey] as? String
                    InkAmpPendingDeepLinkStore.shared.set(.continueItem(itemID))
                }
                consumePendingWidgetDeepLinkIfNeeded()
            }
    }

    /// Sync / scene lifecycle / reading-motivation chain — isolated so `rootShell` type-checks.
    private var shellWithLifecycle: some View {
        shellWithNavigationLifecycle
            .onReceive(
                NotificationCenter.default.publisher(for: .punkRallyRetryStatsSync)
            ) { _ in
                Task { await StatsSyncCoordinator.shared.syncNow(reason: "settingsRetry") }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .punkRallyRetryPhysicalSync)
            ) { _ in
                Task { await PhysicalBookSyncCoordinator.shared.syncNow(reason: "settingsRetry") }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .punkRallyRetryYouTubePlayheadSync)
            ) { _ in
                Task { await YouTubePlayheadSyncCoordinator.shared.syncNow(reason: "settingsRetry") }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .punkRallyRetryPodcastSync)
            ) { _ in
                Task { await PodcastSyncCoordinator.shared.syncNow(reason: "settingsRetry") }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    // If the system paused a live podcast while we were away,
                    // resume that same item. A user pause leaves isPlaying false.
                    Task { await AudioSessionActor.shared.maintainPodcastPlaybackForBackground() }
                    Task {
                        _ = await AudioSessionActor.shared.restorePausedAudiobookSessionIfNeeded()
                    }
                    _ = PodcastDownloadStore.shared.runOvernightPruneIfDue()
                    ContinueWidgetPublisher.consumePendingWidgetCommands()
                    // Resume reading session if a non-audio card is open without live audio.
                    if let card = PlayerPresenter.shared.card,
                        card.data.resolvedAudiobookID == nil,
                        card.data.category != .audio
                    {
                        let bookID = "\(card.data.metadata.id)"
                        let bookTitle = card.data.metadata.title
                        let isEbook = card.data.category == .ebook
                        let medium = isEbook ? "ebook" : "readaloud"
                        Task { @MainActor in
                            let isAudioPlaying: Bool
                            if isEbook {
                                isAudioPlaying = false
                            } else {
                                isAudioPlaying =
                                    await AudioSessionActor.shared.currentSnapshot()?.isPlaying == true
                            }
                            if !isAudioPlaying {
                                SessionTracker.shared.startSession(
                                    kind: .reading,
                                    mediaID: bookID,
                                    mediaTitle: bookTitle,
                                    medium: medium
                                )
                            }
                        }
                    }
                    // Background suspension can drop session-owned ticks; restore.
                    SessionTracker.shared.syncMotivationReconcileLoop()
                    Task { await ReadingMotivationStore.shared.refreshNotifications() }
                    NotificationCenter.default.post(
                        name: .punkRallyHomeQueueDidChange,
                        object: nil
                    )
                    Task { await processManualDownloadIntake() }
                    Task { await StatsSyncCoordinator.shared.syncNow(reason: "appActive") }
                    Task { await PhysicalBookSyncCoordinator.shared.syncNow(reason: "appActive") }
                    Task { await YouTubePlayheadSyncCoordinator.shared.syncNow(reason: "appActive") }
                    Task { await PodcastSyncCoordinator.shared.syncNow(reason: "appActive") }
                    Task { await SettingsSyncCoordinator.shared.syncNow(reason: "appActive") }
                } else if phase == .background {
                    if SessionTracker.shared.activeSessionKind == .reading {
                        // Locking/backgrounding ends reading sessions immediately so
                        // locked-screen time is never counted and progress is persisted.
                        SessionTracker.shared.endSession()
                    } else {
                        // Persist an active background listening checkpoint so an OS
                        // suspension or termination never drops the session.
                        SessionTracker.shared.checkpointActiveSession()
                    }
                    #if os(iOS)
                    var backgroundTask: UIBackgroundTaskIdentifier = .invalid
                    backgroundTask = UIApplication.shared.beginBackgroundTask {
                        if backgroundTask != .invalid {
                            UIApplication.shared.endBackgroundTask(backgroundTask)
                            backgroundTask = .invalid
                        }
                    }
                    #endif
                    Task {
                        await AudioSessionActor.shared.refreshNowPlaying()
                        await AudioSessionActor.shared.maintainPodcastPlaybackForBackground()
                        await AudioSessionActor.shared.flushResolvedResume()
                        await AudioSessionActor.shared.flushLifecycleProgress(
                            reason: .appBackgrounding
                        )
                        await PodcastPlayerPresenter.persistPodcastProgress(markFinished: false)
                        if let progress = await AudioSessionActor.shared.podcastPlaybackProgress() {
                            PodcastRecentStore.shared.updateProgress(
                                episodeID: progress.episodeID,
                                progress: progress.duration > 0
                                    ? progress.position / progress.duration
                                    : 0
                            )
                            NotificationCenter.default.post(
                                name: .punkRallyHomeQueueDidChange,
                                object: nil
                            )
                        }
                        PhysicalBookSyncCoordinator.shared.scheduleSyncAfterLocalChange()
                        YouTubePlayheadSyncCoordinator.shared.scheduleSyncAfterLocalChange()
                        PodcastSyncCoordinator.shared.scheduleSyncAfterLocalChange()
                        await SettingsSyncCoordinator.shared.syncPendingOnBackground()
                        #if os(iOS)
                        if backgroundTask != .invalid {
                            UIApplication.shared.endBackgroundTask(backgroundTask)
                            backgroundTask = .invalid
                        }
                        #endif
                    }
                }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .readingMotivationNotificationDelivered)
            ) { note in
                guard let dayKey = note.userInfo?["dayKey"] as? String else { return }
                let deliveredAt = note.userInfo?["deliveredAt"] as? Date
                Task {
                    await ReadingMotivationStore.shared.recordNotificationDelivered(
                        dayKey: dayKey, deliveredAt: deliveredAt
                    )
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                Task { await ReadingMotivationStore.shared.refreshNotifications() }
            }
    }

    /// Book card + tab host (split from body for the type checker).
    @ViewBuilder
    private var rootShell: some View {
        ZStack {
            shellWithLifecycle
                .fullScreenCover(item: PlayerPresenter.shared.cardItemBinding) { wrapper in
                    NavigationStack {
                        #if INKAMP_GEOMETRY_HARNESS
                        if InkAmpGeometryLifecycle.isEnabled {
                            GeometryLifecycleLocalPlayer()
                        } else {
                            PunkRallyPlayerHost.playerView(
                                for: wrapper.data,
                                onFailure: { showShellToast("Can't open yet · try again") }
                            )
                            .id(wrapper.id)
                        }
                        #else
                        PunkRallyPlayerHost.playerView(
                            for: wrapper.data,
                            onFailure: { showShellToast("Can't open yet · try again") }
                        )
                        .id(wrapper.id)
                        #endif
                    }
                    .formatSwitchDiscrepancyDialog()
                }
        }
        .formatSwitchDiscrepancyDialog()
    }
    private func openMoreDestination(_ destination: InkAmpMoreDestination) {
        selectedTab = .more
        morePath = NavigationPath()
        morePath.append(InkAmpMoreNavRoute.from(destination))
    }

    /// Consume a pending Request Activity deep link into More → Requests & Activity.
    /// Safe to call repeatedly: consume() returns nil after the first take.
    private func openPendingRequestActivityIfNeeded() {
        guard let route = InkAmpMoreRequestActivityDeepLink.consumePendingRoute() else { return }
        selectedTab = .more
        morePath = NavigationPath()
        morePath.append(route)
    }

    /// Consume a widget Continue / Home deep link exactly once.
    /// Cold launch: URL handler stored the action before this shell existed.
    /// Warm launch: pending-ready / legacy notifications call this immediately.
    private func consumePendingWidgetDeepLinkIfNeeded() {
        guard let action = InkAmpPendingDeepLinkStore.shared.consume() else { return }
        switch InkAmpPendingDeepLinkDelivery.effect(for: action) {
            case .selectHome:
                selectedTab = .home
            case .selectHomeAndContinue(let itemID):
                selectedTab = .home
                var info: [AnyHashable: Any]?
                if let itemID {
                    info = [InkAmpContinueLink.queueItemUserInfoKey: itemID]
                }
                NotificationCenter.default.post(
                    name: .punkRallyPerformContinue,
                    object: nil,
                    userInfo: info
                )
        }
    }

    private func processManualDownloadIntake() async {
        _ = await ManualDownloadIntakeProcessor.processPending(handler: NASAcquisitionHandler.live())
        await reloadMoreBadge()
    }

    private func reloadMoreBadge() async {
        let jobs = await ManualDownloadJobStore.shared.allJobs()
        moreTabBadge = ManualDownloadBuckets.partition(jobs).attentionCount
    }

    /// Builds an episode from the `punkRallyPlayPodcastEpisode` userInfo posted
    /// by `PodcastsViewModel.play(episode:)` and hands it to the shared player.
    private func playPodcast(from userInfo: [AnyHashable: Any]?) {
        guard
            let userInfo,
            let episodeID = userInfo["episodeID"] as? String,
            let title = userInfo["title"] as? String,
            let audioURL = userInfo["audioURL"] as? URL
        else { return }
        let fromQueueAdvance = (userInfo["fromQueueAdvance"] as? Bool) ?? false
        if !fromQueueAdvance {
            PodcastPlaybackQueueStore.shared.noteManualPlay(episodeID: episodeID)
        }
        let mediaKind = (userInfo["mediaKind"] as? String).flatMap(PRPodcastMediaKind.init(rawValue:))
            ?? .audio
        let showTitle = userInfo["showTitle"] as? String
        let duration = userInfo["durationSeconds"] as? TimeInterval
        let coverURL = userInfo["coverURL"] as? URL
        let youtubeURL = userInfo["youtubeURL"] as? URL

        recordPodcastRecent(from: userInfo)

        let episode = PodcastPlayerPresenter.Episode(
            id: episodeID,
            title: title,
            showTitle: showTitle,
            summary: userInfo["summary"] as? String,
            audioURL: audioURL,
            duration: duration,
            isVideo: mediaKind == .video,
            coverURL: coverURL,
            youtubeURL: youtubeURL
        )
        pendingPodcastPlayTask?.cancel()
        pendingPodcastPlayTask = Task {
            // Pull remote playheads before resume (soft timeout; offline keeps local).
            await PodcastSyncCoordinator.shared.syncNow(reason: "beforePlay")
            guard !Task.isCancelled else { return }
            if episode.youtubeVideoID != nil {
                await YouTubePlayheadSyncCoordinator.shared.syncNow(reason: "beforePlay")
                guard !Task.isCancelled else { return }
            }
            await podcastPresenter.play(episode)
        }
    }

    /// Home Continue last-touched + progress (shared by play bridge and session-start).
    private func recordPodcastRecent(from userInfo: [AnyHashable: Any]?) {
        guard
            let userInfo,
            let episodeID = userInfo["episodeID"] as? String,
            let title = userInfo["title"] as? String,
            let audioURL = userInfo["audioURL"] as? URL
        else { return }
        let mediaKind = (userInfo["mediaKind"] as? String).flatMap(PRPodcastMediaKind.init(rawValue:))
            ?? .audio
        let showTitle = userInfo["showTitle"] as? String
        let duration = userInfo["durationSeconds"] as? TimeInterval
        let coverURL = userInfo["coverURL"] as? URL
        let feedURL = userInfo["feedURL"] as? URL
        let youtubeURL = userInfo["youtubeURL"] as? URL
        let rssAudioURL = userInfo["rssAudioURL"] as? URL

        let progress: Double = {
            if let youtubeURL,
                let videoID = PodcastYouTubeURL.videoID(from: youtubeURL),
                let entry = YouTubePlayheadStore.shared.entry(for: videoID)
            {
                return entry.progress
            }
            if let playhead = PodcastPlayheadStore.shared.entry(for: episodeID) {
                return playhead.progress
            }
            return PodcastDownloadStore.shared.record(for: episodeID)?.progress ?? 0
        }()

        PodcastRecentStore.shared.record(
            PodcastRecentEntry(
                episodeID: episodeID,
                title: title,
                showTitle: showTitle,
                coverURL: coverURL,
                audioURL: audioURL,
                durationSeconds: duration,
                feedURL: feedURL,
                mediaKind: mediaKind,
                lastTouched: Date(),
                progress: progress,
                youtubeURL: youtubeURL,
                rssAudioURL: rssAudioURL
            )
        )
        NotificationCenter.default.post(name: .punkRallyHomeQueueDidChange, object: nil)
    }

    private func showShellToast(_ message: String) {
        shellToastTask?.cancel()
        shellToastMessage = message
        shellToastTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                shellToastMessage = nil
            }
        }
    }
}

// MARK: - Home

private struct HomeTabView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.inkAmpTheme) private var inkAmpTheme
    @Environment(MediaViewModel.self) private var mediaViewModel: MediaViewModel?
    @State private var showSettings = false
    @State private var showMotivationSettings = false
    @State private var showOfflineSheet = false
    @State private var showConnectServer = false
    @State private var hasStorytellerSource: Bool? = nil
    @State private var isRefreshing = false
    @State private var podcastStore = PodcastDownloadStore.shared
    @State private var queueTick = 0
    @State private var tracker = SessionTracker.shared
    @State private var physicalStore = PhysicalBookStore.shared
    @State private var motivation = ReadingMotivationStore.shared
    @State private var liveAudioSnapshot: AudioSessionSnapshot?
    @State private var liveAudioSnapshotObservedAt: Date?
    @State private var liveAudioObserverID: UUID?
    @State private var statsTick = 0
    @State private var mediumPickerItem: HomeMixedItem? = nil
    @State private var detailStorytellerItem: HomeStorytellerSheetItem? = nil
    @State private var searchAndLinkStorytellerBook: BookMetadata? = nil
    @State private var detailPhysicalBook: PhysicalBookRecord? = nil
    @State private var searchAndLinkPhysicalBook: PhysicalBookRecord? = nil
    @State private var homeOpenGeneration: UInt64 = 0

    /// Media a Home item actually has, in a stable pick order (readaloud, audiobook, ebook).
    private struct AvailableMedium: Identifiable {
        let id: String
        let label: String
        let category: LocalMediaCategory?
        let isPodcastVideo: Bool
    }

    private var mediumPickerPresented: Binding<Bool> {
        Binding(
            get: { mediumPickerItem != nil },
            set: { if !$0 { mediumPickerItem = nil } }
        )
    }

    private var chrome: PunkRallyTheme.Chrome {
        PunkRallyTheme.Chrome(theme: inkAmpTheme)
    }

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
            case 5..<12: return "Good morning"
            case 12..<17: return "Good afternoon"
            default: return "Good evening"
        }
    }

    /// In-progress books + podcasts (Continue sources), last-touched order.
    private var inProgressItems: [HomeMixedItem] {
        let _ = queueTick
        let _ = physicalStore.revision
#if INKAMP_GEOMETRY_HARNESS
        let queue = InkAmpGeometryFixture.queue
#else
        let vm = mediaViewModel
        let books = vm?.library.bookMetaData ?? []
        let progress = vm?.bookProgressCache ?? [:]
        let queue = HomeMixedQueue.build(
            books: books,
            progress: progress,
            preferredCategory: { book in
                vm?.preferredDownloadedCategory(for: book)
            },
            podcastRecents: PodcastRecentStore.shared.all(),
            podcastDownloads: podcastStore.allDownloads(),
            bookLocalTouches: BookRecentStore.shared.all(),
            physicalBooks: physicalStore.readingBooks,
            upNextLimit: 40
        )
#endif
        return ([queue.continueItem].compactMap { $0 }) + queue.upNext
    }

    private var mixedQueue: (continueItem: HomeMixedItem?, upNext: [HomeMixedItem]) {
        let items = inProgressItems
        return (items.first, Array(items.dropFirst().prefix(5)))
    }

    /// Continue id + the three Up next ids the widget paints. Home queue changes
    /// republish even when the Continue item itself stays put.
    private var widgetQueueKey: String {
        let queue = mixedQueue
        let next = queue.upNext.prefix(ContinueWidgetSnapshot.upNextLimit).map(\.id)
            .joined(separator: ",")
        return "\(queue.continueItem?.id ?? "")#\(next)"
    }

    private var finishTonightPicks: (minutes: Int, items: [HomeMixedItem])? {
        let _ = queueTick
#if INKAMP_GEOMETRY_HARNESS
        guard let minutes = InkAmpGeometryFixture.minutesUntilBedtime else { return nil }
#else
        guard let minutes = BedtimeSettings.minutesUntilBedtime() else { return nil }
#endif
        let items = FinishTonight.picks(
            from: inProgressItems,
            minutesUntilBedtime: minutes
        )
        guard !items.isEmpty else { return nil }
        return (minutes, items)
    }

    private var syncState: SyncChipView.SyncState {
        if isRefreshing { return .syncing }
        guard let vm = mediaViewModel else { return .synced }
        if vm.hasServerConnectionIssue {
            let offlineCount = vm.library.bookMetaData.filter { item in
                let hasDownload =
                    vm.isCategoryDownloaded(.ebook, for: item)
                    || vm.isCategoryDownloaded(.audio, for: item)
                    || vm.isCategoryDownloaded(.synced, for: item)
                return hasDownload && !vm.isLocalStandaloneBook(item.id)
            }.count
            return .offline(count: offlineCount)
        }
        return .synced
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    greetingHeader
                    if hasStorytellerSource == false {
                        connectServerCard
                    }
                    finishTonightCard
                    continueHero
                    upNextRow
                    statsStrip
                }
                .padding(.horizontal, PunkRallyTheme.Metric.screenInset)
                .padding(.vertical, 12)
            }
            .refreshable {
                await refreshHome()
            }
#if INKAMP_GEOMETRY_HARNESS
            .accessibilityIdentifier("geometry.scroll.home")
            .background(alignment: .topLeading) {
                ScrollGeometryProbe(name: "home").frame(width: 1, height: 1)
            }
#endif
            // The scroll root observes the rendered bar's height, including
            // clearance, even after asynchronous reveal or cover dismissal.
            .punkRallyMiniPlayerScrollInset(topClearance: 24)
            .background(chrome.bg)
            .navigationTitle("ink+amp")
            .toolbar {
#if INKAMP_GEOMETRY_HARNESS
                if InkAmpGeometryFixture.restoreAfterLayout {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Restore fixture player") {
                            NotificationCenter.default.post(
                                name: Notification.Name("InkAmpGeometryRestorePlayer"), object: nil)
                        }
                    }
                }
#endif
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        NotificationCenter.default.post(
                            name: .punkRallyOpenPhysicalLog,
                            object: nil
                        )
                    } label: {
                        Label("Log print", systemImage: "book.pages")
                    }
                    .accessibilityLabel("Log physical book reading")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showMotivationSettings = true
                    } label: {
                        Label("Reading motivation", systemImage: "target")
                    }
                }
                if mediaViewModel?.hasServerConnectionIssue == true {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showOfflineSheet = true
                        } label: {
                            Image(systemName: mediaViewModel?.connectionIssueIcon ?? "exclamationmark.triangle")
                                .foregroundStyle(.red)
                        }
                        .accessibilityLabel("Server connection issue")
                    }
                }
            }
            .onAppear {
                queueTick &+= 1
                statsTick &+= 1
                Task { await refreshStorytellerSourceStatus() }
                Task { await mediaViewModel?.refreshMetadata(source: "HomeMixed") }
                Task { await publishContinueWidget() }
                Task {
                    if let existing = liveAudioObserverID {
                        await AudioSessionActor.shared.removeSnapshotObserver(id: existing)
                    }
                    liveAudioObserverID = await AudioSessionActor.shared.addSnapshotObserver { snapshot in
                        Task { @MainActor in
                            liveAudioSnapshot = snapshot
                            liveAudioSnapshotObservedAt = Date()
                        }
                    }
                    await motivation.refreshNotifications()
                }
            }
            .onChange(of: showSettings) { _, isPresented in
                if !isPresented {
                    Task { await refreshStorytellerSourceStatus() }
                }
            }
            .onChange(of: showConnectServer) { _, isPresented in
                if !isPresented {
                    Task {
                        await refreshStorytellerSourceStatus()
                        await mediaViewModel?.refreshMetadata(source: "HomeConnectDismiss")
                    }
                }
            }
            .onDisappear {
                if let id = liveAudioObserverID {
                    liveAudioObserverID = nil
                    Task { await AudioSessionActor.shared.removeSnapshotObserver(id: id) }
                }
            }
            .onChange(of: widgetQueueKey) { _, _ in
                Task { await publishContinueWidget() }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .punkRallyPlayPodcastEpisode)
            ) { _ in
                queueTick &+= 1
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .punkRallyPhysicalBooksDidChange)
            ) { _ in
                queueTick &+= 1
                statsTick &+= 1
                Task { await publishContinueWidget() }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .punkRallyHomeQueueDidChange)
            ) { _ in
                queueTick &+= 1
                statsTick &+= 1
                Task { await mediaViewModel?.refreshMetadata(source: "HomeMixedQueue") }
                Task { await publishContinueWidget() }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .punkRallyPerformContinue)
            ) { note in
                let itemID = note.userInfo?[InkAmpContinueLink.queueItemUserInfoKey] as? String
                Task { await performContinueFromWidget(queueItemID: itemID) }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .punkRallyStatsSessionStart)
            ) { _ in
                statsTick &+= 1
                Task { await publishContinueWidget() }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .punkRallyStatsSessionEnd)
            ) { _ in
                statsTick &+= 1
                Task { await publishContinueWidget() }
            }
            .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { _ in
                queueTick &+= 1
                statsTick &+= 1
                Task {
                    liveAudioSnapshot = await AudioSessionActor.shared.currentSnapshot()
                    liveAudioSnapshotObservedAt = Date()
                }
            }
            .sheet(isPresented: $showMotivationSettings) {
                ReadingMotivationSettingsView()
            }
            .sheet(isPresented: $showConnectServer) {
                NavigationStack {
                    StorytellerServerSettingsView()
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { showConnectServer = false }
                            }
                        }
                }
                .punkRallyMiniPlayerInset()
            }
        }
        .confirmationDialog(
            mediumPickerItem.map { "Open \($0.title) as" } ?? "",
            isPresented: mediumPickerPresented,
            titleVisibility: .visible
        ) {
            if let item = mediumPickerItem {
                let media = availableMedia(for: item)
                if media.isEmpty {
                    Button("Nothing available", role: .cancel) {}
                } else {
                    ForEach(media) { medium in
                        Button(medium.label) {
                            Task { await openMedium(medium, for: item) }
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                }
            }
        }
        .punkRallySheets(
            showSettings: $showSettings,
            showOfflineSheet: $showOfflineSheet
        )
        .modifier(
            HomeBookModalsModifier(
                detailStorytellerItem: $detailStorytellerItem,
                searchAndLinkStorytellerBook: $searchAndLinkStorytellerBook,
                detailPhysicalBook: $detailPhysicalBook,
                searchAndLinkPhysicalBook: $searchAndLinkPhysicalBook
            )
        )
    }

    private func refreshStorytellerSourceStatus() async {
        let sources = await BookServiceActor.shared.bookSources
        hasStorytellerSource = sources.contains(where: { $0.kind == .storyteller })
    }

    @MainActor
    private func refreshHome() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await refreshStorytellerSourceStatus()
        await mediaViewModel?.refreshMetadata(source: "HomePullToRefresh")
        async let statsSync: Void = StatsSyncCoordinator.shared.syncNow(reason: "homeRefresh")
        async let physicalSync: Void = PhysicalBookSyncCoordinator.shared.syncNow(reason: "homeRefresh")
        async let ytSync: Void = YouTubePlayheadSyncCoordinator.shared.syncNow(reason: "homeRefresh")
        async let podSync: Void = PodcastSyncCoordinator.shared.syncNow(reason: "homeRefresh")
        _ = await (statsSync, physicalSync, ytSync, podSync)
        queueTick &+= 1
        statsTick &+= 1
        await publishContinueWidget()
    }

    private var connectServerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "server.rack")
                    .foregroundStyle(chrome.accent)
                Text("Connect your Storyteller server")
                    .font(.headline)
                    .foregroundStyle(chrome.text)
            }
            Text("Sign in to sync your books, audiobooks, readalouds, and reading progress.")
                .font(.subheadline)
                .foregroundStyle(chrome.textMuted)
            Button {
                showConnectServer = true
            } label: {
                Text("Connect Storyteller")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(chrome.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(PunkRallyTheme.Metric.cardPadding)
        .background(chrome.surface2)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.featureCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.featureCornerRadius, style: .continuous)
                .stroke(chrome.border, lineWidth: 1)
        )
    }

    private var greetingHeader: some View {
        HStack {
            Text(greetingText)
                .font(.title3.weight(.semibold))
                .foregroundStyle(chrome.text)
            Spacer()
            Button {
                if case .offline = syncState {
                    showOfflineSheet = true
                } else {
                    Task { await refreshHome() }
                }
            } label: {
                SyncChipView(state: syncState, scheme: colorScheme)
            }
            .buttonStyle(.plain)
            .disabled(isRefreshing)
            .accessibilityHint(
                syncState.isOffline ? "Shows offline status" : "Refreshes library and sync"
            )
        }
    }

    private var continueHero: some View {
        let item = mixedQueue.continueItem
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                HomeMixedCoverView(item: item, width: 72, height: 108, chrome: chrome)
                    // Key off media artwork identity so book→book swaps cannot
                    // reuse the prior item's @State image (Up next uses ForEach ids).
                    .id(item?.coverPresentation.artworkIdentity ?? "continue-empty")
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("Continue")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(chrome.accent)
                        if let item {
                            KindBadgeView(kind: item.badge, scheme: colorScheme)
                        }
                        if let item, let projection = motivation.finishProjection(
                            for: item,
                            playbackRate: playbackRate(for: item),
                            liveSnapshot: liveAudioSnapshot,
                            liveSnapshotObservedAt: liveAudioSnapshotObservedAt
                        ) {
                            Text(projectedFinishLabel(projection))
                                .font(.caption)
                                .foregroundStyle(chrome.textMuted)
                                .lineLimit(2)
                        }
                    }
                    Text(item?.title ?? "Nothing in progress")
                        .font(.headline)
                        .foregroundStyle(chrome.text)
                        .lineLimit(2)
                    Text(
                        item?.subtitle
                            ?? "Pick a book from Library or an episode from Podcasts to start."
                    )
                    .font(.subheadline)
                    .foregroundStyle(chrome.textMuted)
                    .lineLimit(item == nil ? 2 : 1)
                    if let item, let label = item.finishabilityLabel {
                        Text(label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(chrome.accent)
                    }
                }
                Spacer(minLength: 0)
            }
            if item == nil {
                HStack(spacing: 10) {
                    Button {
                        NotificationCenter.default.post(name: .silveranShowLibrary, object: nil)
                    } label: {
                        Label("Browse Library", systemImage: "books.vertical")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(chrome.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        NotificationCenter.default.post(name: .punkRallyShowPodcasts, object: nil)
                    } label: {
                        Label("Podcasts", systemImage: "mic")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(chrome.text)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(chrome.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(PunkRallyTheme.Metric.cardPadding)
        .background(chrome.surface2)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.featureCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.featureCornerRadius, style: .continuous)
                .stroke(chrome.border, lineWidth: 1)
        )
        .shadow(color: colorScheme == .dark ? .clear : .black.opacity(0.06), radius: 8, y: 2)
        .contentShape(Rectangle())
        .onTapGesture {
            guard item != nil else { return }
            Task { await handleHomeItemTap(item) }
        }
        .contextMenu {
            if let item {
                homeItemContextMenu(for: item)
            }
        }
#if INKAMP_GEOMETRY_HARNESS
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("geometry.continue.production")
#endif
    }

    private var upNextRow: some View {
        let items = mixedQueue.upNext
        return VStack(alignment: .leading, spacing: 12) {
            Text("Up next")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(chrome.text)
            if items.isEmpty {
                Text("Titles you touch next will show up here — books and podcasts together.")
                    .font(.caption)
                    .foregroundStyle(chrome.textMuted)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(items) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HomeMixedCoverView(
                                    item: item,
                                    width: 96,
                                    height: 144,
                                    chrome: chrome
                                )
                                KindBadgeView(kind: item.badge, scheme: colorScheme)
                                Text(item.title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(chrome.text)
                                    .lineLimit(2)
                                    .frame(width: 96, alignment: .leading)
                                if let label = item.finishabilityLabel {
                                    Text(label)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(chrome.textMuted)
                                        .frame(width: 96, alignment: .leading)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                Task { await handleHomeItemTap(item) }
                            }
                            .contextMenu {
                                homeItemContextMenu(for: item)
                            }
                        }
                    }
                }
            }
        }
#if INKAMP_GEOMETRY_HARNESS
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("geometry.upnext")
#endif
    }

    private var statsStrip: some View {
        let _ = statsTick
        let _ = tracker.revision
        let _ = motivation.revision
        let pins = motivation.settings.pinnedStats
        let accessibilitySummary: String = {
            if pins.isEmpty {
                return "No stats pinned. Open Stats."
            }
            return pins.map { "\($0.label) \(motivation.value(for: $0))" }.joined(separator: ", ")
        }()
        return Button {
            NotificationCenter.default.post(name: .punkRallyShowStats, object: nil)
        } label: {
            HStack(spacing: 12) {
                if pins.isEmpty {
                    Text("Pin stats in Reading motivation settings")
                        .font(.caption)
                        .foregroundStyle(chrome.textMuted)
                        .frame(maxWidth: .infinity)
                } else {
                    ForEach(pins, id: \.self) { stat in
                        statCell(motivation.value(for: stat), stat.label)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityHint("Opens Stats")
    }

    private func statCell(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.headline)
                .foregroundStyle(chrome.text)
                .monospacedDigit()
            Text(label)
                .font(.caption)
                .foregroundStyle(chrome.textMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(chrome.surface2)
        .clipShape(RoundedRectangle(cornerRadius: InkAmpMetrics.controlRadius, style: .continuous))
    }

    @ViewBuilder
    private var finishTonightCard: some View {
        if let picks = finishTonightPicks {
            VStack(alignment: .leading, spacing: 12) {
                Text(FinishTonight.header(minutesUntilBedtime: picks.minutes))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(chrome.text)
                ForEach(picks.items) { item in
                    HStack(spacing: 12) {
                        HomeMixedCoverView(item: item, width: 44, height: 66, chrome: chrome)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(chrome.text)
                                .lineLimit(2)
                            if let why = item.finishabilityLabel {
                                Text(why)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(chrome.accent)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        Task { await handleHomeItemTap(item) }
                    }
                    .contextMenu {
                        homeItemContextMenu(for: item)
                    }
                }
            }
            .padding(PunkRallyTheme.Metric.cardPadding)
            .background(chrome.surface2)
            .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius, style: .continuous)
                    .stroke(chrome.border, lineWidth: 1)
            )
            .accessibilityIdentifier("finish-tonight")
        }
    }

    /// Tap → format menu (books with multiple media) or open directly; long-press
    /// context menu keeps secondary actions. Widget Continue path still uses
    /// `openMixedItem` / `performContinueFromWidget` unchanged.
    @MainActor
    private func handleHomeItemTap(_ item: HomeMixedItem?) async {
        guard let item else { return }
        switch item {
            case .book:
                let media = availableMedia(for: item)
                if media.count > 1 {
                    mediumPickerItem = item
                } else if let only = media.first {
                    await openMedium(only, for: item)
                } else {
                    await openMixedItem(item)
                }
            case .podcast:
                let media = availableMedia(for: item)
                if media.count > 1 {
                    mediumPickerItem = item
                } else {
                    await openMixedItem(item)
                }
            case .physical:
                await openMixedItem(item)
        }
    }

    @ViewBuilder
    private func homeItemContextMenu(for item: HomeMixedItem) -> some View {
        Button {
            Task { await openMixedItem(item) }
        } label: {
            Label("Continue", systemImage: "play.fill")
        }
        let media = availableMedia(for: item)
        if media.count > 1 {
            Button {
                mediumPickerItem = item
            } label: {
                Label("Choose Format…", systemImage: "rectangle.stack")
            }
        }
        switch item {
            case .book(let book, _, _, let badge):
                Button {
                    detailStorytellerItem = HomeStorytellerSheetItem(
                        book: book,
                        mediaKind: badge == .audiobook ? .audiobook : .ebook
                    )
                } label: {
                    Label("View Book Details", systemImage: "info.circle")
                }
                if mediaViewModel?.isServerBook(book.id) == true {
                    Button {
                        searchAndLinkStorytellerBook = book
                    } label: {
                        Label("Search & Link Details…", systemImage: "magnifyingglass")
                    }
                }
                Button {
                    mediaViewModel?.pendingOpenBookID = book.id
                    NotificationCenter.default.post(name: .silveranShowLibrary, object: nil)
                } label: {
                    Label("View in Library", systemImage: "books.vertical")
                }
            case .physical(let book):
                Button {
                    NotificationCenter.default.post(
                        name: .punkRallyOpenPhysicalLog,
                        object: nil,
                        userInfo: ["bookID": book.id, "mode": "timer"]
                    )
                } label: {
                    Label("Start Timer", systemImage: "timer")
                }
                Button {
                    detailPhysicalBook = book
                } label: {
                    Label("View Book Details", systemImage: "info.circle")
                }
                Button {
                    searchAndLinkPhysicalBook = book
                } label: {
                    Label("Search & Link Details…", systemImage: "magnifyingglass")
                }
            case .podcast:
                EmptyView()
        }
    }

    private func projectedFinishLabel(_ projection: ReadingMotivationFinishProjection) -> String {
        switch projection {
            case .finished:
                return "Finished"
            case .estimate(let date, let basis):
                return DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .none)
                    + " · " + basis
        }
    }

    private func playbackRate(for item: HomeMixedItem) -> Double? {
        guard let liveAudioSnapshot else { return nil }
        switch item {
            case .book(let book, _, _, _):
                guard liveAudioSnapshot.kind.bookID == book.id else { return nil }
            case .podcast(let entry):
                guard case .podcast(let episodeID) = liveAudioSnapshot.kind,
                    episodeID == entry.episodeID
                else { return nil }
            case .physical:
                return nil
        }
        return liveAudioSnapshot.playbackRate
    }

    @MainActor
    private func openMixedItem(_ item: HomeMixedItem?) async {
        guard let item else { return }
        homeOpenGeneration &+= 1
        let generation = homeOpenGeneration
        switch item {
            case .book(let book, _, _, _):
                guard let vm = mediaViewModel else { return }
                if PunkRallyPlayerHost.shouldOpenPlayer(for: book, mediaViewModel: vm) {
                    await PunkRallyPlayerHost.open(book, mediaViewModel: vm)
                } else {
                    vm.pendingOpenBookID = book.id
                    NotificationCenter.default.post(name: .silveranShowLibrary, object: nil)
                }
            case .physical(let book):
                NotificationCenter.default.post(
                    name: .punkRallyOpenPhysicalLog,
                    object: nil,
                    userInfo: ["bookID": book.id]
                )
            case .podcast(let entry):
                let watchURL =
                    entry.youtubeURL
                    ?? PodcastMatchedYouTubeStore.shared.watchURL(for: entry.episodeID)
                if let watchURL {
                    do {
                        let pick = try await PodcastYouTubeResolver.shared.resolve(
                            watchURL: watchURL
                        )
                        guard homeOpenGeneration == generation else { return }
                        var userInfo: [String: Any] = [
                            "episodeID": entry.episodeID,
                            "title": entry.title,
                            "audioURL": pick.url,
                            "mediaKind": PRPodcastMediaKind.video.rawValue,
                            "youtubeURL": watchURL,
                        ]
                        userInfo["showTitle"] = entry.showTitle
                        if let duration = entry.durationSeconds {
                            userInfo["durationSeconds"] = duration
                        }
                        if let cover = entry.coverURL {
                            userInfo["coverURL"] = cover
                        }
                        if let feed = entry.feedURL {
                            userInfo["feedURL"] = feed
                        }
                        if let rssAudio = entry.resolvedRemoteAudioURL
                            ?? PodcastDownloadStore.shared.record(for: entry.episodeID)?.remoteAudioURL
                        {
                            userInfo["rssAudioURL"] = rssAudio
                        }
                        NotificationCenter.default.post(
                            name: .punkRallyPlayPodcastEpisode,
                            object: nil,
                            userInfo: userInfo
                        )
                    } catch {
                        guard homeOpenGeneration == generation else { return }
                        NotificationCenter.default.post(
                            name: .punkRallyYouTubeResolveFailed,
                            object: nil
                        )
                    }
                    return
                }
                if entry.mediaKind == .audio {
                    await openPodcastAudio(entry, generation: generation)
                    return
                }
                var userInfo: [String: Any] = [
                    "episodeID": entry.episodeID,
                    "title": entry.title,
                    "audioURL": entry.audioURL,
                    "mediaKind": entry.mediaKind.rawValue,
                ]
                userInfo["showTitle"] = entry.showTitle
                if let duration = entry.durationSeconds {
                    userInfo["durationSeconds"] = duration
                }
                if let cover = entry.coverURL {
                    userInfo["coverURL"] = cover
                }
                if let feed = entry.feedURL {
                    userInfo["feedURL"] = feed
                }
                if let rssAudio = entry.resolvedRemoteAudioURL {
                    userInfo["rssAudioURL"] = rssAudio
                }
                NotificationCenter.default.post(
                    name: .punkRallyPlayPodcastEpisode,
                    object: nil,
                    userInfo: userInfo
                )
        }
    }

    /// Media a Home item actually has, for the long-press medium picker. Books
    /// list readaloud / audiobook / ebook; a podcast row lists audio and, when a
    /// video URL is matched, video. Never lists a format the item doesn't have.
    private func availableMedia(for item: HomeMixedItem) -> [AvailableMedium] {
        switch item {
            case .book(let book, _, _, _):
                var media: [AvailableMedium] = []
                if book.hasAvailableReadaloud {
                    media.append(
                        AvailableMedium(
                            id: "readaloud",
                            label: "Readaloud",
                            category: .synced,
                            isPodcastVideo: false,
                        )
                    )
                }
                if book.hasAvailableAudiobook {
                    media.append(
                        AvailableMedium(
                            id: "audiobook",
                            label: "Audiobook",
                            category: .audio,
                            isPodcastVideo: false,
                        )
                    )
                }
                if book.hasAvailableEbook {
                    media.append(
                        AvailableMedium(
                            id: "ebook",
                            label: "Ebook",
                            category: .ebook,
                            isPodcastVideo: false,
                        )
                    )
                }
                return media
            case .podcast(let entry):
                var media = [
                    AvailableMedium(
                        id: "audio",
                        label: "Audio",
                        category: nil,
                        isPodcastVideo: false,
                    )
                ]
                let watchURL =
                    entry.youtubeURL
                    ?? PodcastMatchedYouTubeStore.shared.watchURL(for: entry.episodeID)
                if watchURL != nil {
                    media.append(
                        AvailableMedium(
                            id: "video",
                            label: "Video",
                            category: nil,
                            isPodcastVideo: true,
                        )
                    )
                }
                return media
            case .physical:
                return []
        }
    }

    @MainActor
    private func openMedium(_ medium: AvailableMedium, for item: HomeMixedItem) async {
        switch item {
            case .book(let book, _, _, _):
                guard let vm = mediaViewModel, let category = medium.category else { return }
                await PunkRallyPlayerHost.open(book, mediaViewModel: vm, category: category)
            case .podcast(let entry):
                if medium.isPodcastVideo {
                    // Reuse the same video-open path as a normal tap.
                    await openMixedItem(.podcast(entry))
                } else {
                    await openPodcastAudio(entry)
                }
            case .physical:
                await openMixedItem(item)
        }
    }

    @MainActor
    private func openPodcastAudio(
        _ entry: PodcastRecentEntry,
        generation existingGeneration: UInt64? = nil
    ) async {
        let generation: UInt64
        if let existingGeneration {
            generation = existingGeneration
        } else {
            homeOpenGeneration &+= 1
            generation = homeOpenGeneration
        }

        guard let resolved = await resolvePlayableAudioURL(for: entry) else {
            guard homeOpenGeneration == generation else { return }
            NotificationCenter.default.post(name: .punkRallyOpenPlayerFailed, object: nil)
            return
        }
        guard homeOpenGeneration == generation else { return }

        let watchURL =
            entry.youtubeURL
            ?? PodcastMatchedYouTubeStore.shared.watchURL(for: entry.episodeID)
        var userInfo: [String: Any] = [
            "episodeID": entry.episodeID,
            "title": entry.title,
            "audioURL": resolved.playURL,
            "mediaKind": PRPodcastMediaKind.audio.rawValue,
        ]
        userInfo["showTitle"] = entry.showTitle
        if let duration = entry.durationSeconds {
            userInfo["durationSeconds"] = duration
        }
        if let cover = entry.coverURL {
            userInfo["coverURL"] = cover
        }
        if let feed = entry.feedURL {
            userInfo["feedURL"] = feed
        }
        if let watchURL {
            userInfo["youtubeURL"] = watchURL
        }
        if let remoteAudio = resolved.remoteAudioURL {
            userInfo["rssAudioURL"] = remoteAudio
        }
        NotificationCenter.default.post(
            name: .punkRallyPlayPodcastEpisode,
            object: nil,
            userInfo: userInfo
        )
    }

    /// Resolves a playable audio URL for a recent podcast entry:
    /// 1) current local download (re-resolved against the active app container),
    /// 2) download ledger's remote audio URL,
    /// 3) preserved RSS audio URL on the recent entry,
    /// 4) live RSS feed lookup (heals legacy entries overwritten by video plays or stale file URLs).
    @MainActor
    private func resolvePlayableAudioURL(
        for entry: PodcastRecentEntry
    ) async -> (playURL: URL, remoteAudioURL: URL?)? {
        let downloadRecord = PodcastDownloadStore.shared.record(for: entry.episodeID)
        let remoteFromLedger = downloadRecord?.remoteAudioURL.flatMap { $0.isFileURL ? nil : $0 }
        let remoteKnown = entry.resolvedRemoteAudioURL ?? remoteFromLedger

        if let local = PodcastDownloadStore.shared.localAudioURL(for: entry.episodeID) {
            return (local, remoteKnown)
        }
        if let remoteKnown {
            return (remoteKnown, remoteKnown)
        }
        if let recovered = await recoverRSSAudioURL(for: entry) {
            PodcastRecentStore.shared.updateRSSAudioURL(recovered, for: entry.episodeID)
            return (recovered, recovered)
        }
        return nil
    }

    @MainActor
    private func recoverRSSAudioURL(for entry: PodcastRecentEntry) async -> URL? {
        var candidates: [URL] = []
        if let feedURL = entry.feedURL {
            candidates.append(feedURL)
        }
        let subscriptions = PodcastSubscriptionStore.shared.loadSubscriptions()
        if let showTitle = entry.showTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
            !showTitle.isEmpty
        {
            for sub in subscriptions where sub.title?.caseInsensitiveCompare(showTitle) == .orderedSame {
                if !candidates.contains(sub.feedURL) {
                    candidates.append(sub.feedURL)
                }
            }
        }
        for sub in subscriptions {
            if !candidates.contains(sub.feedURL) {
                candidates.append(sub.feedURL)
            }
        }

        for feedURL in candidates {
            var request = URLRequest(url: feedURL)
            request.setValue("ink-amp/1.0 (RSS Podcast Client)", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 10
            guard
                let (data, response) = try? await URLSession.shared.data(for: request),
                let http = response as? HTTPURLResponse,
                http.statusCode == 200,
                let show = RSSPodcastParser().parse(data, feedURL: feedURL),
                let episode = show.episodes.first(where: { $0.id == entry.episodeID }),
                let audioURL = episode.audioURL,
                !audioURL.isFileURL
            else { continue }
            return audioURL
        }
        return nil
    }

    /// Widget / deep link: a specific Up next row opens that item; otherwise
    /// expand Now Playing if live, else open Home Continue.
    @MainActor
    private func performContinueFromWidget(queueItemID: String? = nil) async {
        if let queueItemID {
            if let item = mixedItem(id: queueItemID) {
                await openMixedItem(item)
            }
            return
        }
        if await AudioSessionActor.shared.currentSnapshot() != nil {
            if case .podcast = await AudioSessionActor.shared.currentSnapshot()?.kind {
                PodcastPlayerPresenter.shared.expandFromMiniPlayer()
                return
            }
            if PlayerPresenter.shared.card != nil {
                return
            }
            // Book / readaloud — re-present the player card when possible.
            if let bookData = await LastOpenBookStore.loadPlayerBookData() {
                PlayerPresenter.shared.present(bookData)
                return
            }
        }
        if let continueItem = mixedQueue.continueItem {
            await openMixedItem(continueItem)
        } else if PlayerPresenter.shared.card != nil {
            PlayerPresenter.shared.revealControls()
        }
    }

    /// Queue id from the widget snapshot, then the same stores Home mixes.
    private func mixedItem(id: String) -> HomeMixedItem? {
        if let match = inProgressItems.first(where: { $0.id == id }) {
            return match
        }
        if let episodeID = InkAmpContinueLink.podcastEpisodeID(fromQueueItemID: id) {
            if let entry = PodcastRecentStore.shared.all().first(where: { $0.episodeID == episodeID })
            {
                return .podcast(entry)
            }
            if let record = podcastStore.record(for: episodeID),
                let remote = record.remoteAudioURL,
                let lastPlayed = record.lastPlayedAt
            {
                return .podcast(
                    PodcastRecentEntry(
                        episodeID: record.episodeID,
                        title: record.title,
                        showTitle: record.showTitle,
                        coverURL: nil,
                        audioURL: remote,
                        durationSeconds: record.durationSeconds,
                        feedURL: record.feedURL,
                        mediaKind: .audio,
                        lastTouched: lastPlayed,
                        progress: record.progress,
                    )
                )
            }
        }
        if let bookID = InkAmpContinueLink.bookID(fromQueueItemID: id),
            let book = mediaViewModel?.library.bookMetaData.first(where: { $0.id == bookID })
        {
            let fraction = mediaViewModel?.bookProgressCache[bookID]?.progressFraction ?? book.progress
            return .book(book, lastTouched: .distantPast, progress: fraction, badge: .ebook)
        }
        return nil
    }

    @MainActor
    private func publishContinueWidget() async {
        let queue = mixedQueue
        let upNext = await widgetDrafts(
            for: Array(queue.upNext.prefix(ContinueWidgetSnapshot.upNextLimit))
        )
        guard let item = queue.continueItem else {
            ContinueWidgetPublisher.publishHomeContinue(
                title: nil,
                subtitle: nil,
                kind: nil,
                coverData: nil,
                upNext: [],
                streakProvider: {
                    let v = SessionTracker.shared.currentWidgetMotivationValues()
                    return (days: v.streakDays, dayKey: v.activityDayKey)
                },
                motivationProvider: { homeWidgetMotivationSnapshot() },
            )
            return
        }

        let kind = widgetKind(for: item)
        let coverData = await widgetCoverData(for: item)
        ContinueWidgetPublisher.publishHomeContinue(
            title: item.title,
            subtitle: item.subtitle,
            kind: kind,
            coverData: coverData,
            progress: item.progress,
            durationSeconds: item.durationSeconds,
            upNext: upNext,
            itemID: item.id,
            streakProvider: {
                let v = SessionTracker.shared.currentWidgetMotivationValues()
                return (days: v.streakDays, dayKey: v.activityDayKey)
            },
            motivationProvider: { homeWidgetMotivationSnapshot() },
        )
    }

    @MainActor
    private func homeWidgetMotivationSnapshot() -> ContinueWidgetMotivationSnapshot {
        let v = SessionTracker.shared.currentWidgetMotivationValues()
        return ContinueWidgetMotivationSnapshot(
            streakDays: v.streakDays,
            activityDayKey: v.activityDayKey,
            todayActiveSeconds: v.todayActiveSeconds,
            dailyGoalMinutes: v.dailyGoalMinutes,
            todayGoalDayKey: v.todayGoalDayKey,
            longestStreakDays: v.longestStreakDays
        )
    }

    private func widgetDrafts(for items: [HomeMixedItem]) async -> [ContinueWidgetUpNextDraft] {
        var drafts: [ContinueWidgetUpNextDraft] = []
        for item in items {
            drafts.append(
                ContinueWidgetUpNextDraft(
                    id: item.id,
                    title: item.title,
                    subtitle: item.subtitle,
                    kind: widgetKind(for: item),
                    deepLink: InkAmpContinueLink.queueItemURL(id: item.id).absoluteString,
                    progress: item.progress,
                    coverData: await widgetCoverData(for: item),
                )
            )
        }
        return drafts
    }

    private func widgetKind(for item: HomeMixedItem) -> ContinueWidgetKindTag {
        switch item {
            case .book(_, _, _, let badge):
                switch badge {
                    case .ebook, .print: return .ebook
                    case .audiobook: return .audiobook
                    case .readaloud: return .readaloud
                    case .podcast: return .podcast
                }
            case .podcast:
                return .podcast
            case .physical:
                return .ebook
        }
    }

    private func widgetCoverData(for item: HomeMixedItem) async -> Data? {
        switch item {
            case .book(let book, _, _, _):
                if let audio = await BookServiceActor.shared.cachedCoverData(for: book.id, audio: true) {
                    return audio
                }
                return await BookServiceActor.shared.cachedCoverData(for: book.id, audio: false)
            case .podcast(let entry):
                guard let url = entry.coverURL else { return nil }
                return try? await URLSession.shared.data(from: url).0
            case .physical(let book):
                guard let coverURL = book.coverURL, let url = URL(string: coverURL) else { return nil }
                return try? await URLSession.shared.data(from: url).0
        }
    }
}

private struct HomeStorytellerSheetItem: Identifiable {
    let id: BookID
    let book: BookMetadata
    let mediaKind: MediaKind

    init(book: BookMetadata, mediaKind: MediaKind) {
        self.id = book.id
        self.book = book
        self.mediaKind = mediaKind
    }
}

private struct HomeBookModalsModifier: ViewModifier {
    @Binding var detailStorytellerItem: HomeStorytellerSheetItem?
    @Binding var searchAndLinkStorytellerBook: BookMetadata?
    @Binding var detailPhysicalBook: PhysicalBookRecord?
    @Binding var searchAndLinkPhysicalBook: PhysicalBookRecord?

    func body(content: Content) -> some View {
        content
            .sheet(item: $detailStorytellerItem) { entry in
                PunkRallyBookDetailSheet(book: entry.book, mediaKind: entry.mediaKind)
            }
            .sheet(item: $searchAndLinkStorytellerBook) { book in
                PunkRallyBookSearchAndLinkSheet(bookID: book.id)
            }
            .sheet(item: $detailPhysicalBook) { book in
                NavigationStack {
                    PhysicalBookDetailView(bookID: book.id)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Done") {
                                    detailPhysicalBook = nil
                                }
                            }
                        }
                }
                .punkRallyMiniPlayerInset()
            }
            .sheet(item: $searchAndLinkPhysicalBook) { book in
                LinkPhysicalBookMetadataSheet(book: book)
            }
    }
}

/// Cover for a mixed Home item — Storyteller cover via MediaViewModel, or podcast artwork URL.
private struct HomeMixedCoverView: View {
    let item: HomeMixedItem?
    let width: CGFloat
    let height: CGFloat
    let chrome: PunkRallyTheme.Chrome
    @Environment(MediaViewModel.self) private var mediaViewModel: MediaViewModel?
    @State private var bookImage: Image?
    /// Book id the current `bookImage` belongs to — blocks painting a prior cover.
    @State private var loadedBookID: BookID?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(white: 0.12))
            switch item {
                case .book(let book, _, _, _):
                    bookCover(book)
                case .podcast(let entry):
                    podcastCover(entry)
                case .physical(let book):
                    PhysicalBookCoverView(coverURL: book.coverURL, width: width, height: height)
                case nil:
                    Image(systemName: "books.vertical")
                        .foregroundStyle(Color.white.opacity(0.72))
            }
        }
        .overlay(alignment: .bottom) {
            if let progress = item?.progress, progress > 0.005, progress < 1 {
                let clamped = min(max(progress, 0), 1)
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Color.black.opacity(0.38))
                    Rectangle()
                        .fill(chrome.accent)
                        .frame(width: max(3, width * clamped))
                }
                .frame(width: width, height: 3)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func bookCover(_ book: BookMetadata) -> some View {
        // Only show cached pixels when they belong to this book — never a prior Continue item.
        Group {
            if let bookImage, loadedBookID == book.id {
                bookImage
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height)
                    .clipped()
            } else {
                Image(systemName: "book.closed.fill")
                    .foregroundStyle(Color.white.opacity(0.72))
            }
        }
        // Always attach the load task (not only when image is nil) so book→book
        // transitions reload instead of retaining stale @State artwork.
        .task(id: book.id) {
            await loadBookCover(book)
        }
    }

    private func loadBookCover(_ book: BookMetadata) async {
        guard let vm = mediaViewModel else { return }
        // Drop prior book's pixels immediately when Continue identity changes.
        if loadedBookID != book.id {
            bookImage = nil
            loadedBookID = book.id
        }
        vm.ensureCoverLoaded(for: book, debugSource: "HomeMixed")
        vm.ensureCoverLoaded(for: book, variant: .audioSquare, debugSource: "HomeMixed")
        for _ in 0..<25 {
            if Task.isCancelled { return }
            // Stale request guard: a newer Continue item cancelled/replaced this load.
            if loadedBookID != book.id { return }
            if let image = vm.coverImage(for: book)
                ?? vm.coverImage(for: book, variant: .audioSquare)
                ?? vm.coverImage(for: book, variant: .standard)
            {
                if Task.isCancelled || loadedBookID != book.id { return }
                bookImage = image
                loadedBookID = book.id
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(200))
            } catch {
                return
            }
        }
    }

    @ViewBuilder
    private func podcastCover(_ entry: PodcastRecentEntry) -> some View {
        if let url = entry.coverURL {
            AsyncImage(url: url) { phase in
                switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        podcastArtPlaceholder
                }
            }
            .id(
                HomeContinueCoverPresentation.podcast(
                    episodeID: entry.episodeID,
                    title: entry.title,
                    coverURL: entry.coverURL
                ).artworkIdentity
            )
            .frame(width: width, height: height)
            .clipped()
        } else {
            podcastArtPlaceholder
        }
    }

    /// Missing / failed podcast art: dark charcoal like book covers (never white-on-white).
    private var podcastArtPlaceholder: some View {
        ZStack {
            Color(white: 0.2)
            Image(systemName: "mic.fill")
                .foregroundStyle(Color.white.opacity(0.72))
        }
        .frame(width: width, height: height)
    }
}

// MARK: - Library

/// Library = searchable ink+amp catalogue (Silveran's full grid, Print shelf, and Explore).
private struct LibraryTabView: View {
    var body: some View {
        PunkRallyLibraryView(printTabContent: { searchText in
            AnyView(PhysicalBooksTabView(searchText: searchText))
        })
    }
}

// MARK: - Shelf

/// Shelf = downloads-only surface ("Nothing offline yet" when empty).
private struct ShelfTabView: View {
    var body: some View {
        PunkRallyShelfView()
    }
}

// MARK: - Sync chip

public struct SyncChipView: View {
    public enum SyncState {
        case synced, syncing, offline(count: Int)

        public var isOffline: Bool {
            if case .offline = self { return true }
            return false
        }
    }

    let state: SyncState
    let scheme: ColorScheme

    public init(state: SyncState, scheme: ColorScheme) {
        self.state = state
        self.scheme = scheme
    }

    public var body: some View {
        let (label, icon, color): (String, String, Color) = {
            switch state {
            case .synced:
                return ("Synced", "checkmark.icloud", PunkRallyTheme.Accent.success)
            case .syncing:
                return ("Syncing…", "icloud.and.arrow.up", PunkRallyTheme.Accent.gold)
            case .offline(let count):
                return (
                    "Offline · \(count) on shelf",
                    "icloud.slash",
                    PunkRallyTheme.Accent.danger
                )
            }
        }()

        return HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(color)
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.12))
        .clipShape(Capsule())
        .accessibilityLabel(Text(label))
    }
}

/// Tab tint + bar surface from InkAmpAppTheme (keeps PunkRallyTabView.rootShell small).
private struct InkAmpTabChromeModifier: ViewModifier {
    @Environment(\.inkAmpTheme) private var theme

    func body(content: Content) -> some View {
        content
            .tint(theme.accent)
            .toolbarBackground(theme.surfaceElevated, for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
    }
}

// MARK: - Shell notification bridges (keep PunkRallyTabView.body type-checkable)

private struct PunkRallyShellToastModifier: ViewModifier {
    let showToast: (String) -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyOpenPlayerFailed)) { _ in
                showToast("Can't open yet · try again")
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyStatsSyncFailed)) { _ in
                showToast("Couldn't sync Stats · try again")
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyPhysicalSyncFailed)) { _ in
                showToast("Couldn't sync Print shelf · try again")
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .punkRallyYouTubePlayheadSyncFailed)
            ) { _ in
                showToast("Couldn't sync YouTube playheads · try again")
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyPodcastSyncFailed)) { _ in
                showToast("Couldn't sync podcasts · try again")
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyAdStripFailed)) { _ in
                showToast("Clean failed · try again")
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyYouTubeResolveFailed)) { _ in
                showToast("Couldn't play YouTube · opening app")
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallySponsorBlockSkipped)) { note in
                let label = (note.userInfo?["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let label, !label.isEmpty {
                    showToast("Skipped \(label.lowercased())")
                } else {
                    showToast("Skipped sponsor")
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyYouTubeSearchFailed)) { _ in
                showToast("Couldn't search YouTube")
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyYouTubeNoMatches)) { _ in
                showToast("No matches")
            }
    }
}

private struct PunkRallyPodcastBridgeModifier: ViewModifier {
    let playPodcast: ([AnyHashable: Any]?) -> Void
    let recordRecent: ([AnyHashable: Any]?) -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyPlayPodcastEpisode)) {
                note in
                playPodcast(note.userInfo)
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyPodcastSessionDidStart)) {
                note in
                recordRecent(note.userInfo)
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .punkRallyPodcastShouldPersistProgress)
            ) { _ in
                Task {
                    await PodcastPlayerPresenter.persistPodcastProgress(markFinished: false)
                    YouTubePlayheadSyncCoordinator.shared.scheduleSyncAfterLocalChange()
                    PodcastSyncCoordinator.shared.scheduleSyncAfterLocalChange()
                }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .punkRallyPodcastProgressDidPersist)
            ) { note in
                guard
                    let episodeID = note.userInfo?["episodeID"] as? String,
                    let progress = note.userInfo?["progress"] as? Double
                else { return }
                PodcastRecentStore.shared.updateProgress(episodeID: episodeID, progress: progress)
                NotificationCenter.default.post(name: .punkRallyHomeQueueDidChange, object: nil)
                YouTubePlayheadSyncCoordinator.shared.scheduleSyncAfterLocalChange()
                PodcastSyncCoordinator.shared.scheduleSyncAfterLocalChange()
            }
            .onReceive(
                NotificationCenter.default.publisher(
                    for: Notification.Name("punkRallyPodcastDidFinish")
                )
            ) { note in
                Task {
                    await PodcastPlayerPresenter.persistPodcastProgress(markFinished: true)
                    YouTubePlayheadSyncCoordinator.shared.scheduleSyncAfterLocalChange()
                    PodcastSyncCoordinator.shared.scheduleSyncAfterLocalChange()
                    if let episodeID = note.userInfo?["episodeID"] as? String {
                        PodcastRecentStore.shared.updateProgress(
                            episodeID: episodeID,
                            progress: 1
                        )
                        NotificationCenter.default.post(
                            name: .punkRallyHomeQueueDidChange,
                            object: nil
                        )
                    }
                    if let next = PodcastPlaybackQueueStore.shared.consumeNext() {
                        let info = next.playNotificationUserInfo(fromQueueAdvance: true)
                        NotificationCenter.default.post(
                            name: .punkRallyPlayPodcastEpisode,
                            object: nil,
                            userInfo: info
                        )
                    }
                }
            }
    }
}

/// Handles `silveran://book/...` deep links (e.g. from the Library widget or Explore)
/// inside the five-tab shell, replacing any active player card or dismissing back to Library.
private struct PunkRallyPendingBookLinkModifier: ViewModifier {
    @Environment(MediaViewModel.self) private var mediaViewModel: MediaViewModel?
    let onSelectLibrary: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: mediaViewModel?.pendingOpenBookID) { _, _ in
                openPendingBookIfReady()
            }
            .onChange(of: mediaViewModel?.library.bookMetaData.count) { _, _ in
                openPendingBookIfReady()
            }
            .task {
                openPendingBookIfReady()
            }
    }

    @MainActor
    private func openPendingBookIfReady() {
        guard let vm = mediaViewModel,
            let target = vm.pendingOpenBookID,
            !vm.library.bookMetaData.isEmpty
        else { return }
        vm.pendingOpenBookID = nil

        guard let book = vm.library.bookMetaData.first(where: { $0.id == target }) else {
            return
        }
        guard let category = vm.preferredDownloadedCategory(for: book) else {
            if PlayerPresenter.shared.card != nil {
                PlayerPresenter.shared.dismissCard()
            }
            onSelectLibrary()
            return
        }
        Task { @MainActor in
            let data = await vm.makePlayerBookDataLoadingCovers(for: book, category: category)
            PlayerPresenter.shared.present(data)
        }
    }
}

#endif
