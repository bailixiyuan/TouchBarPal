import AppKit

/// The whole main bar is one custom item. Keeping every chip in a single view
/// lets the pet be a transparent overlay above all of them instead of being
/// squeezed into a dedicated slot of its own.
final class MainBarView: NSView {
    enum Monitor: CaseIterable {
        case weather, battery, cpu, memory
    }

    let clipboardButton = MainBarView.makeChip("剪贴板", symbol: "doc.on.clipboard")
    let phraseButton = MainBarView.makeChip("快捷输入", symbol: "keyboard")
    let appsButton = MainBarView.makeChip("应用", symbol: "square.grid.2x2")
    let shortcutButton = MainBarView.makeChip("快捷键", symbol: "command")
    let petWallButton = MainBarView.makeChip("宠物墙", symbol: "pawprint.fill")
    let musicButton = MainBarView.makeChip("音乐", symbol: "music.note")

    let weatherButton = MainBarView.makeChip("—°", symbol: "cloud.sun.fill")
    let batteryButton = MainBarView.makeChip("--%", symbol: "battery.100")
    let cpuButton = MainBarView.makeChip("0%", symbol: "cpu")
    let memoryButton = MainBarView.makeChip("0%", symbol: "memorychip")

    let pet = PetRunView()

    private var lastLoggedWidth: CGFloat = -1
    private var preferredWidth: CGFloat = NSView.noIntrinsicMetric
    /// Right-hand app row: a real NSScrubber, so it scrolls under a finger the
    /// same way the app picker page does.
    private(set) var appScrubber: BarAppScrubberView!
    /// Fired when the real bar width changes, so the controller can re-measure.
    var onWidthChange: (() -> Void)?
    /// Tapped app icon; the controller resolves the index against `barApps`.
    var onPickApp: ((Int) -> Void)?
    private var slotCount = 0
    private var monitors: [Monitor] = []
    private var showPet = true
    private var showMusic = true
    private var showPetWall = true

    /// Guard rail for pathological app lists; the strip scrolls, so this is
    /// only here to bound the pool of buttons.
    static let maximumBarApps = 200
    private let gap: CGFloat = 6
    private let appGap: CGFloat = 3
    private let appWidth: CGFloat = 28
    private let edge: CGFloat = 6
    private var lastLayoutWidth: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        for button in [clipboardButton, phraseButton, appsButton, shortcutButton, petWallButton,
                       musicButton, weatherButton, batteryButton, cpuButton, memoryButton] {
            addSubview(button)
        }

        appScrubber = BarAppScrubberView()
        appScrubber.onPick = { [weak self] index in self?.onPickApp?(index) }
        addSubview(appScrubber)

        pet.isHidden = true
        addSubview(pet)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// A custom Touch Bar item is exactly as wide as its view's intrinsic width,
    /// so a hard-coded number either leaves a blank strip on the right (860pt
    /// item in a 892pt bar) or gets clipped by the bar (1200pt item, 308pt
    /// lost). Declaring no intrinsic width makes the bar hand over the full
    /// available width, which is the only way to actually fill it.
    override var intrinsicContentSize: NSSize {
        NSSize(width: preferredWidth, height: 30)
    }

    /// Adopts the width of the window the bar lives in.
    ///
    /// A custom Touch Bar item is exactly as wide as its view's intrinsic width:
    /// `noIntrinsicMetric` makes the system hand over 892 of the 956pt window
    /// (64pt stays blank on the right), while a hard-coded number either leaves
    /// that blank or runs past the window and gets clipped. The bar window's own
    /// width is the real answer, so we read it once we are installed in it.
    private func adoptWindowWidth() {
        guard let width = window?.frame.width, width > 100,
              abs(width - preferredWidth) > 1 else { return }
        preferredWidth = width
        invalidateIntrinsicContentSize()
    }

    // MARK: - Content

    func configure(slots: Int, monitors: [Monitor], showPet: Bool, showMusic: Bool,
                   showPetWall: Bool) {
        slotCount = slots
        self.monitors = monitors
        self.showPet = showPet
        self.showMusic = showMusic
        self.showPetWall = showPetWall
        petWallButton.isHidden = !showPetWall
        musicButton.isHidden = !showMusic
        pet.isHidden = !showPet
        // A removed monitor keeps its old frame otherwise and stays drawn on
        // top of the app icons that move into its place.
        for monitor in Monitor.allCases {
            button(for: monitor).isHidden = !monitors.contains(monitor)
        }
        needsLayout = true
    }

    /// Hands the bar's app list to the scrubber.
    func updateApps(_ entries: [AppEntry]) {
        appScrubber.update(entries: entries)
    }

    func setTitle(_ button: ChipButton, _ title: String) {
        button.titleText = title
        needsLayout = true
    }

    func setSymbol(_ button: ChipButton, _ name: String?) {
        guard let name else { return }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        image?.isTemplate = true
        button.icon = image
    }

    // MARK: - Layout

    /// How many recent-app icons still fit beside the fixed chips and the
    /// currently enabled monitors. Monitors are wider than icons, so an exact
    /// measurement beats reserving a guessed number of slots.
    func appCapacity(for monitors: [Monitor]) -> Int {
        var used = edge * 2
        var fixed = [clipboardButton, phraseButton, appsButton, shortcutButton]
        if showPetWall { fixed.append(petWallButton) }
        for button in fixed {
            used += chipWidth(button) + gap
        }
        if showMusic { used += chipWidth(musicButton) + gap }
        for monitor in monitors {
            used += chipWidth(button(for: monitor)) + gap
        }
        if !monitors.isEmpty { used += 2 }
        let width = bounds.width > 0 ? bounds.width : intrinsicContentSize.width
        let available = width - used - appGap
        // Zero when even one icon does not fit; the layout pass below then
        // hides every slot instead of clipping them.
        return max(0, Int(available / (appWidth + appGap)))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        adoptWindowWidth()
    }

    override func layout() {
        super.layout()
        if let width = window?.frame.width, width > 100, abs(width - preferredWidth) > 1 {
            DispatchQueue.main.async { [weak self] in self?.adoptWindowWidth() }
        }
        if ProcessInfo.processInfo.environment["TBP_BAR_LOG"] != nil,
           lastLoggedWidth != bounds.width {
            lastLoggedWidth = bounds.width
            NSLog("TBP win=%.0f bounds=%.0f scrubber=%.0f items=%d content=%.0f",
                  window?.frame.width ?? -1,
                  bounds.width, appScrubber.frame.width,
                  appScrubber.itemCount, appScrubber.contentWidth)
        }

        if abs(bounds.width - lastLayoutWidth) > 1 {
            lastLayoutWidth = bounds.width
            DispatchQueue.main.async { [weak self] in self?.onWidthChange?() }
        }

        var x = edge
        let top: CGFloat = 2
        let height: CGFloat = 26

        func place(_ view: NSView, width: CGFloat, spacing: CGFloat = gap) {
            view.frame = NSRect(x: x, y: top, width: width, height: height)
            x += width + spacing
        }

        // Hard-stop at the real right edge: a capacity measured before the
        // bar reached its final width must never clip icons or the pet. The
        // same limit hides fixed chips that would otherwise run past the edge
        // on a very narrow bar instead of leaving un-clickable slivers.
        let limit = bounds.width - edge

        func placeChip(_ button: ChipButton, enabled: Bool = true) {
            guard enabled else {
                button.isHidden = true
                return
            }
            let width = chipWidth(button)
            guard x + width <= limit else {
                button.isHidden = true
                return
            }
            button.isHidden = false
            place(button, width: width)
        }

        placeChip(clipboardButton)
        placeChip(phraseButton)
        placeChip(appsButton)
        placeChip(shortcutButton)
        placeChip(petWallButton, enabled: showPetWall)
        placeChip(musicButton, enabled: showMusic)

        for monitor in monitors {
            placeChip(button(for: monitor))
        }

        if !monitors.isEmpty, !monitors.allSatisfy({ button(for: $0).isHidden }) { x += 2 }

        // The app row takes the whole remaining width; the scrubber decides how
        // many icons fit and scrolls the rest into reach.
        appScrubber.frame = NSRect(x: x, y: 0, width: max(0, limit - x), height: 30)

        if showPet { pet.frame = bounds }
    }

    private func chipWidth(_ button: ChipButton) -> CGFloat {
        let text = (button.titleText as NSString)
            .size(withAttributes: [.font: Self.font]).width
        let hasImage = button.icon != nil
        return (text + 24 + (hasImage ? 24 : 0)).rounded()
    }

    private func button(for monitor: Monitor) -> ChipButton {
        switch monitor {
        case .weather: return weatherButton
        case .battery: return batteryButton
        case .cpu: return cpuButton
        case .memory: return memoryButton
        }
    }

    private static let font = NSFont.systemFont(ofSize: 13, weight: .regular)

    private static func makeChip(_ title: String, symbol: String) -> ChipButton {
        let button = ChipButton(frame: .zero)
        button.titleText = title
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        image?.isTemplate = true
        button.icon = image
        return button
    }
}
