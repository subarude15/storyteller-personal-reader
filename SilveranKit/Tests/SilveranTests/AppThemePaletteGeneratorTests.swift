import CoreGraphics
import Foundation
import Testing

@testable import SilveranKit

#if canImport(AppKit)
import AppKit
@testable import SilveranAppleKit
#endif

@Suite("AppThemePaletteGenerator")
struct AppThemePaletteGeneratorTests {
    private func solidPixels(_ red: UInt8, _ green: UInt8, _ blue: UInt8, alpha: UInt8 = 255) -> [UInt8] {
        let side = AppThemePaletteGenerator.imageSampleSide
        return Array(repeating: [red, green, blue, alpha], count: side * side).flatMap { $0 }
    }

    private func splitPixels(
        left: (UInt8, UInt8, UInt8),
        right: (UInt8, UInt8, UInt8),
    ) -> [UInt8] {
        let side = AppThemePaletteGenerator.imageSampleSide
        var pixels: [UInt8] = []
        pixels.reserveCapacity(side * side * 4)
        for _ in 0..<side {
            for x in 0..<side {
                let color = x < side / 2 ? left : right
                pixels.append(contentsOf: [color.0, color.1, color.2, 255])
            }
        }
        return pixels
    }

    @Test func oneSeedGeneratesReadableLightAndDarkPalettes() throws {
        let theme = try #require(
            AppThemePaletteGenerator.theme(name: "Harbor", accentHex: "#2563EB")
        )
        #expect(theme.isBuiltIn == false)
        #expect(!theme.light.contrastReport().hasWarnings)
        #expect(!theme.dark.contrastReport().hasWarnings)
        #expect(theme.light.accent != theme.light.secondaryAccent)
        #expect(theme.dark.background != theme.light.background)
        let darkSurface = try #require(CoverRGB8(hex: theme.dark.surface))
        let darkSecondary = try #require(CoverRGB8(hex: theme.dark.secondaryAccent))
        #expect(CoverTintMath.contrast(darkSecondary, darkSurface) >= 4.5)
        expectAccentReadable(theme.light, isDark: false, seed: "#2563EB")
        expectAccentReadable(theme.dark, isDark: true, seed: "#2563EB")
    }

    @Test func yellowAndBlueSeedsKeepAccentsReadableOnSurfaces() throws {
        for hex in ["#FFFF00", "#0000FF", "#F0E68C"] {
            let theme = try #require(AppThemePaletteGenerator.theme(name: hex, accentHex: hex))
            #expect(!theme.light.contrastReport().hasWarnings)
            #expect(!theme.dark.contrastReport().hasWarnings)
            expectAccentReadable(theme.light, isDark: false, seed: hex)
            expectAccentReadable(theme.dark, isDark: true, seed: hex)
        }
    }

    @Test func twoSeedsKeepTheSecondColorAsSecondaryAccent() throws {
        let theme = AppThemePaletteGenerator.theme(
            name: "Vinyl",
            accent: CoverRGB8(red: 0xC9, green: 0x3B, blue: 0x52),
            secondary: CoverRGB8(red: 0xE0, green: 0x97, blue: 0x38),
        )
        #expect(!theme.light.contrastReport().hasWarnings)
        #expect(!theme.dark.contrastReport().hasWarnings)

        let lightSecondary = try #require(CoverRGB8(hex: theme.light.secondaryAccent))
        let lightHSB = CoverColorAverager.hsb(
            red: Double(lightSecondary.red) / 255,
            green: Double(lightSecondary.green) / 255,
            blue: Double(lightSecondary.blue) / 255,
        )
        // Gold sits near hue 0.10; allow the generator's brightness/saturation walk.
        #expect(lightHSB.hue > 0.05 && lightHSB.hue < 0.18)
    }

    @Test func colorfulImageYieldsADominantSeed() {
        let seeds = AppThemePaletteGenerator.seeds(rgbaPixels: solidPixels(20, 90, 200))
        #expect(!seeds.usedLowColorFallback)
        #expect(seeds.accent.blue > seeds.accent.red)
        #expect(seeds.accent.blue > seeds.accent.green)
    }

    @Test func twoHueImageExtractsADistinctSecondarySeed() throws {
        let seeds = AppThemePaletteGenerator.seeds(
            rgbaPixels: splitPixels(left: (220, 40, 50), right: (30, 160, 90))
        )
        #expect(!seeds.usedLowColorFallback)
        let secondary = try #require(seeds.secondaryAccent)
        #expect(secondary != seeds.accent)
    }

    @Test func grayscaleImageFallsBackToAReadableTheme() {
        let generated = AppThemePaletteGenerator.theme(
            fromRGBA: solidPixels(128, 128, 128),
            name: "Neutral",
        )
        #expect(generated.seeds.usedLowColorFallback)
        #expect(generated.seeds.accent == AppThemePaletteGenerator.fallbackAccent)
        #expect(!generated.theme.light.contrastReport().hasWarnings)
        #expect(!generated.theme.dark.contrastReport().hasWarnings)
    }

    @Test func generatedThemesDoNotMutateBuiltInPresets() {
        let before = InkAmpCustomAppTheme.builtInThemes
        _ = AppThemePaletteGenerator.theme(
            name: "Scratch",
            accent: CoverRGB8(red: 0xE8, green: 0x5D, blue: 0x04),
        )
        #expect(InkAmpCustomAppTheme.builtInThemes == before)
        #expect(InkAmpCustomAppTheme.classic.light.accent == "#D41F26")
    }

    @Test func severalSeedColorsStayReadable() {
        let seeds = ["#D41F26", "#F58F20", "#2563EB", "#246A47", "#7C3AED", "#0EA5A4", "#C93B52", "#111111", "#F5F5F7"]
        for hex in seeds {
            let theme = AppThemePaletteGenerator.theme(
                name: hex,
                accent: CoverRGB8(hex: hex) ?? .init(red: 0, green: 0, blue: 0),
            )
            #expect(!theme.light.contrastReport().hasWarnings, "Light \(hex): \(theme.light.contrastReport().warningSummary ?? "")")
            #expect(!theme.dark.contrastReport().hasWarnings, "Dark \(hex): \(theme.dark.contrastReport().warningSummary ?? "")")
            let darkSurface = CoverRGB8(hex: theme.dark.surface) ?? CoverRGB8(red: 0, green: 0, blue: 0)
            let darkSecondary = CoverRGB8(hex: theme.dark.secondaryAccent) ?? CoverRGB8(red: 0, green: 0, blue: 0)
            #expect(CoverTintMath.contrast(darkSecondary, darkSurface) >= 4.5, "Dark secondary \(hex)")
            expectAccentReadable(theme.light, isDark: false, seed: hex)
            expectAccentReadable(theme.dark, isDark: true, seed: hex)
        }
    }

    private func expectAccentReadable(_ palette: AppThemePaletteHex, isDark: Bool, seed: String) {
        let accent = CoverRGB8(hex: palette.accent) ?? CoverRGB8(red: 0, green: 0, blue: 0)
        let surfaces = [palette.background, palette.surface, palette.surfaceElevated].map {
            CoverRGB8(hex: $0) ?? CoverRGB8(red: 0, green: 0, blue: 0)
        }
        let labels = (isDark ? [palette.background, palette.surfaceElevated] : [palette.surfaceElevated]).map {
            CoverRGB8(hex: $0) ?? CoverRGB8(red: 255, green: 255, blue: 255)
        }
        for surface in surfaces {
            #expect(
                CoverTintMath.contrast(accent, surface) >= 4.5,
                "\(isDark ? "Dark" : "Light") accent \(seed) contrast \(CoverTintMath.contrast(accent, surface)) on surface",
            )
        }
        for label in labels {
            #expect(
                CoverTintMath.contrast(label, accent) >= 4.5,
                "\(isDark ? "Dark" : "Light") accent \(seed) label contrast \(CoverTintMath.contrast(label, accent))",
            )
        }
        #expect(CoverTintMath.onControl(for: accent) != nil)
    }
}

#if canImport(AppKit)
@Suite("AppThemeImageSampler")
struct AppThemeImageSamplerTests {
    private func pngData(
        width: Int = 64,
        height: Int = 64,
        fill: (Int, Int) -> (UInt8, UInt8, UInt8),
    ) -> Data? {
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 255, count: height * bytesPerRow)
        for y in 0..<height {
            for x in 0..<width {
                let color = fill(x, y)
                let offset = y * bytesPerRow + x * bytesPerPixel
                pixels[offset] = color.0
                pixels[offset + 1] = color.1
                pixels[offset + 2] = color.2
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
            let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent,
            )
        else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    @Test func samplerBuildsAReadableThemeFromAColorfulPNG() throws {
        let data = try #require(pngData { x, _ in x < 32 ? (220, 40, 50) : (30, 160, 90) })
        let generated = try #require(AppThemeImageSampler.theme(from: data, name: "PNG"))
        #expect(!generated.usedLowColorFallback)
        #expect(!generated.theme.light.contrastReport().hasWarnings)
        #expect(!generated.theme.dark.contrastReport().hasWarnings)
    }

    @Test func samplerFallsBackForAGrayscalePNG() throws {
        let data = try #require(pngData { _, _ in (128, 128, 128) })
        let generated = try #require(AppThemeImageSampler.theme(from: data, name: "Gray"))
        #expect(generated.usedLowColorFallback)
        #expect(!generated.theme.light.contrastReport().hasWarnings)
        #expect(!generated.theme.dark.contrastReport().hasWarnings)
    }
}
#endif
