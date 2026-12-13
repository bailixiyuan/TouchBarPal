import AppKit

/// Icon-only scrubber item for the bar: the same rounded translucent square the
/// bar always used, with the green running dot in the corner.
final class BarIconItemView: NSScrubberItemView {
    private let iconView = NSImageView()
    private let runningDot = NSView()

    var icon: NSImage? {
        get { iconView.image }
        set { iconView.image = newValue }
    }

    var isRunning = false {
        didSet { runningDot.isHidden = !isRunning }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        layer?.cornerRadius = 7

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        runningDot.wantsLayer = true
        runningDot.layer?.backgroundColor = NSColor.systemGreen.cgColor
        runningDot.layer?.cornerRadius = 2.6
        runningDot.layer?.borderColor = NSColor.black.withAlphaComponent(0.45).cgColor
        runningDot.layer?.borderWidth = 1
        runningDot.isHidden = true
        runningDot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(runningDot)

        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: topAnchor),
            iconView.bottomAnchor.constraint(equalTo: bottomAnchor),
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor),
            iconView.trailingAnchor.constraint(equalTo: trailingAnchor),

            runningDot.widthAnchor.constraint(equalToConstant: 5.2),
            runningDot.heightAnchor.constraint(equalToConstant: 5.2),
            runningDot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            runningDot.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)
        ])
    }
}

/// The bar's app row as a real `NSScrubber`.
///
/// This is the same mechanism the app picker page uses, which is why it scrolls
/// under a finger on the Touch Bar: `NSScrubber` owns the touch handling instead
/// of relying on mouse-drag emulation from a plain view.
final class BarAppScrubberView: NSView, NSScrubberDataSource, NSScrubberDelegate {
    private static let itemIdentifier = NSUserInterfaceItemIdentifier("TouchBarPal.barApps")

    static let itemWidth: CGFloat = 28
    static let itemHeight: CGFloat = 30
    static let itemSpacing: CGFloat = 3

    private let scrubber = NSScrubber()
    private var entries: [AppEntry] = []
    private var itemViews: [Int: BarIconItemView] = [:]

    /// Tapped app index.
    var onPick: ((Int) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        let layout = NSScrubberFlowLayout()
        layout.itemSize = NSSize(width: Self.itemWidth, height: Self.itemHeight)
        layout.itemSpacing = Self.itemSpacing

        scrubber.frame = bounds
        scrubber.autoresizingMask = [.width, .height]
        scrubber.scrubberLayout = layout
        scrubber.dataSource = self
        scrubber.delegate = self
        scrubber.mode = .free
        scrubber.itemAlignment = .none
        scrubber.showsAdditionalContentIndicators = true
        scrubber.selectionBackgroundStyle = nil
        scrubber.register(BarIconItemView.self, forItemIdentifier: Self.itemIdentifier)
        addSubview(scrubber)

        DispatchQueue.main.async { [weak self] in self?.disableElasticity() }
    }

    /// Number of icons currently in the strip.
    var itemCount: Int { entries.count }

    /// Width the icons actually need; wider than `bounds` means the strip
    /// scrolls.
    var contentWidth: CGFloat {
        entries.isEmpty ? 0
            : CGFloat(entries.count) * (Self.itemWidth + Self.itemSpacing) - Self.itemSpacing
    }

    var isScrollable: Bool { contentWidth > bounds.width + 0.5 }

    func update(entries newEntries: [AppEntry]) {
        let ids = newEntries.map(\.bundleID)
        let sameOrder = ids == entries.map(\.bundleID)
        entries = newEntries
        if sameOrder {
            refreshIcons()
        } else {
            itemViews.removeAll()
            scrubber.reloadData()
            scrubber.selectedIndex = -1
        }
        needsLayout = true
    }

    /// Updates icons and running dots without rebuilding item views.
    func refreshIcons() {
        let running = AppCatalog.shared.runningBundleIDs
        for (index, view) in itemViews {
            guard index < entries.count else { continue }
            let entry = entries[index]
            if view.icon !== entry.icon { view.icon = entry.icon }
            let isRunning = running.contains(entry.bundleID)
            if view.isRunning != isRunning { view.isRunning = isRunning }
        }
    }

    private func disableElasticity() {
        func walk(_ view: NSView) {
            if let scrollView = view as? NSScrollView {
                scrollView.horizontalScrollElasticity = .none
                scrollView.verticalScrollElasticity = .none
            }
            for subview in view.subviews { walk(subview) }
        }
        walk(scrubber)
    }

    override func layout() {
        super.layout()
        disableElasticity()
    }

    // MARK: - NSScrubberDataSource / Delegate

    func numberOfItems(for scrubber: NSScrubber) -> Int {
        entries.count
    }

    func scrubber(_ scrubber: NSScrubber, viewForItemAt index: Int) -> NSScrubberItemView {
        let view = scrubber.makeItem(withIdentifier: Self.itemIdentifier, owner: nil)
            as! BarIconItemView
        let entry = entries[index]
        view.icon = entry.icon
        view.isRunning = AppCatalog.shared.runningBundleIDs.contains(entry.bundleID)
        itemViews[index] = view
        return view
    }

    func scrubber(_ scrubber: NSScrubber, didSelectItemAt index: Int) {
        guard index < entries.count else { return }
        if let view = itemViews[index] {
            playAppTapAnimation(on: view, minimize: AppCatalog.shared.willMinimize(entries[index].bundleID))
        }
        onPick?(index)
        // A scrubber only reports a change of selection; clear it so the same
        // icon can be tapped again.
        DispatchQueue.main.async { scrubber.selectedIndex = -1 }
    }
}