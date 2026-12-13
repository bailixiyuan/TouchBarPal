import AppKit

/// Design tokens for the settings window.
///
/// Every number and colour used by `PreferencesWindowController` comes from
/// here, so a spacing tweak is one edit instead of forty. Sizes follow an 8 pt
/// grid, radii stay in the 6–10 pt band macOS uses for grouped containers, and
/// every colour is a semantic system colour so light and dark appearance come
/// out right without a second palette.
enum PrefMetrics {
    static let windowSize = NSSize(width: 900, height: 680)
    static let windowMinimum = NSSize(width: 780, height: 560)

    static let sidebarWidth: CGFloat = 208
    static let sidebarTopInset: CGFloat = 52   // clears the traffic lights
    static let sidebarRowHeight: CGFloat = 30
    static let sidebarRowInset: CGFloat = 10
    static let sidebarRowSpacing: CGFloat = 2

    static let contentMaxWidth: CGFloat = 720
    /// Space reserved for the transparent titlebar: scrolled content stops
    /// below the traffic-light band instead of running into the window edge.
    static let pageTitleBarInset: CGFloat = 28
    static let pageTop: CGFloat = 6
    static let pageBottom: CGFloat = 32
    static let pageSide: CGFloat = 32

    static let rowHeight: CGFloat = 44
    static let rowInset: CGFloat = 16
    static let cardRadius: CGFloat = 10
    static let controlRadius: CGFloat = 6

    static let blockGap: CGFloat = 22
    static let itemGap: CGFloat = 8
    static let controlGap: CGFloat = 6
}

enum PrefFont {
    static let pageTitle = NSFont.systemFont(ofSize: 22, weight: .semibold)
    static let pageSubtitle = NSFont.systemFont(ofSize: 12)
    static let section = NSFont.systemFont(ofSize: 11, weight: .semibold)
    static let rowTitle = NSFont.systemFont(ofSize: 13, weight: .regular)
    static let rowDetail = NSFont.systemFont(ofSize: 11.5)
    static let value = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
    static let sidebar = NSFont.systemFont(ofSize: 13, weight: .medium)
    static let footnote = NSFont.systemFont(ofSize: 11.5)
}

enum PrefColor {
    static var cardFill: NSColor { NSColor.controlBackgroundColor }
    static var cardStroke: NSColor { NSColor.separatorColor }
    static var hover: NSColor { NSColor.labelColor.withAlphaComponent(0.07) }

    /// `windowBackgroundColor` equals `controlBackgroundColor` (both pure
    /// white) in Aqua, which would make every card invisible. The page gets
    /// its own slightly recessed tone so the white cards read as cards.
    static func pageBackground(_ appearance: NSAppearance) -> NSColor {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.06, green: 0.06, blue: 0.06, alpha: 1)
            : NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1)
    }
}

/// Opaque page backdrop behind the scrolling content.
final class PageBackgroundView: NSView {
    override var wantsUpdateLayer: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLayer() {
        layer?.backgroundColor = PrefColor.pageBackground(effectiveAppearance).cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

// MARK: - Containers

/// A top-left origin view, so a scrolling document lays out downwards the way
/// the constraint maths expects.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Rounded grouped container, macOS 13 System Settings style: one fill, one
/// hairline, hairline separators between rows.
final class CardView: NSView {
    private let stack = NSStackView()

    override var wantsUpdateLayer: Bool { true }

    init(rows: [NSView] = []) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PrefMetrics.cardRadius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.masksToBounds = true
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        for row in rows { append(row) }
    }

    /// An arbitrary view inset inside the card (a table, a grid of controls).
    convenience init(content: NSView, insets: NSEdgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)) {
        self.init(rows: [])
        let pad = NSView()
        pad.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        pad.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: pad.topAnchor, constant: insets.top),
            content.leadingAnchor.constraint(equalTo: pad.leadingAnchor, constant: insets.left),
            content.trailingAnchor.constraint(equalTo: pad.trailingAnchor, constant: -insets.right),
            content.bottomAnchor.constraint(equalTo: pad.bottomAnchor, constant: -insets.bottom)
        ])
        append(pad)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func append(_ row: NSView) {
        row.translatesAutoresizingMaskIntoConstraints = false
        row.setContentHuggingPriority(.required, for: .vertical)
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    override func updateLayer() {
        layer?.backgroundColor = PrefColor.cardFill.cgColor
        layer?.borderColor = PrefColor.cardStroke.cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// 1 pt rule that redraws itself for light and dark appearance. Only the
/// cross-axis is fixed, so a vertical rule can span a view's full height.
final class HairlineView: NSView {
    enum Axis { case horizontal, vertical }

    override var wantsUpdateLayer: Bool { true }

    init(_ axis: Axis = .horizontal) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        switch axis {
        case .horizontal:
            heightAnchor.constraint(equalToConstant: 1).isActive = true
        case .vertical:
            widthAnchor.constraint(equalToConstant: 1).isActive = true
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

// MARK: - Rows

/// One settings line: title on the left, optional single-line detail beneath,
/// the control on the right, hairline underneath.
final class SettingsRow: NSView {
    private let titleLabel: NSTextField
    private let detailLabel: NSTextField?
    private let accessory: NSView?
    private let line = HairlineView()

    init(title: String,
         detail: String? = nil,
         detailView: NSTextField? = nil,
         accessory: NSView? = nil,
         showsSeparator: Bool = true,
         minHeight: CGFloat = PrefMetrics.rowHeight) {
        titleLabel = NSTextField(labelWithString: title)
        var resolvedDetail = detailView
        if resolvedDetail == nil, let detail {
            let label = NSTextField(labelWithString: detail)
            label.font = PrefFont.rowDetail
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            resolvedDetail = label
        }
        detailLabel = resolvedDetail
        self.accessory = accessory
        super.init(frame: .zero)
        wantsLayer = true

        titleLabel.font = PrefFont.rowTitle
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        // An explicit height: a plain NSView has no intrinsic size, so a
        // `>=` bound alone lets NSStackView redistribute slack into this row.
        let height = detailView != nil || detail != nil ? minHeight + 5 : minHeight
        var constraints: [NSLayoutConstraint] = [
            heightAnchor.constraint(equalToConstant: height)
        ]

        if let detail = detailLabel {
            detail.font = PrefFont.rowDetail
            detail.textColor = .secondaryLabelColor
            detail.lineBreakMode = .byTruncatingTail
            detail.translatesAutoresizingMaskIntoConstraints = false
            addSubview(detail)
            constraints += [
                titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor,
                                                    constant: PrefMetrics.rowInset),
                titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 9),
                detail.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
                detail.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
                detail.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9)
            ]
        } else {
            constraints += [
                titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor,
                                                    constant: PrefMetrics.rowInset),
                titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
            ]
        }

        if let accessory {
            accessory.translatesAutoresizingMaskIntoConstraints = false
            addSubview(accessory)
            constraints += [
                accessory.trailingAnchor.constraint(equalTo: trailingAnchor,
                                                    constant: -PrefMetrics.rowInset),
                accessory.centerYAnchor.constraint(equalTo: centerYAnchor),
                accessory.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor,
                                                   constant: 12),
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: accessory.leadingAnchor,
                                                     constant: -12)
            ]
            if let detail = detailLabel {
                constraints.append(detail.trailingAnchor.constraint(lessThanOrEqualTo: accessory.leadingAnchor,
                                                                    constant: -12))
            }
        } else {
            constraints.append(titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor,
                                                                    constant: -PrefMetrics.rowInset))
        }

        if showsSeparator {
            addSubview(line)
            constraints += [
                line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PrefMetrics.rowInset),
                line.trailingAnchor.constraint(equalTo: trailingAnchor),
                line.bottomAnchor.constraint(equalTo: bottomAnchor)
            ]
        }

        NSLayoutConstraint.activate(constraints)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

// MARK: - Page furniture

/// Page headline plus one-line explanation, replacing the old per-pane heading
/// that duplicated the window title.
final class PageHeaderView: NSView {
    init(title: String, subtitle: String) {
        super.init(frame: .zero)
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = PrefFont.pageTitle
        titleLabel.textColor = .labelColor

        let subtitleLabel = NSTextField(wrappingLabelWithString: subtitle)
        subtitleLabel.font = PrefFont.pageSubtitle
        subtitleLabel.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [titleLabel, subtitleLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            subtitleLabel.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Small secondary caption that introduces a group of cards.
final class SectionLabel: NSTextField {
    init(_ text: String) {
        super.init(frame: .zero)
        stringValue = text
        font = PrefFont.section
        textColor = .secondaryLabelColor
        isEditable = false
        isBordered = false
        drawsBackground = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Word-wrapped explanatory paragraph that sits under a card.
func makeFootnote(_ text: String) -> NSTextField {
    let label = NSTextField(wrappingLabelWithString: text)
    label.font = PrefFont.footnote
    label.textColor = .secondaryLabelColor
    return label
}

// MARK: - Sidebar

/// One sidebar entry. Drawn by hand instead of using a source list so the
/// selected pill, hover state and symbol tint stay under our control.
final class SidebarButton: NSView {
    var onActivate: (() -> Void)?
    var isSelected = false { didSet { refresh() } }

    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var hovered = false { didSet { refresh() } }
    private var tracking: NSTrackingArea?

    override var wantsUpdateLayer: Bool { true }

    init(title: String, symbolName: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PrefMetrics.controlRadius
        layer?.cornerCurve = .continuous

        icon.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        icon.contentTintColor = .secondaryLabelColor
        icon.imageScaling = .scaleProportionallyDown

        label.stringValue = title
        label.font = PrefFont.sidebar
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail

        for view in [icon, label] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: PrefMetrics.sidebarRowHeight),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 17),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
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
        if isSelected {
            layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            label.textColor = .white
            icon.contentTintColor = .white
        } else if hovered {
            layer?.backgroundColor = PrefColor.hover.cgColor
            label.textColor = .labelColor
            icon.contentTintColor = .labelColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            label.textColor = .labelColor
            icon.contentTintColor = .secondaryLabelColor
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onActivate?()
    }
}

/// Vibrancy sidebar holding the navigation pills.
final class SidebarView: NSVisualEffectView {
    var onSelect: ((Int) -> Void)?
    var selectedIndex: Int = 0 {
        didSet { applySelection() }
    }

    private var buttons: [SidebarButton] = []
    private let stack = NSStackView()

    init() {
        super.init(frame: .zero)
        material = .sidebar
        blendingMode = .behindWindow
        state = .followsWindowActiveState
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = PrefMetrics.sidebarRowSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: PrefMetrics.sidebarTopInset),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor,
                                           constant: PrefMetrics.sidebarRowInset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor,
                                            constant: -PrefMetrics.sidebarRowInset)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(items: [(String, String)]) {
        for button in buttons {
            stack.removeArrangedSubview(button)
            button.removeFromSuperview()
        }
        buttons = items.enumerated().map { index, item in
            let button = SidebarButton(title: item.0, symbolName: item.1)
            button.onActivate = { [weak self] in self?.onSelect?(index) }
            stack.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            return button
        }
        applySelection()
    }

    private func applySelection() {
        for (index, button) in buttons.enumerated() {
            button.isSelected = index == selectedIndex
        }
    }
}