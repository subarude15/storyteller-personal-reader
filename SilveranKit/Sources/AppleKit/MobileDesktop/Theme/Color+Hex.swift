#if os(iOS) || os(macOS)
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

extension Color {
    /// Parses `#RRGGBB` / `RRGGBB`. Shared by app chrome and settings editors.
    public init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6 else { return nil }

        var value: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&value) else { return nil }

        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0

        self = Color(red: r, green: g, blue: b)
    }

    /// Converts an sRGB SwiftUI Color into uppercase `#RRGGBB` for theme storage.
    public func inkAmpHexString() -> String? {
        #if os(iOS)
        let uiColor = UIColor(self)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) else {
            guard let cg = uiColor.cgColor.converted(
                to: CGColorSpace(name: CGColorSpace.sRGB)!,
                intent: .defaultIntent,
                options: nil,
            ),
                let components = cg.components,
                components.count >= 3
            else {
                return nil
            }
            return Self.formatHex(r: components[0], g: components[1], b: components[2])
        }
        return Self.formatHex(r: r, g: g, b: b)
        #elseif os(macOS)
        let nsColor = NSColor(self)
        guard let converted = nsColor.usingColorSpace(.sRGB) else { return nil }
        return Self.formatHex(
            r: converted.redComponent,
            g: converted.greenComponent,
            b: converted.blueComponent,
        )
        #else
        return nil
        #endif
    }

    private static func formatHex(r: CGFloat, g: CGFloat, b: CGFloat) -> String {
        let ri = Int((min(max(r, 0), 1) * 255.0).rounded())
        let gi = Int((min(max(g, 0), 1) * 255.0).rounded())
        let bi = Int((min(max(b, 0), 1) * 255.0).rounded())
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }
}
#endif
