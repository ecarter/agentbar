import AgentBarCore
import AppKit

/// The menu bar icon: a plain template glyph unless something is amber or red, which adds a badge.
enum Glyph {
    /// `appearance` is for offscreen renders; in the menu bar the glyph resolves against the bar itself.
    static func image(for level: Level, appearance: NSAppearance? = nil) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let symbol = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "AgentBar")?
            .withSymbolConfiguration(config) ?? NSImage()
        guard level >= .warn else {
            symbol.isTemplate = true
            return symbol
        }
        // A badge needs color, so this image is not a template and draws the glyph itself in the
        // menu bar's text color.
        let size = NSSize(width: symbol.size.width + 4, height: max(symbol.size.height, 16))
        let badge: NSColor = level == .bad
            ? NSColor(red: 1, green: 0.35, blue: 0.31, alpha: 1)
            : NSColor(red: 1, green: 0.79, blue: 0.24, alpha: 1)
        let img = NSImage(size: size, flipped: false) { rect in
            var text = NSColor.labelColor
            appearance?.performAsCurrentDrawingAppearance { text = NSColor.labelColor.usingColorSpace(.sRGB) ?? .white }
            let tinted = NSImage(size: symbol.size, flipped: false) { r in
                symbol.draw(in: r)
                text.set()
                r.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: NSRect(x: 0, y: (rect.height - symbol.size.height) / 2, width: symbol.size.width, height: symbol.size.height))
            let d: CGFloat = 7
            let dot = NSRect(x: rect.width - d, y: rect.height - d, width: d, height: d)
            badge.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        img.isTemplate = false
        return img
    }
}
