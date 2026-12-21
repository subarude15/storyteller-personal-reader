#if os(iOS) || os(macOS)
import CoreGraphics
import Foundation
import SilveranKit

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Downsamples a picked screenshot or photo to straight RGBA for theme seed extraction.
enum AppThemeImageSampler {
    static func rgbaPixels(from data: Data) -> [UInt8]? {
        guard let cgImage = cgImage(from: data) else { return nil }
        return CoverDerivedPalette.sampledRGBA(
            of: cgImage,
            side: AppThemePaletteGenerator.imageSampleSide,
        )
    }

    static func theme(
        from data: Data,
        name: String,
        id: String = UUID().uuidString,
    ) -> (theme: InkAmpCustomAppTheme, usedLowColorFallback: Bool)? {
        guard let pixels = rgbaPixels(from: data) else { return nil }
        let generated = AppThemePaletteGenerator.theme(fromRGBA: pixels, name: name, id: id)
        return (generated.theme, generated.seeds.usedLowColorFallback)
    }

    static func data(from url: URL) -> Data? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        return try? Data(contentsOf: url)
    }

    private static func cgImage(from data: Data) -> CGImage? {
        #if os(iOS)
        UIImage(data: data)?.cgImage
        #elseif os(macOS)
        guard let image = NSImage(data: data) else { return nil }
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        #else
        nil
        #endif
    }
}
#endif
