import Foundation
import SilveranAppleKit
import SilveranAppleWidgets
import SilveranKit
import SwiftUI
import Testing

@Suite("InkAmpAppTheme")
struct InkAmpAppThemeTests {
    @Test func brandPaletteConstantsMatchApprovedHex() {
        #expect(InkAmpBrandPalette.aqua == "#95D9C0")
        #expect(InkAmpBrandPalette.blanc == "#FFFFFF")
        #expect(InkAmpBrandPalette.carmin == "#D41F26")
        #expect(InkAmpBrandPalette.tangerine == "#F58F20")
        #expect(InkAmpBrandPalette.leafGreen == "#467434")
        #expect(InkAmpBrandPalette.seaGrey == "#363636")
    }

    @Test func widgetPaletteAliasesStayAlignedWithBrandPalette() {
        #expect(InkAmpContinueWidgetPalette.Light.aqua == InkAmpBrandPalette.aqua)
        #expect(InkAmpContinueWidgetPalette.Light.blanc == InkAmpBrandPalette.blanc)
        #expect(InkAmpContinueWidgetPalette.Light.carmin == InkAmpBrandPalette.carmin)
        #expect(InkAmpContinueWidgetPalette.Dark.tangerine == InkAmpBrandPalette.tangerine)
        #expect(InkAmpContinueWidgetPalette.Dark.leafGreen == InkAmpBrandPalette.leafGreen)
        #expect(InkAmpContinueWidgetPalette.Dark.seaGrey == InkAmpBrandPalette.seaGrey)
    }

    @Test func lightSemanticAccentsUseCarminAndAqua() {
        let hex = InkAmpAppPalette.Hex.resolve(for: .light)
        #expect(hex.background == InkAmpBrandPalette.blanc)
        #expect(hex.surfaceElevated == InkAmpBrandPalette.blanc)
        #expect(hex.accent == InkAmpBrandPalette.carmin)
        #expect(hex.secondaryAccent == InkAmpBrandPalette.aqua)
        #expect(hex.progress == InkAmpBrandPalette.carmin)
        #expect(hex.primaryText == InkAmpContinueWidgetPalette.Light.primaryText)
        #expect(hex.secondaryText == InkAmpContinueWidgetPalette.Light.secondaryText)
        #expect(!hex.destructive.isEmpty)
        #expect(!hex.divider.isEmpty)
        #expect(!hex.border.isEmpty)
        #expect(!hex.surface.isEmpty)
        #expect(!hex.tertiaryText.isEmpty)
    }

    @Test func darkSemanticAccentsUseTangerineAndLeafGreen() {
        let hex = InkAmpAppPalette.Hex.resolve(for: .dark)
        #expect(hex.surface == InkAmpBrandPalette.seaGrey)
        #expect(hex.accent == InkAmpBrandPalette.tangerine)
        #expect(hex.secondaryAccent == InkAmpBrandPalette.leafGreen)
        #expect(hex.progress == InkAmpBrandPalette.tangerine)
        #expect(hex.primaryText == InkAmpContinueWidgetPalette.Dark.primaryText)
        #expect(hex.secondaryText == InkAmpContinueWidgetPalette.Dark.secondaryText)
    }

    @MainActor
    @Test func themeSelectionFollowsColorScheme() {
        let light = InkAmpAppTheme.resolve(for: .light)
        let dark = InkAmpAppTheme.resolve(for: .dark)
        #expect(light.colorScheme == .light)
        #expect(dark.colorScheme == .dark)
        #expect(light.isDark == false)
        #expect(dark.isDark == true)

        let lightHex = InkAmpAppPalette.Hex.resolve(for: .light)
        let darkHex = InkAmpAppPalette.Hex.resolve(for: .dark)
        #expect(lightHex.accent != darkHex.accent)
        #expect(lightHex.accent == InkAmpBrandPalette.carmin)
        #expect(darkHex.accent == InkAmpBrandPalette.tangerine)
    }

    @Test func requiredSemanticRolesExist() {
        let roles = [
            "background",
            "surface",
            "surfaceElevated",
            "primaryText",
            "secondaryText",
            "tertiaryText",
            "accent",
            "secondaryAccent",
            "progress",
            "divider",
            "border",
            "destructive",
        ]
        let light = InkAmpAppPalette.Hex.resolve(for: .light)
        let mirror = Mirror(reflecting: light)
        let names = Set(mirror.children.compactMap(\.label))
        for role in roles {
            #expect(names.contains(role), "Missing semantic role \(role)")
        }
    }

    @Test func progressBarFillWidthHidesAccentAtZero() {
        let total: CGFloat = 200
        #expect(InkAmpProgressBar.fillWidth(progress: 0, totalWidth: total) == 0)
        #expect(InkAmpProgressBar.fillWidth(progress: -0.5, totalWidth: total) == 0)
        #expect(InkAmpProgressBar.fillWidth(progress: 0.25, totalWidth: total) == 50)
        #expect(InkAmpProgressBar.fillWidth(progress: 1, totalWidth: total) == total)
        #expect(InkAmpProgressBar.fillWidth(progress: 1.5, totalWidth: total) == total)
    }

    @Test func playerAccentResolvesToCarminInLight() {
        let hex = InkAmpAppPalette.Hex.resolve(for: .light)
        #expect(hex.accent == InkAmpBrandPalette.carmin)
        #expect(hex.progress == InkAmpBrandPalette.carmin)
        #expect(hex.accent == "#D41F26")
    }

    @Test func playerAccentResolvesToTangerineInDark() {
        let hex = InkAmpAppPalette.Hex.resolve(for: .dark)
        #expect(hex.accent == InkAmpBrandPalette.tangerine)
        #expect(hex.progress == InkAmpBrandPalette.tangerine)
        #expect(hex.accent == "#F58F20")
    }

    @Test func playerSecondaryAccentResolvesByScheme() {
        let light = InkAmpAppPalette.Hex.resolve(for: .light)
        let dark = InkAmpAppPalette.Hex.resolve(for: .dark)
        #expect(light.secondaryAccent == InkAmpBrandPalette.aqua)
        #expect(dark.secondaryAccent == InkAmpBrandPalette.leafGreen)
        #expect(light.secondaryAccent == "#95D9C0")
        #expect(dark.secondaryAccent == "#467434")
    }

    @Test func playerControlMetricsStayTappable() {
        #expect(InkAmpPlayerMetrics.playButtonSize >= 56)
        #expect(InkAmpPlayerMetrics.playButtonSize <= 72)
        #expect(InkAmpPlayerMetrics.skipButtonSize >= 44)
        #expect(InkAmpPlayerMetrics.chapterButtonSize >= 44)
        #expect(InkAmpPlayerMetrics.coverWidthFraction >= 0.48)
        #expect(InkAmpPlayerMetrics.coverWidthFraction <= 0.60)
        #expect(InkAmpPlayerMetrics.coverCornerRadius > 0)
        #expect(InkAmpPlayerMetrics.optionCornerRadius == InkAmpMetrics.controlRadius)
    }

    @Test func playerSecondaryControlHitTargetMeetsMinimum() {
        #expect(InkAmpMetrics.minHitTarget >= 44)
        #expect(InkAmpPlayerMetrics.secondaryControlHitTarget == InkAmpMetrics.minHitTarget)
        #expect(InkAmpPlayerMetrics.secondaryControlHitTarget >= 44)
        #expect(
            InkAmpPlayerMetrics.secondaryControlVisualSize
                <= InkAmpPlayerMetrics.secondaryControlHitTarget
        )
        #expect(
            max(
                InkAmpPlayerMetrics.secondaryControlVisualSize,
                InkAmpPlayerMetrics.secondaryControlHitTarget,
            ) >= 44
        )
    }

    @Test func builtInPresetsMeetContrastStandards() {
        #expect(InkAmpCustomAppTheme.builtInThemes.count >= 6)
        #expect(InkAmpCustomAppTheme.classic.light.accent == InkAmpBrandPalette.carmin)
        #expect(InkAmpCustomAppTheme.classic.dark.accent == InkAmpBrandPalette.tangerine)
        for preset in InkAmpCustomAppTheme.builtInThemes {
            let lightReport = preset.light.contrastReport()
            let darkReport = preset.dark.contrastReport()
            #expect(!lightReport.hasWarnings, "Light preset \(preset.name) contrast warning: \(lightReport.warningSummary ?? "")")
            #expect(!darkReport.hasWarnings, "Dark preset \(preset.name) contrast warning: \(darkReport.warningSummary ?? "")")
        }
    }

    @Test func contrastFixerRepairsUnreadableText() {
        let badLight = AppThemePaletteHex(
            background: "#FFFFFF",
            surface: "#F5F7F6",
            surfaceElevated: "#FFFFFF",
            primaryText: "#EAEAEA",
            secondaryText: "#F0F0F0",
            accent: "#2563EB",
            secondaryAccent: "#0EA5A4",
        )
        #expect(badLight.contrastReport().hasWarnings)
        let fixed = badLight.fixingTextContrast(isDark: false)
        #expect(!fixed.contrastReport().hasWarnings)
    }

    @Test func derivedCounterpartGeneratesReadableOppositeScheme() {
        let light = InkAmpCustomAppTheme.forestMoss.light
        let derivedDark = light.derivedCounterpart(toDark: true)
        #expect(derivedDark.contrastReport().isPrimaryReadable)
        #expect(derivedDark.contrastReport().isSecondaryReadable)

        let dark = InkAmpCustomAppTheme.sunsetVinyl.dark
        let derivedLight = dark.derivedCounterpart(toDark: false)
        #expect(derivedLight.contrastReport().isPrimaryReadable)
        #expect(derivedLight.contrastReport().isSecondaryReadable)
    }

    @Test func appThemeConfigResolvesCustomThemesAndDecodesLegacyConfig() throws {
        let custom = InkAmpCustomAppTheme(
            id: "custom.midnight-berry",
            name: "Midnight Berry",
            light: InkAmpCustomAppTheme.classic.light,
            dark: AppThemePaletteHex(
                background: "#120F16",
                surface: "#1E1926",
                surfaceElevated: "#2A2334",
                primaryText: "#F5F0FA",
                secondaryText: "#B4A8C4",
                accent: "#C084FC",
                secondaryAccent: "#38BDF8",
            ),
        )
        let config = AppThemeConfig(
            appearanceMode: .dark,
            selectedThemeID: custom.id,
            customThemes: [custom],
            syncWidgetsWithAppTheme: true,
        )
        let global = SilveranGlobalConfig(appTheme: config)
        let encoded = try JSONEncoder().encode(global)
        let decoded = try JSONDecoder().decode(SilveranGlobalConfig.self, from: encoded)
        #expect(decoded.appTheme == config)
        #expect(decoded.appTheme.resolvedTheme.id == custom.id)

        let resolvedDark = InkAmpAppTheme.resolve(for: .dark, config: decoded.appTheme)
        #expect(resolvedDark.isDark)

        // Legacy JSON without `appTheme` key must decode cleanly to defaults.
        let legacyJSON = Data("{}".utf8)
        let legacyDecoded = try JSONDecoder().decode(SilveranGlobalConfig.self, from: legacyJSON)
        #expect(legacyDecoded.appTheme == AppThemeConfig())
        #expect(legacyDecoded.appTheme.resolvedTheme.id == InkAmpCustomAppTheme.classicID)
    }

    @Test func widgetThemeSnapshotStorePublishesAndFallsBackWhenDisabled() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("inkamp-widget-theme-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let enabledConfig = AppThemeConfig(
            appearanceMode: .system,
            selectedThemeID: InkAmpCustomAppTheme.midnightOLED.id,
            customThemes: [],
            syncWidgetsWithAppTheme: true,
        )
        let published = WidgetThemeSnapshotStore.publish(
            from: enabledConfig,
            containerURL: tempDir,
            reloadTimelines: false,
        )
        #expect(published)

        let darkResolved = WidgetThemeSnapshotStore.resolvedWidgetPalette(
            for: .dark,
            containerURL: tempDir,
        )
        #expect(darkResolved.isCustomTheme)
        #expect(darkResolved.accent == InkAmpCustomAppTheme.midnightOLED.dark.accent)
        #expect(darkResolved.canvas == "#000000")

        var disabledConfig = enabledConfig
        disabledConfig.syncWidgetsWithAppTheme = false
        WidgetThemeSnapshotStore.publish(
            from: disabledConfig,
            containerURL: tempDir,
            reloadTimelines: false,
        )
        let fallback = WidgetThemeSnapshotStore.resolvedWidgetPalette(
            for: .dark,
            containerURL: tempDir,
        )
        #expect(!fallback.isCustomTheme)
        #expect(fallback.accent == InkAmpBrandPalette.tangerine)
    }

    @MainActor
    @Test func resolveUsesTheSelectedAppTheme() {
        let manager = AppThemeManager.shared
        manager.resetToClassic()
        defer { manager.resetToClassic() }

        manager.selectTheme(id: InkAmpCustomAppTheme.midnightOLED.id)
        let expected = manager.theme(for: .light)
        let resolved = InkAmpAppTheme.resolve(for: .light)
        #expect(resolved == expected)
        #expect(resolved != InkAmpAppTheme(colorScheme: .light))
    }
}
