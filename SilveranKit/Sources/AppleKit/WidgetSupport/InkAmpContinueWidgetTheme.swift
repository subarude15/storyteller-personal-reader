import CoreGraphics
import Foundation
import SilveranKit

/// Light / dark Continue + Next Up Home Screen tiles.
public enum InkAmpWidgetTheme: String, Sendable, CaseIterable {
    case light
    case dark
}

/// Medium vs large layout for the Continue + Next Up tile.
public enum InkAmpContinueWidgetLayout: String, Sendable, CaseIterable {
    case medium
    case large

    /// Medium paints at most 2 Up Next rows; large at most 3.
    public var upNextLimit: Int {
        switch self {
            case .medium: return 2
            case .large: return 3
        }
    }
}

/// Deterministic geometry for Continue + Next Up Home Screen tiles.
///
/// Medium is a compact two-column layout sized from the live widget width.
/// Large keeps its validated fractions / cover size — do not retune Medium by
/// changing Large constants.
public enum InkAmpContinueWidgetMetrics: Sendable {
    /// Share of usable Medium width for the current / Now Listening column.
    public static let mediumCurrentFraction: CGFloat = 0.58
    /// Share of usable Medium width for the Up Next column.
    public static let mediumQueueFraction: CGFloat = 0.42
    /// Gap between Medium current and Up Next columns.
    public static let mediumColumnGap: CGFloat = 11
    /// Horizontal outer padding for the Medium tile.
    public static let mediumOuterPadding: CGFloat = 12
    /// Vertical padding is tighter so systemMedium fits the 148 pt canvas on compact iPhones.
    public static let mediumOuterVerticalPadding: CGFloat = 7
    /// Current cover on Medium (compact; must stay well below Large).
    public static let mediumCoverSize: CGFloat = 54
    /// Up Next thumbnail on Medium.
    public static let mediumQueueCoverSize: CGFloat = 23
    /// Spacing between Medium current-column blocks (chip / cover row / progress / caption).
    public static let mediumNowColumnSpacing: CGFloat = 4
    /// Gap between Medium cover and title/subtitle in the cover row.
    public static let mediumCoverMetadataGap: CGFloat = 8
    /// Compact progress bar height on Medium.
    public static let mediumProgressHeight: CGFloat = 3.5
    /// Progress caption point size on Medium (kept small for height budget).
    public static let mediumCaptionFontSize: CGFloat = 8.5
    /// Representative systemMedium canvas used by constrained previews / budget checks.
    public static let mediumPreviewWidth: CGFloat = 360
    public static let mediumPreviewHeight: CGFloat = 148
    /// Compact Medium action-row vertical padding.
    public static let mediumActionVerticalPadding: CGFloat = 6.5
    /// Approximate Medium action-row height (font + vertical padding).
    public static let mediumActionRowHeight: CGFloat = 24
    /// Validated Large current cover — frozen; Medium must stay materially smaller.
    public static let largeCoverSize: CGFloat = 92
    /// Historical Medium Up Next fixed width that over-constrained systemMedium.
    /// Kept only so tests can assert the layout no longer hardcodes it.
    public static let deprecatedMediumFixedQueueWidth: CGFloat = 148

    public static func mediumCurrentWidth(usableWidth: CGFloat) -> CGFloat {
        max(0, usableWidth) * mediumCurrentFraction
    }

    public static func mediumQueueWidth(usableWidth: CGFloat) -> CGFloat {
        max(0, usableWidth) * mediumQueueFraction
    }

    /// Lower-bound height for Medium current-column content after the compact HStack redesign.
    /// Chip + cover row + progress (+ optional caption) with fixed spacing — no title-under-cover stack.
    public static func mediumNowColumnMinimumHeight(includeCaption: Bool) -> CGFloat {
        let chipHeight: CGFloat = 18
        let coverRowHeight = mediumCoverSize
        let progressBlock = mediumProgressHeight
        let captionBlock: CGFloat = includeCaption ? (mediumCaptionFontSize + 2) : 0
        let gaps = mediumNowColumnSpacing * (includeCaption ? 3 : 2)
        return chipHeight + coverRowHeight + progressBlock + captionBlock + gaps
    }

    /// Outer padding + column stack spacing + action row + current-column minimum.
    public static func mediumContentMinimumHeight(includeCaption: Bool) -> CGFloat {
        let verticalPadding = mediumOuterVerticalPadding * 2
        let bodySpacing: CGFloat = 8
        return verticalPadding
            + bodySpacing
            + mediumNowColumnMinimumHeight(includeCaption: includeCaption)
            + mediumActionRowHeight
    }
}

/// Approved hex palette for the four Continue + Next Up widgets.
///
/// Light: Aqua / Blanc / Carmin. Dark: Tangerine / Leaf Green / Sea Grey.
/// Brand primaries come from `InkAmpBrandPalette` so app chrome stays aligned.
public enum InkAmpContinueWidgetPalette {
    public enum Light {
        public static let aqua = InkAmpBrandPalette.aqua
        public static let blanc = InkAmpBrandPalette.blanc
        public static let carmin = InkAmpBrandPalette.carmin
        /// Very dark neutral for primary copy on Blanc.
        public static let primaryText = "#1A1A1A"
        /// Muted dark gray for secondary copy.
        public static let secondaryText = "#5C5C5C"
    }

    public enum Dark {
        public static let tangerine = InkAmpBrandPalette.tangerine
        public static let leafGreen = InkAmpBrandPalette.leafGreen
        public static let seaGrey = InkAmpBrandPalette.seaGrey
        /// Off-white primary on Sea Grey.
        public static let primaryText = "#F5F5F5"
        /// Muted light gray secondary.
        public static let secondaryText = "#B0B0B0"
    }
}

/// Context-aware header chip for the Continue widget Now column.
public struct InkAmpContinueStatusBadge: Sendable, Equatable {
    public let label: String
    public let symbolName: String

    public init(label: String, symbolName: String) {
        self.label = label
        self.symbolName = symbolName
    }
}

/// Deep-link and inline transport actions for the Home Screen Continue + Next Up tiles.
public enum InkAmpContinueWidgetActions {
    public static let usesPlaybackTransportIntents = false

    /// Inline Play/Pause and -15s transport controls appear only when the app
    /// owns an active audio session (`audiobook`, `readaloud`, or `podcast`).
    public static func showsInlineTransport(for snapshot: ContinueWidgetSnapshot) -> Bool {
        guard snapshot.supportsTransportControls else { return false }
        return snapshot.kind != .ebook
    }

    /// Context-aware badge for the Now card so ebooks never say "NOW LISTENING".
    public static func statusBadge(for snapshot: ContinueWidgetSnapshot) -> InkAmpContinueStatusBadge {
        if snapshot.isPlaying {
            switch snapshot.kind {
                case .readaloud:
                    return InkAmpContinueStatusBadge(label: "NOW READING", symbolName: "waveform")
                case .podcast:
                    return InkAmpContinueStatusBadge(label: "NOW PLAYING", symbolName: "waveform")
                case .ebook:
                    return InkAmpContinueStatusBadge(label: "NOW READING", symbolName: "book.fill")
                case .audiobook, .none:
                    return InkAmpContinueStatusBadge(label: "NOW LISTENING", symbolName: "waveform")
            }
        }
        switch snapshot.kind {
            case .ebook:
                return InkAmpContinueStatusBadge(label: "CONTINUE READING", symbolName: "book.closed.fill")
            case .readaloud:
                return InkAmpContinueStatusBadge(label: "CONTINUE SYNC", symbolName: "text.book.closed.fill")
            case .podcast:
                return InkAmpContinueStatusBadge(label: "CONTINUE PODCAST", symbolName: "mic.fill")
            case .audiobook, .none:
                return InkAmpContinueStatusBadge(label: "CONTINUE LISTENING", symbolName: "headphones")
        }
    }

    public static func continueURL(for snapshot: ContinueWidgetSnapshot) -> URL {
        if let deepLink = snapshot.deepLink?.trimmingCharacters(in: .whitespacesAndNewlines),
            !deepLink.isEmpty,
            let url = URL(string: deepLink)
        {
            return url
        }
        return InkAmpContinueLink.continueURL
    }

    public static func upNextURL(for item: ContinueWidgetQueueItem) -> URL {
        let trimmed = item.deepLink.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, let url = URL(string: trimmed) {
            return url
        }
        return InkAmpContinueLink.queueItemURL(id: item.id)
    }

    public static func browseQueueURL() -> URL {
        InkAmpContinueLink.homeURL
    }

    public static func openAppURL() -> URL {
        InkAmpContinueLink.homeURL
    }

    public static func showsEmptyState(_ snapshot: ContinueWidgetSnapshot) -> Bool {
        !snapshot.hasItem
    }

    public static func upNextItems(
        for snapshot: ContinueWidgetSnapshot,
        layout: InkAmpContinueWidgetLayout,
    ) -> [ContinueWidgetQueueItem] {
        Array(snapshot.upNextItems.prefix(layout.upNextLimit))
    }
}

/// Pure view-model for the `.systemSmall` CarPlay / StandBy / compact Continue widget.
/// Keeps driving-legible copy deterministic and unit-testable across books and podcasts.
public struct InkAmpCompactContinueModel: Sendable, Equatable {
    public let title: String
    public let badgeLabel: String
    public let badgeSymbol: String
    public let statusLine: String
    public let progress: Double?
    public let showsTransportControls: Bool
    public let isPlaying: Bool
    public let isEmpty: Bool

    public init(snapshot: ContinueWidgetSnapshot) {
        let trimmedTitle = snapshot.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !snapshot.hasItem || trimmedTitle.isEmpty {
            title = "ink+amp"
            badgeLabel = "READY"
            badgeSymbol = "headphones"
            statusLine = "Start a book or podcast on iPhone"
            progress = nil
            showsTransportControls = false
            isPlaying = false
            isEmpty = true
            return
        }

        title = trimmedTitle
        isEmpty = false
        isPlaying = snapshot.isPlaying
        progress = snapshot.clampedProgress
        showsTransportControls = InkAmpContinueWidgetActions.showsInlineTransport(for: snapshot)

        if snapshot.isPlaying {
            badgeSymbol = "waveform"
            switch snapshot.kind {
                case .podcast: badgeLabel = "POD · LIVE"
                case .readaloud: badgeLabel = "SYNC · LIVE"
                case .ebook: badgeLabel = "READ"
                case .audiobook, .none: badgeLabel = "LISTEN · LIVE"
            }
        } else {
            let kind = snapshot.kind
            badgeLabel = kind?.label ?? "CONTINUE"
            badgeSymbol = kind?.symbolName ?? "headphones"
        }

        if let caption = snapshot.progressCaption, !caption.isEmpty {
            statusLine = snapshot.isPlaying ? caption : "Paused · \(caption)"
        } else if let pct = snapshot.percentComplete {
            statusLine = snapshot.isPlaying ? "\(pct)%" : "Paused · \(pct)%"
        } else if let subtitle = snapshot.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines),
            !subtitle.isEmpty
        {
            statusLine = subtitle
        } else {
            statusLine = snapshot.isPlaying ? "Playing" : "Ready to continue"
        }
    }
}

/// How a Continue tile timeline was produced.
///
/// `.placeholder` is the redacted Widget Gallery sample only. Snapshot and
/// timeline phases are live reads of the shared playback snapshot.
public enum InkAmpContinueTimelinePhase: String, Sendable, Equatable {
    case placeholder
    case snapshot
    case timeline
}

/// Live snapshot/timeline phases. Placeholder is not a member, so a real
/// entry cannot be constructed as the gallery sample.
public enum InkAmpContinueLivePhase: String, Sendable, Equatable {
    case snapshot
    case timeline

    public var timelinePhase: InkAmpContinueTimelinePhase {
        switch self {
            case .snapshot: return .snapshot
            case .timeline: return .timeline
        }
    }
}

/// Playback model for one Continue tile update.
///
/// Theme is not stored. Light and dark compact tiles must carry the same
/// snapshot; appearance is applied later by the view.
public struct InkAmpContinueResolvedTimeline: Sendable, Equatable {
    public var phase: InkAmpContinueTimelinePhase
    public var snapshot: ContinueWidgetSnapshot
    public var isPlaceholder: Bool
    public var showsEmptyState: Bool

    public init(
        phase: InkAmpContinueTimelinePhase,
        snapshot: ContinueWidgetSnapshot,
        isPlaceholder: Bool,
        showsEmptyState: Bool,
    ) {
        self.phase = phase
        self.snapshot = snapshot
        self.isPlaceholder = isPlaceholder
        self.showsEmptyState = showsEmptyState
    }
}

/// Builds Continue tile timelines from the shared playback snapshot.
///
/// `theme` is accepted on the live path so every call site has to name the
/// appearance it will paint, then ignored. Adding a theme case fails the
/// exhaustive switch until it is explicitly mapped onto the same snapshot.
public enum InkAmpContinueTimelineResolver {
    public static func resolve(
        loaded: ContinueWidgetSnapshot,
        phase: InkAmpContinueLivePhase,
        theme: InkAmpWidgetTheme,
    ) -> InkAmpContinueResolvedTimeline {
        switch theme {
            case .light, .dark:
                return resolveLive(loaded: loaded, phase: phase)
        }
    }

    public static func resolveLive(
        loaded: ContinueWidgetSnapshot,
        phase: InkAmpContinueLivePhase,
    ) -> InkAmpContinueResolvedTimeline {
        InkAmpContinueResolvedTimeline(
            phase: phase.timelinePhase,
            snapshot: loaded,
            isPlaceholder: false,
            showsEmptyState: InkAmpContinueWidgetActions.showsEmptyState(loaded),
        )
    }

    /// Gallery sample. Never means "nothing in progress" — WidgetKit redacts it.
    public static func placeholder(
        sample: ContinueWidgetSnapshot,
    ) -> InkAmpContinueResolvedTimeline {
        InkAmpContinueResolvedTimeline(
            phase: .placeholder,
            snapshot: sample,
            isPlaceholder: true,
            showsEmptyState: false,
        )
    }

    /// Temporary diagnostic line. Same fields for compact and large tiles.
    public static func logLine(
        kind: String,
        family: String,
        theme: InkAmpWidgetTheme,
        phase: InkAmpContinueTimelinePhase,
        isPreview: Bool,
        snapshot: ContinueWidgetSnapshot,
        generatedAt: Date? = nil,
        storageKey: String = ContinueWidgetCurrentSnapshot.storageKey,
        entryDate: Date? = nil,
        refreshAfter: Date? = nil,
    ) -> String {
        let trimmed = snapshot.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = trimmed.isEmpty ? "nil" : trimmed
        let queue = snapshot.upNext?.count ?? 0
        let progress = snapshot.clampedProgress.map { String(format: "%.2f", $0) } ?? "nil"
        let item = snapshot.mediaIdentity.isEmpty ? "nil" : snapshot.mediaIdentity
        let generated = (generatedAt ?? snapshot.generatedAt).timeIntervalSince1970
        let call: String
        switch phase {
            case .placeholder: call = "placeholder"
            case .snapshot: call = "getSnapshot"
            case .timeline: call = "getTimeline"
        }
        var line =
            "[ContinueWidget] \(call) kind=\(kind) family=\(family) theme=\(theme.rawValue) phase=\(phase.rawValue) preview=\(isPreview) item=\(item) title=\"\(title)\" progress=\(progress) generated=\(generated) source=\(storageKey) queue=\(queue)"
        if let entryDate {
            line += " entry=\(entryDate.timeIntervalSince1970)"
        }
        if let refreshAfter {
            line += " refreshAfter=\(refreshAfter.timeIntervalSince1970)"
        } else if phase == .timeline {
            line += " refreshAfter=nil"
        }
        return line
    }
}

/// One live gallery snapshot or Home Screen timeline built from the shared file.
public struct ContinueWidgetLiveUpdate: Sendable, Equatable {
    public var resolved: InkAmpContinueResolvedTimeline
    public var entryDate: Date
    /// `getTimeline` only — next WidgetKit refresh. Nil for gallery snapshots.
    public var refreshAfter: Date?

    public var snapshot: ContinueWidgetSnapshot { resolved.snapshot }

    public init(
        resolved: InkAmpContinueResolvedTimeline,
        entryDate: Date,
        refreshAfter: Date?,
    ) {
        self.resolved = resolved
        self.entryDate = entryDate
        self.refreshAfter = refreshAfter
    }
}

/// Gallery `getSnapshot` and Home Screen `getTimeline` read the same snapshot.
public enum ContinueWidgetLiveUpdateBuilder {
    public static func refreshInterval(isPlaying: Bool) -> TimeInterval {
        isPlaying ? 5 * 60 : 15 * 60
    }

    public static func make(
        loaded: ContinueWidgetSnapshot,
        phase: InkAmpContinueLivePhase,
        theme: InkAmpWidgetTheme,
        now: Date = Date(),
    ) -> ContinueWidgetLiveUpdate {
        let resolved = InkAmpContinueTimelineResolver.resolve(
            loaded: loaded,
            phase: phase,
            theme: theme,
        )
        let refreshAfter: Date?
        switch phase {
            case .snapshot:
                refreshAfter = nil
            case .timeline:
                refreshAfter = now.addingTimeInterval(
                    refreshInterval(isPlaying: resolved.snapshot.isPlaying)
                )
        }
        return ContinueWidgetLiveUpdate(
            resolved: resolved,
            entryDate: now,
            refreshAfter: refreshAfter,
        )
    }
}

/// WidgetKit family names used when proving compact and large share one snapshot.
/// Presentation-only — never selects a different Now Listening item.
public enum ContinueWidgetTimelineFamily: String, Sendable, CaseIterable {
    case systemSmall
    case systemMedium
    case systemLarge
}

/// Authoritative Now Listening snapshot. Family is not an input to storage.
public enum ContinueWidgetCurrentSnapshot {
    public static let storageKey = "continue-now.json"

    public static func select(
        shared: ContinueWidgetSnapshot?,
        localFallback: ContinueWidgetSnapshot?,
        sharedContainerReachable: Bool,
    ) -> ContinueWidgetSnapshot {
        if sharedContainerReachable {
            // Reachable App Group is source of truth: do not resurrect an older
            // process-local audiobook when the shared file has moved on.
            guard let shared, shared.hasItem else { return .empty }
            return shared
        }
        guard let localFallback, localFallback.hasItem else { return .empty }
        return localFallback
    }

    /// Family affects layout only. Compact and large must resolve the same item.
    public static func snapshot(
        for family: ContinueWidgetTimelineFamily,
        shared: ContinueWidgetSnapshot?,
        localFallback: ContinueWidgetSnapshot?,
        sharedContainerReachable: Bool,
    ) -> ContinueWidgetSnapshot {
        switch family {
            case .systemSmall, .systemMedium, .systemLarge:
                return select(
                    shared: shared,
                    localFallback: localFallback,
                    sharedContainerReachable: sharedContainerReachable,
                )
        }
    }
}

/// When to write the shared snapshot and ask WidgetKit to reload every kind.
public enum ContinueWidgetReloadPolicy {
    public static let progressReloadInterval: TimeInterval = 20

    public static func shouldWrite(
        previous: ContinueWidgetSnapshot?,
        next: ContinueWidgetSnapshot,
    ) -> Bool {
        previous?.paintSignature != next.paintSignature
            || previous?.transportSignature != next.transportSignature
    }

    /// Identity changes reload immediately so compact tiles cannot keep The Troop
    /// after the shared file has already moved to a podcast.
    public static func shouldReload(
        previous: ContinueWidgetSnapshot?,
        next: ContinueWidgetSnapshot,
        lastReload: Date,
        now: Date,
    ) -> Bool {
        let identityChanged = previous?.mediaIdentity != next.mediaIdentity
        if identityChanged { return true }
        let transportChanged = previous?.transportSignature != next.transportSignature
        let queueChanged = previous?.queueSignature != next.queueSignature
        if transportChanged || queueChanged { return true }
        let paintChanged = previous?.paintSignature != next.paintSignature
        if paintChanged, now.timeIntervalSince(lastReload) >= progressReloadInterval {
            return true
        }
        return now.timeIntervalSince(lastReload) >= 300
    }
}

/// 5-tier daily progress + evening urgency state for `InkAmpStreakMediumWidget`.
public enum InkAmpStreakMotivationTier: String, Sendable, Equatable {
    case criticalRed
    case sparked
    case rolling
    case homeStretch
    case completed

    public func accentHex(for theme: InkAmpWidgetTheme) -> String {
        switch (self, theme) {
            case (.criticalRed, .light): return "#DC2626"
            case (.criticalRed, .dark): return "#FF4D4D"
            case (.sparked, .light): return "#D94E1F"
            case (.sparked, .dark): return "#FF6B35"
            case (.rolling, .light): return "#C27803"
            case (.rolling, .dark): return "#F59E0B"
            case (.homeStretch, .light): return "#0E7C86"
            case (.homeStretch, .dark): return "#14B8A6"
            case (.completed, .light): return "#15803D"
            case (.completed, .dark): return "#22C55E"
        }
    }
}

/// Resolved today-goal progress, countdown copy, streak badge, and color tier
/// for the medium Streak + Continue widget.
public struct InkAmpStreakGoalPresentation: Sendable, Equatable {
    public let doneMinutes: Int
    public let goalMinutes: Int
    public let minutesLeft: Int
    public let progressFraction: Double
    public let percentText: String
    public let todayRatioText: String
    public let countdownHeadline: String
    public let statusSubline: String
    public let streakDays: Int
    public let longestStreakDays: Int
    public let streakBadgeText: String
    public let tier: InkAmpStreakMotivationTier
    public let isEveningUrgent: Bool

    public static func resolve(
        from snapshot: ContinueWidgetSnapshot,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> InkAmpStreakGoalPresentation {
        let normalizedCalendar = ReadingMotivationCalculations.normalizedLocalCalendar(from: calendar)
        let resolved = snapshot.resolvingStreak(at: now, calendar: normalizedCalendar)
        let defaultGoal = ReadingMotivationSettings().dailyReadingGoalMinutes
        let goalMinutes = max(1, resolved.dailyGoalMinutes ?? defaultGoal)
        let activeSeconds = max(0, resolved.todayActiveSeconds ?? 0)
        let doneMinutes = ReadingMotivationCalculations.wholeMinutes(activeSeconds) ?? 0
        let minutesLeft = max(0, goalMinutes - doneMinutes)
        let isGoalComplete = doneMinutes >= goalMinutes
        let rawFraction = min(1.0, max(0.0, activeSeconds / Double(goalMinutes * 60)))
        let progressFraction: Double
        if isGoalComplete {
            progressFraction = 1.0
        } else if activeSeconds > 0 && doneMinutes == 0 {
            progressFraction = max(rawFraction, 0.02)
        } else {
            progressFraction = rawFraction
        }
        let localHour = normalizedCalendar.component(.hour, from: now)
        let isEveningUrgent = !isGoalComplete && localHour >= 20 && progressFraction < 0.50
        let tier: InkAmpStreakMotivationTier
        if isGoalComplete {
            tier = .completed
        } else if isEveningUrgent || activeSeconds <= 0 {
            tier = .criticalRed
        } else if progressFraction < 0.25 {
            tier = .sparked
        } else if progressFraction < 0.50 {
            tier = .rolling
        } else {
            tier = .homeStretch
        }
        let percentValue: Int
        if isGoalComplete {
            percentValue = 100
        } else if activeSeconds > 0 {
            percentValue = min(99, max(1, Int((rawFraction * 100).rounded())))
        } else {
            percentValue = 0
        }
        let streakDays = max(0, resolved.streakDays ?? 0)
        let longestStreakDays = max(streakDays, max(0, resolved.longestStreakDays ?? 0))
        let countdownHeadline = isGoalComplete ? "Goal done!" : "\(minutesLeft)m to go"
        let todayRatioText: String
        if activeSeconds > 0 && doneMinutes == 0 {
            todayRatioText = "<1/\(goalMinutes)m today"
        } else {
            todayRatioText = "\(doneMinutes)/\(goalMinutes)m today"
        }
        let statusSubline: String
        switch tier {
            case .completed:
                statusSubline = streakDays >= 2 ? "Streak locked in" : "Daily goal crushed"
            case .criticalRed:
                statusSubline = isEveningUrgent ? "Midnight closes in" : "Start today's minutes"
            case .sparked:
                statusSubline = "Sparked · keep going"
            case .rolling:
                statusSubline = "Building momentum"
            case .homeStretch:
                statusSubline = "Home stretch"
        }
        let streakBadgeText: String
        if streakDays >= 2 {
            if longestStreakDays > streakDays {
                streakBadgeText = "🔥 \(streakDays)d streak · Best \(longestStreakDays)d"
            } else {
                streakBadgeText = "🔥 \(streakDays)-day streak"
            }
        } else if streakDays == 1 {
            streakBadgeText = "🔥 Day 1 · 1 more for streak"
        } else {
            streakBadgeText = longestStreakDays >= 2
                ? "Start streak · Best \(longestStreakDays)d"
                : "2 days starts a streak"
        }
        return InkAmpStreakGoalPresentation(
            doneMinutes: doneMinutes,
            goalMinutes: goalMinutes,
            minutesLeft: minutesLeft,
            progressFraction: progressFraction,
            percentText: "\(percentValue)%",
            todayRatioText: todayRatioText,
            countdownHeadline: countdownHeadline,
            statusSubline: statusSubline,
            streakDays: streakDays,
            longestStreakDays: longestStreakDays,
            streakBadgeText: streakBadgeText,
            tier: tier,
            isEveningUrgent: isEveningUrgent
        )
    }
}
