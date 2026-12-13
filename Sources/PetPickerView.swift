import AppKit

/// Cropped idle frame of a pet, used as its thumbnail in the picker. Slicing
/// mirrors `PetRunView.load`: 8 columns, cells 13/12 taller than wide, idle on
/// row 0. Thumbnails are cached per asset id — spritesheets are immutable once
/// imported.
enum PetThumbnail {
    private static var cache: [String: NSImage] = [:]

    static func image(for asset: PetAsset) -> NSImage? {
        if let cached = cache[asset.id] { return cached }
        guard let url = asset.sheetURL, let image = NSImage(contentsOf: url) else { return nil }
        var proposed = NSRect(origin: .zero, size: image.size)
        guard let sheet = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
            return nil
        }
        let columns = 8
        let cellWidth = sheet.width / columns
        let cellHeight = Int((Double(cellWidth) * 13.0 / 12.0).rounded())
        guard cellWidth > 0, cellHeight > 0, sheet.height >= cellHeight else { return nil }

        // First frame on the idle row that has ink; some sheets pad column 0.
        for column in 0..<columns {
            let rect = CGRect(x: column * cellWidth, y: 0, width: cellWidth, height: cellHeight)
            guard let cropped = sheet.cropping(to: rect),
                  let thumb = trimmed(NSImage(cgImage: cropped,
                                              size: NSSize(width: cellWidth, height: cellHeight)))
            else { continue }
            cache[asset.id] = thumb
            return thumb
        }
        return nil
    }

    /// Crops away the transparent margin so every pet fills its tile the same
    /// way regardless of how much padding the sheet has.
    private static func trimmed(_ image: NSImage) -> NSImage? {
        var proposed = NSRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil),
              let data = cg.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else { return image }
        let rep = NSBitmapImageRep(cgImage: cg)
        let width = rep.pixelsWide, height = rep.pixelsHigh
        let bytesPerRow = rep.bytesPerRow
        let samplesPerPixel = max(1, rep.samplesPerPixel)
        var minX = width, minY = height, maxX = 0, maxY = 0
        for y in 0..<height {
            for x in 0..<width {
                let alpha = bytes[y * bytesPerRow + x * samplesPerPixel + (samplesPerPixel - 1)]
                guard alpha > 8 else { continue }
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard minX <= maxX, minY <= maxY else { return nil }
        let box = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        guard let cropped = cg.cropping(to: box) else { return image }
        return NSImage(cgImage: cropped, size: NSSize(width: box.width, height: box.height))
    }
}

/// One pet in the picker: picture above, name below, accent ring when picked.
final class PetTileView: NSView {
    let asset: PetAsset
    var onPick: (() -> Void)?

    var isSelected = false { didSet { refresh() } }

    private let picture = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let badge = NSImageView()
    private var hovered = false { didSet { refresh() } }
    private var tracking: NSTrackingArea?

    override var wantsUpdateLayer: Bool { true }

    init(asset: PetAsset) {
        self.asset = asset
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1

        picture.image = PetThumbnail.image(for: asset)
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.imageAlignment = .alignCenter

        nameLabel.stringValue = asset.name
        nameLabel.font = .systemFont(ofSize: 11.5)
        nameLabel.textColor = .labelColor
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 2
        nameLabel.cell?.truncatesLastVisibleLine = true

        badge.image = NSImage(systemSymbolName: "checkmark.circle.fill",
                              accessibilityDescription: "已选中")
        badge.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        badge.contentTintColor = .controlAccentColor
        badge.isHidden = true

        for view in [picture, nameLabel, badge] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }

        NSLayoutConstraint.activate([
            picture.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            picture.centerXAnchor.constraint(equalTo: centerXAnchor),
            picture.widthAnchor.constraint(equalTo: widthAnchor, constant: -16),
            picture.heightAnchor.constraint(equalToConstant: 74),

            nameLabel.topAnchor.constraint(equalTo: picture.bottomAnchor, constant: 4),
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),

            badge.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5)
        ])

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(asset.name)
        refresh()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLayer() { refresh() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private func refresh() {
        badge.isHidden = !isSelected
        if isSelected {
            layer?.borderWidth = 2
            layer?.borderColor = NSColor.controlAccentColor.cgColor
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
        } else {
            layer?.borderWidth = 1
            layer?.borderColor = NSColor.separatorColor.cgColor
            layer?.backgroundColor = (hovered ? PrefColor.hover : NSColor.clear).cgColor
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPick?()
    }
}

/// Wrapping grid of pet tiles. Wraps by available width, so the settings page
/// can show every installed pet at once instead of hiding them in a pop-up.
final class PetPickerView: NSView {
    var onPick: ((PetAsset) -> Void)?

    var assets: [PetAsset] = [] {
        didSet {
            guard assets != oldAssets else { return }
            oldAssets = assets
            rebuild()
        }
    }

    var selectedID: String = "" {
        didSet { applySelection() }
    }

    private var oldAssets: [PetAsset] = []
    private var tiles: [PetTileView] = []
    private var heightConstraint: NSLayoutConstraint!
    private(set) var debugColumns = 0
    private(set) var debugTileWidth: CGFloat = 0

    private let tileHeight: CGFloat = 118
    private let minimumTileWidth: CGFloat = 104
    private let gap: CGFloat = 10

    override var isFlipped: Bool { true }

    /// Self-test hook.
    var debugTileCount: Int { tiles.count }
    var debugSelectedTileIndex: Int? { tiles.firstIndex { $0.isSelected } }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightConstraint = heightAnchor.constraint(equalToConstant: tileHeight)
        heightConstraint.isActive = true
        setAccessibilityRole(.group)
        setAccessibilityLabel("宠物形象")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func rebuild() {
        for tile in tiles {
            tile.removeFromSuperview()
        }
        tiles = assets.map { asset in
            let tile = PetTileView(asset: asset)
            tile.onPick = { [weak self] in self?.onPick?(asset) }
            addSubview(tile)
            return tile
        }
        applySelection()
        needsLayout = true
    }

    private func applySelection() {
        for tile in tiles {
            tile.isSelected = tile.asset.id == selectedID
        }
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        guard width > 0 else { return }
        let columns = max(1, Int((width + gap) / (minimumTileWidth + gap)))
        let tileWidth = max(60, (width - CGFloat(columns - 1) * gap) / CGFloat(columns))
        debugColumns = columns
        debugTileWidth = tileWidth
        for (index, tile) in tiles.enumerated() {
            let row = index / columns
            let column = index % columns
            let x = CGFloat(column) * (tileWidth + gap)
            let y = CGFloat(row) * (tileHeight + gap)
            tile.frame = NSRect(x: x, y: y, width: tileWidth, height: tileHeight)
        }
        let rows = max(1, (tiles.count + columns - 1) / columns)
        let needed = CGFloat(rows) * tileHeight + CGFloat(rows - 1) * gap
        if abs(heightConstraint.constant - needed) > 0.5 {
            heightConstraint.constant = needed
        }
    }
}