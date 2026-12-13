#!/usr/bin/env swift
//
// Renders TouchBarPal icon candidates to PNG.
//
//   swift tools/make-icon-candidates.swift <output-dir>
//
// Writes one 1024 px PNG per motif plus a contact sheet, so the icon can be
// compared before it replaces Resources/AppIcon.icns.
//
import AppKit

// MARK: - Palette

func srgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

// Base surface shared by every candidate: the app itself is a dark bar.
let baseTop = srgb(0x141026)
let baseBottom = srgb(0x2B1C57)
let accentViolet = srgb(0x8B5CF6)
let accentBlue = srgb(0x4F7DF3)
let accentPink = srgb(0xEC4899)

// MARK: - Motifs

enum Motif: String, CaseIterable {
    case barChips = "A-toolbar-chips"
    case glowBar = "B-glow-bar"
    case coverFan = "C-cover-fan"
    case cardStack = "D-card-stack"
    case keycaps = "E-keycaps"
    case monogram = "F-monogram-t"

    // Refinements of A (the tool-strip concept).
    case barSegmented = "A1-segmented-pill"
    case barGlassRail = "A2-glass-rail"
    case barRaisedRail = "A3-raised-rail"
    case barInverse = "A4-light-bar"

    var caption: String {
        switch self {
        case .barChips: return "A 工具条 · 一组 chip"
        case .glowBar: return "B 极简 · 发光条"
        case .coverFan: return "C 封面扇形"
        case .cardStack: return "D 卡片堆叠"
        case .keycaps: return "E 键帽 + 显示条"
        case .monogram: return "F 字母 T 与条"
        case .barSegmented: return "A1 分段胶囊"
        case .barGlassRail: return "A2 玻璃导轨"
        case .barRaisedRail: return "A3 立体高光"
        case .barInverse: return "A4 浅色条 + 卡块"
        }
    }
}

// MARK: - Geometry helpers

func rounded(_ rect: NSRect, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}

func fill(_ path: NSBezierPath, _ color: NSColor) {
    color.setFill()
    path.fill()
}

func fill(_ rect: NSRect, _ color: NSColor) {
    color.setFill()
    rect.fill()
}

func stroke(_ path: NSBezierPath, _ color: NSColor, _ width: CGFloat) {
    color.setStroke()
    path.lineWidth = width
    path.lineJoinStyle = .round
    path.stroke()
}

func rotate(around center: CGPoint, by radians: CGFloat, _ body: () -> Void) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y)
    ctx.rotate(by: radians)
    ctx.translateBy(x: -center.x, y: -center.y)
    body()
    ctx.restoreGState()
}

/// Draws an SF Symbol tinted with a flat colour, fitted into `frame`.
func symbol(_ name: String, in frame: NSRect, color: NSColor, weight: NSFont.Weight = .semibold) {
    let configuration = NSImage.SymbolConfiguration(pointSize: frame.height, weight: weight)
    guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration) else { return }

    let tinted = NSImage(size: base.size, flipped: false) { bounds in
        base.draw(in: bounds)
        color.setFill()
        bounds.fill(using: .sourceAtop)
        return true
    }

    let scale = min(frame.width / max(tinted.size.width, 1),
                    frame.height / max(tinted.size.height, 1))
    let destination = NSRect(
        x: frame.midX - tinted.size.width * scale / 2,
        y: frame.midY - tinted.size.height * scale / 2,
        width: tinted.size.width * scale,
        height: tinted.size.height * scale
    )
    tinted.draw(in: destination)
}

// MARK: - Backdrop

/// Rounded-square surface with drop shadow, indigo gradient, violet glow and
/// inner highlight — the shared "material" of every candidate.
func drawBackdrop(_ s: CGFloat) -> NSRect {
    let full = NSRect(x: 0, y: 0, width: s, height: s)
    let inset = s * 0.085
    let rect = full.insetBy(dx: inset, dy: inset)
    let radius = s * 0.20
    let plate = rounded(rect, radius)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.38)
    shadow.shadowBlurRadius = s * 0.03
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.008)
    shadow.set()
    fill(plate, .black)
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(starting: baseTop, ending: baseBottom)?.draw(in: plate, angle: -68)

    // Violet glow rising from below the middle.
    NSGraphicsContext.saveGraphicsState()
    plate.addClip()
    let glowRect = NSRect(
        x: rect.minX - rect.width * 0.18,
        y: rect.minY + rect.height * 0.02,
        width: rect.width * 1.36,
        height: rect.height * 0.95
    )
    NSGradient(colors: [
        accentViolet.withAlphaComponent(0.42),
        accentViolet.withAlphaComponent(0)
    ])?.draw(in: NSBezierPath(ovalIn: glowRect), relativeCenterPosition: .zero)
    NSGraphicsContext.restoreGraphicsState()

    // Inner hairline so the plate reads on both light and dark desktops.
    stroke(rounded(rect.insetBy(dx: s * 0.004, dy: s * 0.004), radius),
           .white.withAlphaComponent(0.16), s * 0.005)

    return rect
}

// MARK: - Candidate drawings (all inside `rect` = 850 pt of a 1024 canvas)

/// Vertical centre of a group of `height` inside the plate, in bottom-left
/// coordinates: keeps every motif optically centred instead of hand-tuned.
func centredBottom(_ height: CGFloat, _ rect: NSRect) -> CGFloat {
    rect.midY - height / 2
}

func drawBarChips(_ rect: NSRect) {
    // The bar itself: a long translucent rail, like the whole tool strip.
    let railH = rect.height * 0.38
    let rail = NSRect(x: rect.minX + rect.width * 0.07,
                      y: rect.midY - railH / 2,
                      width: rect.width * 0.86,
                      height: railH)
    fill(rounded(rail, railH * 0.28), .white.withAlphaComponent(0.11))
    stroke(rounded(rail, railH * 0.28), .white.withAlphaComponent(0.22), rect.width * 0.007)

    // Chips; the second one is the selected item.
    let chipH = railH * 0.50
    let fractions: [CGFloat] = [0.19, 0.23, 0.15, 0.11]
    let widths = fractions.map { $0 * rail.width }
    let gap = rail.width * 0.030
    let total = widths.reduce(0, +) + gap * CGFloat(widths.count - 1)
    var x = rail.midX - total / 2

    for (index, width) in widths.enumerated() {
        let chip = NSRect(x: x, y: rail.midY - chipH / 2, width: width, height: chipH)
        let path = rounded(chip, chipH * 0.30)
        if index == 1 {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = accentViolet.withAlphaComponent(0.90)
            shadow.shadowBlurRadius = chipH * 0.80
            shadow.set()
            fill(path, accentViolet)
            NSGraphicsContext.restoreGraphicsState()
            NSGradient(starting: accentBlue, ending: accentViolet)?.draw(in: path, angle: 0)
        } else {
            fill(path, .white.withAlphaComponent(0.90))
        }
        x += width + gap
    }
}

func drawGlowBar(_ rect: NSRect) {
    let barH = rect.height * 0.22
    let bar = NSRect(x: rect.minX + rect.width * 0.13,
                     y: rect.midY - barH / 2,
                     width: rect.width * 0.74,
                     height: barH)
    let capsule = rounded(bar, barH / 2)

    // Halo.
    NSGraphicsContext.saveGraphicsState()
    let halo = NSRect(x: bar.minX - bar.width * 0.08,
                      y: bar.minY - bar.height * 1.2,
                      width: bar.width * 1.16,
                      height: bar.height * 3.4)
    NSGradient(colors: [
        accentViolet.withAlphaComponent(0.80),
        accentViolet.withAlphaComponent(0)
    ])?.draw(in: NSBezierPath(ovalIn: halo), relativeCenterPosition: .zero)
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(starting: .white, ending: srgb(0xE6DCFF))?.draw(in: capsule, angle: -90)

    // Selected end cap plus three idle dots: a row of items, one chosen.
    let capD = barH * 0.66
    let cap = NSRect(x: bar.maxX - barH * 0.70 - capD / 2,
                     y: bar.midY - capD / 2,
                     width: capD,
                     height: capD)
    NSGradient(starting: accentBlue, ending: accentViolet)?.draw(in: rounded(cap, capD / 2), angle: 0)

    let dotD = barH * 0.18
    for index in 0..<3 {
        let dotX = bar.minX + bar.width * (0.11 + CGFloat(index) * 0.065)
        let dot = NSRect(x: dotX, y: bar.midY - dotD / 2, width: dotD, height: dotD)
        fill(rounded(dot, dotD / 2), accentViolet.withAlphaComponent(0.55))
    }
}

func drawCoverFan(_ rect: NSRect) {
    let side = rect.width * 0.44
    let center = CGPoint(x: rect.midX, y: rect.midY)

    let left = NSRect(x: center.x - side * 0.84, y: center.y - side / 2 + side * 0.04,
                      width: side, height: side)
    rotate(around: CGPoint(x: left.midX, y: left.midY), by: 12 * .pi / 180) {
        NSGradient(starting: accentBlue, ending: srgb(0x2C1B5A))?
            .draw(in: rounded(left, side * 0.14), angle: 20)
    }

    let right = NSRect(x: center.x - side * 0.16, y: center.y - side / 2 + side * 0.10,
                       width: side, height: side)
    rotate(around: CGPoint(x: right.midX, y: right.midY), by: -12 * .pi / 180) {
        NSGradient(starting: accentPink, ending: srgb(0x5B1B4A))?
            .draw(in: rounded(right, side * 0.14), angle: -20)
    }

    let front = NSRect(x: center.x - side * 0.44, y: center.y - side * 0.48,
                       width: side * 0.88, height: side * 0.88)
    let frontPath = rounded(front, side * 0.13)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
    shadow.shadowBlurRadius = side * 0.10
    shadow.shadowOffset = NSSize(width: 0, height: -side * 0.02)
    shadow.set()
    fill(frontPath, .black)
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(starting: .white, ending: srgb(0xEDE6FF))?.draw(in: frontPath, angle: -90)
    symbol("music.note", in: front.insetBy(dx: front.width * 0.24, dy: front.height * 0.24),
           color: srgb(0x4B2BA8), weight: .bold)
}

func drawCardStack(_ rect: NSRect) {
    let cardW = rect.width * 0.58
    let cardH = rect.height * 0.36
    let radius = cardW * 0.13
    let backOffset = cardH * 0.26
    let groupH = cardH + backOffset
    let center = CGPoint(x: rect.midX, y: rect.midY)

    // Centre the visible front card, not the invisible back one.
    let front = NSRect(x: center.x - cardW / 2,
                       y: centredBottom(groupH, rect) + backOffset * 0.42,
                       width: cardW,
                       height: cardH)
    let middle = front.offsetBy(dx: cardW * 0.05, dy: cardH * 0.12)
    let back = front.offsetBy(dx: -cardW * 0.05, dy: backOffset)

    stroke(rounded(back, radius), .white.withAlphaComponent(0.32), rect.width * 0.008)
    fill(rounded(middle, radius), .white.withAlphaComponent(0.20))

    let frontPath = rounded(front, radius)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.40)
    shadow.shadowBlurRadius = cardH * 0.10
    shadow.shadowOffset = NSSize(width: 0, height: -cardH * 0.02)
    shadow.set()
    fill(frontPath, .black)
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(starting: .white, ending: srgb(0xE8E0FF))?.draw(in: frontPath, angle: -90)

    // Three text lines: clipboard-ish without drawing a literal clipboard.
    let lineH = cardH * 0.085
    for (index, factor) in [0.54, 0.42, 0.31].enumerated() {
        let line = NSRect(x: front.minX + cardW * 0.13,
                          y: front.maxY - cardH * (0.28 + CGFloat(index) * 0.19),
                          width: cardW * factor,
                          height: lineH)
        fill(rounded(line, lineH / 2),
             index == 0 ? accentViolet : srgb(0x8E82B8, 0.55))
    }
}

func drawKeycaps(_ rect: NSRect) {
    let stripH = rect.width * 0.075
    let keySide = rect.width * 0.19
    let gapY = rect.height * 0.10
    let groupH = stripH + gapY + keySide
    let bottom = centredBottom(groupH, rect)

    // Display strip above the keys.
    let strip = NSRect(x: rect.midX - rect.width * 0.34,
                       y: bottom + keySide + gapY,
                       width: rect.width * 0.68,
                       height: stripH)
    fill(rounded(strip, stripH / 2), .white.withAlphaComponent(0.44))

    // Three keycaps; the middle one is lit.
    let gap = rect.width * 0.045
    let total = keySide * 3 + gap * 2
    var x = rect.midX - total / 2

    for index in 0..<3 {
        let key = NSRect(x: x, y: bottom, width: keySide, height: keySide)
        let path = rounded(key, keySide * 0.24)
        if index == 1 {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = accentViolet.withAlphaComponent(0.90)
            shadow.shadowBlurRadius = keySide * 0.60
            shadow.set()
            fill(path, accentViolet)
            NSGraphicsContext.restoreGraphicsState()
            NSGradient(starting: accentBlue, ending: accentViolet)?.draw(in: path, angle: -60)
        } else {
            fill(path, .white.withAlphaComponent(0.90))
        }
        // Top highlight, so the caps read as raised.
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        fill(NSRect(x: key.minX, y: key.midY, width: key.width, height: key.height / 2),
             .white.withAlphaComponent(index == 1 ? 0.18 : 0.30))
        NSGraphicsContext.restoreGraphicsState()
        x += keySide + gap
    }
}

func drawMonogram(_ rect: NSRect) {
    let barH = rect.width * 0.12
    let stemW = rect.width * 0.12
    let barW = rect.width * 0.52
    let stemH = rect.height * 0.34
    let groupH = barH + stemH
    let bottom = centredBottom(groupH, rect)
    let barY = bottom + stemH
    let centerX = rect.midX

    // Stem, overlapping the bar so the T is one continuous shape.
    let stem = NSRect(x: centerX - stemW / 2,
                      y: bottom,
                      width: stemW,
                      height: stemH + barH * 0.5)
    fill(rounded(stem, stemW * 0.34), .white.withAlphaComponent(0.94))

    // Cross bar.
    let bar = NSRect(x: centerX - barW / 2, y: barY, width: barW, height: barH)
    fill(rounded(bar, barH * 0.42), .white.withAlphaComponent(0.94))

    // Accent chip riding the bar: the "active item" of the tool strip.
    let chipW = barW * 0.26
    let chipH = barH * 0.78
    let chip = NSRect(x: bar.maxX - chipW * 0.92, y: bar.midY - chipH / 2,
                      width: chipW, height: chipH)
    NSGradient(starting: accentBlue, ending: accentViolet)?
        .draw(in: rounded(chip, chipH * 0.40), angle: 0)
}

// MARK: - A refinements

/// A1: the bar is made of segments only — no rail behind them, so the
/// silhouette stays a single bold pill at 16 px.
func drawBarSegmented(_ rect: NSRect) {
    let barH = rect.height * 0.42
    let bar = NSRect(x: rect.minX + rect.width * 0.08,
                     y: rect.midY - barH / 2,
                     width: rect.width * 0.84,
                     height: barH)
    let gap = bar.width * 0.018
    let weights: [CGFloat] = [3.0, 4.0, 2.4, 1.8]
    let totalWeight = weights.reduce(0, +)
    let inner = bar.width - gap * CGFloat(weights.count - 1)
    var x = bar.minX

    for (index, weight) in weights.enumerated() {
        let width = inner * weight / totalWeight
        let segment = NSRect(x: x, y: bar.minY, width: width, height: barH)
        let path = rounded(segment, barH * 0.30)
        if index == 1 {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = accentViolet.withAlphaComponent(0.95)
            shadow.shadowBlurRadius = barH * 0.75
            shadow.set()
            fill(path, accentViolet)
            NSGraphicsContext.restoreGraphicsState()
            NSGradient(starting: accentBlue, ending: accentViolet)?.draw(in: path, angle: 0)
        } else {
            NSGradient(starting: .white, ending: srgb(0xDDD4F5))?.draw(in: path, angle: -90)
        }
        // Slim top highlight keeps each segment from looking flat.
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        fill(NSRect(x: segment.minX, y: segment.midY, width: segment.width,
                    height: segment.height / 2),
             .white.withAlphaComponent(index == 1 ? 0.16 : 0.34))
        NSGraphicsContext.restoreGraphicsState()
        x += width + gap
    }
}

/// A2: keep a glass rail, but make the chips bigger and brighter so the
/// contrast survives downscaling.
func drawBarGlassRail(_ rect: NSRect) {
    let barH = rect.height * 0.44
    let bar = NSRect(x: rect.minX + rect.width * 0.06,
                     y: rect.midY - barH / 2,
                     width: rect.width * 0.88,
                     height: barH)
    let railPath = rounded(bar, barH * 0.30)

    NSGradient(starting: .white.withAlphaComponent(0.22),
               ending: .white.withAlphaComponent(0.05))?.draw(in: railPath, angle: -90)
    stroke(railPath, .white.withAlphaComponent(0.30), rect.width * 0.008)

    let chipH = barH * 0.56
    let fractions: [CGFloat] = [0.23, 0.27, 0.17, 0.12]
    let widths = fractions.map { $0 * bar.width }
    let gap = bar.width * 0.026
    let total = widths.reduce(0, +) + gap * CGFloat(widths.count - 1)
    var x = bar.midX - total / 2

    for (index, width) in widths.enumerated() {
        let chip = NSRect(x: x, y: bar.midY - chipH / 2, width: width, height: chipH)
        let path = rounded(chip, chipH * 0.32)
        if index == 1 {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = accentViolet.withAlphaComponent(0.95)
            shadow.shadowBlurRadius = chipH * 0.85
            shadow.set()
            fill(path, accentViolet)
            NSGraphicsContext.restoreGraphicsState()
            NSGradient(starting: accentBlue, ending: accentViolet)?.draw(in: path, angle: 0)
        } else {
            fill(path, .white.withAlphaComponent(0.94))
        }
        x += width + gap
    }
}

/// A3: a raised rail — soft shadow under the bar, bevel on every chip, and an
/// accent glow that spills past the rail edges.
func drawBarRaisedRail(_ rect: NSRect) {
    let barH = rect.height * 0.40
    let bar = NSRect(x: rect.minX + rect.width * 0.07,
                     y: rect.midY - barH / 2,
                     width: rect.width * 0.86,
                     height: barH)

    NSGraphicsContext.saveGraphicsState()
    let barShadow = NSShadow()
    barShadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
    barShadow.shadowBlurRadius = barH * 0.35
    barShadow.shadowOffset = NSSize(width: 0, height: -barH * 0.08)
    barShadow.set()
    fill(rounded(bar, barH * 0.26), srgb(0x120E28))
    NSGraphicsContext.restoreGraphicsState()

    let railPath = rounded(bar, barH * 0.26)
    NSGradient(colors: [
        .white.withAlphaComponent(0.26),
        .white.withAlphaComponent(0.04)
    ])?.draw(in: railPath, angle: -90)
    stroke(railPath, .white.withAlphaComponent(0.34), rect.width * 0.007)

    let chipH = barH * 0.58
    let fractions: [CGFloat] = [0.20, 0.26, 0.16, 0.11]
    let widths = fractions.map { $0 * bar.width }
    let gap = bar.width * 0.024
    let total = widths.reduce(0, +) + gap * CGFloat(widths.count - 1)
    var x = bar.midX - total / 2

    for (index, width) in widths.enumerated() {
        let chip = NSRect(x: x, y: bar.midY - chipH / 2, width: width, height: chipH)
        let path = rounded(chip, chipH * 0.30)
        if index == 1 {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = accentViolet.withAlphaComponent(1.0)
            shadow.shadowBlurRadius = chipH * 1.0
            shadow.set()
            fill(path, accentViolet)
            NSGraphicsContext.restoreGraphicsState()
            NSGradient(starting: accentBlue, ending: accentViolet)?.draw(in: path, angle: -20)
        } else {
            NSGraphicsContext.saveGraphicsState()
            let chipShadow = NSShadow()
            chipShadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
            chipShadow.shadowBlurRadius = chipH * 0.22
            chipShadow.shadowOffset = NSSize(width: 0, height: -chipH * 0.06)
            chipShadow.set()
            fill(path, .white.withAlphaComponent(0.96))
            NSGraphicsContext.restoreGraphicsState()
        }
        // Bevel: lit top edge, shaded bottom edge.
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        fill(NSRect(x: chip.minX, y: chip.midY + chipH * 0.24,
                    width: chip.width, height: chipH * 0.26),
             .white.withAlphaComponent(index == 1 ? 0.10 : 0.30))
        fill(NSRect(x: chip.minX, y: chip.minY,
                    width: chip.width, height: chipH * 0.16),
             .black.withAlphaComponent(0.10))
        NSGraphicsContext.restoreGraphicsState()
        x += width + gap
    }
}

/// A4: inverted contrast — a bright bar with dark chips punched into it, so the
/// icon still reads on a dark Dock.
func drawBarInverse(_ rect: NSRect) {
    let barH = rect.height * 0.34
    let bar = NSRect(x: rect.minX + rect.width * 0.09,
                     y: rect.midY - barH / 2,
                     width: rect.width * 0.82,
                     height: barH)
    let barPath = rounded(bar, barH / 2)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = accentViolet.withAlphaComponent(0.55)
    shadow.shadowBlurRadius = barH * 0.55
    shadow.set()
    fill(barPath, .white)
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: .white, ending: srgb(0xE3D9FF))?.draw(in: barPath, angle: -90)

    let chipH = barH * 0.44
    let weights: [CGFloat] = [2.6, 1.0, 1.0]
    let gap = bar.width * 0.03
    let inner = bar.width * 0.74
    let totalWeight = weights.reduce(0, +)
    let available = inner - gap * CGFloat(weights.count - 1)
    var x = bar.midX - inner / 2

    for (index, weight) in weights.enumerated() {
        let width = available * weight / totalWeight
        let chip = NSRect(x: x, y: bar.midY - chipH / 2, width: width, height: chipH)
        let path = rounded(chip, chipH * 0.34)
        if index == 0 {
            NSGradient(starting: accentBlue, ending: accentViolet)?.draw(in: path, angle: 0)
        } else {
            fill(path, srgb(0x4B2BA8, 0.55))
        }
        x += width + gap
    }
}

// MARK: - Renderer

func render(_ motif: Motif, pixels px: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high

    let s = CGFloat(px)
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: s, height: s).fill()

    let rect = drawBackdrop(s)
    NSGraphicsContext.saveGraphicsState()
    rounded(rect, s * 0.20).addClip()
    switch motif {
    case .barChips: drawBarChips(rect)
    case .glowBar: drawGlowBar(rect)
    case .coverFan: drawCoverFan(rect)
    case .cardStack: drawCardStack(rect)
    case .keycaps: drawKeycaps(rect)
    case .monogram: drawMonogram(rect)
    case .barSegmented: drawBarSegmented(rect)
    case .barGlassRail: drawBarGlassRail(rect)
    case .barRaisedRail: drawBarRaisedRail(rect)
    case .barInverse: drawBarInverse(rect)
    }
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

// MARK: - Contact sheet

func renderSheet(_ motifs: [Motif], cell: CGFloat = 320) -> Data? {
    let columns = motifs.count <= 4 ? 2 : 3
    let rows = (motifs.count + columns - 1) / columns
    let padding = cell * 0.14
    let captionH = cell * 0.20
    let width = CGFloat(columns) * cell + padding * 2
    let height = CGFloat(rows) * (cell + captionH) + padding * 2

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(width),
        pixelsHigh: Int(height),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    fill(NSRect(x: 0, y: 0, width: width, height: height), srgb(0xF2F1F7))

    for (index, motif) in motifs.enumerated() {
        let column = index % columns
        let row = index / columns
        let originX = padding + CGFloat(column) * cell
        let originY = height - padding - CGFloat(row + 1) * cell - CGFloat(row) * captionH
        let box = NSRect(x: originX + cell * 0.06, y: originY, width: cell * 0.88, height: cell * 0.88)

        if let data = render(motif, pixels: 512), let image = NSImage(data: data) {
            image.draw(in: box)
        }

        let label = NSAttributedString(string: motif.caption, attributes: [
            .font: NSFont.systemFont(ofSize: cell * 0.062, weight: .medium),
            .foregroundColor: srgb(0x3A3552)
        ])
        let labelSize = label.size()
        label.draw(at: NSPoint(x: originX + (cell - labelSize.width) / 2,
                               y: originY - captionH * 0.95))
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

// MARK: - Main

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    FileHandle.standardError.write(Data("usage: make-icon-candidates.swift <output-dir> [name-prefix]\n".utf8))
    exit(2)
}

let directory = URL(fileURLWithPath: arguments[1])
let filter = arguments.count > 2 ? arguments[2] : ""
let motifs = filter.isEmpty ? Motif.allCases : Motif.allCases.filter { $0.rawValue.hasPrefix(filter) }
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

for motif in motifs {
    guard let data = render(motif, pixels: 1024) else {
        FileHandle.standardError.write(Data("failed to render \(motif.rawValue)\n".utf8))
        exit(1)
    }
    let url = directory.appendingPathComponent("\(motif.rawValue).png")
    try data.write(to: url)
    print("wrote \(url.lastPathComponent)")
}

if let sheet = renderSheet(motifs) {
    let name = filter.isEmpty ? "contact-sheet.png" : "contact-sheet-\(filter).png"
    let url = directory.appendingPathComponent(name)
    try sheet.write(to: url)
    print("wrote \(url.lastPathComponent)")
}