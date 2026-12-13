import AppKit

/// Monochrome menu bar / Control Strip mark, drawn as a template image so the
/// system can invert it for light and dark menu bars.
///
/// The mark is the app icon reduced to one colour: a capsule (the Touch Bar)
/// with two slots knocked out of it, so three chips remain — wide, small, small,
/// same order as `docs/images/icon.png`.
enum BrandIcon {
    static func template(size: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let unit = size / 18

            // Capsule sits on the optical centre line, slightly below centre so
            // it lines up with other menu bar glyphs.
            let bar = NSRect(x: 1.5 * unit, y: 5.5 * unit, width: 15 * unit, height: 7 * unit)
            let pill = NSBezierPath(roundedRect: bar,
                                    xRadius: bar.height / 2,
                                    yRadius: bar.height / 2)
            NSColor.black.setFill()
            pill.fill()

            guard let context = NSGraphicsContext.current?.cgContext else { return true }

            // Knock out two slots; template images render alpha as transparent,
            // so this leaves three chips without needing a second colour.
            context.saveGState()
            context.setBlendMode(.clear)
            let slotWidth = 1.2 * unit
            for fraction in [0.42, 0.72] {
                let slotX = bar.minX + bar.width * CGFloat(fraction) - slotWidth / 2
                // Taller than the bar so the cut reaches past both edges.
                let slot = NSRect(x: slotX, y: bar.minY - unit,
                                  width: slotWidth, height: bar.height + 2 * unit)
                context.fill(slot)
            }
            context.restoreGState()
            return true
        }
        image.isTemplate = true
        return image
    }
}