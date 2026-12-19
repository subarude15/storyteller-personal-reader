//
//  PunkRallyApp.swift
//  ink+amp
//
//  Five-tab root (Home · Library · Shelf · Podcasts · Stats) per UX-SHELL.md.
//  Wraps Silveran's existing library/player content where available; keeps
//  podcasts and stats as independent local rails.
//
//  Library/Shelf surfaces are hosted by SilveranAppleKit's public ink+amp
//  facade (PunkRallyShellSupport.swift): Shelf is downloads-only; Library is a
//  searchable cover grid (no nested Silveran tab chrome). A shared mini-player
//  bar sits above the tab bar, driven by Silveran's audio session monitor.
//

#if os(iOS)
import SwiftUI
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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: Tab = .home
    @State private var shellToastMessage: String?
    @State private var shellToastTask: Task<Void, Never>?
    @State private var podcastPresenter = PodcastPlayerPresenter.shared
    @State private var physicalLogRequest: PhysicalLogSheetRequest?

    public init() {}

    enum Tab: Hashable {
        case home, library, shelf, podcasts, stats
    }

    private var chrome: PunkRallyTheme.Chrome {
        PunkRallyTheme.Chrome(scheme: colorScheme)
    }

    public var body: some View {
        rootShell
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
            .modifier(
                PunkRallyPhysicalBridgeModifier(
                    onShowPrintBooks: { showPrintBooksTab($0) },
                    onOpenPhysicalLog: { openPhysicalLogSheet($0) }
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
            .sheet(item: $physicalLogRequest) { request in
                PhysicalLogReadingSheet(
                    initialBookID: request.bookID,
                    initialMode: request.mode
                )
            }
    }

    @ViewBuilder
    private var tabViewContent: some View {
        TabView(selection: $selectedTab) {
            HomeTabView()
                .punkRallyPhysicalTimerInset()
                .punkRallyMiniPlayerInset()
                .tabItem {
                    Label("Home", systemImage: "house.fill")
                }
                .tag(Tab.home)

            LibraryTabView()
                .punkRallyPhysicalTimerInset()
                .punkRallyMiniPlayerInset()
                .tabItem {
                    Label("Library", systemImage: "books.vertical.fill")
                }
                .tag(Tab.library)

            ShelfTabView()
                .punkRallyPhysicalTimerInset()
                .punkRallyMiniPlayerInset()
                .tabItem {
                    Label("Shelf", systemImage: "arrow.down.circle.fill")
                }
                .tag(Tab.shelf)

            PodcastsHomeView()
                .punkRallyPhysicalTimerInset()
                .punkRallyMiniPlayerInset()
                .tabItem {
                    Label("Podcasts", systemImage: "mic.fill")
                }
                .tag(Tab.podcasts)

            StatsView()
                .punkRallyPhysicalTimerInset()
                .punkRallyMiniPlayerInset()
                .tabItem {
                    Label("Stats", systemImage: "chart.bar.fill")
                }
                .tag(Tab.stats)
        }
        .tint(PunkRallyTheme.Accent.primary)
        .preferredColorScheme(nil) // follow system appearance
    }

    /// Tab chrome + book card + scene lifecycle (split from body for the type checker).
    @ViewBuilder
    private var rootShell: some View {
        ZStack {
            tabViewContent
            .onAppear {
                SessionTrackerWiring.install()
                ContinueWidgetPublisher.install()
                ContinueWidgetPublisher.consumePendingWidgetCommands()
                ReadingMotivationNotifications.shared.install()
                Task { await ReadingMotivationStore.shared.refreshNotifications() }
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
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyShowStats)) { _ in
                selectedTab = .stats
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyShowPodcasts)) { _ in
                selectedTab = .podcasts
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyOpenContinue)) { _ in
                selectedTab = .home
                NotificationCenter.default.post(name: .punkRallyPerformContinue, object: nil)
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .punkRallyRetryStatsSync)
            ) { _ in
                Task { await StatsSyncCoordinator.shared.syncNow(reason: "settingsRetry") }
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
                handleScenePhaseChange(phase)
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
            .fullScreenCover(item: PlayerPresenter.shared.cardItemBinding) { wrapper in
                NavigationStack {
                    PunkRallyPlayerHost.playerView(
                        for: wrapper.data,
                        onFailure: { showShellToast("Can't open yet · try again") }
                    )
                    .id(wrapper.id)
                }
            }
        }
    }

    private func handleScenePhaseChange(_ phase: ScenePhase) {
        if phase == .active {
            _ = PodcastDownloadStore.shared.runOvernightPruneIfDue()
            ContinueWidgetPublisher.consumePendingWidgetCommands()
            // Background suspension can drop session-owned ticks; restore.
            SessionTracker.shared.syncMotivationReconcileLoop()
            Task { await ReadingMotivationStore.shared.refreshNotifications() }
            NotificationCenter.default.post(
                name: .punkRallyHomeQueueDidChange,
                object: nil
            )
            Task { await StatsSyncCoordinator.shared.syncNow(reason: "appActive") }
            Task { await PhysicalBookSyncCoordinator.shared.syncNow(reason: "appActive") }
            Task { await YouTubePlayheadSyncCoordinator.shared.syncNow(reason: "appActive") }
            Task { await PodcastSyncCoordinator.shared.syncNow(reason: "appActive") }
        } else if phase == .background {
            Task {
                await AudioSessionActor.shared.refreshNowPlaying()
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
            }
        }
    }

    private func showPrintBooksTab(_ userInfo: [AnyHashable: Any]?) {
        let alreadyForwarded = (userInfo?["forwarded"] as? Bool) ?? false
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

    private func openPhysicalLogSheet(_ userInfo: [AnyHashable: Any]?) {
        let bookID = userInfo?["bookID"] as? UUID
        let modeRaw = userInfo?["mode"] as? String
        let mode: PhysicalLogReadingSheet.Mode? = {
            switch modeRaw {
                case "timer": return .timer
                case "manual": return .manual
                default: return nil
            }
        }()
        physicalLogRequest = PhysicalLogSheetRequest(bookID: bookID, mode: mode)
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
        Task {
            // Pull remote playheads before resume (soft timeout; offline keeps local).
            await PodcastSyncCoordinator.shared.syncNow(reason: "beforePlay")
            if episode.youtubeVideoID != nil {
                await YouTubePlayheadSyncCoordinator.shared.syncNow(reason: "beforePlay")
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
                youtubeURL: youtubeURL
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
    @State private var statsTick = 0

    private var chrome: PunkRallyTheme.Chrome {
        PunkRallyTheme.Chrome(scheme: colorScheme)
    }

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
            case 5..<12: return "Good morning"
            case 12..<17: return "Good afternoon"
            default: return "Good evening"
        }
    }

    private var mixedQueue: (continueItem: HomeMixedItem?, upNext: [HomeMixedItem]) {
        let _ = queueTick
        let _ = physicalStore.revision
        let vm = mediaViewModel
        let books = vm?.library.bookMetaData ?? []
        let progress = vm?.bookProgressCache ?? [:]
        return HomeMixedQueue.build(
            books: books,
            progress: progress,
            preferredCategory: { book in
                vm?.preferredDownloadedCategory(for: book)
            },
            podcastRecents: PodcastRecentStore.shared.all(),
            podcastDownloads: podcastStore.allDownloads(),
            bookLocalTouches: BookRecentStore.shared.all(),
            physicalBooks: physicalStore.readingBooks,
            upNextLimit: 5
        )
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
            .background(chrome.bg)
            .navigationTitle("ink+amp")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        if mediaViewModel?.hasServerConnectionIssue == true {
                            Button {
                                showOfflineSheet = true
                            } label: {
                                Image(systemName: mediaViewModel?.connectionIssueIcon ?? "exclamationmark.triangle")
                                    .foregroundStyle(.red)
                            }
                            .accessibilityLabel("Server connection issue")
                        }
                        Button {
                            NotificationCenter.default.post(
                                name: .punkRallyOpenPhysicalLog,
                                object: nil
                            )
                        } label: {
                            Image(systemName: "book.pages")
                        }
                        .accessibilityLabel("Log physical book reading")
                        Menu {
                            Button {
                                showSettings = true
                            } label: {
                                Label("App Settings", systemImage: "gearshape")
                            }
                            Button {
                                showMotivationSettings = true
                            } label: {
                                Label("Reading motivation", systemImage: "target")
                            }
                            Button {
                                NotificationCenter.default.post(
                                    name: .punkRallyShowPrintBooks,
                                    object: nil
                                )
                            } label: {
                                Label("Print books", systemImage: "book.pages")
                            }
                        } label: {
                            Label("Settings", systemImage: "gearshape")
                        }
                        .accessibilityLabel("Settings")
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
                    liveAudioSnapshot = await AudioSessionActor.shared.currentSnapshot()
                    liveAudioSnapshotObservedAt = Date()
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
            .onChange(of: mixedQueue.continueItem?.id) { _, _ in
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
            ) { _ in
                Task { await performContinueFromWidget() }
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
        .punkRallySheets(
            showSettings: $showSettings,
            showOfflineSheet: $showOfflineSheet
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
                    .foregroundStyle(PunkRallyTheme.Accent.primary)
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
                    .background(PunkRallyTheme.Accent.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
        }
        .padding(PunkRallyTheme.Metric.cardPadding)
        .background(chrome.surface)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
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

    @ViewBuilder
    private var continueHero: some View {
        if let item = mixedQueue.continueItem {
            Button {
                Task { await openMixedItem(item) }
            } label: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        HomeMixedCoverView(item: item, width: 72, height: 108, chrome: chrome)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text("Continue")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PunkRallyTheme.Accent.primary)
                                KindBadgeView(kind: item.badge, scheme: colorScheme)
                            }
                            Text(item.title)
                                .font(.headline)
                                .foregroundStyle(chrome.text)
                                .lineLimit(2)
                            if let subtitle = item.subtitle, !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(.subheadline)
                                    .foregroundStyle(chrome.textMuted)
                                    .lineLimit(1)
                            }
                            if let label = item.finishabilityLabel {
                                Text(label)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PunkRallyTheme.Accent.primary)
                            }
                            if let projection = motivation.finishProjection(
                                for: item,
                                playbackRate: playbackRate(for: item),
                                liveSnapshot: liveAudioSnapshot,
                                liveSnapshotObservedAt: liveAudioSnapshotObservedAt
                            ) {
                                let tonight = ReadingMotivationFinishCopy.isTonight(projection)
                                Text(ReadingMotivationFinishCopy.label(projection))
                                    .font(tonight ? .caption.weight(.semibold) : .caption)
                                    .foregroundStyle(
                                        tonight ? PunkRallyTheme.Accent.primary : chrome.textMuted
                                    )
                                    .lineLimit(2)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
                .padding(PunkRallyTheme.Metric.cardPadding)
                .background(chrome.surface)
                .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                        .stroke(chrome.border, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    HomeMixedCoverView(item: nil, width: 72, height: 108, chrome: chrome)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Continue")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PunkRallyTheme.Accent.primary)
                        Text("Nothing in progress")
                            .font(.headline)
                            .foregroundStyle(chrome.text)
                        Text("Pick a book from Library or an episode from Podcasts to start.")
                            .font(.subheadline)
                            .foregroundStyle(chrome.textMuted)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 10) {
                    Button {
                        NotificationCenter.default.post(name: .silveranShowLibrary, object: nil)
                    } label: {
                        Label("Browse Library", systemImage: "books.vertical")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(PunkRallyTheme.Accent.primary)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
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
                            .background(chrome.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(PunkRallyTheme.Metric.cardPadding)
            .background(chrome.surface)
            .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                    .stroke(chrome.border, lineWidth: 1)
            )
        }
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
                            Button {
                                Task { await openMixedItem(item) }
                            } label: {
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
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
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
        .background(chrome.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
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
                        NotificationCenter.default.post(
                            name: .punkRallyPlayPodcastEpisode,
                            object: nil,
                            userInfo: userInfo
                        )
                    } catch {
                        NotificationCenter.default.post(
                            name: .punkRallyYouTubeResolveFailed,
                            object: nil
                        )
                    }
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
                NotificationCenter.default.post(
                    name: .punkRallyPlayPodcastEpisode,
                    object: nil,
                    userInfo: userInfo
                )
        }
    }

    /// Widget / deep link: expand Now Playing if live, else open Home Continue.
    @MainActor
    private func performContinueFromWidget() async {
        if await AudioSessionActor.shared.currentSnapshot() != nil {
            if case .podcast = await AudioSessionActor.shared.currentSnapshot()?.kind {
                PodcastPlayerPresenter.shared.expandFromMiniPlayer()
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

    @MainActor
    private func publishContinueWidget() async {
        let item = mixedQueue.continueItem
        guard let item else {
            ContinueWidgetPublisher.publishHomeContinue(
                title: nil,
                subtitle: nil,
                kind: nil,
                coverData: nil,
            )
            return
        }

        let kind: ContinueWidgetKindTag
        var coverData: Data?
        switch item {
            case .book(let book, _, _, let badge):
                switch badge {
                    case .ebook, .print: kind = .ebook
                    case .audiobook: kind = .audiobook
                    case .readaloud: kind = .readaloud
                    case .podcast: kind = .podcast
                }
                coverData = await BookServiceActor.shared.cachedCoverData(for: book.id, audio: true)
                if coverData == nil {
                    coverData = await BookServiceActor.shared.cachedCoverData(
                        for: book.id,
                        audio: false,
                    )
                }
            case .podcast(let entry):
                kind = .podcast
                if let url = entry.coverURL {
                    coverData = try? await URLSession.shared.data(from: url).0
                }
            case .physical(let book):
                kind = .ebook
                if let coverURL = book.coverURL, let url = URL(string: coverURL) {
                    coverData = try? await URLSession.shared.data(from: url).0
                }
        }

        ContinueWidgetPublisher.publishHomeContinue(
            title: item.title,
            subtitle: item.subtitle,
            kind: kind,
            coverData: coverData,
            progress: item.progress,
            durationSeconds: item.durationSeconds,
            streakProvider: {
                let now = Date()
                let calendar = ReadingMotivationCalculations.normalizedLocalCalendar(from: .current)
                let sessions = SessionTracker.shared.motivationSessionRecords(at: now)
                let archived = SessionTracker.shared.motivationArchivedActivityDays()
                return (
                    days: ReadingMotivationCalculations.streaks(
                        sessions: sessions, calendar: calendar, now: now,
                        archivedActivityDays: archived
                    ).current,
                    dayKey: ReadingMotivationCalculations.streakActivityDayKey(
                        sessions: sessions, calendar: calendar, now: now,
                        archivedActivityDays: archived
                    )
                )
            },
        )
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
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func bookCover(_ book: BookMetadata) -> some View {
        if let bookImage {
            bookImage
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipped()
        } else {
            Image(systemName: "book.closed.fill")
                .foregroundStyle(Color.white.opacity(0.72))
                .task(id: book.id) {
                    await loadBookCover(book)
                }
        }
    }

    private func loadBookCover(_ book: BookMetadata) async {
        guard let vm = mediaViewModel else { return }
        vm.ensureCoverLoaded(for: book, debugSource: "HomeMixed")
        vm.ensureCoverLoaded(for: book, variant: .audioSquare, debugSource: "HomeMixed")
        for _ in 0..<25 {
            if let image = vm.coverImage(for: book)
                ?? vm.coverImage(for: book, variant: .audioSquare)
                ?? vm.coverImage(for: book, variant: .standard)
            {
                bookImage = image
                return
            }
            try? await Task.sleep(for: .milliseconds(200))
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
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyTorBoxIngestSucceeded)) { note in
                let message = (note.userInfo?["message"] as? String)
                    ?? "TorBox import finished — check Library."
                showToast(message)
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyTorBoxIngestFailed)) { note in
                let message = (note.userInfo?["message"] as? String) ?? "TorBox import failed"
                showToast(message)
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

private struct PunkRallyPhysicalBridgeModifier: ViewModifier {
    let onShowPrintBooks: ([AnyHashable: Any]?) -> Void
    let onOpenPhysicalLog: ([AnyHashable: Any]?) -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyShowPrintBooks)) { note in
                onShowPrintBooks(note.userInfo)
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyOpenPhysicalLog)) { note in
                onOpenPhysicalLog(note.userInfo)
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyRetryPhysicalSync)) { _ in
                Task { await PhysicalBookSyncCoordinator.shared.syncNow(reason: "settingsRetry") }
            }
    }
}

#endif
