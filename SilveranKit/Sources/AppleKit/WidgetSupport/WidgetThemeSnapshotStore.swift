import Foundation
import SilveranKit

#if canImport(WidgetKit) && (os(iOS) || os(macOS))
import WidgetKit
#endif

/// Shared App Group payload that synchronizes the active in-app theme palette
/// into Home Screen, Lock Screen, and CarPlay widgets.
public struct WidgetThemeSnapshot: Codable, Equatable, Sendable {
    public var themeID: String
    public var themeName: String
    public var light: AppThemePaletteHex
    public var dark: AppThemePaletteHex
    public var enabled: Bool
    public var updatedAt: Date

    public init(
        themeID: String,
        themeName: String,
        light: AppThemePaletteHex,
        dark: AppThemePaletteHex,
        enabled: Bool,
        updatedAt: Date = Date(),
    ) {
        self.themeID = themeID
        self.themeName = themeName
        self.light = light
        self.dark = dark
        self.enabled = enabled
        self.updatedAt = updatedAt
    }

    public func palette(for theme: InkAmpWidgetTheme) -> AppThemePaletteHex {
        switch theme {
            case .light: return light
            case .dark: return dark
        }
    }
}

/// Reads and writes `app-theme-snapshot.json` in the shared App Group transient directory.
public enum WidgetThemeSnapshotStore {
    public static let filename = "app-theme-snapshot.json"
    private static let lock = NSLock()

    public static func fileURL(in container: URL) -> URL {
        SilveranWidgetSnapshotStore.transientStateDirectory(in: container)
            .appendingPathComponent(filename, isDirectory: false)
    }

    /// Publishes the active app theme config into the shared App Group so widgets
    /// paint with the user's chosen palette.
    @discardableResult
    public static func publish(
        from config: AppThemeConfig,
        containerURL: URL? = nil,
        reloadTimelines: Bool = true,
    ) -> Bool {
        guard let container = containerURL ?? SilveranWidgetSnapshotStore.sharedContainerURL() else {
            return false
        }
        let active = config.resolvedTheme
        let snapshot = WidgetThemeSnapshot(
            themeID: active.id,
            themeName: active.name,
            light: active.light,
            dark: active.dark,
            enabled: config.syncWidgetsWithAppTheme,
            updatedAt: Date(),
        )
        let wrote = write(snapshot, in: container)
        if wrote, reloadTimelines {
            #if canImport(WidgetKit) && (os(iOS) || os(macOS))
            WidgetCenter.shared.reloadAllTimelines()
            #endif
        }
        return wrote
    }

    @discardableResult
    public static func write(_ snapshot: WidgetThemeSnapshot, in container: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        do {
            let directory = SilveranWidgetSnapshotStore.transientStateDirectory(in: container)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: fileURL(in: container), options: [.atomic])
            return true
        } catch {
            return false
        }
    }

    /// Loads the active widget theme snapshot, or `nil` when absent or disabled.
    public static func loadActiveSnapshot(containerURL: URL? = nil) -> WidgetThemeSnapshot? {
        guard let container = containerURL ?? SilveranWidgetSnapshotStore.sharedContainerURL() else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        let url = fileURL(in: container)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(WidgetThemeSnapshot.self, from: data),
            snapshot.enabled
        else {
            return nil
        }
        return snapshot
    }

    /// Resolves the palette hex values a widget should paint for the requested polarity.
    public static func resolvedPaletteHex(
        for theme: InkAmpWidgetTheme,
        containerURL: URL? = nil,
    ) -> AppThemePaletteHex {
        if let active = loadActiveSnapshot(containerURL: containerURL) {
            return active.palette(for: theme)
        }
        return InkAmpCustomAppTheme.classic.palette(isDark: theme == .dark)
    }

    /// Widget-target-friendly resolved hex palette (lives in `SilveranAppleWidgets`
    /// so widget extensions do not require a direct `SilveranKit` target dependency).
    public static func resolvedWidgetPalette(
        for theme: InkAmpWidgetTheme,
        containerURL: URL? = nil,
    ) -> InkAmpWidgetResolvedPalette {
        let isDark = theme == .dark
        let active = loadActiveSnapshot(containerURL: containerURL)
        let hex = active?.palette(for: theme) ?? InkAmpCustomAppTheme.classic.palette(isDark: isDark)
        let isCustom = active != nil && active?.themeID != InkAmpCustomAppTheme.classicID
        return InkAmpWidgetResolvedPalette(
            background: isDark ? hex.surface : hex.background,
            canvas: hex.background,
            surface: hex.surface,
            primaryText: hex.primaryText,
            secondaryText: hex.secondaryText,
            accent: hex.accent,
            secondaryAccent: hex.secondaryAccent,
            progress: hex.resolvedProgress,
            onAccentLabel: hex.resolvedOnAccentLabel,
            isCustomTheme: isCustom,
        )
    }
}

/// Resolved `#RRGGBB` palette for widget extension rendering.
public struct InkAmpWidgetResolvedPalette: Equatable, Sendable {
    public let background: String
    public let canvas: String
    public let surface: String
    public let primaryText: String
    public let secondaryText: String
    public let accent: String
    public let secondaryAccent: String
    public let progress: String
    public let onAccentLabel: String
    public let isCustomTheme: Bool

    public init(
        background: String,
        canvas: String,
        surface: String,
        primaryText: String,
        secondaryText: String,
        accent: String,
        secondaryAccent: String,
        progress: String,
        onAccentLabel: String,
        isCustomTheme: Bool,
    ) {
        self.background = background
        self.canvas = canvas
        self.surface = surface
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.accent = accent
        self.secondaryAccent = secondaryAccent
        self.progress = progress
        self.onAccentLabel = onAccentLabel
        self.isCustomTheme = isCustomTheme
    }
}
