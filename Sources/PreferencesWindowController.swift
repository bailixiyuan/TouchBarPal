import AppKit

/// Main window: sidebar navigation on the left, scrolling card pages on the
/// right. Opened from the Dock icon / status menu.
///
/// Layout rules live in `PrefMetrics` / `PrefFont`; this file only places
/// controls. Every page is a scroll view so a taller page (music has twenty
/// controls) never gets squeezed to fit a fixed window.
final class PreferencesWindowController: NSWindowController,
                                        NSTableViewDataSource,
                                        NSTableViewDelegate,
                                        NSSearchFieldDelegate,
                                        NSWindowDelegate {

    private enum Tab: Int, CaseIterable {
        case bar, phrases, monitors, music, general

        var title: String {
            switch self {
            case .bar: return "工具栏"
            case .phrases: return "快捷输入"
            case .monitors: return "监控"
            case .music: return "音乐"
            case .general: return "通用"
            }
        }

        var symbol: String {
            switch self {
            case .bar: return "rectangle.split.3x1"
            case .phrases: return "text.cursor"
            case .monitors: return "gauge"
            case .music: return "music.note"
            case .general: return "gearshape"
            }
        }
    }

    /// One built page: the container shown inside the window plus the stack
    /// that carries the content, kept so the self-test can measure it.
    private struct Page {
        let container: NSView
        let column: NSView
    }

    // Shell
    private let sidebar = SidebarView()
    private let content = PageBackgroundView()
    private var panes: [NSView] = []
    private var pageColumns: [NSView] = []
    private var currentTab: Tab = .bar

    /// Self-test hook: how tall each tab's content wants to be. Pages scroll,
    /// so this is a sanity measure (no NaN, nothing absurd) rather than a
    /// hard "must fit the window" gate.
    var debugPaneFittingHeights: [CGFloat] {
        window?.contentView?.layoutSubtreeIfNeeded()
        return pageColumns.map { column in
            column.layoutSubtreeIfNeeded()
            return column.frame.height
        }
    }

    /// Self-test hook: every page must be scrollable.
    var debugPaneScrollViewCount: Int {
        panes.reduce(0) { total, pane in
            total + pane.subviews.filter { $0 is NSScrollView }.count
        }
    }

    // Bar tab
    private let table = NSTableView()
    private let scrollView = NSScrollView()
    private let modeControl = NSSegmentedControl(
        labels: ["最近使用", "自定义列表"],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let hintLabel = NSTextField(wrappingLabelWithString: "")
    private let searchField = NSSearchField()
    private let countLabel = NSTextField(labelWithString: "")
    private let countStepper = NSStepper()
    private lazy var clearHistoryButton = NSButton(
        title: "清空剪贴板历史", target: self, action: #selector(clearHistory)
    )

    private var rows: [AppEntry] = []
    private var query = ""
    private let loginItem = LoginItem()

    // MARK: - Init

    init() {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: PrefMetrics.windowSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "TouchBarPal 设置"
        window.minSize = PrefMetrics.windowMinimum
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = PrefColor.pageBackground(window.effectiveAppearance)

        super.init(window: window)
        window.delegate = self
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(monitorSettingsChanged(_:)),
            name: .monitorSettingsChanged,
            object: nil
        )
        // Keep the music status line honest: the controller reports queue load
        // success/failure and NetEase disappearing while the page is open.
        MusicController.shared.onStateChange = { [weak self] in
            guard let self, self.window?.isVisible == true else { return }
            self.musicRefreshStatus()
        }
        buildInterface(in: window)
        window.center()
        reloadRows()
        syncControls()
        select(.bar)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Interface

    private func buildInterface(in window: NSWindow) {
        guard let root = window.contentView else { return }
        root.wantsLayer = true

        sidebar.translatesAutoresizingMaskIntoConstraints = false
        sidebar.configure(items: Tab.allCases.map { ($0.title, $0.symbol) })
        sidebar.onSelect = { [weak self] index in
            guard let self, let tab = Tab(rawValue: index) else { return }
            self.select(tab)
        }

        content.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sidebar)

        let divider = HairlineView(.vertical)
        divider.alphaValue = 0.8
        root.addSubview(divider)
        NSLayoutConstraint.activate([
            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.topAnchor.constraint(equalTo: root.topAnchor),
            divider.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        root.addSubview(content)

        let pages = [makeBarPane(), makePhrasesPane(), makeMonitorsPane(),
                     makeMusicPane(), makeGeneralPane()]
        panes.removeAll()
        pageColumns.removeAll()
        for page in pages {
            let container = page.container
            container.translatesAutoresizingMaskIntoConstraints = false
            container.isHidden = true
            content.addSubview(container)
            NSLayoutConstraint.activate([
                container.topAnchor.constraint(equalTo: content.topAnchor),
                container.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                container.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                container.trailingAnchor.constraint(equalTo: content.trailingAnchor)
            ])
            panes.append(container)
            pageColumns.append(page.column)
        }

        NSLayoutConstraint.activate([
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: PrefMetrics.sidebarWidth),

            content.topAnchor.constraint(equalTo: root.topAnchor),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor)
        ])
    }

    /// Wraps a header and a list of blocks into a scrolling page whose content
    /// column is centred and capped at `PrefMetrics.contentMaxWidth`.
    /// Pages are content-sized: blocks keep their intrinsic height and the
    /// document only grows to the viewport when the content is shorter. No
    /// block is ever stretched, which is what keeps rows at a fixed 44 pt.
    /// Pages are content-sized: blocks are chained by explicit constraints, so
    /// a row can never be stretched by leftover window height. The chain's
    /// bottom pin is only 750, which lets it give way when the page is shorter
    /// than the viewport and leaves the slack below the last card.
    private func makePage(header: PageHeaderView, blocks: [NSView]) -> Page {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false

        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false

        let column = FlippedView()
        column.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(column)
        scroll.documentView = document

        let all = [header] + blocks
        column.setContentHuggingPriority(.required, for: .vertical)
        var previous: NSView?
        for block in all {
            block.translatesAutoresizingMaskIntoConstraints = false
            column.addSubview(block)
            block.setContentHuggingPriority(.required, for: .vertical)
            block.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            if let previous {
                block.topAnchor.constraint(equalTo: previous.bottomAnchor,
                                           constant: PrefMetrics.blockGap).isActive = true
            } else {
                block.topAnchor.constraint(equalTo: column.topAnchor).isActive = true
            }
            previous = block
        }
        guard let last = previous else { return Page(container: NSView(), column: column) }
        last.bottomAnchor.constraint(equalTo: column.bottomAnchor).isActive = true

        // The content column fills the pane up to the max width, then centres.
        let fill = column.widthAnchor.constraint(equalTo: document.widthAnchor,
                                                 constant: -(PrefMetrics.pageSide * 2))
        fill.priority = .defaultHigh

        // A required lower bound, not an equality: the document is exactly
        // as tall as max(content, viewport) and the column keeps its own
        // content height, so nothing can be stretched.
        let pin = document.bottomAnchor.constraint(greaterThanOrEqualTo: column.bottomAnchor,
                                                   constant: PrefMetrics.pageBottom)

        let prefer = column.widthAnchor.constraint(equalToConstant: PrefMetrics.contentMaxWidth)
        prefer.priority = .defaultLow
        prefer.isActive = true

        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),

            column.topAnchor.constraint(equalTo: document.topAnchor, constant: PrefMetrics.pageTop),
            column.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            column.leadingAnchor.constraint(greaterThanOrEqualTo: document.leadingAnchor,
                                            constant: PrefMetrics.pageSide),
            column.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor,
                                             constant: -PrefMetrics.pageSide),
            column.widthAnchor.constraint(greaterThanOrEqualToConstant: 420),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: PrefMetrics.contentMaxWidth),
            pin,
            fill
        ])

        let container = NSView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            // Start below the transparent titlebar so scrolled cards never
            // run into the window's top edge.
            scroll.topAnchor.constraint(equalTo: container.topAnchor,
                                        constant: PrefMetrics.pageTitleBarInset),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return Page(container: container, column: column)
    }

    private func makeBarPane() -> Page {
        let header = PageHeaderView(
            title: "工具栏",
            subtitle: "决定 Touch Bar 主条上出现哪些 App。改动会立刻生效，不需要重启。"
        )

        modeControl.target = self
        modeControl.action = #selector(modeChanged)
        modeControl.controlSize = .regular
        modeControl.widthAnchor.constraint(equalToConstant: 220).isActive = true

        countStepper.minValue = 1
        countStepper.maxValue = Double(AppSettings.maximumRecentLimit)
        countStepper.increment = 1
        countStepper.valueWraps = false
        countStepper.target = self
        countStepper.action = #selector(countChanged)

        countLabel.font = PrefFont.value
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right
        countLabel.widthAnchor.constraint(equalToConstant: 28).isActive = true

        let countStack = NSStackView(views: [countLabel, countStepper])
        countStack.orientation = .horizontal
        countStack.alignment = .centerY
        countStack.spacing = PrefMetrics.controlGap

        clearHistoryButton.bezelStyle = .rounded
        clearHistoryButton.controlSize = .regular

        let settingsCard = CardView(rows: [
            SettingsRow(title: "显示方式", accessory: modeControl),
            SettingsRow(title: "最近使用数量", accessory: countStack),
            SettingsRow(title: "剪贴板历史", accessory: clearHistoryButton, showsSeparator: false)
        ])

        hintLabel.font = PrefFont.footnote
        hintLabel.textColor = .secondaryLabelColor

        searchField.placeholderString = "搜索 App"
        searchField.delegate = self
        searchField.widthAnchor.constraint(equalToConstant: 240).isActive = true

        table.style = .plain
        table.headerView = nil
        table.rowHeight = 40
        table.intercellSpacing = NSSize(width: 8, height: 0)
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .regular
        table.allowsMultipleSelection = false
        table.dataSource = self
        table.delegate = self
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("app")))
        table.registerForDraggedTypes([.string])
        table.target = self
        table.doubleAction = #selector(toggleRow)

        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let enableAll = NSButton(title: "全部启用", target: self, action: #selector(enableAll))
        let disableAll = NSButton(title: "全部停用", target: self, action: #selector(disableAll))
        let refresh = NSButton(title: "刷新列表", target: self, action: #selector(refreshList))
        for button in [enableAll, disableAll, refresh] {
            button.bezelStyle = .rounded
            button.controlSize = .regular
        }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttonRow = NSStackView(views: [enableAll, disableAll, refresh, spacer])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = PrefMetrics.itemGap

        let listStack = NSStackView(views: [scrollView, buttonRow])
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 10
        scrollView.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
        buttonRow.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
        scrollView.setContentHuggingPriority(.init(rawValue: 1), for: .vertical)

        let listCard = CardView(content: listStack, insets: NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8))
        scrollView.heightAnchor.constraint(equalToConstant: 260).isActive = true

        let searchRow = NSStackView(views: [searchField, NSView()])
        searchRow.orientation = .horizontal
        searchRow.alignment = .centerY

        return makePage(header: header,
                        blocks: [settingsCard, hintLabel, searchRow, listCard])
    }

    private func makePhrasesPane() -> Page {
        let header = PageHeaderView(
            title: "快捷输入",
            subtitle: "这些短语会出现在 Touch Bar 的「快捷输入」页，点一下即输入到当前 App。"
        )

        phraseTable.style = .plain
        phraseTable.headerView = nil
        phraseTable.rowHeight = 32
        phraseTable.intercellSpacing = NSSize(width: 8, height: 0)
        phraseTable.usesAlternatingRowBackgroundColors = false
        phraseTable.backgroundColor = .clear
        phraseTable.allowsMultipleSelection = false
        phraseTable.dataSource = self
        phraseTable.delegate = self
        phraseTable.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("phrase")))
        phraseTable.registerForDraggedTypes([.string])
        phraseTable.target = self
        phraseTable.doubleAction = #selector(useSelectedPhrase)

        phraseScroll.documentView = phraseTable
        phraseScroll.hasVerticalScroller = true
        phraseScroll.autohidesScrollers = true
        phraseScroll.drawsBackground = false
        phraseScroll.borderType = .noBorder

        phraseField.placeholderString = "输入一条短语，按回车或点「添加」"
        phraseField.font = PrefFont.rowTitle
        phraseField.target = self
        phraseField.action = #selector(addPhrase)

        let addButton = NSButton(title: "添加", target: self, action: #selector(addPhrase))
        let updateButton = NSButton(title: "更新所选", target: self, action: #selector(updatePhrase))
        let deleteButton = NSButton(title: "删除所选", target: self, action: #selector(deletePhrase))
        for button in [addButton, updateButton, deleteButton] {
            button.bezelStyle = .rounded
            button.controlSize = .regular
        }

        let addRow = NSStackView(views: [phraseField, addButton])
        addRow.orientation = .horizontal
        addRow.alignment = .centerY
        addRow.spacing = PrefMetrics.itemGap
        addButton.setContentHuggingPriority(.required, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let actionRow = NSStackView(views: [spacer, updateButton, deleteButton])
        actionRow.orientation = .horizontal
        actionRow.alignment = .centerY
        actionRow.spacing = PrefMetrics.itemGap

        let listStack = NSStackView(views: [phraseScroll, addRow, actionRow])
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 10
        for row in [phraseScroll, addRow, actionRow] as [NSView] {
            row.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
        }
        phraseScroll.setContentHuggingPriority(.init(rawValue: 1), for: .vertical)
        phraseScroll.heightAnchor.constraint(equalToConstant: 420).isActive = true

        let listCard = CardView(content: listStack,
                                insets: NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8))

        return makePage(header: header, blocks: [listCard])
    }

    private func makeMonitorsPane() -> Page {
        let header = PageHeaderView(
            title: "监控",
            subtitle: "监控项显示在主条的快捷入口右侧。CPU / 内存每 2 秒刷新，天气每 15 分钟刷新。"
        )

        for box in [weatherCheck, batteryCheck, cpuCheck, memoryCheck] {
            box.target = self
            box.action = #selector(monitorToggled)
        }

        let monitorCard = CardView(rows: [
            SettingsRow(title: "天气", detail: "当前城市与温度，显示在主条右侧", accessory: weatherCheck),
            SettingsRow(title: "电池电量", detail: "当前电量与充电状态", accessory: batteryCheck),
            SettingsRow(title: "CPU 占用", accessory: cpuCheck),
            SettingsRow(title: "内存占用", accessory: memoryCheck, showsSeparator: false)
        ])

        cityField.placeholderString = "如：上海 / Tokyo"
        cityField.stringValue = AppSettings.shared.cityName
        cityField.font = PrefFont.rowTitle
        cityField.target = self
        cityField.action = #selector(saveCity)
        cityField.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true

        let saveButton = NSButton(title: "保存城市", target: self, action: #selector(saveCity))
        let locateButton = NSButton(title: "自动定位", target: self, action: #selector(locateMe))
        for button in [saveButton, locateButton] {
            button.bezelStyle = .rounded
            button.controlSize = .regular
        }

        let cityStack = NSStackView(views: [cityField, saveButton, locateButton])
        cityStack.orientation = .horizontal
        cityStack.alignment = .centerY
        cityStack.spacing = PrefMetrics.controlGap

        let cityCard = CardView(rows: [
            SettingsRow(title: "天气城市", detail: "输入城市名后回车，或让系统自动定位",
                        accessory: cityStack, showsSeparator: false)
        ])

        cityStatus.font = PrefFont.footnote
        cityStatus.textColor = .secondaryLabelColor

        return makePage(header: header, blocks: [monitorCard, cityCard, cityStatus])
    }

    /// One tunable number of the flow appearance.  Raw values double as the
    /// `NSSlider.tag`, so a single action handles every slider.
    private enum MusicSlider: Int, CaseIterable {
        case sideCoverSize = 0, spacing, centerGap, tilt, edgeFade
        case lyricSize, lyricSpeed, mainCorner, sideCorner, infoCorner

        var title: String {
            switch self {
            case .sideCoverSize: return "侧封面大小"
            case .spacing: return "封面间距"
            case .centerGap: return "主封面两侧"
            case .tilt: return "倾斜角度"
            case .edgeFade: return "边缘渐隐"
            case .lyricSize: return "歌词字号"
            case .lyricSpeed: return "歌词滚动"
            case .mainCorner: return "主封面圆角"
            case .sideCorner: return "侧封面圆角"
            case .infoCorner: return "信息栏圆角"
            }
        }

        var range: ClosedRange<Double> {
            switch self {
            case .sideCoverSize: return FlowSettings.sideCoverRange
            case .spacing: return FlowSettings.spacingRange
            case .centerGap: return FlowSettings.centerGapRange
            case .tilt: return FlowSettings.tiltRange
            case .edgeFade: return FlowSettings.fadeRange
            case .lyricSize: return FlowSettings.lyricSizeRange
            case .lyricSpeed: return FlowSettings.lyricSpeedRange
            case .mainCorner, .sideCorner: return FlowSettings.coverCornerRange
            case .infoCorner: return FlowSettings.cornerRange
            }
        }

        func value(from settings: FlowSettings) -> Double {
            switch self {
            case .sideCoverSize: return settings.sideCoverSize
            case .spacing: return settings.spacing
            case .centerGap: return settings.centerGap
            case .tilt: return settings.tiltDegrees
            case .edgeFade: return settings.edgeFade
            case .lyricSize: return settings.lyricSize
            case .lyricSpeed: return settings.lyricSpeed
            case .mainCorner: return settings.mainCoverCorner
            case .sideCorner: return settings.sideCoverCorner
            case .infoCorner: return settings.infoCorner
            }
        }

        func apply(_ value: Double, to settings: inout FlowSettings) {
            switch self {
            case .sideCoverSize: settings.sideCoverSize = value
            case .spacing: settings.spacing = value
            case .centerGap: settings.centerGap = value
            case .tilt: settings.tiltDegrees = value
            case .edgeFade: settings.edgeFade = value
            case .lyricSize: settings.lyricSize = value
            case .lyricSpeed: settings.lyricSpeed = value
            case .mainCorner: settings.mainCoverCorner = value
            case .sideCorner: settings.sideCoverCorner = value
            case .infoCorner: settings.infoCorner = value
            }
        }

        func format(_ value: Double) -> String {
            switch self {
            case .edgeFade: return "\(Int((value * 100).rounded()))%"
            case .tilt: return "\(Int(value.rounded()))°"
            case .lyricSpeed: return String(format: "%.0f pt/s", value)
            case .lyricSize: return String(format: "%.1f pt", value)
            case .sideCoverSize, .spacing, .centerGap, .mainCorner, .sideCorner, .infoCorner:
                return "\(Int(value.rounded())) pt"
            }
        }
    }

    /// One boolean of the flow appearance; raw values double as `NSButton.tag`.
    private enum MusicToggle: Int, CaseIterable {
        case lyrics = 0, autoFitLyric, keepCover, evenSpacing
        case flatCovers, hideInfoPanel, infoBlur, equalSideSize, keepAwake

        var title: String {
            switch self {
            case .lyrics: return "显示歌词"
            case .autoFitLyric: return "歌词自动缩放"
            case .keepCover: return "歌词时保留封面"
            case .evenSpacing: return "封面等距"
            case .flatCovers: return "平面封面（无倾斜）"
            case .hideInfoPanel: return "隐藏信息栏"
            case .infoBlur: return "信息栏磨砂"
            case .equalSideSize: return "侧封面同尺寸"
            case .keepAwake: return "保持常亮"
            }
        }

        func isOn(_ settings: FlowSettings) -> Bool {
            switch self {
            case .lyrics: return settings.lyricsEnabled
            case .autoFitLyric: return settings.autoFitLyricFont
            case .keepCover: return settings.keepCoverWithLyrics
            case .evenSpacing: return settings.evenSpacing
            case .flatCovers: return settings.flatCovers
            case .hideInfoPanel: return settings.hideInfoPanel
            case .infoBlur: return settings.infoBlur
            case .equalSideSize: return settings.equalSideSize
            case .keepAwake: return settings.keepAwake
            }
        }

        func set(_ on: Bool, in settings: inout FlowSettings) {
            switch self {
            case .lyrics: settings.lyricsEnabled = on
            case .autoFitLyric: settings.autoFitLyricFont = on
            case .keepCover: settings.keepCoverWithLyrics = on
            case .evenSpacing: settings.evenSpacing = on
            case .flatCovers: settings.flatCovers = on
            case .hideInfoPanel: settings.hideInfoPanel = on
            case .infoBlur: settings.infoBlur = on
            case .equalSideSize: settings.equalSideSize = on
            case .keepAwake: settings.keepAwake = on
            }
        }
    }

    private func makeMusicPane() -> Page {
        let header = PageHeaderView(
            title: "音乐",
            subtitle: "主条上的音符入口打开封面流：左右拖动选歌，轻点封面播放或暂停。"
            + "队列来自网易云本机调试端口 127.0.0.1:9222。"
        )

        musicEnableCheck.target = self
        musicEnableCheck.action = #selector(musicEntryToggled)

        musicStatus.font = PrefFont.rowDetail
        musicStatus.textColor = .secondaryLabelColor

        musicStatusButton.target = self
        musicStatusButton.action = #selector(musicRefreshStatus)
        musicRestartButton.target = self
        musicRestartButton.action = #selector(musicRestart)
        musicResetButton.target = self
        musicResetButton.action = #selector(musicReset)
        for button in [musicStatusButton, musicRestartButton, musicResetButton] {
            button.bezelStyle = .rounded
            button.controlSize = .regular
        }

        let connectionCard = CardView(rows: [
            SettingsRow(title: "在主条上显示音乐入口", accessory: musicEnableCheck),
            SettingsRow(title: "连接状态", detailView: musicStatus, accessory: musicStatusButton),
            SettingsRow(title: "控制端口", detail: "网易云需要以调试模式运行才能被控制",
                        accessory: musicRestartButton, showsSeparator: false)
        ])

        // Sliders: two columns of label / slider / value cells.
        let sliderCells = MusicSlider.allCases.map { makeMusicSliderCell($0) }
        let sliderGrid = makeGrid(from: sliderCells, columns: 2)
        let sliderCard = CardView(content: sliderGrid,
                                  insets: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))

        // Switches: two columns of checkboxes, same rhythm as the sliders.
        let toggleCells: [NSView] = MusicToggle.allCases.map { spec in
            let box = NSButton(checkboxWithTitle: spec.title, target: self,
                               action: #selector(musicToggled(_:)))
            box.tag = spec.rawValue
            box.font = PrefFont.rowTitle
            musicToggles[spec] = box
            return box
        }
        let toggleGrid = makeGrid(from: toggleCells, columns: 2)
        let toggleCard = CardView(content: toggleGrid,
                                  insets: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let resetRow = NSStackView(views: [musicResetButton, spacer])
        resetRow.orientation = .horizontal
        resetRow.alignment = .centerY

        return makePage(header: header,
                        blocks: [connectionCard,
                                 SectionLabel("封面流外观"),
                                 sliderCard,
                                 SectionLabel("显示选项"),
                                 toggleCard,
                                 resetRow])
    }

    /// Lays `views` out in a fixed-column grid; the last row may be short.
    private func makeGrid(from views: [NSView], columns: Int) -> NSGridView {
        var gridRows: [[NSView]] = []
        var index = 0
        while index < views.count {
            var row = Array(views[index..<min(index + columns, views.count)])
            while row.count < columns { row.append(NSGridCell.emptyContentView) }
            gridRows.append(row)
            index += columns
        }
        let grid = NSGridView(views: gridRows)
        grid.rowSpacing = 10
        grid.columnSpacing = 20
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.column(at: 0).xPlacement = .fill
        if columns > 1, grid.numberOfColumns > 1 {
            grid.column(at: 1).xPlacement = .fill
        }
        return grid
    }

    private func makeMusicSliderCell(_ spec: MusicSlider) -> NSView {
        let values = MusicSettingsStore.shared.values

        let label = NSTextField(labelWithString: spec.title)
        label.font = PrefFont.rowDetail
        label.textColor = .secondaryLabelColor
        label.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        let slider = NSSlider(value: spec.value(from: values),
                              minValue: spec.range.lowerBound,
                              maxValue: spec.range.upperBound,
                              target: self,
                              action: #selector(musicSliderChanged(_:)))
        slider.tag = spec.rawValue
        slider.controlSize = .small

        let value = NSTextField(labelWithString: spec.format(spec.value(from: values)))
        value.font = PrefFont.value
        value.textColor = .secondaryLabelColor
        value.alignment = .right
        value.widthAnchor.constraint(equalToConstant: 52).isActive = true

        musicSliderRows[spec] = (slider, value)

        let row = NSStackView(views: [label, slider, value])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = PrefMetrics.controlGap

        let cell = NSStackView(views: [label, row])
        cell.orientation = .vertical
        cell.alignment = .leading
        cell.spacing = 1
        cell.translatesAutoresizingMaskIntoConstraints = false
        row.widthAnchor.constraint(equalTo: cell.widthAnchor).isActive = true
        return cell
    }

    private func makeGeneralPane() -> Page {
        let header = PageHeaderView(
            title: "通用",
            subtitle: "启动、宠物、粘贴授权与诊断工具。"
        )

        loginCheckbox.target = self
        loginCheckbox.action = #selector(toggleLogin)

        petCheckbox.target = self
        petCheckbox.action = #selector(petToggled)

        petWallCheckbox.target = self
        petWallCheckbox.action = #selector(petWallToggled)

        let startupCard = CardView(rows: [
            SettingsRow(title: "登录时自动启动", detail: "开机后在后台常驻，随时可以呼出",
                        accessory: loginCheckbox),
            SettingsRow(title: "显示宠物", detail: "顶层动画浮在主条上方",
                        accessory: petCheckbox),
            SettingsRow(title: "宠物墙", detail: "在主条上保留一键换宠物的入口",
                        accessory: petWallCheckbox, showsSeparator: false)
        ])

        petPicker.onPick = { [weak self] asset in
            self?.petSelected(asset)
        }

        petImportButton.target = self
        petImportButton.action = #selector(importPet)
        petDeleteButton.target = self
        petDeleteButton.action = #selector(deletePet)
        petImportButton.bezelStyle = .rounded
        petDeleteButton.bezelStyle = .rounded
        petImportButton.controlSize = .regular
        petDeleteButton.controlSize = .regular

        let petSpacer = NSView()
        petSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let petFooter = NSStackView(views: [petImportButton, petDeleteButton, petSpacer])
        petFooter.orientation = .horizontal
        petFooter.alignment = .centerY
        petFooter.spacing = PrefMetrics.itemGap

        let petBody = NSStackView(views: [SectionLabel("宠物形象"), petPicker, petFooter])
        petBody.orientation = .vertical
        petBody.alignment = .leading
        petBody.spacing = 10
        petPicker.widthAnchor.constraint(equalTo: petBody.widthAnchor).isActive = true
        petFooter.widthAnchor.constraint(equalTo: petBody.widthAnchor).isActive = true

        let petCard = CardView(content: petBody,
                               insets: NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12))

        let petHint = makeFootnote(
            "可导入 Codex 宠物文件夹（pet.json + 8 列、至少 9 行的透明精灵图）。"
        )

        accessibilityLabel.font = PrefFont.rowDetail
        accessibilityLabel.textColor = .secondaryLabelColor
        accessibilityLabel.lineBreakMode = .byTruncatingTail

        let accessButton = NSButton(title: "打开辅助功能设置", target: self,
                                    action: #selector(openAccessibility))
        accessButton.bezelStyle = .rounded
        accessButton.controlSize = .regular

        let privacyCard = CardView(rows: [
            SettingsRow(title: "自动粘贴",
                        detailView: accessibilityLabel,
                        accessory: accessButton,
                        showsSeparator: false)
        ])

        let helpButton = NSButton(title: "使用说明", target: self, action: #selector(showHelp))
        let diagnosticsButton = NSButton(title: "诊断信息", target: self, action: #selector(showDiagnostics))
        let customizeButton = NSButton(title: "自定义 Touch Bar", target: self,
                                       action: #selector(customizeTouchBar))
        for button in [helpButton, diagnosticsButton, customizeButton] {
            button.bezelStyle = .rounded
            button.controlSize = .regular
        }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let toolRow = NSStackView(views: [helpButton, diagnosticsButton, customizeButton, spacer])
        toolRow.orientation = .horizontal
        toolRow.alignment = .centerY
        toolRow.spacing = PrefMetrics.itemGap

        let about = makeFootnote(
            "TouchBarPal 是一款全局 Touch Bar 工具：剪贴板历史、快捷输入和 App 启动器。\n"
            + "点工具条最左侧的 × 只会把它收起到 Control Strip，可从这里的开关或 Control Strip 恢复。"
        )

        return makePage(header: header,
                        blocks: [startupCard, petCard, petHint, privacyCard, toolRow, about])
    }

    // MARK: - Tabs

    /// Self-test / screenshot hook: switch pages without a mouse.
    func debugSelectTab(_ index: Int) {
        guard let tab = Tab(rawValue: index) else { return }
        select(tab)
    }

    private func select(_ tab: Tab) {
        currentTab = tab
        sidebar.selectedIndex = tab.rawValue

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for (index, pane) in panes.enumerated() {
            if index == tab.rawValue {
                pane.isHidden = false
                pane.alphaValue = reduceMotion ? 1 : 0
            } else {
                pane.isHidden = true
                pane.alphaValue = 1
            }
        }
        if !reduceMotion, tab.rawValue < panes.count {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.allowsImplicitAnimation = true
                panes[tab.rawValue].animator().alphaValue = 1
            }
        }

        syncControls()
        if tab == .music { musicRefreshStatus() }
    }

    // MARK: - Controls

    /// Toggle switch, the modern replacement for a bare checkbox.
    private static func makeSwitch() -> NSButton {
        let button = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        button.setButtonType(.switch)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    private let phraseTable = NSTableView()
    private let phraseScroll = NSScrollView()
    private let phraseField = NSTextField()
    private let loginCheckbox = PreferencesWindowController.makeSwitch()
    private let petCheckbox = PreferencesWindowController.makeSwitch()
    private let petWallCheckbox = PreferencesWindowController.makeSwitch()
    private let petPicker = PetPickerView()
    private let petImportButton = NSButton(title: "导入…", target: nil, action: nil)
    private let petDeleteButton = NSButton(title: "删除", target: nil, action: nil)
    private let weatherCheck = PreferencesWindowController.makeSwitch()
    private let batteryCheck = PreferencesWindowController.makeSwitch()
    private let cpuCheck = PreferencesWindowController.makeSwitch()
    private let memoryCheck = PreferencesWindowController.makeSwitch()
    private let cityField = NSTextField()
    private let cityStatus = NSTextField(labelWithString: "")
    private let accessibilityLabel = NSTextField(labelWithString: "")

    // Music tab
    private let musicEnableCheck = PreferencesWindowController.makeSwitch()
    private let musicStatus = NSTextField(labelWithString: "")
    private let musicStatusButton = NSButton(title: "刷新连接状态", target: nil, action: nil)
    private let musicRestartButton = NSButton(title: "以调试模式重启网易云", target: nil, action: nil)
    private let musicResetButton = NSButton(title: "恢复外观默认", target: nil, action: nil)
    private var musicSliderRows: [MusicSlider: (slider: NSSlider, value: NSTextField)] = [:]
    private var musicToggles: [MusicToggle: NSButton] = [:]

    // MARK: - Data

    private func reloadRows() {
        let all = AppCatalog.shared.orderedApps

        var sorted: [AppEntry]
        if AppSettings.shared.mode == .custom {
            var byID: [String: AppEntry] = [:]
            for entry in all { byID[entry.bundleID] = entry }
            var picked: [AppEntry] = []
            for id in AppSettings.shared.customBundleIDs {
                if let entry = byID.removeValue(forKey: id) { picked.append(entry) }
            }
            let rest = byID.values.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            sorted = picked + rest
        } else {
            sorted = all.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }

        if !query.isEmpty {
            sorted = sorted.filter { $0.name.localizedCaseInsensitiveContains(query) }
        }
        rows = sorted
        table.reloadData()
    }

    @objc private func syncControls() {
        let custom = AppSettings.shared.mode == .custom
        modeControl.selectedSegment = custom ? 1 : 0
        countStepper.integerValue = AppSettings.shared.recentLimit
        countLabel.stringValue = "\(AppSettings.shared.recentLimit)"
        countStepper.isHidden = custom
        countLabel.isHidden = custom
        clearHistoryButton.title = "清空剪贴板历史（\(ClipboardStore.shared.items.count)）"

        if custom {
            hintLabel.stringValue = AppSettings.shared.isEmptyCustomList
                ? "勾选要固定在 Touch Bar 上的 App，可拖动调整顺序。当前列表为空，暂时回退为最近使用。"
                : "勾选要固定在 Touch Bar 上的 App，可拖动调整顺序。未勾选的 App 不会出现在条上。"
        } else {
            hintLabel.stringValue = "条上显示最近使用的 App。取消勾选可把 App 从 Touch Bar 上隐藏（也会从「应用」列表里移除）。"
        }

        weatherCheck.state = AppSettings.shared.showWeather ? .on : .off
        batteryCheck.state = AppSettings.shared.showBattery ? .on : .off
        cpuCheck.state = AppSettings.shared.showCPU ? .on : .off
        memoryCheck.state = AppSettings.shared.showMemory ? .on : .off
        if cityField.currentEditor() == nil {
            cityField.stringValue = AppSettings.shared.cityName
        }
        if AppSettings.shared.weatherLatitude == nil {
            cityStatus.stringValue = AppSettings.shared.cityName.isEmpty
                ? "未设置城市，天气不会显示。"
                : "\(AppSettings.shared.cityName)，请重新输入城市名。"
        } else {
            cityStatus.stringValue = "当前城市：\(AppSettings.shared.cityName)"
        }

        loginCheckbox.state = loginItem.isEnabled ? .on : .off
        petCheckbox.state = AppSettings.shared.showPet ? .on : .off
        petWallCheckbox.state = AppSettings.shared.showPetWall ? .on : .off
        reloadPetPicker()
        accessibilityLabel.stringValue = AXIsProcessTrusted()
            ? "自动粘贴：已授权"
            : "自动粘贴：未授权（未授权时只复制，需手动按 ⌘V）"
        syncMusicControls()
    }

    private func syncMusicControls() {
        musicEnableCheck.state = AppSettings.shared.showMusic ? .on : .off
        let values = MusicSettingsStore.shared.values
        for (spec, row) in musicSliderRows {
            let value = spec.value(from: values)
            if row.slider.doubleValue != value { row.slider.doubleValue = value }
            row.value.stringValue = spec.format(value)
        }
        for (spec, box) in musicToggles {
            box.state = spec.isOn(values) ? .on : .off
        }
    }

    // MARK: - Music actions

    @objc private func musicEntryToggled() {
        AppSettings.shared.showMusic = musicEnableCheck.state == .on
    }

    @objc private func musicSliderChanged(_ sender: NSSlider) {
        guard let spec = MusicSlider(rawValue: sender.tag) else { return }
        var values = MusicSettingsStore.shared.values
        spec.apply(sender.doubleValue, to: &values)
        MusicSettingsStore.shared.values = values
        musicSliderRows[spec]?.value.stringValue = spec.format(sender.doubleValue)
    }

    @objc private func musicToggled(_ sender: NSButton) {
        guard let spec = MusicToggle(rawValue: sender.tag) else { return }
        var values = MusicSettingsStore.shared.values
        spec.set(sender.state == .on, in: &values)
        MusicSettingsStore.shared.values = values
    }

    @objc private func musicReset() {
        MusicSettingsStore.shared.reset()
        syncMusicControls()
    }

    @objc private func musicRefreshStatus() {
        musicStatus.stringValue = "正在检查网易云控制端口…"
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let available = MusicController.shared.bridgeAvailable
            DispatchQueue.main.async {
                guard let self else { return }
                self.musicStatus.stringValue = available
                    ? "网易云控制端口：已连接（127.0.0.1:9222）"
                    : "网易云控制端口：未连接，需要以调试模式重启网易云"
            }
        }
    }

    @objc private func musicRestart() {
        musicRestartButton.isEnabled = false
        musicStatus.stringValue = "正在重启网易云…"
        MusicController.shared.restartOrLaunchNetEase { [weak self] ready in
            guard let self else { return }
            self.musicRestartButton.isEnabled = true
            self.musicRefreshStatus()
            if !ready { self.musicStatus.stringValue = "网易云已启动，正在等待调试端口…" }
        }
    }

    private func applyChange(_ body: () -> Void) {
        body()
        reloadRows()
        syncControls()
    }

    // MARK: - Actions

    @objc private func petWallToggled() {
        AppSettings.shared.showPetWall = petWallCheckbox.state == .on
    }

    @objc private func petToggled() {
        AppSettings.shared.showPet = petCheckbox.state == .on
        reloadPetPicker()
    }

    /// Mirrors the installed pets into the tiled picker and marks the active
    /// one. Dimmed while the pet overlay is switched off.
    private func reloadPetPicker() {
        petPicker.assets = PetLibrary.shared.pets
        let selected = PetLibrary.shared.selected()
        petPicker.selectedID = selected.id
        petPicker.alphaValue = AppSettings.shared.showPet ? 1 : 0.55
        petDeleteButton.isEnabled = !selected.isBuiltIn
    }

    /// Picking a tile both selects the pet and switches the overlay on, since
    /// choosing one is the obvious way to ask for it to be shown.
    private func petSelected(_ asset: PetAsset) {
        AppSettings.shared.selectedPetID = asset.id
        AppSettings.shared.showPet = true
        petCheckbox.state = .on
        petPicker.selectedID = asset.id
        petPicker.alphaValue = 1
        petDeleteButton.isEnabled = !asset.isBuiltIn
    }

    @objc private func importPet() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "选择包含 pet.json 和标准精灵图的宠物文件夹"
        panel.prompt = "导入"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let pet = try PetLibrary.shared.importPackage(from: url)
            AppSettings.shared.selectedPetID = pet.id
            AppSettings.shared.showPet = true
            petCheckbox.state = .on
            reloadPetPicker()
        } catch {
            let alert = NSAlert()
            alert.messageText = "导入失败"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func deletePet() {
        let selected = PetLibrary.shared.selected()
        guard !selected.isBuiltIn else { return }
        do {
            try PetLibrary.shared.remove(selected)
            AppSettings.shared.selectedPetID = PetAsset.builtIn.id
            reloadPetPicker()
        } catch {
            let alert = NSAlert()
            alert.messageText = "删除失败"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func monitorToggled() {
        // Four separate writes would otherwise redraw the bar and rebuild the
        // pet wall four times per click.
        AppSettings.shared.batch {
            AppSettings.shared.showWeather = weatherCheck.state == .on
            AppSettings.shared.showBattery = batteryCheck.state == .on
            AppSettings.shared.showCPU = cpuCheck.state == .on
            AppSettings.shared.showMemory = memoryCheck.state == .on
        }
    }

    @objc private func saveCity() {
        MonitorCenter.shared.saveCity(cityField.stringValue)
        cityStatus.stringValue = "正在查找位置…"
    }

    @objc private func locateMe() {
        MonitorCenter.shared.locateMe()
        cityStatus.stringValue = "正在定位…"
    }

    @objc private func monitorSettingsChanged(_ notification: Notification) {
        if let error = notification.userInfo?["error"] as? String {
            cityStatus.stringValue = error
        }
        syncControls()
    }

    @objc private func modeChanged() {
        AppSettings.shared.mode = modeControl.selectedSegment == 1 ? .custom : .recent
        reloadRows()
        syncControls()
    }

    @objc private func countChanged() {
        AppSettings.shared.recentLimit = countStepper.integerValue
        syncControls()
    }

    @objc private func toggleRow() {
        let row = table.clickedRow
        guard row >= 0, row < rows.count else { return }
        toggle(row: row)
    }

    private func toggle(row: Int) {
        guard row < rows.count else { return }
        let entry = rows[row]
        applyChange {
            if AppSettings.shared.mode == .custom {
                AppSettings.shared.setInCustomList(
                    !AppSettings.shared.isInCustomList(entry.bundleID),
                    for: entry.bundleID
                )
            } else {
                AppSettings.shared.setHidden(
                    !AppSettings.shared.isHidden(entry.bundleID),
                    for: entry.bundleID
                )
            }
        }
    }

    @objc private func enableAll() {
        applyChange {
            for entry in rows {
                if AppSettings.shared.mode == .custom {
                    AppSettings.shared.setInCustomList(true, for: entry.bundleID)
                } else {
                    AppSettings.shared.setHidden(false, for: entry.bundleID)
                }
            }
        }
    }

    @objc private func disableAll() {
        applyChange {
            for entry in rows {
                if AppSettings.shared.mode == .custom {
                    AppSettings.shared.setInCustomList(false, for: entry.bundleID)
                } else {
                    AppSettings.shared.setHidden(true, for: entry.bundleID)
                }
            }
        }
    }

    @objc private func refreshList() {
        AppCatalog.shared.reload()
        reloadRows()
    }

    @objc private func clearHistory() {
        ClipboardStore.shared.clear()
        syncControls()
    }

    @objc private func toggleLogin() {
        _ = loginItem.setEnabled(!loginItem.isEnabled)
        syncControls()
    }

    @objc private func openAccessibility() {
        (NSApp.delegate as? AppDelegate)?.openAccessibility()
        syncControls()
    }

    @objc private func showHelp() {
        (NSApp.delegate as? AppDelegate)?.showHelp()
    }

    @objc private func showDiagnostics() {
        (NSApp.delegate as? AppDelegate)?.showDiagnostics()
    }

    @objc private func customizeTouchBar() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.toggleTouchBarCustomizationPalette(nil)
    }

    @objc private func addPhrase() {
        if QuickPhraseStore.shared.add(phraseField.stringValue) {
            phraseField.stringValue = ""
            phraseTable.reloadData()
            phraseTable.scrollRowToVisible(max(QuickPhraseStore.shared.items.count - 1, 0))
        } else {
            NSSound.beep()
        }
    }

    @objc private func updatePhrase() {
        let row = phraseTable.selectedRow
        guard row >= 0 else { return }
        if QuickPhraseStore.shared.replace(at: row, with: phraseField.stringValue) {
            phraseField.stringValue = ""
            phraseTable.reloadData()
        } else {
            NSSound.beep()
        }
    }

    @objc private func deletePhrase() {
        let row = phraseTable.selectedRow
        guard row >= 0 else { return }
        QuickPhraseStore.shared.remove(at: row)
        phraseTable.reloadData()
    }

    @objc private func useSelectedPhrase() {
        let row = phraseTable.clickedRow
        guard row >= 0, row < QuickPhraseStore.shared.items.count else { return }
        phraseField.stringValue = QuickPhraseStore.shared.items[row]
        phraseField.selectText(nil)
    }

    // MARK: - Search

    func controlTextDidChange(_ notification: Notification) {
        query = searchField.stringValue
        reloadRows()
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === phraseTable ? QuickPhraseStore.shared.items.count : rows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === phraseTable {
            let cell = NSTableCellView()
            let label = NSTextField(labelWithString: QuickPhraseStore.shared.items[row])
            label.lineBreakMode = .byTruncatingTail
            label.font = .systemFont(ofSize: 13)
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell
        }
        let cell = AppRowView()
        cell.configure(with: rows[row])
        cell.checkbox.tag = row
        cell.checkbox.target = self
        cell.checkbox.action = #selector(checkboxClicked(_:))
        return cell
    }

    @objc private func checkboxClicked(_ sender: NSButton) {
        toggle(row: sender.tag)
    }

    // MARK: Drag & drop reordering

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        if tableView === phraseTable {
            guard row < QuickPhraseStore.shared.items.count else { return nil }
            let item = NSPasteboardItem()
            item.setString(String(row), forType: .string)
            return item
        }
        guard AppSettings.shared.mode == .custom,
              row < rows.count,
              AppSettings.shared.isInCustomList(rows[row].bundleID) else {
            return nil
        }
        let item = NSPasteboardItem()
        item.setString(rows[row].bundleID, forType: .string)
        return item
    }

    func tableView(_ tableView: NSTableView,
                   validateDrop info: NSDraggingInfo,
                   proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        if tableView === phraseTable { return .move }
        guard AppSettings.shared.mode == .custom else { return [] }
        return .move
    }

    func tableView(_ tableView: NSTableView,
                   acceptDrop info: NSDraggingInfo,
                   row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        if tableView === phraseTable {
            guard let text = info.draggingPasteboard.string(forType: .string),
                  let source = Int(text) else { return false }
            QuickPhraseStore.shared.move(from: source, to: row)
            phraseTable.reloadData()
            return true
        }
        guard AppSettings.shared.mode == .custom,
              let draggedID = info.draggingPasteboard.string(forType: .string),
              let source = AppSettings.shared.customBundleIDs.firstIndex(of: draggedID) else {
            return false
        }

        var destination = AppSettings.shared.customBundleIDs.count
        if row < rows.count {
            if let index = AppSettings.shared.customBundleIDs.firstIndex(of: rows[row].bundleID) {
                destination = index
            }
        }

        var ids = AppSettings.shared.customBundleIDs
        let value = ids.remove(at: source)
        if destination > source { destination -= 1 }
        ids.insert(value, at: min(max(destination, 0), ids.count))
        AppSettings.shared.setInCustomList(true, for: value)
        AppSettings.shared.customBundleIDs = ids
        AppSettings.shared.onChange?()
        reloadRows()
        return true
    }

    // MARK: - Window

    /// A menu-bar app has no Dock presence, so a minimised settings window is
    /// left without an app icon next to it. While this window exists the app
    /// behaves like a regular app; closing it hands the Dock back.
    override func showWindow(_ sender: Any?) {
        NSApp.setActivationPolicy(.regular)
        super.showWindow(sender)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        reloadRows()
        syncControls()
    }
}

/// Checkbox + icon + name row.
final class AppRowView: NSTableCellView {
    let checkbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)

        iconView.imageScaling = .scaleProportionallyDown
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.font = PrefFont.rowTitle
        nameLabel.textColor = .labelColor

        let stack = NSStackView(views: [checkbox, iconView, nameLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 24),
            iconView.heightAnchor.constraint(equalToConstant: 24),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with entry: AppEntry) {
        iconView.image = entry.icon
        nameLabel.stringValue = entry.name

        switch AppSettings.shared.mode {
        case .custom:
            checkbox.state = AppSettings.shared.isInCustomList(entry.bundleID) ? .on : .off
        case .recent:
            checkbox.state = AppSettings.shared.isHidden(entry.bundleID) ? .off : .on
        }
    }
}
