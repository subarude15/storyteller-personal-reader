import Foundation

/// App-wide appearance mode override (separate from ebook `ReaderTheme`).
public enum AppAppearanceMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
            case .system: return "System"
            case .light: return "Light"
            case .dark: return "Dark"
        }
    }
}

/// Contrast audit result for a single palette variant (light or dark).
public struct AppThemeContrastReport: Equatable, Sendable {
    public let primaryOnBackground: Double
    public let primaryOnSurface: Double
    public let secondaryOnSurface: Double
    public let labelOnAccent: Double

    public static let minimumPrimaryTextContrast: Double = 4.5
    public static let minimumSecondaryTextContrast: Double = 3.0
    public static let minimumAccentLabelContrast: Double = 4.5

    public var isPrimaryReadable: Bool {
        primaryOnBackground >= Self.minimumPrimaryTextContrast
            && primaryOnSurface >= Self.minimumPrimaryTextContrast
    }

    public var isSecondaryReadable: Bool {
        secondaryOnSurface >= Self.minimumSecondaryTextContrast
    }

    public var isAccentLabelReadable: Bool {
        labelOnAccent >= Self.minimumAccentLabelContrast
    }

    public var hasWarnings: Bool {
        !isPrimaryReadable || !isSecondaryReadable || !isAccentLabelReadable
    }

    public var warningSummary: String? {
        var issues: [String] = []
        if !isPrimaryReadable {
            let lowest = min(primaryOnBackground, primaryOnSurface)
            issues.append(String(format: "Primary text contrast is %.1f:1 (aim for 4.5:1+)", lowest))
        }
        if !isSecondaryReadable {
            issues.append(
                String(format: "Secondary text contrast is %.1f:1 (aim for 3.0:1+)", secondaryOnSurface)
            )
        }
        if !isAccentLabelReadable {
            issues.append(
                String(format: "Accent button label contrast is %.1f:1 (aim for 4.5:1+)", labelOnAccent)
            )
        }
        return issues.isEmpty ? nil : issues.joined(separator: " · ")
    }
}

/// Semantic `#RRGGBB` palette for one color scheme (Light or Dark) of an app chrome theme.
public struct AppThemePaletteHex: Codable, Equatable, Hashable, Sendable {
    public var background: String
    public var surface: String
    public var surfaceElevated: String
    public var primaryText: String
    public var secondaryText: String
    public var accent: String
    public var secondaryAccent: String

    // Optional fine-grained overrides; nil derives harmonious values from the core 7 colors.
    public var tertiaryText: String?
    public var progress: String?
    public var divider: String?
    public var border: String?
    public var destructive: String?

    public init(
        background: String,
        surface: String,
        surfaceElevated: String,
        primaryText: String,
        secondaryText: String,
        accent: String,
        secondaryAccent: String,
        tertiaryText: String? = nil,
        progress: String? = nil,
        divider: String? = nil,
        border: String? = nil,
        destructive: String? = nil,
    ) {
        self.background = Self.normalizedHex(background, fallback: "#FFFFFF")
        self.surface = Self.normalizedHex(surface, fallback: "#F5F7F6")
        self.surfaceElevated = Self.normalizedHex(surfaceElevated, fallback: "#FFFFFF")
        self.primaryText = Self.normalizedHex(primaryText, fallback: "#1A1A1A")
        self.secondaryText = Self.normalizedHex(secondaryText, fallback: "#5C5C5C")
        self.accent = Self.normalizedHex(accent, fallback: "#D41F26")
        self.secondaryAccent = Self.normalizedHex(secondaryAccent, fallback: "#95D9C0")
        self.tertiaryText = tertiaryText.map { Self.normalizedHex($0, fallback: "#8A8A8A") }
        self.progress = progress.map { Self.normalizedHex($0, fallback: self.accent) }
        self.divider = divider.map { Self.normalizedHex($0, fallback: "#E6E8E7") }
        self.border = border.map { Self.normalizedHex($0, fallback: "#D8DCDA") }
        self.destructive = destructive.map { Self.normalizedHex($0, fallback: "#D41F26") }
    }

    public func resolvedTertiaryText(isDark: Bool) -> String {
        if let tertiaryText { return tertiaryText }
        let bg = CoverRGB8(hex: surface) ?? (isDark ? CoverRGB8(red: 54, green: 54, blue: 54) : CoverRGB8(red: 245, green: 247, blue: 246))
        let sec = CoverRGB8(hex: secondaryText) ?? (isDark ? CoverRGB8(red: 176, green: 176, blue: 176) : CoverRGB8(red: 92, green: 92, blue: 92))
        return Self.hexString(CoverTintMath.composite(sec, over: bg, opacity: 0.68))
    }

    public var resolvedProgress: String {
        progress ?? accent
    }

    public func resolvedDivider(isDark: Bool) -> String {
        if let divider { return divider }
        let base = CoverRGB8(hex: surface) ?? (isDark ? CoverRGB8(red: 54, green: 54, blue: 54) : CoverRGB8(red: 245, green: 247, blue: 246))
        let target = isDark ? CoverRGB8(red: 255, green: 255, blue: 255) : CoverRGB8(red: 0, green: 0, blue: 0)
        return Self.hexString(CoverTintMath.composite(target, over: base, opacity: isDark ? 0.12 : 0.08))
    }

    public func resolvedBorder(isDark: Bool) -> String {
        if let border { return border }
        let base = CoverRGB8(hex: surface) ?? (isDark ? CoverRGB8(red: 54, green: 54, blue: 54) : CoverRGB8(red: 245, green: 247, blue: 246))
        let target = isDark ? CoverRGB8(red: 255, green: 255, blue: 255) : CoverRGB8(red: 0, green: 0, blue: 0)
        return Self.hexString(CoverTintMath.composite(target, over: base, opacity: isDark ? 0.18 : 0.14))
    }

    public func resolvedDestructive(isDark: Bool) -> String {
        if let destructive { return destructive }
        return isDark ? "#E85A5A" : "#D41F26"
    }

    /// Best high-contrast foreground (`#FFFFFF` or `#111111`) for text/icons rendered on `accent`.
    public var resolvedOnAccentLabel: String {
        guard let accentRGB = CoverRGB8(hex: accent) else { return "#FFFFFF" }
        let whiteContrast = CoverTintMath.contrast(accentRGB, CoverTintMath.onControlLight)
        let darkContrast = CoverTintMath.contrast(accentRGB, CoverTintMath.onControlDark)
        return whiteContrast >= darkContrast ? "#FFFFFF" : "#111111"
    }

    /// Evaluates WCAG contrast ratios for primary text, secondary text, and accent button labels.
    public func contrastReport() -> AppThemeContrastReport {
        let bg = CoverRGB8(hex: background) ?? CoverRGB8(red: 255, green: 255, blue: 255)
        let surf = CoverRGB8(hex: surface) ?? bg
        let prim = CoverRGB8(hex: primaryText) ?? CoverRGB8(red: 26, green: 26, blue: 26)
        let sec = CoverRGB8(hex: secondaryText) ?? CoverRGB8(red: 92, green: 92, blue: 92)
        let acc = CoverRGB8(hex: accent) ?? CoverRGB8(red: 212, green: 31, blue: 38)
        let onAcc = CoverRGB8(hex: resolvedOnAccentLabel) ?? CoverTintMath.onControlLight

        return AppThemeContrastReport(
            primaryOnBackground: CoverTintMath.contrast(prim, bg),
            primaryOnSurface: CoverTintMath.contrast(prim, surf),
            secondaryOnSurface: CoverTintMath.contrast(sec, surf),
            labelOnAccent: CoverTintMath.contrast(onAcc, acc),
        )
    }

    /// Returns a copy whose text colors are adjusted to meet WCAG readability on the chosen surfaces.
    public func fixingTextContrast(isDark: Bool) -> AppThemePaletteHex {
        var copy = self
        let bg = CoverRGB8(hex: background) ?? (isDark ? CoverRGB8(red: 30, green: 30, blue: 30) : CoverRGB8(red: 255, green: 255, blue: 255))
        let surf = CoverRGB8(hex: surface) ?? bg

        let bgLum = CoverTintMath.relativeLuminance(bg)
        let surfLum = CoverTintMath.relativeLuminance(surf)
        let surfaceIsDark = (bgLum + surfLum) / 2.0 < 0.35

        let currentPrimary = CoverRGB8(hex: primaryText) ?? (surfaceIsDark ? CoverRGB8(red: 245, green: 245, blue: 245) : CoverRGB8(red: 26, green: 26, blue: 26))
        if CoverTintMath.contrast(currentPrimary, bg) < AppThemeContrastReport.minimumPrimaryTextContrast
            || CoverTintMath.contrast(currentPrimary, surf) < AppThemeContrastReport.minimumPrimaryTextContrast
        {
            copy.primaryText = surfaceIsDark ? "#F5F5F7" : "#161618"
        }

        let currentSecondary = CoverRGB8(hex: secondaryText) ?? (surfaceIsDark ? CoverRGB8(red: 176, green: 176, blue: 176) : CoverRGB8(red: 92, green: 92, blue: 92))
        if CoverTintMath.contrast(currentSecondary, surf) < AppThemeContrastReport.minimumSecondaryTextContrast {
            copy.secondaryText = surfaceIsDark ? "#B4B8C0" : "#52565E"
        }

        copy.tertiaryText = nil
        return copy
    }

    /// Generates a balanced opposite-scheme counterpart (light -> dark or dark -> light)
    /// preserving the user's accent hue and surface tint character.
    public func derivedCounterpart(toDark: Bool) -> AppThemePaletteHex {
        let accentRGB = CoverRGB8(hex: accent) ?? CoverRGB8(red: 212, green: 31, blue: 38)
        let secondaryRGB = CoverRGB8(hex: secondaryAccent) ?? CoverRGB8(red: 149, green: 217, blue: 192)
        let accentHSB = CoverColorAverager.hsb(
            red: Double(accentRGB.red) / 255.0,
            green: Double(accentRGB.green) / 255.0,
            blue: Double(accentRGB.blue) / 255.0,
        )
        let secondaryHSB = CoverColorAverager.hsb(
            red: Double(secondaryRGB.red) / 255.0,
            green: Double(secondaryRGB.green) / 255.0,
            blue: Double(secondaryRGB.blue) / 255.0,
        )

        if toDark {
            let bg = CoverColorAverager.rgb(CoverHSB(hue: accentHSB.hue, saturation: min(accentHSB.saturation * 0.16, 0.14), brightness: 0.12))
            let surf = CoverColorAverager.rgb(CoverHSB(hue: accentHSB.hue, saturation: min(accentHSB.saturation * 0.18, 0.16), brightness: 0.18))
            let elev = CoverColorAverager.rgb(CoverHSB(hue: accentHSB.hue, saturation: min(accentHSB.saturation * 0.18, 0.16), brightness: 0.24))
            let liftedAccent = CoverColorAverager.rgb(
                CoverHSB(
                    hue: accentHSB.hue,
                    saturation: min(max(accentHSB.saturation, 0.48), 0.85),
                    brightness: max(accentHSB.brightness, 0.86),
                )
            )
            let liftedSecondary = CoverColorAverager.rgb(
                CoverHSB(
                    hue: secondaryHSB.hue,
                    saturation: min(max(secondaryHSB.saturation, 0.35), 0.78),
                    brightness: min(max(secondaryHSB.brightness, 0.65), 0.88),
                )
            )
            return AppThemePaletteHex(
                background: Self.hexString(bg),
                surface: Self.hexString(surf),
                surfaceElevated: Self.hexString(elev),
                primaryText: "#F5F5F7",
                secondaryText: "#AEB3BC",
                accent: Self.hexString(liftedAccent),
                secondaryAccent: Self.hexString(liftedSecondary),
            )
        } else {
            let bg = CoverColorAverager.rgb(CoverHSB(hue: accentHSB.hue, saturation: min(accentHSB.saturation * 0.05, 0.04), brightness: 0.99))
            let surf = CoverColorAverager.rgb(CoverHSB(hue: accentHSB.hue, saturation: min(accentHSB.saturation * 0.09, 0.07), brightness: 0.95))
            let elev = "#FFFFFF"
            let groundedAccent = CoverColorAverager.rgb(
                CoverHSB(
                    hue: accentHSB.hue,
                    saturation: min(max(accentHSB.saturation, 0.55), 0.90),
                    brightness: min(max(accentHSB.brightness, 0.52), 0.78),
                )
            )
            let groundedSecondary = CoverColorAverager.rgb(
                CoverHSB(
                    hue: secondaryHSB.hue,
                    saturation: min(max(secondaryHSB.saturation, 0.35), 0.75),
                    brightness: min(max(secondaryHSB.brightness, 0.55), 0.82),
                )
            )
            return AppThemePaletteHex(
                background: Self.hexString(bg),
                surface: Self.hexString(surf),
                surfaceElevated: elev,
                primaryText: "#18191C",
                secondaryText: "#565B63",
                accent: Self.hexString(groundedAccent),
                secondaryAccent: Self.hexString(groundedSecondary),
            )
        }
    }

    public static func normalizedHex(_ raw: String, fallback: String) -> String {
        guard let rgb = CoverRGB8(hex: raw) else {
            return fallback.uppercased()
        }
        return hexString(rgb)
    }

    public static func hexString(_ rgb: CoverRGB8) -> String {
        String(format: "#%02X%02X%02X", rgb.red, rgb.green, rgb.blue)
    }
}

/// Complete app chrome theme (paired Light + Dark variants).
public struct InkAmpCustomAppTheme: Identifiable, Codable, Equatable, Hashable, Sendable {
    public static let classicID = "builtin.inkamp-classic"

    public var id: String
    public var name: String
    public var isBuiltIn: Bool
    public var light: AppThemePaletteHex
    public var dark: AppThemePaletteHex

    public init(
        id: String = UUID().uuidString,
        name: String,
        isBuiltIn: Bool = false,
        light: AppThemePaletteHex,
        dark: AppThemePaletteHex,
    ) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.light = light
        self.dark = dark
    }

    public func palette(isDark: Bool) -> AppThemePaletteHex {
        isDark ? dark : light
    }

    /// Original ink+amp Classic palette (Blanc/Carmin/Aqua light; Sea Grey/Tangerine/Leaf Green dark).
    public static let classic = InkAmpCustomAppTheme(
        id: classicID,
        name: "ink+amp Classic",
        isBuiltIn: true,
        light: AppThemePaletteHex(
            background: "#FFFFFF",
            surface: "#F5F7F6",
            surfaceElevated: "#FFFFFF",
            primaryText: "#1A1A1A",
            secondaryText: "#5C5C5C",
            accent: "#D41F26",
            secondaryAccent: "#95D9C0",
            tertiaryText: "#8A8A8A",
            progress: "#D41F26",
            divider: "#E6E8E7",
            border: "#D8DCDA",
            destructive: "#D41F26",
        ),
        dark: AppThemePaletteHex(
            background: "#2E2E2E",
            surface: "#363636",
            surfaceElevated: "#454545",
            primaryText: "#F5F5F5",
            secondaryText: "#B0B0B0",
            accent: "#F58F20",
            secondaryAccent: "#467434",
            tertiaryText: "#8A8A8A",
            progress: "#F58F20",
            divider: "#4A4A4A",
            border: "#525252",
            destructive: "#E85A5A",
        ),
    )

    public static let warmPaper = InkAmpCustomAppTheme(
        id: "builtin.warm-paper",
        name: "Warm Paper & Espresso",
        isBuiltIn: true,
        light: AppThemePaletteHex(
            background: "#FAF6EE",
            surface: "#F1E9DA",
            surfaceElevated: "#FFFDF9",
            primaryText: "#231C14",
            secondaryText: "#615344",
            accent: "#B84A27",
            secondaryAccent: "#5B8A72",
        ),
        dark: AppThemePaletteHex(
            background: "#1C1612",
            surface: "#271F1A",
            surfaceElevated: "#342A23",
            primaryText: "#F5EDE1",
            secondaryText: "#B8A896",
            accent: "#E8A44F",
            secondaryAccent: "#6C9A76",
        ),
    )

    public static let midnightOLED = InkAmpCustomAppTheme(
        id: "builtin.midnight-oled",
        name: "Midnight OLED",
        isBuiltIn: true,
        light: AppThemePaletteHex(
            background: "#FFFFFF",
            surface: "#F2F5FA",
            surfaceElevated: "#FFFFFF",
            primaryText: "#11141A",
            secondaryText: "#4F5A6B",
            accent: "#2563EB",
            secondaryAccent: "#0EA5A4",
        ),
        dark: AppThemePaletteHex(
            background: "#000000",
            surface: "#121419",
            surfaceElevated: "#1D212A",
            primaryText: "#F5F7FA",
            secondaryText: "#9AA3B2",
            accent: "#4F8BFF",
            secondaryAccent: "#2DD4BF",
        ),
    )

    public static let forestMoss = InkAmpCustomAppTheme(
        id: "builtin.forest-moss",
        name: "Forest & Moss",
        isBuiltIn: true,
        light: AppThemePaletteHex(
            background: "#F6F8F5",
            surface: "#EBF0E8",
            surfaceElevated: "#FCFDFA",
            primaryText: "#18231A",
            secondaryText: "#4E6152",
            accent: "#246A47",
            secondaryAccent: "#7BBF9E",
        ),
        dark: AppThemePaletteHex(
            background: "#141D17",
            surface: "#1D2A21",
            surfaceElevated: "#28382D",
            primaryText: "#EDF4EE",
            secondaryText: "#9EB3A3",
            accent: "#52C48A",
            secondaryAccent: "#C6A962",
        ),
    )

    public static let nordicSlate = InkAmpCustomAppTheme(
        id: "builtin.nordic-slate",
        name: "Nordic Slate",
        isBuiltIn: true,
        light: AppThemePaletteHex(
            background: "#F6F8FB",
            surface: "#EBF0F6",
            surfaceElevated: "#FFFFFF",
            primaryText: "#17212E",
            secondaryText: "#4E5E73",
            accent: "#3B5BDB",
            secondaryAccent: "#5BC0BE",
        ),
        dark: AppThemePaletteHex(
            background: "#181F29",
            surface: "#222B38",
            surfaceElevated: "#2E394A",
            primaryText: "#EEF3F9",
            secondaryText: "#9AA9BC",
            accent: "#5BC0EB",
            secondaryAccent: "#8E9AAF",
        ),
    )

    public static let sunsetVinyl = InkAmpCustomAppTheme(
        id: "builtin.sunset-vinyl",
        name: "Sunset Vinyl",
        isBuiltIn: true,
        light: AppThemePaletteHex(
            background: "#FDF7F4",
            surface: "#F6EAE4",
            surfaceElevated: "#FFFFFF",
            primaryText: "#26181A",
            secondaryText: "#6B5156",
            accent: "#C93B52",
            secondaryAccent: "#E09738",
        ),
        dark: AppThemePaletteHex(
            background: "#1E151B",
            surface: "#2B1F27",
            surfaceElevated: "#392A34",
            primaryText: "#FAF0F3",
            secondaryText: "#BDA7B0",
            accent: "#FF758F",
            secondaryAccent: "#F4B860",
        ),
    )

    public static let builtInThemes: [InkAmpCustomAppTheme] = [
        .classic,
        .warmPaper,
        .midnightOLED,
        .forestMoss,
        .nordicSlate,
        .sunsetVinyl,
    ]
}

/// Durable user configuration for app-wide appearance and custom chrome themes.
public struct AppThemeConfig: Codable, Equatable, Hashable, Sendable {
    public var appearanceMode: AppAppearanceMode
    public var selectedThemeID: String
    public var customThemes: [InkAmpCustomAppTheme]
    public var syncWidgetsWithAppTheme: Bool

    public init(
        appearanceMode: AppAppearanceMode = .system,
        selectedThemeID: String = InkAmpCustomAppTheme.classicID,
        customThemes: [InkAmpCustomAppTheme] = [],
        syncWidgetsWithAppTheme: Bool = true,
    ) {
        self.appearanceMode = appearanceMode
        self.selectedThemeID = selectedThemeID
        self.customThemes = customThemes
        self.syncWidgetsWithAppTheme = syncWidgetsWithAppTheme
    }

    public init(from decoder: Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        appearanceMode =
            (try? container?.decodeIfPresent(AppAppearanceMode.self, forKey: .appearanceMode))
            ?? .system
        selectedThemeID =
            (try? container?.decodeIfPresent(String.self, forKey: .selectedThemeID))
            ?? InkAmpCustomAppTheme.classicID
        customThemes =
            (try? container?.decodeIfPresent([InkAmpCustomAppTheme].self, forKey: .customThemes))
            ?? []
        syncWidgetsWithAppTheme =
            (try? container?.decodeIfPresent(Bool.self, forKey: .syncWidgetsWithAppTheme))
            ?? true
    }

    private enum CodingKeys: String, CodingKey {
        case appearanceMode
        case selectedThemeID
        case customThemes
        case syncWidgetsWithAppTheme
    }

    public var allThemes: [InkAmpCustomAppTheme] {
        InkAmpCustomAppTheme.builtInThemes + customThemes
    }

    public var resolvedTheme: InkAmpCustomAppTheme {
        allThemes.first(where: { $0.id == selectedThemeID }) ?? .classic
    }
}
