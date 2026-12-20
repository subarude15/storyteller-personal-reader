#if os(iOS) || os(macOS)
import SwiftUI
import WebKit

#if os(macOS)
import AppKit
#else
import UIKit
#endif

#if canImport(Translation)
import Translation
#endif

extension View {
    @ViewBuilder
    func systemTranslationPresentation(isPresented: Binding<Bool>, text: String) -> some View {
        #if canImport(Translation)
        if #available(iOS 17.4, macOS 14.4, *) {
            self.translationPresentation(isPresented: isPresented, text: text)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(iOS)
extension Notification.Name {
    static let appWillResignActive = Notification.Name("appWillResignActive")
    public static let silveranRevealReaderControls = Notification.Name(
        "silveranRevealReaderControls"
    )
}
#endif

private struct PendingSelectionWrapper: Identifiable {
    let selection: TextSelectionMessage
    var id: String { selection.cfi }
}

public struct EbookPlayerView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    @State private var baseContentWidth: CGFloat?
    @State private var isAnimatingRightSidebar = false
    @State private var isAnimatingLeftSidebar = false
    #else
    @Environment(\.dismiss) private var dismiss
    @Environment(MediaViewModel.self) private var mediaViewModel: MediaViewModel?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage(ReaderSpreadPolicy.settingKey) private var twoPagesInLandscape = true
    @AppStorage(ReaderControlsHint.storageKey) private var controlsHintAcknowledgedVersion = 0
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Reader container after the iPad audio sidebar (not the screen).
    @State private var readerSize: CGSize = .zero
    #endif
    @State private var viewModel: EbookPlayerViewModel
    @State private var isComicScrubberVisible = false
    private let onClose: (() -> Void)?

    public init(bookData: PlayerBookData?, onClose: (() -> Void)? = nil) {
        self.viewModel = EbookPlayerViewModel(bookData: bookData)
        self.onClose = onClose
    }

    public var body: some View {
        Group {
            #if os(macOS)
            mainLayout
            #else
            readerLayout
            #endif
        }
        .background(readerBackgroundColor)
        .systemTranslationPresentation(
            isPresented: $viewModel.showTranslation,
            text: viewModel.translationText,
        )
        #if os(iOS)
        .formatSwitchDiscrepancyDialog()
        .statusBarHidden(!viewModel.isTopBarVisible)
        .persistentSystemOverlays(viewModel.isTopBarVisible ? .automatic : .hidden)
        .onChange(of: viewModel.settingsVM.isLoaded) { _, _ in
            viewModel.applyControlsMode()
        }
        .onChange(of: viewModel.effectiveControlsMode, initial: true) { _, _ in
            viewModel.applyControlsMode()
        }
        .onChange(of: viewModel.isChromeModalPresented, initial: true) { _, presented in
            viewModel.sendChrome(.setBlocker(.modal, presented))
        }
        .onChange(of: voiceOverEnabled, initial: true) { _, running in
            viewModel.sendChrome(.setVoiceOver(running))
        }
        .navigationBarHidden(true)
        .toolbar(.hidden, for: .tabBar)
        .onReceive(NotificationCenter.default.publisher(for: .silveranRevealReaderControls)) { _ in
            viewModel.revealOverlay()
        }
        .onReceive(NotificationCenter.default.publisher(for: .appWillResignActive)) { _ in
            var backgroundTask: UIBackgroundTaskIdentifier = .invalid

            backgroundTask = UIApplication.shared.beginBackgroundTask {
                debugLog("[EbookPlayerView] Background task expiring - cleaning up")
                if backgroundTask != .invalid {
                    UIApplication.shared.endBackgroundTask(backgroundTask)
                    backgroundTask = .invalid
                }
            }

            Task {
                if let metadata = viewModel.bookData?.metadata {
                    ContinueWidgetPublisher.publishEbookProgress(
                        book: metadata,
                        progress: viewModel.progressManager?.bookFraction,
                        isReadaloud: viewModel.hasAudioNarration,
                    )
                }
                await viewModel.handleAppBackgrounding()

                if backgroundTask != .invalid {
                    UIApplication.shared.endBackgroundTask(backgroundTask)
                    backgroundTask = .invalid
                }
            }
        }
        #else
        .onKeyPress(.leftArrow) {
            viewModel.progressManager?.handleUserNavLeft()
            return .handled
        }
        .onKeyPress(.rightArrow) {
            viewModel.progressManager?.handleUserNavRight()
            return .handled
        }
        .onKeyPress(.upArrow) {
            viewModel.handlePrevSentence()
            return .handled
        }
        .onKeyPress(.downArrow) {
            viewModel.handleNextSentence()
            return .handled
        }
        .onKeyPress(.space) {
            Task { await viewModel.progressManager?.togglePlaying() }
            return .handled
        }
        .toolbar {
            EbookPlayerToolbar(viewModel: viewModel)
        }
        .background(
            TitleBarHoverMonitor(threshold: 60) { hovering in
                if viewModel.isTitleBarHovered != hovering {
                    viewModel.isTitleBarHovered = hovering
                }
            }
        )
        .background(
            TitleBarConfigurator(
                isTitleBarVisible: isTitleBarVisible,
                windowTitle: viewModel.bookData?.metadata.title ?? "Ebook Reader",
                onApplied: { viewModel.handleTitleBarApplied() },
            )
        )
        .navigationTitle(viewModel.bookData?.metadata.title ?? "Ebook Reader")
        #endif
        .onAppear {
            viewModel.handleOnAppear()
        }
        .onDisappear {
            #if os(iOS)
            debugLog(
                "[EbookPlayerView] onDisappear scenePhase=\(scenePhase) bookId=\(viewModel.bookData?.metadata.uuid ?? "nil")"
            )
            if let metadata = viewModel.bookData?.metadata {
                ContinueWidgetPublisher.publishEbookProgress(
                    book: metadata,
                    progress: viewModel.progressManager?.bookFraction,
                    isReadaloud: viewModel.hasAudioNarration,
                )
            }
            if scenePhase == .active {
                let keepsSession = PlayerPresenter.shared.cardDismissalKeepsSession()
                viewModel.handleOnDisappear(close: keepsSession ? .detachView : .endSession)
            } else {
                viewModel.handleOnDisappear(close: nil)
            }
            #else
            viewModel.handleOnDisappear()
            #endif
        }
        .onChange(of: colorScheme) { _, newScheme in
            viewModel.handleColorSchemeChange(newScheme)
        }
        .onChange(of: scenePhase) { _, newPhase in
            viewModel.handleScenePhaseChange(newPhase)
        }
        .onChange(of: viewModel.settingsVM.highlightColorsHash) { _, _ in
            Task { await viewModel.refreshHighlightColors() }
        }
        #if os(iOS)
        .sheet(isPresented: $viewModel.showBookmarksPanel) {
            NavigationStack {
                BookmarksPanel(
                    bookmarks: viewModel.bookmarks,
                    highlights: viewModel.coloredHighlights,
                    bookTitle: viewModel.bookData?.metadata.title,
                    bookAuthor: viewModel.bookData?.metadata.authors?.first?.name,
                    onDismiss: { viewModel.showBookmarksPanel = false },
                    onNavigate: { highlight in
                        Task {
                            await viewModel.navigateToHighlight(highlight)
                            viewModel.showBookmarksPanel = false
                        }
                    },
                    onDelete: { highlight in
                        Task { await viewModel.deleteHighlight(highlight) }
                    },
                    onAddBookmark: {
                        Task { await viewModel.addBookmarkAtCurrentPage() }
                    },
                    onEdit: { highlight in
                        viewModel.showBookmarksPanel = false
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(350))
                            viewModel.pendingEditHighlight = highlight
                        }
                    },
                    onChangeColor: { highlight, color in
                        Task {
                            await viewModel.handleHighlightSetColor(
                                id: highlight.id.uuidString,
                                colorId: color.rawValue
                            )
                        }
                    },
                    highlightColorResolver: { color in
                        guard let color else { return Color.yellow.opacity(0.4) }
                        let hex = viewModel.settingsVM.hexColor(for: color)
                        return Color(hex: hex) ?? color.color
                    },
                    initialTab: viewModel.bookmarksPanelInitialTab,
                )
                .navigationTitle("Bookmarks & Highlights")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") {
                            viewModel.showBookmarksPanel = false
                        }
                    }
                }
            }
        }
        #endif
        .sheet(
            item: Binding(
                get: { viewModel.pendingSelection.map { PendingSelectionWrapper(selection: $0) } },
                set: { _ in viewModel.cancelPendingSelection() },
            )
        ) { wrapper in
            HighlightCreationSheet(
                settingsVM: viewModel.settingsVM,
                selectedText: wrapper.selection.text,
                onSave: { color, note in
                    Task {
                        await viewModel.addHighlight(
                            from: wrapper.selection,
                            color: color,
                            note: note,
                        )
                    }
                },
                onCancel: { viewModel.cancelPendingSelection() },
            )
        }
        .sheet(
            item: Binding(
                get: { viewModel.pendingEditHighlight },
                set: { _ in viewModel.cancelPendingEdit() },
            )
        ) { highlight in
            HighlightCreationSheet(
                settingsVM: viewModel.settingsVM,
                selectedText: highlight.text,
                onSave: { color, note in
                    Task {
                        await viewModel.saveEditedHighlight(
                            highlight,
                            color: color,
                            note: note,
                        )
                    }
                },
                onCancel: { viewModel.cancelPendingEdit() },
                title: "Edit Highlight",
                initialColor: highlight.color,
                initialNote: highlight.note ?? "",
            )
        }
        .alert(
            "Server Has Newer Position",
            isPresented: $viewModel.showServerPositionDialog,
        ) {
            Button("Go to New Position") {
                viewModel.acceptServerPosition()
            }
            Button("Stay Here", role: .cancel) {
                viewModel.declineServerPosition()
            }
        } message: {
            Text(viewModel.serverPositionDescription)
        }
    }

    #if os(macOS)
    private let leftSidebarWidth: CGFloat = 260
    private let leftSidebarTotalWidth: CGFloat = 261
    // Measured title-bar inset: the full-bleed webview otherwise paginates into the
    // 32px hidden behind the title bar, clipping the top line of every page.
    private let readerTopInset: CGFloat = 32

    private var isTitleBarVisible: Bool {
        viewModel.isTitleBarHovered || viewModel.showCustomizePopover
            || viewModel.showKeybindingsPopover || viewModel.showSearchPanel
            || viewModel.showBookmarksPanel || viewModel.pendingSearchReveal
    }

    private var mainLayout: some View {
        GeometryReader { geometry in
            let rightAdjustment: CGFloat = viewModel.showAudioSidebar ? 361 : 0
            let leftAdjustment: CGFloat = viewModel.showChapterSidebar ? leftSidebarTotalWidth : 0
            let contentWidth =
                baseContentWidth ?? (geometry.size.width - rightAdjustment - leftAdjustment)

            HStack(spacing: 0) {
                if viewModel.showChapterSidebar {
                    HStack(spacing: 0) {
                        chapterSidebar
                            .frame(width: leftSidebarWidth)
                        Rectangle()
                            .fill(separatorColor)
                            .frame(width: 1)
                    }
                    .compositingGroup()
                    .transition(.offset(x: leftSidebarTotalWidth))
                    .zIndex(0)
                }

                readerContent
                    .padding(.top, readerTopInset)
                    .frame(width: contentWidth, height: geometry.size.height)
                    .zIndex(1)

                if viewModel.showAudioSidebar {
                    HStack(spacing: 0) {
                        Rectangle()
                            .fill(separatorColor)
                            .frame(width: 1)
                        audiobookSidebar(foregroundColor: readerForegroundColor)
                            .frame(width: 360)
                    }
                    .compositingGroup()
                    .transition(.offset(x: -361))
                    .zIndex(0)
                }
            }
            .onAppear {
                if baseContentWidth == nil {
                    let rightAdj: CGFloat = viewModel.showAudioSidebar ? 361 : 0
                    let leftAdj: CGFloat = viewModel.showChapterSidebar ? leftSidebarTotalWidth : 0
                    baseContentWidth = geometry.size.width - rightAdj - leftAdj
                }
            }
            .onChange(of: geometry.size.width) { _, newWidth in
                if !isAnimatingRightSidebar && !isAnimatingLeftSidebar {
                    let rightAdj: CGFloat = viewModel.showAudioSidebar ? 361 : 0
                    let leftAdj: CGFloat = viewModel.showChapterSidebar ? leftSidebarTotalWidth : 0
                    baseContentWidth = newWidth - rightAdj - leftAdj
                }
            }
            .onChange(of: viewModel.showAudioSidebar) { _, _ in
                isAnimatingRightSidebar = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    isAnimatingRightSidebar = false
                }
            }
            .onChange(of: viewModel.showChapterSidebar) { _, _ in
                isAnimatingLeftSidebar = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    isAnimatingLeftSidebar = false
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .clipped()
        .background(
            WindowFrameAdjuster(
                expandRight: viewModel.showAudioSidebar,
                expandLeft: viewModel.showChapterSidebar,
                rightAmount: 361,
                leftAmount: leftSidebarTotalWidth,
                savedWidthKey: "EbookPlayerWindowWidth",
            )
        )
    }

    private var chapterSidebar: some View {
        EbookChapterSidebar(
            chapters: viewModel.chapterList,
            selectedChapterId: viewModel.selectedChapterHref,
            backgroundColor: readerBackgroundColor,
            onChapterSelected: { chapter in
                viewModel.handleChapterSelection(chapter)
            },
        )
    }
    #endif

    private var readerLayout: some View {
        #if os(macOS)
        readerContent
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        #else
        HStack(spacing: 0) {
            readerContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.readerChromeSheetReporter) { id, presented in
                    viewModel.reportChromeSheet(id, presented: presented)
                }
                .animation(
                    reduceMotion ? nil : .easeInOut(duration: 0.24),
                    value: viewModel.chrome.state.isTopVisible
                )
                .onGeometryChange(for: CGSize.self) { $0.size } action: { readerSize = $0 }
                .onChange(of: isSpread, initial: true) { _, spread in
                    viewModel.isSpreadLayout = spread
                }

            if isPad && viewModel.showAudioSidebar {
                Rectangle()
                    .fill(separatorColor)
                    .frame(width: 1)
                audiobookSidebar(foregroundColor: readerForegroundColor)
                    .frame(width: 360)
                    .padding(.horizontal, 14)
                    .transition(.move(edge: .trailing))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
    }

    private var readerBackgroundColor: Color {
        if let bgColor = viewModel.settingsVM.backgroundColor, let color = Color(hex: bgColor) {
            return color
        }
        let defaultHex =
            colorScheme == .dark ? kDefaultBackgroundColorDark : kDefaultBackgroundColorLight
        return Color(hex: defaultHex)
            ?? {
                #if os(macOS)
                Color(nsColor: .windowBackgroundColor)
                #else
                Color(uiColor: .systemBackground)
                #endif
            }()
    }

    #if os(iOS)
    private var ebookSwitchableFormats: [(label: String, category: LocalMediaCategory)] {
        guard let book = viewModel.bookData?.metadata,
            let category = viewModel.bookData?.category,
            let mediaViewModel
        else { return [] }
        return FormatSwitchCoordinator.availableFormats(for: book, mediaViewModel: mediaViewModel)
            .filter { $0.category != category }
            .map { (FormatSwitchLabels.title(for: $0.category), $0.category) }
    }

    private func switchEbookFormat(to destination: LocalMediaCategory) async {
        guard let book = viewModel.bookData?.metadata,
            let category = viewModel.bookData?.category,
            let mediaViewModel
        else { return }
        await FormatSwitchCoordinator.switchFormat(
            from: book,
            sourceCategory: category,
            to: destination,
            mediaViewModel: mediaViewModel,
        )
    }
    #endif

    // Views drawn over readerBackgroundColor must use this instead of semantic
    // colors: the theme background follows the user's theme while semantic colors
    // follow the system appearance, and the two can disagree.
    private var readerForegroundColor: Color {
        if let fgColor = viewModel.settingsVM.foregroundColor, !fgColor.isEmpty,
            let color = Color(hex: fgColor)
        {
            return color
        }
        let defaultHex =
            colorScheme == .dark ? kDefaultForegroundColorDark : kDefaultForegroundColorLight
        return Color(hex: defaultHex) ?? .primary
    }

    private var separatorColor: Color {
        #if os(macOS)
        Color(nsColor: .separatorColor)
        #else
        Color(uiColor: .separator)
        #endif
    }

    private var isReaderTopChromeVisible: Bool {
        #if os(macOS)
        true
        #else
        viewModel.isTopBarVisible
        #endif
    }

    private var readerContent: some View {
        ZStack(alignment: .bottom) {
            #if os(iOS)
            readerBackgroundColor
                .ignoresSafeArea(.all)
            #endif

            ZStack {
                if viewModel.isComicBook {
                    ComicPlayerView(
                        pageURLs: viewModel.comicPageURLs,
                        selectedPageIndex: viewModel.progressManager?.selectedChapterId ?? 0,
                        backgroundColor: readerBackgroundColor,
                        isBottomScrubberVisible: isComicScrubberVisible,
                        isTopChromeVisible: isReaderTopChromeVisible,
                        onPageSelected: viewModel.handleComicPageSelected,
                        onNavigateLeft: {
                            viewModel.progressManager?.handleNativeNavLeft()
                        },
                        onNavigateRight: {
                            viewModel.progressManager?.handleNativeNavRight()
                        },
                        onToggleOverlay: {
                            viewModel.handleToggleOverlay()
                        },
                    )
                    #if os(iOS)
                    .ignoresSafeArea(.all)
                    #endif
                } else if let ebookPath = viewModel.extractedEbookPath {
                    #if os(iOS)
                    AnyView(
                        EbookPlayerWebView(
                            ebookPath: ebookPath,
                            commsBridge: $viewModel.commsBridge,
                            onBridgeReady: { bridge in
                                viewModel.installBridgeHandlers(
                                    bridge,
                                    initialColorScheme: colorScheme,
                                )
                            },
                            onContentPurged: {
                                viewModel.recoveryManager?.handleContentPurged()
                            },
                            onLoadError: { message in
                                viewModel.handleLoadError(message)
                            },
                            onUnhandledTap: {
                                viewModel.handleUnhandledWebViewTap()
                            },
                        )
                    )
                    .id(viewModel.webViewReloadID)
                    .ignoresSafeArea(.all)

                    if isSpread {
                        spreadSpine
                    }
                    #else
                    AnyView(
                        EbookPlayerWebView(
                            ebookPath: ebookPath,
                            commsBridge: $viewModel.commsBridge,
                            onBridgeReady: { bridge in
                                viewModel.installBridgeHandlers(
                                    bridge,
                                    initialColorScheme: colorScheme,
                                )
                            },
                            onLoadError: { message in
                                viewModel.handleLoadError(message)
                            },
                        )
                    )
                    .id(viewModel.webViewReloadID)
                    #endif
                } else if viewModel.loadErrorMessage == nil {
                    ProgressView("Loading book...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if let errorMessage = viewModel.loadErrorMessage {
                    readerLoadErrorOverlay(message: errorMessage)
                }
            }

            #if os(iOS)
            let alwaysShowMini = viewModel.settingsVM.alwaysShowMiniPlayer
            let cardPinned = viewModel.chrome.state.cardAlwaysShows(
                alwaysShowMiniPlayer: alwaysShowMini,
                hasAudioNarration: viewModel.hasAudioNarration
            )
            let isBottomCardPresented =
                !(isPad && viewModel.showAudioSidebar)
                && (cardPinned || viewModel.isReadingBarVisible)
            let overlayBookFraction = viewModel.progressManager?.bookFraction
            let overlayBookTimeRemaining = viewModel.mediaOverlayManager?.bookTimeRemaining
            let overlayChapterTimeRemaining = viewModel.mediaOverlayManager?.chapterTimeRemaining
            let overlayCurrentPage = viewModel.progressManager?.chapterCurrentPage
            let overlayTotalPages = viewModel.progressManager?.chapterTotalPages
            let overlayIsPlaying = viewModel.mediaOverlayManager?.isPlaying ?? false

            let chromeState = viewModel.chrome.state

            if chromeState.showsNarrationOverlay(
                hasAudioNarration: viewModel.hasAudioNarration,
                isSidebarOpen: viewModel.showAudioSidebar
            ) {
                EbookOverlayIos(
                    showProgress: false,
                    showTimeRemainingInBook: viewModel.settingsVM.showTimeRemainingInBook,
                    showTimeRemainingInChapter: viewModel.settingsVM.showTimeRemainingInChapter,
                    showPageNumber: false,
                    showSkipBackward: viewModel.settingsVM.showOverlaySkipBackward,
                    showSkipForward: viewModel.settingsVM.showOverlaySkipForward,
                    showPlayPause: viewModel.settingsVM.showOverlayPlayPause,
                    overlayTransparency: viewModel.settingsVM.overlayTransparency,
                    bookFraction: overlayBookFraction,
                    bookTimeRemaining: overlayBookTimeRemaining,
                    chapterTimeRemaining: overlayChapterTimeRemaining,
                    currentPage: overlayCurrentPage,
                    totalPages: overlayTotalPages,
                    isPlaying: overlayIsPlaying,
                    hasAudioNarration: true,
                    backgroundColor: readerBackgroundColor,
                    positionAtTop: alwaysShowMini,
                    showsBackdrop: true,
                    onSkipBackward: {
                        viewModel.handlePrevSentence()
                    },
                    onTogglePlaying: {
                        Task { await viewModel.progressManager?.togglePlaying() }
                    },
                    onSkipForward: {
                        viewModel.handleNextSentence()
                    },
                )
                .transition(.opacity)
            }

            // Tap-revealed chrome: floating progress/page when the bottom scrubber card is not covering the footer.
            if chromeState.showsRevealedProgressOverlay(
                isSidebarOpen: viewModel.showAudioSidebar,
                isBottomCardPresented: isBottomCardPresented
            ) {
                EbookOverlayIos(
                    showProgress: viewModel.settingsVM.showProgress,
                    showTimeRemainingInBook: viewModel.hasAudioNarration
                        && viewModel.settingsVM.showTimeRemainingInBook,
                    showTimeRemainingInChapter: viewModel.hasAudioNarration
                        && viewModel.settingsVM.showTimeRemainingInChapter,
                    showPageNumber: viewModel.settingsVM.showPageNumber,
                    showSkipBackward: false,
                    showSkipForward: false,
                    showPlayPause: false,
                    overlayTransparency: viewModel.settingsVM.overlayTransparency,
                    bookFraction: overlayBookFraction,
                    bookTimeRemaining: overlayBookTimeRemaining,
                    chapterTimeRemaining: overlayChapterTimeRemaining,
                    currentPage: overlayCurrentPage,
                    totalPages: overlayTotalPages,
                    isPlaying: overlayIsPlaying,
                    hasAudioNarration: viewModel.hasAudioNarration,
                    backgroundColor: readerBackgroundColor,
                    positionAtTop: false,
                    showsBackdrop: false,
                    onSkipBackward: {},
                    onTogglePlaying: {},
                    onSkipForward: {},
                )
                .transition(.opacity)
            }

            if chromeState.showsBookmarkRibbon(
                isCurrentPageBookmarked: viewModel.isCurrentPageBookmarked
            ) {
                BookmarkPageRibbonView {
                    Task { await viewModel.toggleBookmarkAtCurrentPage() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.trailing, 20)
                .ignoresSafeArea(edges: .top)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if !viewModel.isTopBarVisible && !viewModel.isPageCurlActive {
                topBarRevealEdge
            }

            if viewModel.isTopBarVisible && !viewModel.isPageCurlActive {
                EbookPlayerTopToolbar(
                    hasAudioNarration: viewModel.hasAudioNarration,
                    playbackSpeed: viewModel.settingsVM.defaultPlaybackSpeed,
                    chapters: viewModel.chapterList,
                    selectedChapterId: viewModel.selectedChapterHref,
                    isSynced: viewModel.settingsVM.lockViewToAudio,
                    sleepTimerActive: viewModel.mediaOverlayManager?.sleepTimerActive ?? false,
                    sleepTimerRemaining: viewModel.mediaOverlayManager?.sleepTimerRemaining,
                    sleepTimerType: viewModel.mediaOverlayManager?.sleepTimerType,
                    showCustomizePopover: $viewModel.showCustomizePopover,
                    showSearchSheet: $viewModel.showSearchPanel,
                    showBookmarksPanel: $viewModel.showBookmarksPanel,
                    showAudioSidebar: $viewModel.showAudioSidebar,
                    searchManager: viewModel.searchManager,
                    onDismiss: {
                        closeReader()
                    },
                    onChapterSelected: viewModel.handleChapterSelection,
                    onSyncToggle: { enabled in
                        viewModel.settingsVM.lockViewToAudio = enabled
                        Task { try? await viewModel.settingsVM.save() }
                    },
                    onSearchResultSelected: viewModel.handleSearchResultNavigation,
                    onSleepTimerStart: viewModel.handleSleepTimerStart,
                    onSleepTimerCancel: viewModel.handleSleepTimerCancel,
                    settingsVM: viewModel.settingsVM,
                    switchableFormats: ebookSwitchableFormats,
                    onSwitchFormat: { category in
                        Task { await switchEbookFormat(to: category) }
                    },
                    isCurrentPageBookmarked: viewModel.isCurrentPageBookmarked,
                    onTogglePageBookmark: {
                        viewModel.noteChromeActivity()
                        Task { await viewModel.toggleBookmarkAtCurrentPage() }
                    },
                    isSelectTextMode: viewModel.chrome.state.mode == .immersive
                        && !viewModel.isComicBook
                        ? viewModel.isSelectTextMode : nil,
                    onToggleSelectText: viewModel.toggleSelectTextMode,
                    onHideControls: { viewModel.sendChrome(.hide) },
                    onActivity: viewModel.noteChromeActivity,
                )
                .transition(.opacity)
            }

            if !(isPad && viewModel.showAudioSidebar) && !viewModel.isPageCurlActive {
                // Spread: the card sits bottom-trailing on the right page.
                draggableAudioCard
                    .frame(width: isSpread ? readerSize.width / 2 : nil)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            if let snapshot = viewModel.jumpSnapshot, !viewModel.isPageCurlActive {
                let isPureEbookDirectScrubber =
                    !viewModel.hasAudioNarration && !viewModel.isComicBook && !cardPinned
                let cardLift: CGFloat =
                    if isBottomCardPresented {
                        isPureEbookDirectScrubber ? 142 : 70
                    } else {
                        24
                    }
                ReaderJumpBackPillView(
                    snapshot: snapshot,
                    foregroundColor: readerForegroundColor,
                    backgroundColor: readerBackgroundColor,
                    onReturn: {
                        viewModel.returnToJumpSnapshot()
                    },
                    onDismiss: {
                        viewModel.dismissJumpSnapshot()
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.leading, 18)
                .padding(.bottom, cardLift)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if chromeState.showsPlaybackProgressStrip(
                alwaysShowMiniPlayer: alwaysShowMini,
                hasAudioNarration: viewModel.hasAudioNarration
            ) {
                playbackProgressBar
            }

            if ReaderControlsHint.shouldShow(
                mode: viewModel.chrome.state.mode,
                isReaderReady: viewModel.isReaderContentReady && !viewModel.isComicBook,
                acknowledgedVersion: controlsHintAcknowledgedVersion
            ) && !viewModel.isPageCurlActive {
                ReaderControlsHintCard(
                    foregroundColor: readerForegroundColor,
                    backgroundColor: readerBackgroundColor,
                    onDismiss: {
                        controlsHintAcknowledgedVersion = ReaderControlsHint.currentVersion
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .transition(.opacity)
            }

            // VoiceOver cannot discover a touch-and-hold on web content.
            if voiceOverEnabled
                && viewModel.chrome.state.mode == .immersive
                && !viewModel.isTopBarVisible
            {
                Button("Show reader controls") {
                    viewModel.sendChrome(.reveal)
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(Capsule().fill(readerBackgroundColor))
                .overlay(Capsule().stroke(readerForegroundColor.opacity(0.2)))
                .foregroundStyle(readerForegroundColor)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 8)
            }
            #else
            let shouldShowBar = viewModel.settingsVM.enableReadingBar && !viewModel.showAudioSidebar

            if shouldShowBar {
                let pm = viewModel.progressManager
                let mom = viewModel.mediaOverlayManager
                let progressData = ProgressData(
                    chapterLabel: pm?.selectedChapterId.flatMap { index in
                        viewModel.bookStructure[safe: index]?.label
                    },
                    chapterCurrentPage: pm?.chapterCurrentPage,
                    chapterTotalPages: pm?.chapterTotalPages,
                    chapterCurrentSecondsAudio: mom?.chapterElapsedSeconds,
                    chapterTotalSecondsAudio: mom?.chapterTotalSeconds,
                    bookCurrentSecondsAudio: mom?.bookElapsedSeconds,
                    bookTotalSecondsAudio: mom?.bookTotalSeconds,
                    bookCurrentFraction: pm?.bookFraction,
                )
                let bgHex =
                    viewModel.settingsVM.backgroundColor
                    ?? (colorScheme == .dark
                        ? kDefaultBackgroundColorDark : kDefaultBackgroundColorLight)
                let isLight = isLightColor(hex: bgHex)

                EbookOverlayMac(
                    readingBarConfig: viewModel.settingsVM.readingBarConfig,
                    progressData: progressData,
                    isPlaying: mom?.isPlaying ?? false,
                    playbackRate: mom?.playbackRate ?? viewModel.settingsVM.defaultPlaybackSpeed,
                    isLightBackground: isLight,
                    backgroundColor: readerBackgroundColor,
                    chapterProgress: viewModel.chapterProgressBinding,
                    onPrevChapter: viewModel.handlePrevChapter,
                    onSkipBackward: viewModel.handlePrevSentence,
                    onPlayPause: {
                        Task { await pm?.togglePlaying() }
                    },
                    onSkipForward: viewModel.handleNextSentence,
                    onNextChapter: viewModel.handleNextChapter,
                    onProgressSeek: viewModel.handleProgressSeek,
                )
                .ignoresSafeArea(edges: .bottom)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            #endif
        }
    }

    private func closeReader() {
        #if os(iOS)
        if let onClose {
            onClose()
        } else {
            viewModel.clearPersistedRestoreRouteIfMatching()
            dismiss()
        }
        #else
        onClose?()
        #endif
    }

    private func readerLoadErrorOverlay(message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(readerForegroundColor.opacity(0.85))

            VStack(spacing: 6) {
                Text("Couldn't open this book")
                    .font(.headline)
                    .foregroundStyle(readerForegroundColor)

                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(readerForegroundColor.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
            }

            HStack(spacing: 12) {
                Button {
                    viewModel.retryLoad()
                } label: {
                    Text("Try Again")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(readerForegroundColor.opacity(0.14))
                        .foregroundStyle(readerForegroundColor)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                #if os(iOS)
                Button {
                    closeReader()
                } label: {
                    Text("Back to Library")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Color.accentColor)
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                #endif
            }
        }
        .padding(24)
        .frame(maxWidth: 340)
        .background(readerBackgroundColor.opacity(0.96))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(readerForegroundColor.opacity(0.14), lineWidth: 1)
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    #if os(iOS)
    /// Transparent hit zone in the top safe-area/margin band when controls are hidden.
    /// Ensures tapping or pulling down from the top edge always reveals the toolbar
    /// (and Back button) even if the WebView is blank, frozen, or holding a selection.
    private var topBarRevealEdge: some View {
        let stripHeight = max(safeAreaInsets.top, 20) + 28
        return Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: stripHeight)
            .contentShape(Rectangle())
            .onTapGesture {
                viewModel.revealOverlay()
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 20)
                    .onEnded { value in
                        let dy = value.translation.height
                        let dx = abs(value.translation.width)
                        if dy > 24 && dy > dx {
                            viewModel.revealOverlay()
                        }
                    }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(edges: .top)
            .accessibilityLabel("Show reader controls")
    }

    private var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    private var isSpread: Bool {
        !viewModel.isComicBook
            && ReaderSpreadPolicy.showsSpread(
                enabled: twoPagesInLandscape,
                regularWidth: horizontalSizeClass == .regular,
                scrolling: viewModel.settingsVM.scrollingMode,
                width: readerSize.width,
                height: readerSize.height
            )
    }

    /// Book gutter: soft shadow either side of a 1pt hairline, centered on the spread.
    private var spreadSpine: some View {
        let background =
            viewModel.settingsVM.backgroundColor.flatMap { $0.isEmpty ? nil : $0 }
            ?? (colorScheme == .dark ? kDefaultBackgroundColorDark : kDefaultBackgroundColorLight)
        let shade = ReaderSpreadPolicy.spineOpacity(isDark: ReaderSpreadPolicy.isDark(backgroundHex: background))
        return HStack(spacing: 0) {
            LinearGradient(
                colors: [.black.opacity(0), .black.opacity(shade)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: ReaderSpreadPolicy.spineShadowWidth)
            Rectangle()
                .fill(readerForegroundColor.opacity(ReaderSpreadPolicy.hairlineOpacity))
                .frame(width: 1)
            LinearGradient(
                colors: [.black.opacity(shade), .black.opacity(0)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: ReaderSpreadPolicy.spineShadowWidth)
        }
        .frame(maxHeight: .infinity)
        .ignoresSafeArea(.all)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var safeAreaInsets: EdgeInsets {
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
            let window = windowScene.windows.first
        else {
            return EdgeInsets()
        }
        return EdgeInsets(
            top: window.safeAreaInsets.top,
            leading: window.safeAreaInsets.left,
            bottom: window.safeAreaInsets.bottom,
            trailing: window.safeAreaInsets.right,
        )
    }

    @ViewBuilder
    private var draggableAudioCard: some View {
        let pm = viewModel.progressManager
        let mom = viewModel.mediaOverlayManager
        let currentChapterTitle = pm?.selectedChapterId.flatMap { index in
            viewModel.bookStructure[safe: index]?.label
        }
        let alwaysShow = viewModel.chrome.state.cardAlwaysShows(
            alwaysShowMiniPlayer: viewModel.settingsVM.alwaysShowMiniPlayer,
            hasAudioNarration: viewModel.hasAudioNarration
        )
        let isPresentedBinding = Binding(
            get: { alwaysShow || self.viewModel.isReadingBarVisible },
            set: { newValue in
                if !alwaysShow && !newValue {
                    self.viewModel.sendChrome(.cardDismissed)
                }
            },
        )
        let active = { (action: @escaping () -> Void) -> () -> Void in
            {
                viewModel.noteChromeActivity()
                action()
            }
        }

        DraggableAudioCard(
            isPresented: isPresentedBinding,
            alwaysShow: alwaysShow,
            collapseTrigger: viewModel.collapseCardTrigger,
            bookTitle: viewModel.bookData?.metadata.title,
            coverArt: viewModel.bookData?.coverArt,
            ebookCoverArt: viewModel.bookData?.ebookCoverArt,
            chapterTitle: currentChapterTitle,
            isPlaying: mom?.isPlaying ?? false,
            chapterProgress: viewModel.chapterProgressBinding.wrappedValue,
            bookFraction: pm?.bookFraction,
            currentPage: pm?.chapterCurrentPage,
            totalPages: pm?.chapterTotalPages,
            chapterTicks: viewModel.chapterTicks,
            jumpOriginFraction: viewModel.jumpSnapshot?.bookFraction,
            chapterElapsedSeconds: mom?.chapterElapsedSeconds,
            chapterTotalSeconds: mom?.chapterTotalSeconds,
            bookTimeRemaining: mom?.bookTimeRemaining,
            playbackRate: mom?.playbackRate ?? viewModel.settingsVM.defaultPlaybackSpeed,
            hasAudioNarration: viewModel.hasAudioNarration,
            chapters: viewModel.chapterList,
            selectedChapterHref: viewModel.selectedChapterHref,
            sleepTimerActive: mom?.sleepTimerActive ?? false,
            sleepTimerRemaining: mom?.sleepTimerRemaining,
            sleepTimerType: mom?.sleepTimerType,
            showMiniPlayerStats: viewModel.settingsVM.showMiniPlayerStats,
            supportsComicScrubber: viewModel.isComicBook,
            onPlayPause: active {
                Task { await pm?.togglePlaying() }
            },
            onSkipBackward: active {
                viewModel.handlePrevSentence()
            },
            onSkipForward: active {
                viewModel.handleNextSentence()
            },
            onPrevChapter: active {
                viewModel.handlePrevChapter()
            },
            onNextChapter: active {
                viewModel.handleNextChapter()
            },
            onProgressSeek: viewModel.handleProgressSeek,
            onBookProgressSeek: viewModel.handleBookProgressSeek,
            onScrubBegan: {
                viewModel.beginScrubSession()
            },
            onPlaybackRateChange: { rate in
                viewModel.noteChromeActivity()
                viewModel.handlePlaybackRateChange(rate)
            },
            onChapterSelected: { chapter in
                viewModel.noteChromeActivity()
                viewModel.handleChapterSelection(chapter)
            },
            onSleepTimerStart: { duration, type in
                viewModel.noteChromeActivity()
                viewModel.handleSleepTimerStart(duration, type)
            },
            onSleepTimerCancel: active {
                viewModel.handleSleepTimerCancel()
            },
            onDismiss: {
                viewModel.sendChrome(.cardDismissed)
            },
            onComicScrubberVisibilityChange: { visible in
                isComicScrubberVisible = visible
            },
            onChromeBlockersChange: viewModel.setCardChromeBlockers,
            onActivity: viewModel.noteChromeActivity,
            fullContent: {
                audiobookSidebar()
            },
        )
    }

    private var playbackProgressBar: some View {
        let progress = viewModel.chapterProgressBinding.wrappedValue
        return GeometryReader { geometry in
            let inset = geometry.size.width * 0.1
            let availableWidth = geometry.size.width - (inset * 2)
            Color.gray
                .opacity(colorScheme == .dark ? 0.6 : 0.7)
                .frame(width: availableWidth * progress, height: 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, inset)
        }
        .frame(height: 3)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    #endif

    #if os(macOS)
    private func isLightColor(hex: String) -> Bool {
        guard let color = Color(hex: hex) else {
            return colorScheme == .light
        }
        let nsColor = NSColor(color)
        guard let converted = nsColor.usingColorSpace(.sRGB) else {
            return colorScheme == .light
        }
        let brightness =
            (converted.redComponent * 299 + converted.greenComponent * 587 + converted.blueComponent
                * 114) / 1000
        return brightness > 0.5
    }
    #endif

    private func audiobookSidebar(foregroundColor: Color? = nil) -> some View {
        let pm = viewModel.progressManager
        let mom = viewModel.mediaOverlayManager
        let currentChapterTitle = pm?.selectedChapterId.flatMap { index in
            viewModel.bookStructure[safe: index]?.label
        }

        let bookTitle = viewModel.bookData?.metadata.title ?? "Unknown Book"
        let bookAuthor = viewModel.bookData?.metadata.authors?.first?.name ?? "Unknown Author"
        let defaultChapterDuration: TimeInterval = TimeInterval((12 * 60) + 27)
        let defaultBookDuration: TimeInterval = TimeInterval((8 * 60 * 60) + (9 * 60))
        let chapterDuration = mom?.chapterTimeRemaining ?? defaultChapterDuration
        let totalRemaining = mom?.bookTimeRemaining ?? defaultBookDuration

        let readingMode: ReadingMode = viewModel.bookData?.category == .ebook ? .ebook : .readaloud

        let progressData = ProgressData(
            chapterLabel: currentChapterTitle,
            chapterCurrentPage: pm?.chapterCurrentPage,
            chapterTotalPages: pm?.chapterTotalPages,
            chapterCurrentSecondsAudio: mom?.chapterElapsedSeconds,
            chapterTotalSecondsAudio: mom?.chapterTotalSeconds,
            bookCurrentSecondsAudio: mom?.bookElapsedSeconds,
            bookTotalSecondsAudio: mom?.bookTotalSeconds,
            bookCurrentFraction: pm?.bookFraction,
        )

        return ReadingSidebarView(
            bookData: viewModel.bookData,
            model: .init(
                title: bookTitle,
                author: bookAuthor,
                chapterTitle: currentChapterTitle ?? "(Untitled)",
                coverArt: viewModel.bookData?.coverArt,
                ebookCoverArt: viewModel.bookData?.ebookCoverArt,
                chapterDuration: chapterDuration,
                totalRemaining: totalRemaining,
                playbackRate: mom?.playbackRate ?? viewModel.settingsVM.defaultPlaybackSpeed,
                volume: mom?.volume ?? viewModel.settingsVM.defaultVolume,
                isPlaying: mom?.isPlaying ?? false,
                sleepTimerActive: mom?.sleepTimerActive ?? false,
                sleepTimerRemaining: mom?.sleepTimerRemaining,
                sleepTimerType: mom?.sleepTimerType,
            ),
            mode: readingMode,
            foregroundColor: foregroundColor,
            chapterProgress: viewModel.chapterProgressBinding,
            chapters: viewModel.chapterList,
            progressData: progressData,
            onChapterSelected: { chapter in
                viewModel.handleChapterSelection(chapter)
            },
            onPrevChapter: {
                viewModel.handlePrevChapter()
            },
            onSkipBackward: {
                viewModel.handlePrevSentence()
            },
            onPlayPause: {
                Task { await viewModel.progressManager?.togglePlaying() }
            },
            onSkipForward: {
                viewModel.handleNextSentence()
            },
            onNextChapter: {
                viewModel.handleNextChapter()
            },
            onPlaybackRateChange: { rate in
                viewModel.handlePlaybackRateChange(rate)
            },
            onVolumeChange: { newVolume in
                viewModel.handleVolumeChange(newVolume)
            },
            onSleepTimerStart: { duration, type in
                viewModel.handleSleepTimerStart(duration, type)
            },
            onSleepTimerCancel: {
                viewModel.handleSleepTimerCancel()
            },
            onProgressSeek: { fraction in
                viewModel.handleProgressSeek(fraction)
            },
        )
    }
}

#if os(iOS)
/// First-run, per-device tip for immersive controls (`ReaderControlsHint`).
private struct ReaderControlsHintCard: View {
    let foregroundColor: Color
    let backgroundColor: Color
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Reading Controls")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Label("Touch and hold the page to show controls.", systemImage: "hand.tap")
            Label("Tap the middle of the page to hide them.", systemImage: "hand.point.up")
            Label(
                "To highlight, show controls and tap Select Text.",
                systemImage: "character.cursor.ibeam"
            )
            Button("Got It", action: onDismiss)
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
        }
        .font(.subheadline)
        .foregroundStyle(foregroundColor)
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(backgroundColor)
                .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(foregroundColor.opacity(0.12), lineWidth: 1)
        )
        .frame(maxWidth: 420)
        .padding(.horizontal, 24)
        .accessibilityElement(children: .contain)
        .accessibilitySortPriority(1)
    }
}
#endif

#if os(macOS)
// Reports whether the cursor is within `threshold` points of the window's top edge.
// A plain SwiftUI `.onHover` strip can't be used here: once the title bar/toolbar
// becomes visible its AppKit views sit over the strip and swallow mouse-moved events,
// so the exit ("not hovering") edge never fires and the bar sticks. A window-level
// mouse-moved monitor sees those events regardless of what's drawn on top.
private struct TitleBarHoverMonitor: NSViewRepresentable {
    var threshold: CGFloat = 60
    var onChange: (Bool) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.onChange = onChange
        context.coordinator.threshold = threshold
        DispatchQueue.main.async { context.coordinator.attach(to: view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onChange = onChange
        context.coordinator.threshold = threshold
        if context.coordinator.window == nil {
            context.coordinator.attach(to: nsView)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject {
        var onChange: ((Bool) -> Void)?
        var threshold: CGFloat = 60
        weak var window: NSWindow?
        private var monitor: Any?
        private var lastValue: Bool?

        func attach(to view: NSView) {
            guard let window = view.window else { return }
            self.window = window
            window.acceptsMouseMovedEvents = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) {
                [weak self] event in
                self?.handle(event)
                return event
            }
        }

        private func handle(_ event: NSEvent) {
            guard let window, event.window === window,
                let contentView = window.contentView
            else { return }
            let hovering = event.locationInWindow.y >= contentView.bounds.height - threshold
            guard lastValue != hovering else { return }
            lastValue = hovering
            onChange?(hovering)
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

private class TitleBarDoubleClickGestureRecognizer: NSClickGestureRecognizer {
    var titlebarHeight: CGFloat = 52
}

private struct TitleBarConfigurator: NSViewRepresentable {
    var isTitleBarVisible: Bool
    var windowTitle: String = "Ebook Reader"
    var onApplied: (() -> Void)? = nil

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            configureWindow(for: view, coordinator: context.coordinator)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            configureWindow(for: nsView, coordinator: context.coordinator)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    class Coordinator: NSObject {
        @MainActor @objc func handleDoubleClick(_ gesture: NSClickGestureRecognizer) {
            guard let window = gesture.view?.window,
                let contentView = window.contentView,
                let themeFrame = contentView.superview
            else { return }

            let location = gesture.location(in: themeFrame)
            let titlebarHeight =
                (gesture as? TitleBarDoubleClickGestureRecognizer)?.titlebarHeight ?? 52
            let titlebarRect = NSRect(
                x: 0,
                y: themeFrame.bounds.height - titlebarHeight,
                width: themeFrame.bounds.width,
                height: titlebarHeight,
            )

            if titlebarRect.contains(location) {
                window.zoom(nil)
            }
        }
    }

    private func configureWindow(for nsView: NSView, coordinator: Coordinator) {
        guard let window = nsView.window else { return }
        window.titleVisibility = .hidden
        window.title = windowTitle
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = true
        window.toolbar?.isVisible = isTitleBarVisible

        installDoubleClickGesture(on: window, coordinator: coordinator)
        updateTitleBarVisibility(for: window)
        onApplied?()
    }

    private func installDoubleClickGesture(on window: NSWindow, coordinator: Coordinator) {
        guard let themeFrame = window.contentView?.superview else { return }

        let alreadyInstalled = themeFrame.gestureRecognizers.contains {
            $0 is TitleBarDoubleClickGestureRecognizer
        }
        guard !alreadyInstalled else { return }

        let gesture = TitleBarDoubleClickGestureRecognizer(
            target: coordinator,
            action: #selector(Coordinator.handleDoubleClick(_:)),
        )
        gesture.numberOfClicksRequired = 2
        gesture.delaysPrimaryMouseButtonEvents = false

        if let titlebarView = window.standardWindowButton(.closeButton)?.superview {
            gesture.titlebarHeight = titlebarView.frame.height + titlebarView.frame.origin.y
        }

        themeFrame.addGestureRecognizer(gesture)
    }

    private func updateTitleBarVisibility(for window: NSWindow) {
        let buttonTypes: [NSWindow.ButtonType] = [
            .closeButton, .miniaturizeButton, .zoomButton,
        ]
        buttonTypes
            .compactMap { window.standardWindowButton($0) }
            .forEach { button in
                button.alphaValue = isTitleBarVisible ? 1 : 0
                button.isEnabled = isTitleBarVisible
            }

        if let titlebarView = window.standardWindowButton(.closeButton)?.superview {
            titlebarView.alphaValue = isTitleBarVisible ? 1 : 0
            titlebarView.isHidden = false
        }

        if let toolbar = window.toolbar {
            for item in toolbar.items {
                if let view = item.view {
                    view.alphaValue = isTitleBarVisible ? 1 : 0
                    view.isHidden = false
                }
                item.isEnabled = isTitleBarVisible
            }
        }
    }
}
#endif

#endif
