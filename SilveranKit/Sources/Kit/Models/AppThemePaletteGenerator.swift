import Foundation

/// Seed colors extracted from a screenshot or photo for theme generation.
public struct AppThemeImageSeeds: Equatable, Sendable {
    public let accent: CoverRGB8
    public let secondaryAccent: CoverRGB8?
    /// True when the image had too little usable color and a fallback seed was used.
    public let usedLowColorFallback: Bool

    public init(accent: CoverRGB8, secondaryAccent: CoverRGB8?, usedLowColorFallback: Bool) {
        self.accent = accent
        self.secondaryAccent = secondaryAccent
        self.usedLowColorFallback = usedLowColorFallback
    }
}

/// Builds a cohesive Light + Dark app-chrome theme from one or two seed colors,
/// or from sampled screenshot/photo pixels. Pure and platform-free.
public enum AppThemePaletteGenerator {
    public static let imageSampleSide = 32
    /// Fallback seed when an image is mostly gray, black, or white.
    public static let fallbackAccent = CoverRGB8(red: 0x3B, green: 0x5B, blue: 0xDB)

    private static let hueBucketCount = 12
    private static let minimumSaturation = 0.15
    private static let minimumColorfulCoverage = 0.04
    private static let minimumSecondaryHueDistance = 0.08
    private static let minimumSecondaryWeightRatio = 0.18

    /// Extracts a dominant accent and an optional distinct secondary hue from sampled pixels.
    public static func seeds(rgbaPixels: [UInt8]) -> AppThemeImageSeeds {
        guard let primary = CoverTintMath.dominantHSB(rgbaPixels: rgbaPixels) else {
            return AppThemeImageSeeds(
                accent: fallbackAccent,
                secondaryAccent: nil,
                usedLowColorFallback: true,
            )
        }
        let secondary = secondaryHSB(rgbaPixels: rgbaPixels, excluding: primary)
        return AppThemeImageSeeds(
            accent: CoverColorAverager.rgb(primary),
            secondaryAccent: secondary.map(CoverColorAverager.rgb),
            usedLowColorFallback: false,
        )
    }

    /// Generates a complete custom theme from one seed, or from two when `secondary` is set.
    public static func theme(
        name: String,
        accent: CoverRGB8,
        secondary: CoverRGB8? = nil,
        id: String = UUID().uuidString,
    ) -> InkAmpCustomAppTheme {
        let accentHSB = hsb(of: accent)
        let secondaryHSB = secondary.map(hsb(of:)) ?? analogousSecondary(from: accentHSB)
        let light = palette(accent: accentHSB, secondary: secondaryHSB, isDark: false)
        let dark = palette(accent: accentHSB, secondary: secondaryHSB, isDark: true)
        return InkAmpCustomAppTheme(
            id: id,
            name: name,
            isBuiltIn: false,
            light: light,
            dark: dark,
        )
    }

    public static func theme(
        name: String,
        accentHex: String,
        secondaryHex: String? = nil,
        id: String = UUID().uuidString,
    ) -> InkAmpCustomAppTheme? {
        guard let accent = CoverRGB8(hex: accentHex) else { return nil }
        let secondary = secondaryHex.flatMap(CoverRGB8.init(hex:))
        return theme(name: name, accent: accent, secondary: secondary, id: id)
    }

    public static func theme(
        fromRGBA rgbaPixels: [UInt8],
        name: String,
        id: String = UUID().uuidString,
    ) -> (theme: InkAmpCustomAppTheme, seeds: AppThemeImageSeeds) {
        let extracted = seeds(rgbaPixels: rgbaPixels)
        let generated = theme(
            name: name,
            accent: extracted.accent,
            secondary: extracted.secondaryAccent,
            id: id,
        )
        return (generated, extracted)
    }

    // MARK: - Palette construction

    private static func palette(
        accent: CoverHSB,
        secondary: CoverHSB,
        isDark: Bool,
    ) -> AppThemePaletteHex {
        let background: CoverRGB8
        let surface: CoverRGB8
        let elevated: CoverRGB8
        let primaryText: String
        let secondaryText: String

        if isDark {
            background = CoverColorAverager.rgb(
                CoverHSB(
                    hue: accent.hue,
                    saturation: min(accent.saturation * 0.16, 0.14),
                    brightness: 0.12,
                )
            )
            surface = CoverColorAverager.rgb(
                CoverHSB(
                    hue: accent.hue,
                    saturation: min(accent.saturation * 0.18, 0.16),
                    brightness: 0.18,
                )
            )
            elevated = CoverColorAverager.rgb(
                CoverHSB(
                    hue: accent.hue,
                    saturation: min(accent.saturation * 0.18, 0.16),
                    brightness: 0.24,
                )
            )
            primaryText = "#F5F5F7"
            secondaryText = "#AEB3BC"
        } else {
            background = CoverColorAverager.rgb(
                CoverHSB(
                    hue: accent.hue,
                    saturation: min(accent.saturation * 0.05, 0.04),
                    brightness: 0.99,
                )
            )
            surface = CoverColorAverager.rgb(
                CoverHSB(
                    hue: accent.hue,
                    saturation: min(accent.saturation * 0.09, 0.07),
                    brightness: 0.95,
                )
            )
            elevated = CoverRGB8(red: 255, green: 255, blue: 255)
            primaryText = "#18191C"
            secondaryText = "#565B63"
        }

        let resolvedAccent = readableAccent(
            accessibleAccent(
                CoverColorAverager.rgb(groundedOrLifted(accent, isDark: isDark, secondary: false)),
                isDark: isDark,
            ),
            on: [background, surface, elevated],
            labels: isDark ? [background, elevated] : [elevated],
            isDark: isDark,
        )
        let resolvedSecondary = readableHighlight(
            accessibleAccent(
                CoverColorAverager.rgb(groundedOrLifted(secondary, isDark: isDark, secondary: true)),
                isDark: isDark,
            ),
            on: surface,
            isDark: isDark,
        )

        return AppThemePaletteHex(
            background: AppThemePaletteHex.hexString(background),
            surface: AppThemePaletteHex.hexString(surface),
            surfaceElevated: AppThemePaletteHex.hexString(elevated),
            primaryText: primaryText,
            secondaryText: secondaryText,
            accent: AppThemePaletteHex.hexString(resolvedAccent),
            secondaryAccent: AppThemePaletteHex.hexString(resolvedSecondary),
        ).fixingTextContrast(isDark: isDark)
    }

    private static func groundedOrLifted(
        _ seed: CoverHSB,
        isDark: Bool,
        secondary: Bool,
    ) -> CoverHSB {
        if isDark {
            return CoverHSB(
                hue: seed.hue,
                saturation: secondary
                    ? min(max(seed.saturation, 0.35), 0.78)
                    : min(max(seed.saturation, 0.48), 0.85),
                brightness: secondary
                    ? min(max(seed.brightness, 0.65), 0.88)
                    : max(seed.brightness, 0.86),
            )
        }
        return CoverHSB(
            hue: seed.hue,
            saturation: secondary
                ? min(max(seed.saturation, 0.35), 0.75)
                : min(max(seed.saturation, 0.55), 0.90),
            brightness: secondary
                ? min(max(seed.brightness, 0.55), 0.82)
                : min(max(seed.brightness, 0.52), 0.78),
        )
    }

    /// Walks brightness, then saturation, until the secondary accent is readable on the card surface.
    private static func readableHighlight(
        _ rgb: CoverRGB8,
        on surface: CoverRGB8,
        isDark: Bool,
    ) -> CoverRGB8 {
        let target = 4.5
        if CoverTintMath.contrast(rgb, surface) >= target { return rgb }
        let seed = hsb(of: rgb)
        let brightnessStep = isDark ? 0.02 : -0.02
        var best = rgb
        var bestContrast = CoverTintMath.contrast(rgb, surface)
        var brightness = seed.brightness
        var saturation = seed.saturation

        func consider(_ candidate: CoverRGB8) -> Bool {
            let value = CoverTintMath.contrast(candidate, surface)
            if value > bestContrast {
                best = candidate
                bestContrast = value
            }
            return value >= target
        }

        for _ in 0..<40 {
            brightness = min(max(brightness + brightnessStep, 0.08), 0.98)
            let candidate = CoverColorAverager.rgb(
                CoverHSB(hue: seed.hue, saturation: saturation, brightness: brightness)
            )
            if consider(candidate) { return candidate }
        }
        for _ in 0..<40 {
            saturation = max(saturation - 0.02, 0)
            let candidate = CoverColorAverager.rgb(
                CoverHSB(hue: seed.hue, saturation: saturation, brightness: brightness)
            )
            if consider(candidate) { return candidate }
        }
        return best
    }

    /// Keeps the accent readable as text and tint on the app surfaces, and as a
    /// filled control under the label colors the chrome actually draws.
    private static func readableAccent(
        _ rgb: CoverRGB8,
        on surfaces: [CoverRGB8],
        labels: [CoverRGB8],
        isDark: Bool,
    ) -> CoverRGB8 {
        let target = 4.5
        func worstContrast(_ candidate: CoverRGB8) -> Double {
            let surface = surfaces.map { CoverTintMath.contrast(candidate, $0) }.min() ?? 0
            let label = labels.map { CoverTintMath.contrast($0, candidate) }.min() ?? 0
            return min(surface, label)
        }
        func acceptable(_ candidate: CoverRGB8) -> Bool {
            CoverTintMath.onControl(for: candidate) != nil && worstContrast(candidate) >= target
        }
        if acceptable(rgb) { return rgb }

        let seed = hsb(of: rgb)
        let brightnessStep = isDark ? 0.02 : -0.02
        var best = rgb
        var bestContrast = worstContrast(rgb)
        var brightness = seed.brightness
        var saturation = seed.saturation

        func consider(_ candidate: CoverRGB8) -> Bool {
            guard CoverTintMath.onControl(for: candidate) != nil else { return false }
            let value = worstContrast(candidate)
            if value > bestContrast {
                best = candidate
                bestContrast = value
            }
            return value >= target
        }

        for _ in 0..<40 {
            brightness = min(max(brightness + brightnessStep, 0.08), 0.98)
            let candidate = CoverColorAverager.rgb(
                CoverHSB(hue: seed.hue, saturation: saturation, brightness: brightness)
            )
            if consider(candidate) { return candidate }
        }
        for _ in 0..<40 {
            saturation = max(saturation - 0.02, 0)
            let candidate = CoverColorAverager.rgb(
                CoverHSB(hue: seed.hue, saturation: saturation, brightness: brightness)
            )
            if consider(candidate) { return candidate }
        }
        return best
    }

    /// Walks brightness until white or near-black labels meet WCAG on the accent.
    private static func accessibleAccent(_ rgb: CoverRGB8, isDark: Bool) -> CoverRGB8 {
        if CoverTintMath.onControl(for: rgb) != nil { return rgb }
        let seed = hsb(of: rgb)
        let step = isDark ? 0.02 : -0.02
        var brightness = seed.brightness
        for _ in 0..<40 {
            brightness = min(max(brightness + step, 0.08), 0.98)
            let candidate = CoverColorAverager.rgb(
                CoverHSB(
                    hue: seed.hue,
                    saturation: max(seed.saturation, 0.45),
                    brightness: brightness,
                )
            )
            if CoverTintMath.onControl(for: candidate) != nil { return candidate }
        }
        return isDark
            ? CoverRGB8(red: 0xF5, green: 0xF5, blue: 0xF7)
            : CoverRGB8(red: 0x18, green: 0x19, blue: 0x1C)
    }

    private static func analogousSecondary(from accent: CoverHSB) -> CoverHSB {
        var hue = accent.hue + 0.083
        if hue >= 1 { hue -= 1 }
        return CoverHSB(
            hue: hue,
            saturation: min(max(accent.saturation * 0.72, 0.32), 0.70),
            brightness: min(max(accent.brightness, 0.55), 0.82),
        )
    }

    // MARK: - Second hue

    private static func secondaryHSB(rgbaPixels: [UInt8], excluding primary: CoverHSB) -> CoverHSB? {
        guard !rgbaPixels.isEmpty, rgbaPixels.count.isMultiple(of: 4) else { return nil }

        var weights = [Double](repeating: 0, count: hueBucketCount)
        var sinSums = [Double](repeating: 0, count: hueBucketCount)
        var cosSums = [Double](repeating: 0, count: hueBucketCount)
        var saturationSums = [Double](repeating: 0, count: hueBucketCount)
        var brightnessSums = [Double](repeating: 0, count: hueBucketCount)
        var opaqueCount = 0.0
        var colorfulCount = 0.0

        for offset in stride(from: 0, to: rgbaPixels.count, by: 4) {
            let alpha = Double(rgbaPixels[offset + 3]) / 255
            guard alpha > 0.05 else { continue }
            opaqueCount += alpha
            let sample = CoverColorAverager.hsb(
                red: Double(rgbaPixels[offset]) / 255,
                green: Double(rgbaPixels[offset + 1]) / 255,
                blue: Double(rgbaPixels[offset + 2]) / 255,
            )
            guard sample.saturation >= minimumSaturation,
                sample.brightness >= 0.12,
                !(sample.brightness > 0.96 && sample.saturation < 0.22)
            else { continue }

            colorfulCount += alpha
            let weight = sample.saturation * alpha
            let bucket = min(Int(sample.hue * Double(hueBucketCount)), hueBucketCount - 1)
            let angle = sample.hue * 2 * .pi
            weights[bucket] += weight
            sinSums[bucket] += sin(angle) * weight
            cosSums[bucket] += cos(angle) * weight
            saturationSums[bucket] += sample.saturation * weight
            brightnessSums[bucket] += sample.brightness * weight
        }

        guard opaqueCount > 0,
            colorfulCount / opaqueCount >= minimumColorfulCoverage,
            let best = weights.indices.max(by: { weights[$0] < weights[$1] }),
            weights[best] > 0
        else { return nil }

        let ranked = weights.indices.sorted { weights[$0] > weights[$1] }
        for bucket in ranked where bucket != best {
            guard weights[bucket] >= weights[best] * minimumSecondaryWeightRatio else { break }
            var hue = atan2(sinSums[bucket], cosSums[bucket]) / (2 * .pi)
            if hue < 0 { hue += 1 }
            guard hueDistance(hue, primary.hue) >= minimumSecondaryHueDistance else { continue }
            return CoverHSB(
                hue: clamp01(hue),
                saturation: clamp01(saturationSums[bucket] / weights[bucket]),
                brightness: clamp01(brightnessSums[bucket] / weights[bucket]),
            )
        }
        return nil
    }

    private static func hueDistance(_ first: Double, _ second: Double) -> Double {
        let delta = abs(first - second)
        return min(delta, 1 - delta)
    }

    private static func hsb(of rgb: CoverRGB8) -> CoverHSB {
        CoverColorAverager.hsb(
            red: Double(rgb.red) / 255,
            green: Double(rgb.green) / 255,
            blue: Double(rgb.blue) / 255,
        )
    }

    private static func clamp01(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }
}
