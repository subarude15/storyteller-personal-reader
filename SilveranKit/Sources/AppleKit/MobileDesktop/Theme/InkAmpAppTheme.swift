#if os(iOS) || os(macOS)
import Observation
import SilveranAppleWidgets
import SilveranKit
import SwiftUI

/// App-shell visual theme for ink+amp (tabs, Home, Library chrome, mini-player).
///
/// Intentionally separate from `ReaderTheme`, which only styles ebook pages and
/// readaloud highlights. Do not overload ReaderTheme for application chrome.
public struct InkAmpAppTheme: Equatable, Sendable {
    public let colorScheme: ColorScheme
    public let palette: InkAmpAppPalette

    public init(colorScheme: ColorScheme) {
        self.colorScheme = colorScheme
        self.palette = InkAmpAppPalette(colorScheme: colorScheme)
    }

    public init(colorScheme: ColorScheme, paletteHex: AppThemePaletteHex) {
        self.colorScheme = colorScheme
        self.palette = InkAmpAppPalette(hex: paletteHex, isDark: colorScheme == .dark)
    }

    /// Chrome views call this for the active palette. It follows the theme saved in
    /// `AppThemeManager`, including after relaunch once settings have loaded.
    /// Callers are SwiftUI bodies and token helpers, which run on the main actor.
    public static func resolve(for colorScheme: ColorScheme) -> InkAmpAppTheme {
        MainActor.assumeIsolated {
            resolve(for: colorScheme, config: AppThemeManager.shared.config)
        }
    }

    public static func resolve(
        for colorScheme: ColorScheme,
        preset: InkAmpCustomAppTheme,
    ) -> InkAmpAppTheme {
        let hex = preset.palette(isDark: colorScheme == .dark)
        return InkAmpAppTheme(colorScheme: colorScheme, paletteHex: hex)
    }

    public static func resolve(
        for colorScheme: ColorScheme,
        config: AppThemeConfig,
    ) -> InkAmpAppTheme {
        resolve(for: colorScheme, preset: config.resolvedTheme)
    }

    public var isDark: Bool { colorScheme == .dark }

    public var background: Color { palette.background }
    public var surface: Color { palette.surface }
    public var surfaceElevated: Color { palette.surfaceElevated }
    public var primaryText: Color { palette.primaryText }
    public var secondaryText: Color { palette.secondaryText }
    public var tertiaryText: Color { palette.tertiaryText }
    public var accent: Color { palette.accent }
    public var secondaryAccent: Color { palette.secondaryAccent }
    public var progress: Color { palette.progress }
    public var divider: Color { palette.divider }
    public var border: Color { palette.border }
    public var destructive: Color { palette.destructive }
    public var onAccentLabel: Color { palette.onAccentLabel }
}

/// Semantic color roles for app chrome. Default hex brand values come from
/// `InkAmpBrandPalette` / `InkAmpContinueWidgetPalette`.
public struct InkAmpAppPalette: Equatable, Sendable {
    public let background: Color
    public let surface: Color
    public let surfaceElevated: Color
    public let primaryText: Color
    public let secondaryText: Color
    public let tertiaryText: Color
    public let accent: Color
    public let secondaryAccent: Color
    public let progress: Color
    public let divider: Color
    public let border: Color
    public let destructive: Color
    public let onAccentLabel: Color

    public init(colorScheme: ColorScheme) {
        let resolved = Hex.resolve(for: colorScheme)
        background = Self.color(resolved.background)
        surface = Self.color(resolved.surface)
        surfaceElevated = Self.color(resolved.surfaceElevated)
        primaryText = Self.color(resolved.primaryText)
        secondaryText = Self.color(resolved.secondaryText)
        tertiaryText = Self.color(resolved.tertiaryText)
        accent = Self.color(resolved.accent)
        secondaryAccent = Self.color(resolved.secondaryAccent)
        progress = Self.color(resolved.progress)
        divider = Self.color(resolved.divider)
        border = Self.color(resolved.border)
        destructive = Self.color(resolved.destructive)
        onAccentLabel = Self.color(
            InkAmpCustomAppTheme.classic.palette(isDark: colorScheme == .dark).resolvedOnAccentLabel
        )
    }

    public init(hex: AppThemePaletteHex, isDark: Bool) {
        let resolved = Hex.resolve(isDark: isDark, paletteHex: hex)
        background = Self.color(resolved.background)
        surface = Self.color(resolved.surface)
        surfaceElevated = Self.color(resolved.surfaceElevated)
        primaryText = Self.color(resolved.primaryText)
        secondaryText = Self.color(resolved.secondaryText)
        tertiaryText = Self.color(resolved.tertiaryText)
        accent = Self.color(resolved.accent)
        secondaryAccent = Self.color(resolved.secondaryAccent)
        progress = Self.color(resolved.progress)
        divider = Self.color(resolved.divider)
        border = Self.color(resolved.border)
        destructive = Self.color(resolved.destructive)
        onAccentLabel = Self.color(hex.resolvedOnAccentLabel)
    }

    /// Hex strings used by tests / alignment checks (no Color bridging).
    public struct Hex: Equatable, Sendable {
        public let background: String
        public let surface: String
        public let surfaceElevated: String
        public let primaryText: String
        public let secondaryText: String
        public let tertiaryText: String
        public let accent: String
        public let secondaryAccent: String
        public let progress: String
        public let divider: String
        public let border: String
        public let destructive: String

        public static func resolve(for colorScheme: ColorScheme) -> Hex {
            switch colorScheme {
                case .dark:
                    return Hex(
                        background: "#2E2E2E",
                        surface: InkAmpBrandPalette.seaGrey,
                        surfaceElevated: "#454545",
                        primaryText: InkAmpContinueWidgetPalette.Dark.primaryText,
                        secondaryText: InkAmpContinueWidgetPalette.Dark.secondaryText,
                        tertiaryText: "#8A8A8A",
                        accent: InkAmpBrandPalette.tangerine,
                        secondaryAccent: InkAmpBrandPalette.leafGreen,
                        progress: InkAmpBrandPalette.tangerine,
                        divider: "#4A4A4A",
                        border: "#525252",
                        destructive: "#E85A5A",
                    )
                case .light:
                    return Hex(
                        background: InkAmpBrandPalette.blanc,
                        surface: "#F5F7F6",
                        surfaceElevated: InkAmpBrandPalette.blanc,
                        primaryText: InkAmpContinueWidgetPalette.Light.primaryText,
                        secondaryText: InkAmpContinueWidgetPalette.Light.secondaryText,
                        tertiaryText: "#8A8A8A",
                        accent: InkAmpBrandPalette.carmin,
                        secondaryAccent: InkAmpBrandPalette.aqua,
                        progress: InkAmpBrandPalette.carmin,
                        divider: "#E6E8E7",
                        border: "#D8DCDA",
                        destructive: InkAmpBrandPalette.carmin,
                    )
                @unknown default:
                    return resolve(for: .light)
            }
        }

        public static func resolve(
            isDark: Bool,
            paletteHex: AppThemePaletteHex,
        ) -> Hex {
            Hex(
                background: paletteHex.background,
                surface: paletteHex.surface,
                surfaceElevated: paletteHex.surfaceElevated,
                primaryText: paletteHex.primaryText,
                secondaryText: paletteHex.secondaryText,
                tertiaryText: paletteHex.resolvedTertiaryText(isDark: isDark),
                accent: paletteHex.accent,
                secondaryAccent: paletteHex.secondaryAccent,
                progress: paletteHex.resolvedProgress,
                divider: paletteHex.resolvedDivider(isDark: isDark),
                border: paletteHex.resolvedBorder(isDark: isDark),
                destructive: paletteHex.resolvedDestructive(isDark: isDark),
            )
        }
    }

    private static func color(_ hex: String) -> Color {
        Color(hex: hex) ?? .primary
    }
}

/// Radii / spacing for Phase 1 ink+amp chrome. Continuous rounded rects preferred.
public enum InkAmpMetrics {
    public static let controlRadius: CGFloat = 10
    public static let chipRadius: CGFloat = 12
    public static let cardRadius: CGFloat = 18
    public static let featureCardRadius: CGFloat = 22
    public static let screenInset: CGFloat = 16
    public static let sectionSpacing: CGFloat = 28
    public static let cardPadding: CGFloat = 14
    public static let minHitTarget: CGFloat = 44
}

/// Live app-chrome theme controller backed by `SettingsActor` and mirrored to the
/// shared App Group for Home Screen and CarPlay widgets.
@MainActor
@Observable
public final class AppThemeManager {
    public static let shared = AppThemeManager()

    public private(set) var config: AppThemeConfig = AppThemeConfig()

    @ObservationIgnored private var started = false
    @ObservationIgnored private var observerID: UUID?

    private init() {}

    public var appearanceMode: AppAppearanceMode { config.appearanceMode }
    public var selectedTheme: InkAmpCustomAppTheme { config.resolvedTheme }
    public var allThemes: [InkAmpCustomAppTheme] { config.allThemes }
    public var customThemes: [InkAmpCustomAppTheme] { config.customThemes }
    public var syncWidgetsWithAppTheme: Bool { config.syncWidgetsWithAppTheme }

    public var preferredColorScheme: ColorScheme? {
        switch config.appearanceMode {
            case .system: return nil
            case .light: return .light
            case .dark: return .dark
        }
    }

    public func theme(for colorScheme: ColorScheme) -> InkAmpAppTheme {
        InkAmpAppTheme.resolve(for: colorScheme, config: config)
    }

    public func start() {
        guard !started else { return }
        started = true
        Task {
            await reloadFromSettings(reloadWidgets: false)
            observerID = await SettingsActor.shared.request_notify {
                Task { @MainActor in
                    await AppThemeManager.shared.reloadFromSettings(reloadWidgets: true)
                }
            }
        }
    }

    public func reloadFromSettings(reloadWidgets: Bool = true) async {
        let loaded = await SettingsActor.shared.config.appTheme
        let changed = loaded != config
        config = loaded
        if changed || !reloadWidgets {
            WidgetThemeSnapshotStore.publish(from: loaded, reloadTimelines: reloadWidgets)
        }
    }

    public func setAppearanceMode(_ mode: AppAppearanceMode) {
        guard config.appearanceMode != mode else { return }
        var next = config
        next.appearanceMode = mode
        applyAndPersist(next, reloadWidgets: false)
    }

    public func selectTheme(id: String) {
        guard config.allThemes.contains(where: { $0.id == id }),
            config.selectedThemeID != id
        else { return }
        var next = config
        next.selectedThemeID = id
        applyAndPersist(next, reloadWidgets: true)
    }

    public func setSyncWidgets(_ enabled: Bool) {
        guard config.syncWidgetsWithAppTheme != enabled else { return }
        var next = config
        next.syncWidgetsWithAppTheme = enabled
        applyAndPersist(next, reloadWidgets: true)
    }

    @discardableResult
    public func saveCustomTheme(_ theme: InkAmpCustomAppTheme, selectAfterSave: Bool = true) -> InkAmpCustomAppTheme {
        var sanitized = theme
        let trimmedName = sanitized.name.trimmingCharacters(in: .whitespacesAndNewlines)
        sanitized.name = trimmedName.isEmpty ? "Custom Theme" : trimmedName
        sanitized.isBuiltIn = false

        var next = config
        if let index = next.customThemes.firstIndex(where: { $0.id == sanitized.id }) {
            next.customThemes[index] = sanitized
        } else {
            next.customThemes.append(sanitized)
        }
        if selectAfterSave {
            next.selectedThemeID = sanitized.id
        }
        applyAndPersist(next, reloadWidgets: true)
        return sanitized
    }

    @discardableResult
    public func duplicateTheme(_ source: InkAmpCustomAppTheme, selectAfterDuplicate: Bool = false) -> InkAmpCustomAppTheme {
        let baseName = source.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let existingNames = Set(config.allThemes.map(\.name))
        var candidate = "\(baseName) Copy"
        var counter = 2
        while existingNames.contains(candidate) {
            candidate = "\(baseName) Copy \(counter)"
            counter += 1
        }
        let copy = InkAmpCustomAppTheme(
            id: UUID().uuidString,
            name: candidate,
            isBuiltIn: false,
            light: source.light,
            dark: source.dark,
        )
        return saveCustomTheme(copy, selectAfterSave: selectAfterDuplicate)
    }

    public func renameCustomTheme(id: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            let index = config.customThemes.firstIndex(where: { $0.id == id })
        else { return }
        var next = config
        next.customThemes[index].name = trimmed
        applyAndPersist(next, reloadWidgets: next.selectedThemeID == id)
    }

    public func deleteCustomTheme(id: String) {
        guard config.customThemes.contains(where: { $0.id == id }) else { return }
        var next = config
        next.customThemes.removeAll(where: { $0.id == id })
        if next.selectedThemeID == id {
            next.selectedThemeID = InkAmpCustomAppTheme.classicID
        }
        applyAndPersist(next, reloadWidgets: true)
    }

    public func resetToClassic() {
        var next = config
        next.appearanceMode = .system
        next.selectedThemeID = InkAmpCustomAppTheme.classicID
        applyAndPersist(next, reloadWidgets: true)
    }

    private func applyAndPersist(_ next: AppThemeConfig, reloadWidgets: Bool) {
        config = next
        WidgetThemeSnapshotStore.publish(from: next, reloadTimelines: reloadWidgets)
        Task {
            try? await SettingsActor.shared.updateAppTheme(next)
        }
    }
}

private struct InkAmpAppThemeKey: EnvironmentKey {
    // Theme values are immutable value types; EnvironmentKey requires a static
    // default under strict concurrency.
    nonisolated(unsafe) static let defaultValue = InkAmpAppTheme(colorScheme: .light)
}

extension EnvironmentValues {
    public var inkAmpTheme: InkAmpAppTheme {
        get { self[InkAmpAppThemeKey.self] }
        set { self[InkAmpAppThemeKey.self] = newValue }
    }
}

extension View {
    /// Injects `\.inkAmpTheme` and applies the user's selected theme + appearance mode.
    public func inkAmpAppThemed() -> some View {
        modifier(InkAmpAppThemeEnvironmentModifier())
    }
}

private struct InkAmpAppThemeEnvironmentModifier: ViewModifier {
    @Environment(\.colorScheme) private var systemColorScheme
    private var themeManager = AppThemeManager.shared

    func body(content: Content) -> some View {
        let effectiveScheme = themeManager.preferredColorScheme ?? systemColorScheme
        let theme = themeManager.theme(for: effectiveScheme)
        content
            .environment(\.inkAmpTheme, theme)
            .tint(theme.accent)
            .preferredColorScheme(themeManager.preferredColorScheme)
            .onAppear {
                themeManager.start()
            }
    }
}
#endif
