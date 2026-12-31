//
//  PunkRallyShellSupport.swift
//  SilveranAppleKit
//
//  ink+amp host-app facades: public SwiftUI views over internal Silveran
//  surfaces (mini-player bar, downloads shelf, library grid) so the five-tab
//  host shell in the app target can compose them without reaching into
//  module-internal types.
//

import Foundation

extension Notification.Name {
    /// User tapped a Request Activity local notification — open Request Activity if navigation allows.
    /// Shared by iOS + macOS (RequestNotificationTapHandler / RequestActivityLibraryEntry).
    public static let punkRallyShowRequestActivity = Notification.Name(
        "punkRallyShowRequestActivity"
    )
}

#if os(iOS)
import SilveranKit
import SwiftUI

extension Notification.Name {
    public static let punkRallyShowShelf = Notification.Name("punkRallyShowShelf")
    public static let punkRallyShowStats = Notification.Name("punkRallyShowStats")
    public static let punkRallyShowPodcasts = Notification.Name("punkRallyShowPodcasts")
    public static let punkRallyOpenPlayer = Notification.Name("punkRallyOpenPlayer")
    public static let punkRallyOpenPlayerFailed = Notification.Name("punkRallyOpenPlayerFailed")
    /// PodcastsViewModel.play(episode:) → host shell: open the episode on the
    /// shared audio session and present the podcast card.
    public static let punkRallyPlayPodcastEpisode = Notification.Name("punkRallyPlayPodcastEpisode")
    /// Book or podcast last-touched changed — Home should rebuild Continue / Up next.
    public static let punkRallyHomeQueueDidChange = Notification.Name("punkRallyHomeQueueDidChange")
    /// Stats SessionTracker: begin a local reading/listening block.
    /// userInfo: kind ("reading"|"listening"), mediaID, mediaTitle
    public static let punkRallyStatsSessionStart = Notification.Name("punkRallyStatsSessionStart")
    /// Stats SessionTracker: end the active block.
    /// userInfo: progress (Double, optional 0...1)
    public static let punkRallyStatsSessionEnd = Notification.Name("punkRallyStatsSessionEnd")
    /// Stats SessionTracker: media reached ~finished locally.
    /// userInfo: mediaID, mediaTitle
    public static let punkRallyStatsMediaFinished = Notification.Name("punkRallyStatsMediaFinished")
    /// Settings / Stats footer: request an immediate Stats sync retry.
    public static let punkRallyRetryStatsSync = Notification.Name("punkRallyRetryStatsSync")
    /// StatsSyncCoordinator published UI (Settings row + footer).
    /// userInfo: isSyncing (Bool), lastSuccessfulSyncAt (Date?), footerLabel (String)
    public static let punkRallyStatsSyncUIDidChange = Notification.Name(
        "punkRallyStatsSyncUIDidChange"
    )
    /// Stats sync landed Offline after Syncing… — host shows a short toast.
    public static let punkRallyStatsSyncFailed = Notification.Name("punkRallyStatsSyncFailed")
    /// Settings: request an immediate YouTube playhead sync retry.
    public static let punkRallyRetryYouTubePlayheadSync = Notification.Name(
        "punkRallyRetryYouTubePlayheadSync"
    )
    /// YouTubePlayheadSyncCoordinator published UI (Settings row).
    /// userInfo: isSyncing (Bool), lastSuccessfulSyncAt (Date?), footerLabel (String)
    public static let punkRallyYouTubePlayheadSyncUIDidChange = Notification.Name(
        "punkRallyYouTubePlayheadSyncUIDidChange"
    )
    /// YouTube playhead sync landed Offline after Settings retry — host toast.
    public static let punkRallyYouTubePlayheadSyncFailed = Notification.Name(
        "punkRallyYouTubePlayheadSyncFailed"
    )
    /// Settings: request an immediate podcast sync retry.
    public static let punkRallyRetryPodcastSync = Notification.Name(
        "punkRallyRetryPodcastSync"
    )
    /// PodcastSyncCoordinator published UI (Settings row).
    /// userInfo: isSyncing (Bool), lastSuccessfulSyncAt (Date?), footerLabel (String)
    public static let punkRallyPodcastSyncUIDidChange = Notification.Name(
        "punkRallyPodcastSyncUIDidChange"
    )
    /// Podcast sync landed Offline after Settings retry — host toast.
    public static let punkRallyPodcastSyncFailed = Notification.Name(
        "punkRallyPodcastSyncFailed"
    )
    /// Merged remote subscriptions applied — PodcastsViewModel should reload feeds.
    public static let punkRallyPodcastSubscriptionsDidChange = Notification.Name(
        "punkRallyPodcastSubscriptionsDidChange"
    )
    /// Clean-path ad strip failed / timed out — host shows a short toast.
    public static let punkRallyAdStripFailed = Notification.Name("punkRallyAdStripFailed")
    /// YouTube in-app resolve failed / timed out — host toast; caller may hand off to Safari.
    public static let punkRallyYouTubeResolveFailed = Notification.Name(
        "punkRallyYouTubeResolveFailed"
    )
    /// SponsorBlock auto-skip fired once this session — host toast “Skipped …”.
    /// userInfo: category (String), label (String)
    public static let punkRallySponsorBlockSkipped = Notification.Name(
        "punkRallySponsorBlockSkipped"
    )
    /// Match on YouTube search failed / timed out — host toast (no hang).
    public static let punkRallyYouTubeSearchFailed = Notification.Name(
        "punkRallyYouTubeSearchFailed"
    )
    /// Match on YouTube returned zero hits — host toast “No matches”.
    public static let punkRallyYouTubeNoMatches = Notification.Name(
        "punkRallyYouTubeNoMatches"
    )
    /// Podcast / YouTube playhead just persisted — host updates Continue progress.
    /// userInfo: episodeID (String), progress (Double 0...1)
    public static let punkRallyPodcastProgressDidPersist = Notification.Name(
        "punkRallyPodcastProgressDidPersist"
    )
    /// Pause / periodic / interrupt — host should call persistPodcastProgress.
    public static let punkRallyPodcastShouldPersistProgress = Notification.Name(
        "punkRallyPodcastShouldPersistProgress"
    )
    /// Shared player opened a podcast/YouTube session — host records Home Continue.
    /// userInfo mirrors punkRallyPlayPodcastEpisode (no second play).
    public static let punkRallyPodcastSessionDidStart = Notification.Name(
        "punkRallyPodcastSessionDidStart"
    )
    /// Continue widget / `punkrally://continue` — open Home Continue / Now Playing.
    public static let punkRallyOpenContinue = Notification.Name("punkRallyOpenContinue")
    /// Continue widget Browse Queue / `punkrally://home` — select Home without starting Continue.
    public static let punkRallyShowHome = Notification.Name("punkRallyShowHome")
    /// Host selected Home after OpenContinue — HomeTabView opens the Continue item.
    public static let punkRallyPerformContinue = Notification.Name("punkRallyPerformContinue")
    /// Physical books or reading sessions changed locally or via remote sync.
    public static let punkRallyPhysicalBooksDidChange = Notification.Name(
        "punkRallyPhysicalBooksDidChange"
    )
    /// Settings / Stats: request an immediate physical book sync retry.
    public static let punkRallyRetryPhysicalSync = Notification.Name("punkRallyRetryPhysicalSync")
    /// PhysicalBookSyncCoordinator published UI state.
    public static let punkRallyPhysicalSyncUIDidChange = Notification.Name(
        "punkRallyPhysicalSyncUIDidChange"
    )
    /// Physical book sync failed after an explicit user retry — host toast.
    public static let punkRallyPhysicalSyncFailed = Notification.Name("punkRallyPhysicalSyncFailed")
    /// Switch Library tab to the Print segment (or show Print shelf).
    public static let punkRallyShowPrintBooks = Notification.Name("punkRallyShowPrintBooks")
    /// Open the physical reading timer / log sheet (optional userInfo["bookID"] as UUID).
    public static let punkRallyOpenPhysicalLog = Notification.Name("punkRallyOpenPhysicalLog")
}

/// Posts SessionTracker lifecycle events from AppleKit players into the app target.
public enum PunkRallyStatsEvents {
    public static func sessionStart(
        kind: String,
        mediaID: String,
        mediaTitle: String,
        medium: String? = nil
    ) {
        var info: [String: Any] = [
            "kind": kind,
            "mediaID": mediaID,
            "mediaTitle": mediaTitle,
        ]
        if let medium {
            info["medium"] = medium
        }
        NotificationCenter.default.post(
            name: .punkRallyStatsSessionStart,
            object: nil,
            userInfo: info
        )
    }

    public static func sessionEnd(mediaID: String? = nil, progress: Double? = nil) {
        var info: [String: Any] = [:]
        if let mediaID {
            info["mediaID"] = mediaID
        }
        if let progress {
            info["progress"] = progress
        }
        NotificationCenter.default.post(
            name: .punkRallyStatsSessionEnd,
            object: nil,
            userInfo: info.isEmpty ? nil : info
        )
    }

    public static func mediaFinished(mediaID: String, mediaTitle: String) {
        NotificationCenter.default.post(
            name: .punkRallyStatsMediaFinished,
            object: nil,
            userInfo: [
                "mediaID": mediaID,
                "mediaTitle": mediaTitle,
            ]
        )
    }
}

/// Hosts the single full-screen player/reader card for the ink+amp five-tab
/// shell. The default Silveran library view attaches the card itself
/// (iOSLibraryView.fullScreenCover); the punk shell replaces that root, so it
/// must present the card, replay the player view switch, and report failures
/// that would otherwise swallow the tap.
@MainActor
public enum PunkRallyPlayerHost {
    /// Opens a downloaded title in the player/reader. Posts a failure
    /// notification ("Can't open yet · try again") ONLY when the title IS
    /// downloaded but playback can't start (no local media resolved / path not
    /// on disk). Callers must check `preferredDownloadedCategory(for:) == nil`
    /// first and route those taps to the book detail (download UI) instead —
    /// an undownloaded tap is not a failure.
    public static func open(
        _ item: BookMetadata,
        mediaViewModel: MediaViewModel?
    ) async {
        guard let mediaViewModel else {
            postOpenFailure()
            return
        }
        guard let category = mediaViewModel.preferredDownloadedCategory(for: item) else {
            postOpenFailure()
            return
        }
        guard
            await BookServiceActor.shared.resolveLocalMedia(
                for: item.id,
                category: category
            ) != nil
        else {
            postOpenFailure()
            return
        }
        let bookData = mediaViewModel.makePlayerBookData(for: item, category: category)
        PlayerPresenter.shared.present(bookData)
    }

    /// Opens a specific medium category (ebook / audiobook / readaloud), used by
    /// the Home long-press medium picker. Resolves local media for that category
    /// and presents the same player/reader host as `open` — no new player stack.
    public static func open(
        _ item: BookMetadata,
        mediaViewModel: MediaViewModel?,
        category: LocalMediaCategory
    ) async {
        guard let mediaViewModel else {
            postOpenFailure()
            return
        }
        guard
            await BookServiceActor.shared.resolveLocalMedia(
                for: item.id,
                category: category
            ) != nil
        else {
            postOpenFailure()
            return
        }
        let bookData = mediaViewModel.makePlayerBookData(for: item, category: category)
        PlayerPresenter.shared.present(bookData)
    }

    /// Whether the card should open the player (title already has local media)
    /// vs navigate to the book detail (nothing downloaded yet → download UI).
    public static func shouldOpenPlayer(
        for item: BookMetadata,
        mediaViewModel: MediaViewModel?
    ) -> Bool {
        guard let mediaViewModel else { return false }
        return mediaViewModel.preferredDownloadedCategory(for: item) != nil
    }

    private static func postOpenFailure() {
        NotificationCenter.default.post(name: .punkRallyOpenPlayerFailed, object: nil)
    }

    /// Replays Silveran's playerView(for:) switch: audiobook vs ebook/readaloud.
    /// If the resolved local media path is missing, calls `onFailure` so the
    /// shell can toast "Can't open yet · try again".
    @ViewBuilder
    public static func playerView(
        for bookData: PlayerBookData,
        onFailure: @escaping () -> Void
    ) -> some View {
        if !Self.isOpenable(bookData) {
            // Path missing / not on disk: surface the failure toast and dismiss
            // instead of leaving the user trapped on an empty fullScreenCover.
            Color.clear
                .onAppear {
                    onFailure()
                    PlayerPresenter.shared.dismissCard()
                }
        } else {
            switch bookData.category {
                case .audio:
                    AudiobookPlayerView(
                        bookData: bookData,
                        onClose: { PlayerPresenter.shared.dismissCard() }
                    )
                    .navigationBarTitleDisplayMode(.inline)
                case .ebook, .synced:
                    EbookPlayerView(
                        bookData: bookData,
                        onClose: { PlayerPresenter.shared.dismissCard() }
                    )
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    private static func isOpenable(_ bookData: PlayerBookData) -> Bool {
        if bookData.resolvedAudiobookID != nil {
            return true
        }
        guard let path = bookData.localMediaPath else { return false }
        let exists = FileManager.default.fileExists(atPath: path.path)
        if !exists {
            debugLog(
                "[PunkRallyPlayerHost] local media missing at \(path.path) for \(bookData.metadata.id)"
            )
        }
        return exists
    }
}

/// Internal environment switch: when true, tapping a downloaded card in the
/// hosting grid opens the player/reader directly (via PunkRallyPlayerHost.open)
/// instead of navigating to the detail screen. The punk Library/Shelf surfaces
/// set this so taps on downloaded ebook/audiobook/readaloud titles go straight
/// to playback.
private struct MediaGridTapOpensPlayerKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var mediaGridTapOpensPlayer: Bool {
        get { self[MediaGridTapOpensPlayerKey.self] }
        set { self[MediaGridTapOpensPlayerKey.self] = newValue }
    }
}

/// Mini-player bar that sits above the tab bar via per-tab `safeAreaInset`
/// (never overlay the UITabBar — TabView-level inset covers the bar on iOS).
public struct PunkRallyMiniPlayerBar: View {
    private let topClearance: CGFloat

    public init(topClearance: CGFloat = 0) {
        self.topClearance = topClearance
    }

    public var body: some View {
        GlobalMiniPlayerBar(topClearance: topClearance)
            .accessibilityLabel("Mini player")
    }
}

/// Own the reservation on the scrolling surface, not on its navigation host.
/// Measuring the displayed bar (including its clearance) avoids a second height
/// constant and makes late session/cover transitions invalidate the scroll root.
private struct PunkRallyMiniPlayerScrollInset: ViewModifier {
    let topClearance: CGFloat
    @State private var playerHeight: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .safeAreaPadding(.bottom, playerHeight)
            .overlay(alignment: .bottom) {
                // A concrete, intrinsically sized container also reports zero
                // when GlobalMiniPlayerBar's conditional content disappears.
                VStack(spacing: 0) {
                    PunkRallyMiniPlayerBar(topClearance: topClearance)
                }
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    playerHeight = max(0, height)
                }
            }
    }
}

extension View {
    /// Apply ONCE to ScrollView/List inside NavigationStack (or its destination).
    /// The overlay and its measured scroll clearance share one owner; do not
    /// combine with punkRallyMiniPlayerInset on a surrounding container.
    public func punkRallyMiniPlayerScrollInset(topClearance: CGFloat = 0) -> some View {
        modifier(PunkRallyMiniPlayerScrollInset(topClearance: topClearance))
    }

    /// Pads content and places GlobalMiniPlayerBar above the tab bar (or sheet
    /// bottom). Use on every tab root **and** every sheet that can sit over
    /// playback (Find, show, Import, Settings, …) so close/stop stay reachable.
    /// Collapses to zero height when nothing is playing. `topClearance` adds
    /// space between content and the bar only while the bar is visible.
    public func punkRallyMiniPlayerInset(topClearance: CGFloat = 0) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            PunkRallyMiniPlayerBar(topClearance: topClearance)
        }
    }
}

/// Sheet presentation modifier for ink+amp surfaces (Library, Shelf, Home)
/// wiring SettingsView and OfflineStatusSheet with full retry / downloads / settings routing.
public struct PunkRallySheetsModifier: ViewModifier {
    @Binding var showSettings: Bool
    var showOfflineSheet: Binding<Bool>?
    @Environment(MediaViewModel.self) private var mediaViewModel: MediaViewModel?
    @State private var pendingSettingsFromOffline = false

    public init(showSettings: Binding<Bool>, showOfflineSheet: Binding<Bool>? = nil) {
        self._showSettings = showSettings
        self.showOfflineSheet = showOfflineSheet
    }

    private var connectionErrorType: OfflineStatusSheet.ErrorType {
        guard let mediaViewModel else { return .networkOffline }
        if case .error(let message) = mediaViewModel.connectionStatus {
            return .authError(message)
        }
        for info in mediaViewModel.sourceConnectionInfos {
            if case .error(let message) = info.status {
                return .authError(message)
            }
        }
        return .networkOffline
    }

    private var hasConnectionError: Bool {
        mediaViewModel?.hasServerConnectionIssue ?? false
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        let base = content
            .sheet(isPresented: $showSettings) {
                NavigationStack {
                    SettingsView()
                        .navigationTitle("Settings")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") {
                                    showSettings = false
                                }
                            }
                        }
                }
                .punkRallyMiniPlayerInset()
                .inkAmpAppThemed()
            }

        if let showOfflineSheet {
            base.sheet(isPresented: showOfflineSheet, onDismiss: {
                if pendingSettingsFromOffline {
                    pendingSettingsFromOffline = false
                    showSettings = true
                }
            }) {
                OfflineStatusSheet(
                    errorType: connectionErrorType,
                    sources: mediaViewModel?.sourceConnectionInfos ?? [],
                    onRetry: {
                        let _ = await BookServiceActor.shared.fetchLibraryInformation()
                        if !hasConnectionError {
                            await MainActor.run {
                                showOfflineSheet.wrappedValue = false
                            }
                            return true
                        }
                        return false
                    },
                    onGoToDownloads: {
                        showOfflineSheet.wrappedValue = false
                        NotificationCenter.default.post(name: .punkRallyShowShelf, object: nil)
                    },
                    onGoToSettings: {
                        pendingSettingsFromOffline = true
                        showOfflineSheet.wrappedValue = false
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 350_000_000)
                            if pendingSettingsFromOffline {
                                pendingSettingsFromOffline = false
                                showSettings = true
                            }
                        }
                    },
                )
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
        } else {
            base
        }
    }
}

public extension View {
    func punkRallySheets(
        showSettings: Binding<Bool>,
        showOfflineSheet: Binding<Bool>? = nil
    ) -> some View {
        modifier(
            PunkRallySheetsModifier(
                showSettings: showSettings,
                showOfflineSheet: showOfflineSheet
            )
        )
    }
}

/// Downloads-only shelf surface ("Shelf" tab): searchable grid of downloaded titles.
/// Wrapper around Silveran's internal `DownloadedContentView`, plus an optional
/// podcast-downloads strip and prune footer (RSS only — never Storyteller media).
public struct PunkRallyShelfView: View {
    @Environment(\.colorScheme) private var colorScheme
    private var theme: InkAmpAppTheme { .resolve(for: colorScheme) }

    private enum ShelfSegment: String, CaseIterable, Identifiable {
        case books = "Books"
        case podcasts = "Podcasts"
        var id: String { rawValue }
    }

    @State private var segment: ShelfSegment = .books
    @State private var searchText = ""
    @State private var showSettings = false
    @State private var showOfflineSheet = false
    @State private var navigationPath = NavigationPath()
    @State private var downloadStore = PodcastDownloadStore.shared

    public init() {}

    public var body: some View {
        NavigationStack(path: $navigationPath) {
            VStack(spacing: 0) {
                Picker("Shelf section", selection: $segment) {
                    ForEach(ShelfSegment.allCases) { value in
                        Text(value.rawValue).tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, InkAmpMetrics.screenInset)
                .padding(.top, 8)
                .padding(.bottom, 4)
                .tint(theme.accent)

                Group {
                    switch segment {
                    case .books:
                        DownloadedContentView(searchText: searchText, navigationTitle: "Shelf")
                            .environment(\.mediaGridTapOpensPlayer, true)
                    case .podcasts:
                        PodcastShelfDownloadsList(
                            store: downloadStore,
                            searchText: searchText,
                            onOpenSettings: { showSettings = true }
                        )
                        .navigationTitle("Shelf")
                        .navigationBarTitleDisplayMode(.inline)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(theme.background)
            .iOSLibraryToolbar(
                showSettings: $showSettings,
                showOfflineSheet: $showOfflineSheet,
                includeDownloadsAndSettingsShortcuts: false
            )
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: segment == .books ? "Search downloaded books" : "Search downloaded podcasts"
            )
            .onChange(of: segment) { _, _ in
                navigationPath = NavigationPath()
            }
            .libraryNavigationDestinations(
                showSettings: $showSettings,
                showOfflineSheet: $showOfflineSheet
            )
        }
        .environment(\.mediaNavigationPath, $navigationPath)
        .modifier(PunkRallyMetadataEditingModifier())
        .punkRallySheets(
            showSettings: $showSettings,
            showOfflineSheet: $showOfflineSheet
        )
    }
}

/// Full-height list of offline RSS episodes on Shelf (separate from book downloads).
private struct PodcastShelfDownloadsList: View {
    let store: PodcastDownloadStore
    let searchText: String
    let onOpenSettings: () -> Void

    private var downloads: [PodcastDownloadRecord] {
        let all = store.allDownloads()
        guard !searchText.isEmpty else { return all }
        let q = searchText.lowercased()
        return all.filter {
            $0.title.lowercased().contains(q)
                || ($0.showTitle?.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        if downloads.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Text(searchText.isEmpty ? "No downloaded episodes" : "No matching episodes")
                    .font(.headline)
                Text(
                    searchText.isEmpty
                        ? "Download episodes from the Podcasts tab to listen offline."
                        : "Try a different search term."
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                if store.settings.lastPruneCount > 0 {
                    pruneBanner
                        .padding(.top, 12)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                Section {
                    ForEach(downloads) { record in
                        PodcastShelfDownloadRow(record: record, store: store)
                    }
                }
                if store.settings.lastPruneCount > 0 {
                    Section {
                        pruneBanner
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private var pruneBanner: some View {
        Button(action: onOpenSettings) {
            HStack {
                Text(
                    "Pruned \(store.settings.lastPruneCount) episode\(store.settings.lastPruneCount == 1 ? "" : "s") · Settings"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "Pruned \(store.settings.lastPruneCount) episodes. Open Settings."
        )
    }
}

private struct PodcastShelfDownloadRow: View {
    let record: PodcastDownloadRecord
    let store: PodcastDownloadStore

    var body: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let url = record.coverURL {
                        AsyncImage(url: url) { phase in
                            switch phase {
                                case .success(let image):
                                    image.resizable().scaledToFill()
                                default:
                                    podcastPlaceholder
                            }
                        }
                    } else {
                        podcastPlaceholder
                    }
                }
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.blue)
                    .background(Circle().fill(Color(uiColor: .systemBackground)).padding(1))
                    .padding(3)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(record.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                if let showTitle = record.showTitle, !showTitle.isEmpty {
                    Text(showTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text("POD")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    Text(record.adStripState.chipLabel)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(adStripChipColor(record.adStripState))
                    if let label = PlaybackFinishabilityCopy.label(
                        progress: record.progress,
                        durationSeconds: record.durationSeconds
                    ) {
                        Text(label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            if record.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            play(record)
        }
        .contextMenu {
            Button {
                Task {
                    guard let item = shelfQueueItem(from: record) else { return }
                    let start = await PodcastPlaybackQueueStore.shared.enqueuePlayNext(item)
                    if start { play(record) }
                }
            } label: {
                Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Button {
                Task {
                    guard let item = shelfQueueItem(from: record) else { return }
                    let start = await PodcastPlaybackQueueStore.shared.enqueuePlayLast(item)
                    if start { play(record) }
                }
            } label: {
                Label("Play Last", systemImage: "text.line.last.and.arrowtriangle.forward")
            }
            Button {
                store.setPinned(record.episodeID, pinned: !record.isPinned)
            } label: {
                Label(
                    record.isPinned ? "Remove Keep" : "Keep",
                    systemImage: record.isPinned ? "pin.slash" : "pin"
                )
            }
            Button(role: .destructive) {
                store.deleteDownload(episodeID: record.episodeID)
            } label: {
                Label("Remove Download", systemImage: "trash")
            }
        }
    }

    private var podcastPlaceholder: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.secondary.opacity(0.12))
            .overlay(
                Image(systemName: "mic.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            )
    }

    private func shelfQueueItem(from record: PodcastDownloadRecord) -> PodcastPlaybackQueueItem? {
        guard let audio = store.localAudioURL(for: record.episodeID) ?? record.remoteAudioURL else {
            return nil
        }
        return PodcastPlaybackQueueItem(
            episodeID: record.episodeID,
            title: record.title,
            showTitle: record.showTitle,
            audioURL: audio,
            durationSeconds: record.durationSeconds,
            coverURL: record.coverURL,
            feedURL: record.feedURL,
            mediaKindRaw: "audio"
        )
    }

    private func adStripChipColor(_ state: PodcastAdStripState) -> Color {
        switch state {
            case .original: return .secondary
            case .cleaning: return .blue
            case .clean: return .green
            case .failed: return .orange
        }
    }

    private func play(_ record: PodcastDownloadRecord) {
        guard let local = store.localAudioURL(for: record.episodeID)
            ?? record.remoteAudioURL
        else { return }
        var userInfo: [String: Any] = [
            "episodeID": record.episodeID,
            "title": record.title,
            "audioURL": local,
        ]
        userInfo["showTitle"] = record.showTitle
        if let duration = record.durationSeconds {
            userInfo["durationSeconds"] = duration
        }
        if let coverURL = record.coverURL {
            userInfo["coverURL"] = coverURL
        }
        NotificationCenter.default.post(
            name: .punkRallyPlayPodcastEpisode,
            object: nil,
            userInfo: userInfo
        )
    }
}

/// Full catalogue browser ("Library" tab) without Silveran's inner tab bar:
/// searchable cover grid with book-detail navigation destinations wired.
/// Wrapper around Silveran's internal `BooksContentView`, plus optional Print
/// shelf and habit-based Ideas.
public struct PunkRallyLibraryView: View {
    @Environment(\.colorScheme) private var colorScheme
    private var theme: InkAmpAppTheme { .resolve(for: colorScheme) }

    private enum LibrarySegment: String, CaseIterable, Identifiable {
        case library = "Library"
        case print = "Print"
        case ideas = "Ideas"
        var id: String { rawValue }
    }

    private let printTabContent: ((String) -> AnyView)?

    @State private var segment: LibrarySegment = .library
    @State private var searchText = ""
    @State private var printSearchText = ""
    @State private var ideasSearchText = ""
    @State private var showSettings = false
    @State private var showOfflineSheet = false
    @State private var navigationPath = NavigationPath()

    public init(printTabContent: ((String) -> AnyView)? = nil) {
        self.printTabContent = printTabContent
    }

    private var visibleSegments: [LibrarySegment] {
        printTabContent != nil ? [.library, .print, .ideas] : [.library, .ideas]
    }

    private var searchBinding: Binding<String> {
        Binding(
            get: {
                switch segment {
                case .library: return searchText
                case .print: return printSearchText
                case .ideas: return ideasSearchText
                }
            },
            set: { newValue in
                switch segment {
                case .library:
                    searchText = newValue
                case .print:
                    printSearchText = newValue
                case .ideas:
                    ideasSearchText = newValue
                }
            }
        )
    }

    private var searchPrompt: String {
        switch segment {
        case .library: return "Search"
        case .print: return "Search print books"
        case .ideas: return "Search Open Library"
        }
    }

    public var body: some View {
        NavigationStack(path: $navigationPath) {
            VStack(spacing: 0) {
                Picker("Library section", selection: $segment) {
                    ForEach(visibleSegments) { value in
                        Text(value.rawValue).tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, InkAmpMetrics.screenInset)
                .padding(.top, 8)
                .padding(.bottom, 4)
                .tint(theme.accent)

                Group {
                    switch segment {
                    case .library:
                        BooksContentView(searchText: searchText, navigationTitle: "Library")
                            .environment(\.mediaGridTapOpensPlayer, true)
                    case .print:
                        if let printTabContent {
                            printTabContent(printSearchText)
                                .navigationTitle("Library")
                                .navigationBarTitleDisplayMode(.inline)
                        } else {
                            BooksContentView(searchText: searchText, navigationTitle: "Library")
                                .environment(\.mediaGridTapOpensPlayer, true)
                        }
                    case .ideas:
                        IdeasRootView(searchText: ideasSearchText)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(theme.background)
            .iOSLibraryToolbar(
                showSettings: $showSettings,
                showOfflineSheet: $showOfflineSheet,
                includeDownloadsAndSettingsShortcuts: false
            )
            .searchable(
                text: searchBinding,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: searchPrompt
            )
            .onChange(of: segment) { _, _ in
                navigationPath = NavigationPath()
            }
            .onReceive(NotificationCenter.default.publisher(for: .punkRallyShowPrintBooks)) { _ in
                guard printTabContent != nil else { return }
                navigationPath = NavigationPath()
                segment = .print
            }
            .libraryNavigationDestinations(
                showSettings: $showSettings,
                showOfflineSheet: $showOfflineSheet
            )
        }
        .environment(\.mediaNavigationPath, $navigationPath)
        .modifier(PunkRallyMetadataEditingModifier())
        .punkRallySheets(
            showSettings: $showSettings,
            showOfflineSheet: $showOfflineSheet
        )
    }
}

private struct SearchAndLinkTarget: Identifiable {
    let id: BookID
}

private struct PunkRallyMetadataEditingModifier: ViewModifier {
    @Environment(MediaViewModel.self) private var mediaViewModel
    @State private var searchAndLinkTarget: SearchAndLinkTarget?
    @State private var metadataEditorData: MetadataEditorData?
    @State private var metadataEditorHasUnsavedChanges = false
    @State private var showMetadataEditorCloseWarning = false
    @State private var showMetadataPermissionError = false
    @State private var metadataPermissionErrorMessage = ""

    func body(content: Content) -> some View {
        content
            .environment(\.searchAndLinkBookAction) { bookID in
                handleSearchAndLink(bookID: bookID)
            }
            .environment(\.editMetadataAction) { bookIds in
                handleEditMetadata(bookIds: bookIds)
            }
            .sheet(item: $searchAndLinkTarget) { target in
                BookSearchAndLinkSheet(bookID: target.id)
                    .environment(mediaViewModel)
            }
            .fullScreenCover(
                item: $metadataEditorData,
                onDismiss: {
                    metadataEditorData = nil
                    metadataEditorHasUnsavedChanges = false
                }
            ) { data in
                VStack(spacing: 0) {
                    HStack {
                        Text("Edit Metadata")
                            .font(.headline)
                        Spacer()
                        Button("Done") {
                            closeMetadataEditor()
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    .background(.bar)

                    Divider()

                    MetadataEditorView(
                        initialBookIds: data.bookIds,
                        hasUnsavedChanges: $metadataEditorHasUnsavedChanges
                    )
                    .environment(mediaViewModel)
                }
                .interactiveDismissDisabled(metadataEditorHasUnsavedChanges)
                .alert(
                    "Discard unsaved metadata changes?",
                    isPresented: $showMetadataEditorCloseWarning
                ) {
                    Button("Discard Changes", role: .destructive) {
                        metadataEditorHasUnsavedChanges = false
                        metadataEditorData = nil
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Closing the metadata editor will lose any unsaved changes.")
                }
            }
            .alert("Edit Metadata", isPresented: $showMetadataPermissionError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(metadataPermissionErrorMessage)
            }
    }

    private func closeMetadataEditor() {
        if metadataEditorHasUnsavedChanges {
            showMetadataEditorCloseWarning = true
        } else {
            metadataEditorData = nil
        }
    }

    private func handleSearchAndLink(bookID: BookID) {
        if mediaViewModel.isLocalStandaloneBook(bookID) {
            metadataPermissionErrorMessage =
                "Linking metadata for local books is not supported yet."
            showMetadataPermissionError = true
            return
        }
        Task {
            let sourceIDs = mediaViewModel.sourceIDs(for: [bookID])
            let result = await checkMetadataEditPermission(sourceIDs: sourceIDs)
            await MainActor.run {
                switch result {
                    case .allowed:
                        searchAndLinkTarget = SearchAndLinkTarget(id: bookID)
                    case .denied:
                        metadataPermissionErrorMessage =
                            "Your account does not have permission to edit metadata on this server."
                        showMetadataPermissionError = true
                    case .error(let message):
                        metadataPermissionErrorMessage =
                            "Could not verify server permissions: \(message)"
                        showMetadataPermissionError = true
                }
            }
        }
    }

    private func handleEditMetadata(bookIds: [BookID]) {
        if bookIds.contains(where: { mediaViewModel.isLocalStandaloneBook($0) }) {
            metadataPermissionErrorMessage =
                "Editing metadata for local books is not supported yet."
            showMetadataPermissionError = true
            return
        }
        Task {
            let sourceIDs = mediaViewModel.sourceIDs(for: bookIds)
            let result = await checkMetadataEditPermission(sourceIDs: sourceIDs)
            await MainActor.run {
                switch result {
                    case .allowed:
                        Task {
                            await Task.yield()
                            metadataEditorData = MetadataEditorData(bookIds: bookIds)
                        }
                    case .denied:
                        metadataPermissionErrorMessage =
                            "Your account does not have permission to edit metadata on this server."
                        showMetadataPermissionError = true
                    case .error(let message):
                        metadataPermissionErrorMessage =
                            "Could not verify server permissions: \(message)"
                        showMetadataPermissionError = true
                }
            }
        }
    }

    private func checkMetadataEditPermission(sourceIDs: [BookSourceID]) async
        -> StorytellerActor.PermissionCheckResult
    {
        for sourceID in sourceIDs {
            let result = await BookServiceActor.shared.checkBookUpdatePermission(
                sourceID: sourceID
            )
            switch result {
                case .allowed: continue
                case .denied, .error: return result
            }
        }
        return .allowed
    }
}

/// Public modal sheet displaying Storyteller book details (`iOSBookDetailView`)
/// with Search & Link and Edit Metadata actions wired up.
public struct PunkRallyBookDetailSheet: View {
    public let book: BookMetadata
    public let mediaKind: MediaKind

    @Environment(\.dismiss) private var dismiss
    @State private var navigationPath = NavigationPath()
    @State private var showSettings = false
    @State private var showOfflineSheet = false

    public init(book: BookMetadata, mediaKind: MediaKind = .ebook) {
        self.book = book
        self.mediaKind = mediaKind
    }

    public var body: some View {
        NavigationStack(path: $navigationPath) {
            iOSBookDetailView(item: book, mediaKind: mediaKind)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Done") { dismiss() }
                    }
                }
                .libraryNavigationDestinations(
                    showSettings: $showSettings,
                    showOfflineSheet: $showOfflineSheet
                )
        }
        .environment(\.mediaNavigationPath, $navigationPath)
        .modifier(PunkRallyMetadataEditingModifier())
        .punkRallySheets(
            showSettings: $showSettings,
            showOfflineSheet: $showOfflineSheet
        )
        .punkRallyMiniPlayerInset()
    }
}

/// Public modal sheet for Search & Link on a Storyteller library book.
public struct PunkRallyBookSearchAndLinkSheet: View {
    public let bookID: BookID

    @Environment(MediaViewModel.self) private var mediaViewModel

    public init(bookID: BookID) {
        self.bookID = bookID
    }

    public var body: some View {
        BookSearchAndLinkSheet(bookID: bookID)
            .environment(mediaViewModel)
    }
}

/// Helper actions for opening current or restored book in the ink+amp shell.
public enum PunkRallyContinueAction {
    @MainActor
    public static func openLastOrCurrentBook(mediaViewModel: MediaViewModel? = nil) async {
        if let data = await LastOpenBookStore.loadPlayerBookData() {
            PlayerPresenter.shared.present(data)
            return
        }
        if let vm = mediaViewModel, let firstBook = vm.library.bookMetaData.first {
            vm.pendingOpenBookID = firstBook.id
        }
    }
}
#endif