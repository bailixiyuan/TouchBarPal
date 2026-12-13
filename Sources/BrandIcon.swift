import AppKit

/// Monochrome menu bar / Control Strip mark, drawn as a template image so the
/// system can invert it for light and dark menu bars.
///
/// Apple's own menu bar glyphs (Weather, Battery, Wi‑Fi) fill the 18 pt box
/// almost edge to edge; the first version of this mark was a thin capsule and
/// looked half-size next to them. Every style below therefore spends the full
/// vertical space, and `Style.monogram` is the shipped default.
enum BrandIcon {
    enum Style: String, CaseIterable {
        /// M1: the bar of chips, grown to full height.
        case tallCapsule = "M1-tall-capsule"
        /// M2: three bars stacked — the bar read as rows.
        case stack = "M2-stacked-bars"
        /// M3: the app icon's plate with three knocked-out windows.
        case plate = "M3-plate-windows"
        /// M4: the T from candidate F, filled to full height.
        case monogram = "M4-monogram"
        /// M5: a rounded frame with a slimmer T inside it.
        case framedMonogram = "M5-framed-monogram"

        var caption: String {
            switch self {
            case .tallCapsule: return "M1 满高胶囊条"
            case .stack: return "M2 堆叠三横条"
            case .plate: return "M3 方板 + 三窗"
            case .monogram: return "M4 满高 T"
            case .framedMonogram: return "M5 外框细 T"
            }
        }
    }

    /// The mark used by the status item and the Control Strip.
    static let shippedStyle: Style = .framedMonogram

    static func template(size: CGFloat = 18, style: Style = shippedStyle) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let unit = size / 18
            NSColor.black.setFill()

            switch style {
            case .tallCapsule:
                // 16 × 13 capsule with two slots cut out of its alpha, leaving
                // wide / small / small chips.
                let bar = NSRect(x: 1 * unit, y: 2.5 * unit, width: 16 * unit, height: 13 * unit)
                NSBezierPath(roundedRect: bar, xRadius: bar.height / 2, yRadius: bar.height / 2).fill()
                knockOut(slots: [(0.40, 1.7), (0.71, 1.7)], in: bar, unit: unit)

            case .stack:
                // Three full-width bars: 15.5 × 3.4 each, 1.5 apart.
                let width = 15.5 * unit
                let height = 3.4 * unit
                let gap = 1.5 * unit
                for index in 0..<3 {
                    let y = 1.5 * unit + CGFloat(index) * (height + gap)
                    NSBezierPath(
                        roundedRect: NSRect(x: 1.25 * unit, y: y, width: width, height: height),
                        xRadius: height / 2,
                        yRadius: height / 2
                    ).fill()
                }

            case .plate:
                // The icon's squircle, 15.6 square, with three square windows.
                let box = NSRect(x: 1.2 * unit, y: 1.2 * unit, width: 15.6 * unit, height: 15.6 * unit)
                NSBezierPath(roundedRect: box, xRadius: 4.2 * unit, yRadius: 4.2 * unit).fill()
                knockOut(slots: [(0.30, 4.0), (0.52, 4.0), (0.74, 4.0)], in: box, unit: unit)

            case .framedMonogram:
                // A rounded frame with a slimmer T sitting inside it. The ring
                // keeps the mark readable next to Apple's solid glyphs while the
                // thinner strokes stop it reading as a blob at 18 pt.
                let inset = 1.7 * unit
                let stroke = 1.4 * unit
                let side = 18 * unit - 2 * inset
                let ring = NSBezierPath(roundedRect: NSRect(x: inset, y: inset,
                                                            width: side, height: side),
                                        xRadius: 4.2 * unit,
                                        yRadius: 4.2 * unit)
                ring.lineWidth = stroke
                NSColor.black.setStroke()
                ring.stroke()

                // T: 9.4 wide crossbar, 2.2 stem, clear of the frame on all sides.
                let barW = 9.4 * unit
                let barH = 2.2 * unit
                let stemW = 2.2 * unit
                let top = 14.6 * unit
                let bottom = 4.6 * unit
                NSColor.black.setFill()
                NSBezierPath(
                    roundedRect: NSRect(x: (18 * unit - barW) / 2, y: top - barH,
                                        width: barW, height: barH),
                    xRadius: 0.5 * unit,
                    yRadius: 0.5 * unit
                ).fill()
                NSBezierPath(
                    roundedRect: NSRect(x: (18 * unit - stemW) / 2, y: bottom,
                                        width: stemW, height: (top - barH + 0.3 * unit) - bottom),
                    xRadius: 0.9 * unit,
                    yRadius: 0.9 * unit
                ).fill()

            case .monogram:
                // T: bar across the top, stem to the baseline, 16 tall.
                let barH = 5.4 * unit
                let barW = 15.4 * unit
                let stemW = 5.2 * unit
                let top = 17 * unit
                NSBezierPath(
                    roundedRect: NSRect(x: (18 * unit - barW) / 2, y: top - barH,
                                        width: barW, height: barH),
                    xRadius: 1.6 * unit,
                    yRadius: 1.6 * unit
                ).fill()
                NSBezierPath(
                    roundedRect: NSRect(x: (18 * unit - stemW) / 2, y: top - 16 * unit,
                                        width: stemW, height: 12 * unit),
                    xRadius: 1.6 * unit,
                    yRadius: 1.6 * unit
                ).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Clears vertical slots out of `shape`, so a filled glyph gains windows
    /// without needing a second colour.
    private static func knockOut(slots: [(fraction: CGFloat, width: CGFloat)],
                                 in shape: NSRect,
                                 unit: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setBlendMode(.clear)
        for slot in slots {
            let width = slot.width * unit
            let x = shape.minX + shape.width * slot.fraction - width / 2
            context.fill(NSRect(x: x, y: shape.minY - unit,
                                width: width, height: shape.height + 2 * unit))
        }
        context.restoreGState()
    }
}