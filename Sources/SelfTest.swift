import AppKit

/// Headless checks: `TouchBarPal.app/Contents/MacOS/TouchBarPal --selftest`.
enum SelfTest {
    static func run() {
        _ = NSApplication.shared
        // Match the login-agent style used by the harness; a regular app that
        // never runs its event loop can keep itself frontmost.
        NSApp.setActivationPolicy(.accessory)
        var failures = 0

        func check(_ name: String, _ condition: Bool) {
            print((condition ? "PASS  " : "FAIL  ") + name)
            if !condition { failures += 1 }
        }

        print("INFO  accessibility trusted: \(AXIsProcessTrusted())")

        // Private API surface ------------------------------------------------
        check(
            "private presentSystemModalTouchBar selector",
            NSTouchBar.responds(to: NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:"))
        )
        check(
            "private addSystemTrayItem selector",
            NSTouchBarItem.responds(to: NSSelectorFromString("addSystemTrayItem:"))
        )

        // Clipboard store ----------------------------------------------------
        let temporaryStore = FileManager.default.temporaryDirectory
            .appendingPathComponent("touchbarpal-selftest-\(UUID().uuidString).json")
        let store = ClipboardStore(storeURL: temporaryStore, maxItems: 5, startMonitoring: false)
        let pasteboard = NSPasteboard.general
        let savedClipboard = pasteboard.string(forType: .string)

        let token = "TouchBarPal selftest \(UUID().uuidString)"
        pasteboard.clearContents()
        pasteboard.setString(token, forType: .string)
        store.poll()
        check("captures plain text", store.items.first?.text == token)

        let countAfterFirstCapture = store.items.count
        pasteboard.clearContents()
        pasteboard.setString(token, forType: .string)
        store.poll()
        check(
            "deduplicates repeated text",
            store.items.count == countAfterFirstCapture && store.items.first?.text == token
        )

        let image = NSImage(size: NSSize(width: 20, height: 10))
        image.lockFocus()
        NSColor.systemPink.setFill()
        NSRect(x: 0, y: 0, width: 20, height: 10).fill()
        image.unlockFocus()
        if let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            pasteboard.clearContents()
            pasteboard.setData(png, forType: .png)
            store.poll()
            check("captures images", store.items.first?.isImage == true)
            check("labels image size", store.items.first?.preview == "图片 \(rep.pixelsWide)×\(rep.pixelsHigh)")
            let imageFile = store.items.first.flatMap {
                store.imageURL(for: $0).map { FileManager.default.fileExists(atPath: $0.path) }
            }
            check("stores the image file", imageFile == true)
            if let item = store.items.first {
                store.paste(item)
                check("puts an image back on the pasteboard",
                      NSPasteboard.general.data(forType: .png) != nil)
            }

            // Finder copies an image file as file URL + generic icon TIFF.
            let source = FileManager.default.temporaryDirectory
                .appendingPathComponent("tbp-copied-\(UUID().uuidString).png")
            try? png.write(to: source)
            defer { try? FileManager.default.removeItem(at: source) }
            pasteboard.clearContents()
            pasteboard.declareTypes([.fileURL, .tiff], owner: nil)
            pasteboard.setString(source.absoluteString, forType: .fileURL)
            pasteboard.setData(rep.representation(using: .tiff, properties: [:]) ?? Data(), forType: .tiff)
            store.poll()
            check("captures copied image files", store.items.first?.isFile == true)
            check("labels copied files", store.items.first?.preview.hasPrefix("文件 ") == true)
            if let item = store.items.first {
                store.paste(item)
                check("pastes copied files as file URLs",
                      NSPasteboard.general.string(forType: .fileURL) != nil)
                check("pastes copied files as images too",
                      NSPasteboard.general.data(forType: .png) != nil)
                let stored = store.imageURL(for: item)
                store.clear()
                check("clearing empties the history", store.items.isEmpty)
                check("clearing deletes image files",
                      stored.map { !FileManager.default.fileExists(atPath: $0.path) } == true)
            }
        }

        pasteboard.clearContents()
        let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        pasteboard.declareTypes([.string, concealedType], owner: nil)
        pasteboard.setString("concealed-value", forType: .string)
        pasteboard.setString("1", forType: concealedType)
        store.poll()
        check(
            "skips concealed clipboard content",
            !store.items.contains { $0.text == "concealed-value" }
        )

        for index in 0..<10 {
            pasteboard.clearContents()
            pasteboard.setString("item-\(index)", forType: .string)
            store.poll()
        }
        check(
            "respects the history limit",
            store.items.count == 5 && store.items.first?.text == "item-9"
        )
        check("persists history JSON", FileManager.default.fileExists(atPath: temporaryStore.path))

        // App scanner --------------------------------------------------------
        let candidates = AppCatalog.scanCandidates()
        check("finds installed applications", candidates.count > 5)
        check("finds Finder", candidates.contains { $0.bundleID == "com.apple.finder" })
        check("finds Safari", candidates.contains { $0.bundleID == "com.apple.Safari" })

        // `LSUIElement` only means "starts hidden from the Dock" — Electron apps
        // such as LocalSend set it — so it must not hide a launchable app.
        let scanRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("tbp-scan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scanRoot) }
        try? FileManager.default.createDirectory(at: scanRoot, withIntermediateDirectories: true)
        func fakeApp(_ name: String, id: String, info: [String: Any]) {
            let url = scanRoot.appendingPathComponent("\(name).app/Contents")
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "CFBundlePackageType": "APPL",
                "CFBundleIdentifier": id,
                "CFBundleName": name
            ].merging(info) { $1 }
            (plist as NSDictionary).write(to: url.appendingPathComponent("Info.plist"), atomically: true)
        }
        fakeApp("MenuBarTool", id: "test.menubar", info: ["LSUIElement": true])
        fakeApp("PlainApp", id: "test.plain", info: [:])
        fakeApp("BackgroundAgent", id: "test.agent", info: ["LSBackgroundOnly": true])
        let scanned = AppCatalog.scanCandidates(roots: [scanRoot.path], extraBundles: [])
        check("scans menu-bar apps", scanned.contains { $0.bundleID == "test.menubar" })
        check("scans ordinary apps", scanned.contains { $0.bundleID == "test.plain" })
        check("skips background-only agents", !scanned.contains { $0.bundleID == "test.agent" })
        check(
            "loads app icons",
            NSWorkspace.shared.icon(forFile: candidates.first?.url.path ?? "/").size.width > 0
        )

        let entries = candidates.map {
            AppEntry(bundleID: $0.bundleID, name: $0.name, url: $0.url, icon: NSImage())
        }
        let sorted = AppCatalog.alphabetical(entries)
        check(
            "all-apps list is alphabetical",
            zip(sorted, sorted.dropFirst()).allSatisfy {
                $0.name.localizedStandardCompare($1.name) != .orderedDescending
            }
        )

        // Second tap on the last activated app must collapse it.
        if let running = NSWorkspace.shared.runningApplications.first(where: {
            !$0.isTerminated && $0.activationPolicy == .regular
                && $0.bundleIdentifier != Bundle.main.bundleIdentifier
        }), let bundleID = running.bundleIdentifier {
            AppCatalog.shared.markLastExternal(running)
            check("second tap minimises the active app", AppCatalog.shared.willMinimize(bundleID))
            AppCatalog.shared.markLastExternal(running)
            // Let the app's own launch activation settle first.
            let settleDeadline = Date().addingTimeInterval(2)
            while Date() < settleDeadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
            NSApp.deactivate()
            running.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
            let activationDeadline = Date().addingTimeInterval(3)
            while NSWorkspace.shared.frontmostApplication?.bundleIdentifier != bundleID,
                  Date() < activationDeadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
            AppCatalog.shared.markLastExternal(nil)
            print("INFO  frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil") target=\(bundleID)")
            check("frontmost app minimises on the first tap", AppCatalog.shared.willMinimize(bundleID))
            check("background app is not minimised", !AppCatalog.shared.willMinimize("com.example.not-running"))
            AppCatalog.shared.markLastExternal(nil)
        }

        // Recent ordering refreshes at most once an hour.
        AppCatalog.shared.reload()
        let scanDeadline = Date().addingTimeInterval(5)
        while AppCatalog.shared.apps.isEmpty, Date() < scanDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        AppCatalog.shared.rebuildRecentOrder()
        let stableOrder = AppCatalog.shared.orderedApps.map(\.bundleID)
        check("recent order builds", !stableOrder.isEmpty)
        if let leastRecent = stableOrder.last {
            AppCatalog.shared.updateMRUForTest(leastRecent)
            check(
                "recent order does not change within the hour",
                AppCatalog.shared.orderedApps.map(\.bundleID) == stableOrder
            )
            AppCatalog.shared.rebuildRecentOrder()
            check("forced rebuild applies the new order", AppCatalog.shared.orderedApps.first?.bundleID == leastRecent)
        }

        // Minimising uses AX so the window animates like the yellow button.
        // Full-screen windows cannot be minimised on some apps, so prefer a
        // candidate that has at least one normal window.
        func hasNormalWindow(_ app: NSRunningApplication) -> Bool {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var windowsValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsValue) == .success,
                  let windows = windowsValue as? [AXUIElement] else { return false }
            return windows.contains { window in
                var fullScreen: CFTypeRef?
                let ok = AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &fullScreen) == .success
                return !(ok && (fullScreen as? Bool) == true)
            }
        }
        let target = NSWorkspace.shared.runningApplications.first { app in
            guard !app.isTerminated, app.activationPolicy == .regular,
                  app.bundleIdentifier != Bundle.main.bundleIdentifier,
                  app.bundleIdentifier != "com.apple.finder" else { return false }
            return hasNormalWindow(app)
        }
        func minimizedState(_ window: AXUIElement) -> Bool {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value)
            return (value as? Bool) == true
        }
        print("INFO  minimize target:", target?.localizedName ?? "none", "trusted:", AXIsProcessTrusted())
        if let target {
            // Bring the chosen app's normal window into an unminimised state
            // first, otherwise `minimize` would restore it instead.
            let axApp = AXUIElementCreateApplication(target.processIdentifier)
            var wv: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &wv) == .success,
               let windows = wv as? [AXUIElement] {
                for candidate in windows {
                    var fs: CFTypeRef?
                    let known = AXUIElementCopyAttributeValue(candidate, "AXFullScreen" as CFString, &fs) == .success
                    if known && (fs as? Bool) == true { continue }
                    var mini: CFTypeRef?
                    AXUIElementCopyAttributeValue(candidate, kAXMinimizedAttribute as CFString, &mini)
                    if (mini as? Bool) == true {
                        AXUIElementSetAttributeValue(candidate, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                        for _ in 0..<10 {
                            usleep(60_000)
                            AXUIElementCopyAttributeValue(candidate, kAXMinimizedAttribute as CFString, &mini)
                            if (mini as? Bool) != true { break }
                        }
                    }
                    break
                }
            }
        }
        if let target, let window = AppCatalog.shared.minimize(target) {
            var state = minimizedState(window)
            for _ in 0..<10 where !state {
                usleep(60_000)
                state = minimizedState(window)
            }
            check("AX minimise sets the window minimised", state)
            if let entry = AppCatalog.shared.apps.first(where: { $0.bundleID == target.bundleIdentifier }) {
                AppCatalog.shared.launch(entry)
            } else {
                AppCatalog.shared.minimize(target)
            }
            for _ in 0..<10 where minimizedState(window) {
                usleep(60_000)
            }
            check("first tap restores a minimised app", !minimizedState(window))
            target.activate(options: [.activateAllWindows])
        }

        // Quick phrases ------------------------------------------------------
        let phrasesBefore = QuickPhraseStore.shared.items
        let phraseToken = "phrase-\(UUID().uuidString)"
        check("adds a quick phrase", QuickPhraseStore.shared.add(phraseToken))
        check("stores the phrase text", QuickPhraseStore.shared.items.last == phraseToken)
        check("deduplicates quick phrases", !QuickPhraseStore.shared.add(phraseToken))
        if !QuickPhraseStore.shared.items.isEmpty {
            QuickPhraseStore.shared.remove(at: QuickPhraseStore.shared.items.count - 1)
        }
        check("removes a quick phrase", QuickPhraseStore.shared.items == phrasesBefore)

        // Monitors -----------------------------------------------------------
        check("formats small speeds", MonitorCenter.speedText(0) == "0B")
        check("formats kilobyte speeds", MonitorCenter.speedText(2048) == "2.0K")
        check("formats megabyte speeds", MonitorCenter.speedText(1.5 * 1024 * 1024) == "1.5M")
        check("maps clear weather", MonitorCenter.symbolName(for: 0) == "sun.max.fill")
        check("maps rain weather", MonitorCenter.symbolName(for: 61) == "cloud.rain.fill")
        check("maps thunder weather", MonitorCenter.symbolName(for: 95) == "cloud.bolt.rain.fill")
        check("describes clear weather", MonitorCenter.conditionText(for: 0) == "晴")
        check("describes rain weather", MonitorCenter.conditionText(for: 61) == "雨")

        let batteryBefore = AppSettings.shared.showBattery
        AppSettings.shared.showBattery = !batteryBefore
        check("bundles the pet spritesheet",
              Bundle.main.url(forResource: "spritesheet", withExtension: "webp") != nil)
        let petView = PetRunView(frame: NSRect(x: 0, y: 0, width: 400, height: 30))
        check("pet overlay passes taps through", petView.hitTest(NSPoint(x: 200, y: 15)) == nil)
        check("pet overlay receives taps on itself", petView.hitTest(NSPoint(x: 80, y: 15)) != nil)
        petView.react()
        check("tapping the pet reacts", petView.isReacting)
        check("built-in pet has a sheet", PetAsset.builtIn.sheetURL != nil)

        let chip = ClipChipView(frame: NSRect(x: 0, y: 0, width: 152, height: 30))
        chip.showPlaceholder("暂无记录")
        check("empty clipboard chip has no thumbnail", !chip.showsThumbnail)
        check("empty clipboard chip shows the placeholder", chip.text == "暂无记录")

        let wall = PetWallView(frame: NSRect(x: 0, y: 0, width: 840, height: 30))
        wall.configure(assets: [.builtIn])
        check("a single pet does not scroll", !wall.isScrolling)
        check("the built-in pet has idle frames", wall.frameCount(for: .builtIn) > 1)
        let many = (0..<20).map { PetAsset(id: "fake-\($0)", name: "假宠物", directory: nil) }
        wall.configure(assets: many)
        check("an overflowing wall scrolls", wall.isScrolling)

        // One full set width of travel must wrap back to the start, keeping the
        // marquee seamless instead of jumping.
        wall.tick(1)
        check("the marquee moves", wall.offset > 0)
        wall.tick(10_000)
        check("the marquee wraps within one set", wall.offset >= 0 && wall.offset < wall.setWidth)

        var selected: PetAsset?
        wall.onSelect = { selected = $0 }
        wall.select(many[2])
        check("tapping a wall cell selects that pet", selected?.id == many[2].id)
        wall.configure(assets: [.builtIn])

        // The settings page shows pets as a tiled picker, so every installed
        // pet must be visible and the active one clearly marked.
        let picker = PetPickerView()
        picker.assets = [.builtIn] + Array(many.prefix(7))
        check("pet picker builds a tile per pet", picker.debugTileCount == 8)
        picker.selectedID = many[1].id
        check("pet picker marks the selected tile", picker.debugSelectedTileIndex == 2)
        picker.selectedID = PetAsset.builtIn.id
        check("pet picker prefers the built-in pet", picker.debugSelectedTileIndex == 0)
        check("pet thumbnails crop the idle frame",
              (PetThumbnail.image(for: .builtIn)?.size.width ?? 0) > 8)
        picker.frame = NSRect(x: 0, y: 0, width: 560, height: 300)
        picker.layoutSubtreeIfNeeded()
        check("pet picker wraps into rows", picker.debugColumns >= 3 && picker.debugTileWidth < 200)
        check("pet picker wraps onto a second row",
              picker.bounds.height > 200 && picker.bounds.height < 300)

        let capacityBar = MainBarView(frame: NSRect(x: 0, y: 0, width: 860, height: 30))
        capacityBar.configure(slots: 4, monitors: [], showPet: true, showMusic: true,
                              showPetWall: true)
        let wallCapacity = capacityBar.appCapacity(for: [])
        capacityBar.configure(slots: 4, monitors: [], showPet: true, showMusic: true,
                              showPetWall: false)
        check("the pet wall chip can be switched off", capacityBar.petWallButton.isHidden)
        check("switching the pet wall off frees a slot",
              capacityBar.appCapacity(for: []) > wallCapacity)
        capacityBar.configure(slots: 4, monitors: [], showPet: true, showMusic: true,
                              showPetWall: true)
        check("the pet wall chip comes back", !capacityBar.petWallButton.isHidden)
        // The app row is a real NSScrubber that fills the remaining width and
        // scrolls natively, so no app is dropped when monitors take the space.
        func makeEntries(_ count: Int) -> [AppEntry] {
            (0..<count).map { index in
                AppEntry(bundleID: "test.bar.\(index)", name: "App \(index)",
                         url: URL(fileURLWithPath: "/Applications/App \(index).app"),
                         icon: NSImage(size: NSSize(width: 22, height: 22)))
            }
        }

        let bar = MainBarView(frame: NSRect(x: 0, y: 0, width: 760, height: 30))
        bar.configure(slots: 12, monitors: [], showPet: false, showMusic: true, showPetWall: true)
        bar.updateApps(makeEntries(12))
        bar.layoutSubtreeIfNeeded()
        let appsRow = bar.appScrubber!
        check("app row reaches the right edge", abs(appsRow.frame.maxX - (760 - 6)) < 1)
        check("app row holds every app", appsRow.itemCount == 12)
        check("an overflowing app row scrolls", appsRow.isScrollable)

        // Tapping an icon reports its index and nothing else.
        var picked: Int?
        appsRow.onPick = { picked = $0 }
        appsRow.scrubber(NSScrubber(), didSelectItemAt: 3)
        check("a tapped icon reports its app", picked == 3)

        bar.updateApps(makeEntries(3))
        bar.layoutSubtreeIfNeeded()
        check("a short app row does not scroll", !appsRow.isScrollable)
        check("a shorter list still fits its icons", appsRow.itemCount == 3)

        // A hand-picked "custom" bar list can be far longer than the recent
        // limit; every one of those apps must still get an icon.
        let longBar = MainBarView(frame: NSRect(x: 0, y: 0, width: 900, height: 30))
        longBar.configure(slots: 105, monitors: [.battery], showPet: false, showMusic: true,
                          showPetWall: true)
        longBar.updateApps(makeEntries(105))
        longBar.layoutSubtreeIfNeeded()
        check("bar keeps every custom app", longBar.appScrubber.itemCount == 105)
        check("a long app list stays scrollable", longBar.appScrubber.contentWidth > 2000)

        // Nothing may be placed past the bar edge, however narrow it gets.
        let narrowBar = MainBarView(frame: NSRect(x: 0, y: 0, width: 420, height: 30))
        narrowBar.configure(slots: 2, monitors: [], showPet: false, showMusic: true,
                            showPetWall: true)
        narrowBar.layoutSubtreeIfNeeded()
        let visibleRight = narrowBar.subviews
            .filter { !$0.isHidden && !($0 is PetRunView) }
            .map(\.frame.maxX).max() ?? 0
        check("nothing is drawn past the bar edge", visibleRight <= 420)
        check("a bar too narrow for icons hides them all", narrowBar.appCapacity(for: []) == 0)
        check("narrow bar hides the overflowing chips", narrowBar.musicButton.isHidden)

        let wallBefore = AppSettings.shared.showPetWall
        AppSettings.shared.showPetWall = false
        check("remembers the pet wall toggle", !AppSettings.shared.showPetWall)
        AppSettings.shared.showPetWall = wallBefore
        check("restores the pet wall toggle", AppSettings.shared.showPetWall == wallBefore)

        let bareCapacity = capacityBar.appCapacity(for: [])
        let monitorCapacity = capacityBar.appCapacity(for: [.weather, .battery, .cpu, .memory])
        check("monitors reduce app capacity", monitorCapacity < bareCapacity)
        // A narrow bar may legitimately have no room left for app icons; the
        // old floor of 2 just produced icons that the layout then hid.
        check("capacity is never negative", monitorCapacity >= 0)
        let wideMonitorBar = MainBarView(frame: NSRect(x: 0, y: 0, width: 1004, height: 30))
        check("monitors still leave room on a wide bar",
              wideMonitorBar.appCapacity(for: [.weather, .battery, .cpu, .memory]) >= 2)
        check("capacity fits the fixed width",
              bareCapacity <= Int(860 / 30))

        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("tbp-pet-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        check("rejects a folder without a manifest",
              (try? PetLibrary.shared.importPackage(from: temp)) == nil)
        if let sheet = Bundle.main.url(forResource: "spritesheet", withExtension: "webp") {
            try? FileManager.default.copyItem(at: sheet, to: temp.appendingPathComponent("spritesheet.png"))
            try? #"{"displayName":"测试水豚","spritesheetPath":"spritesheet.png"}"#
                .data(using: .utf8)?.write(to: temp.appendingPathComponent("pet.json"))
            let imported = try? PetLibrary.shared.importPackage(from: temp)
            check("imports a pet package", imported != nil)
            if let imported {
                check("lists the imported pet", PetLibrary.shared.pets.contains(imported))
                try? PetLibrary.shared.remove(imported)
            }
        }
        try? FileManager.default.removeItem(at: temp)

        // Version-2 sheets have extra action rows; the parser must accept them.
        check("accepts tall version-2 sheets", {
            guard let sheet = Bundle.main.url(forResource: "spritesheet", withExtension: "webp"),
                  let image = NSImage(contentsOf: sheet) else { return false }
            var proposed = NSRect(origin: .zero, size: image.size)
            guard let cg = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { return false }
            let tall = NSImage(size: NSSize(width: cg.width, height: cg.height * 2))
            tall.lockFocus()
            image.draw(in: NSRect(x: 0, y: 0, width: cg.width, height: cg.height))
            image.draw(in: NSRect(x: 0, y: cg.height, width: cg.width, height: cg.height))
            tall.unlockFocus()
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("tbp-tall-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            guard let tiff = tall.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let data = rep.representation(using: .png, properties: [:]) else { return false }
            try? data.write(to: folder.appendingPathComponent("spritesheet.png"))
            try? #"{"displayName":"高图","spritesheetPath":"spritesheet.png"}"#
                .data(using: .utf8)?.write(to: folder.appendingPathComponent("pet.json"))
            let imported = try? PetLibrary.shared.importPackage(from: folder)
            if let imported { try? PetLibrary.shared.remove(imported) }
            return imported != nil
        }())

        if ShortcutReader.isTrusted,
           let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            let shortcuts = ShortcutReader.shortcuts(for: finder)
            check("reads menu shortcuts through Accessibility", shortcuts.count > 3)
            check("shortcut hints carry a key and a title", shortcuts.allSatisfy {
                !$0.display.isEmpty && !$0.title.isEmpty
            })
            check("the shared Apple menu is skipped", shortcuts.allSatisfy { $0.menu != "Apple" })
            check("shortcut keys are joined with a +", shortcuts
                .filter { $0.title.contains("全部最小化") }
                .allSatisfy { $0.display.contains("+") })
        } else {
            print("INFO  shortcut reader skipped: trusted=\(ShortcutReader.isTrusted)")
        }

        let barChip = ChipButton(frame: NSRect(x: 0, y: 0, width: 90, height: 30))
        barChip.titleText = "剪贴板 3"
        check("chip keeps its title in a subview", barChip.titleText == "剪贴板 3")
        check("chip routes clicks to itself", barChip.hitTest(NSPoint(x: 40, y: 15)) === barChip)
        check("chip ignores clicks outside", barChip.hitTest(NSPoint(x: -8, y: 15)) == nil)

        let monitorBar = MainBarView(frame: NSRect(x: 0, y: 0, width: 860, height: 30))
        monitorBar.configure(slots: 2, monitors: [.battery], showPet: false, showMusic: true,
                            showPetWall: true)
        check("removed monitor chips are hidden",
              monitorBar.weatherButton.isHidden
              && monitorBar.cpuButton.isHidden
              && monitorBar.memoryButton.isHidden)
        check("the enabled monitor chip stays visible", !monitorBar.batteryButton.isHidden)

        check("toggles a monitor", AppSettings.shared.showBattery == !batteryBefore)
        AppSettings.shared.showBattery = batteryBefore
        check("restores a monitor toggle", AppSettings.shared.showBattery == batteryBefore)

        // Music cover flow (ported from TouchFlow) ---------------------------
        let musicBar = MainBarView(frame: NSRect(x: 0, y: 0, width: 860, height: 30))
        musicBar.configure(slots: 0, monitors: [], showPet: false, showMusic: false,
                           showPetWall: true)
        check("music chip can be hidden", musicBar.musicButton.isHidden)
        musicBar.configure(slots: 0, monitors: [], showPet: false, showMusic: true,
                           showPetWall: true)
        check("music chip shows when enabled", !musicBar.musicButton.isHidden)
        check("music chip keeps its label", musicBar.musicButton.titleText == "音乐")

        var queue = Playlist(id: "queue", uid: "", title: "测试队列", coverURL: "", tracks: [
            Track(id: "1001", title: "Song A", artist: "X", album: "", coverURL: "", duration: 180, index: 0),
            Track(id: "1002", title: "Song B", artist: "Y", album: "", coverURL: "", duration: 200, index: 1)
        ])
        check("empty playlist has no current track", queue.currentIndex == nil)
        queue.currentID = "1002"
        check("playlist resolves the current track by song id", queue.currentIndex == 1)
        queue.currentID = "not-in-queue"
        queue.currentTitle = "Song B"
        queue.currentArtist = "Y"
        check("playlist falls back to the track title", queue.currentIndex == 1)
        check("track normalisation folds full-width brackets",
              Track.norm("Song （Live）") == "song(live)")
        check("js literal escapes quotes", "a\"b".jsLiteral == "\"a\\\"b\"")

        let lyrics = LyricsStore.parse("[00:12.50]第一句\n[00:03.00]作词：某人\n[00:20]第二句")
        check("lrc keeps only timed lines", lyrics.count == 2)
        check("lrc drops credit lines", !lyrics.contains { $0.text.hasPrefix("作词") })
        check("lrc sorts by time", lyrics.first?.text == "第一句"
              && abs((lyrics.first?.time ?? 0) - 12.5) < 0.001)
        check("lrc keeps the last line", lyrics.last?.text == "第二句")

        let flow = MusicFlowView(frame: NSRect(x: 0, y: 0, width: 840, height: 30))
        flow.configure(playlist: queue, playingIndex: 1)
        check("flow adopts the playing index", flow.playingIndex == 1)
        flow.setElapsed(42)
        flow.showTransient("自检")
        flow.suspend()
        check("flow survives suspend", flow.playingIndex == 1)

        // Sleeve geometry: 12 tracks, the sixth is selected.
        let geometry = MusicFlowView(frame: NSRect(x: 0, y: 0, width: 840, height: 30))
        var fan = Playlist(id: "queue", uid: "", title: "演示", coverURL: "", tracks: [])
        fan.tracks = (0..<12).map { index in
            Track(id: "s\(index)", title: "Track \(index)", artist: "Artist",
                  album: "", coverURL: "", duration: 210, index: index)
        }
        fan.currentID = "s5"
        geometry.configure(playlist: fan, playingIndex: 5)
        geometry.layoutSubtreeIfNeeded()
        check("flow lays out the sleeve fan", geometry.debugVisibleSleeveCount >= 7)
        let left = geometry.debugSleeveCenterX(for: 4)
        let middle = geometry.debugSleeveCenterX(for: 5)
        let right = geometry.debugSleeveCenterX(for: 6)
        check("selected sleeve sits between its neighbours",
              left != nil && middle != nil && right != nil
              && left! < middle! && middle! < right!)
        check("the fan is anchored right of the info panel", (middle ?? 0) > 400)

        // Settings window: five scrollable card pages with sane content heights.
        let preferences = PreferencesWindowController()
        if let window = preferences.window, let root = window.contentView {
            window.layoutIfNeeded()
            let heights = preferences.debugPaneFittingHeights
            check("settings window builds every pane", heights.count == 5)
            check("every settings pane is scrollable", preferences.debugPaneScrollViewCount == 5)
            check("every settings pane has laid-out content",
                  heights.count == 5 && heights.allSatisfy { $0.isFinite && $0 > 200 })
            check("settings sidebar keeps its column",
                  root.subviews.contains { $0.frame.width == PrefMetrics.sidebarWidth })
            // A menu-bar app has no Dock icon to sit above a minimised window,
            // so showing the settings promotes it to a regular app.
            preferences.showWindow(nil)
            check("settings window owns a Dock presence",
                  NSApp.activationPolicy() == .regular)
        } else {
            check("settings window builds", false)
        }
        preferences.close()
        check("closing the settings window drops the Dock presence",
              NSApp.activationPolicy() == .accessory)

        let previousOnChange = AppSettings.shared.onChange
        var notifications = 0
        AppSettings.shared.onChange = { notifications += 1 }
        AppSettings.shared.batch {
            AppSettings.shared.showBattery = !batteryBefore
            AppSettings.shared.showCPU = !AppSettings.shared.showCPU
            AppSettings.shared.showBattery = batteryBefore
            AppSettings.shared.showCPU = !AppSettings.shared.showCPU
        }
        check("batches several settings into one redraw", notifications == 1)
        AppSettings.shared.onChange = previousOnChange

        // Menu bar mark ------------------------------------------------------
        // Apple's own glyphs fill the 18 pt box; the mark must not come out
        // half size. Rasterise each style and measure its ink.
        func inkMetrics(_ style: BrandIcon.Style, box: Int = 72) -> (w: Double, h: Double, margins: Bool, filled: Double)? {
            guard let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: box,
                pixelsHigh: box,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else { return nil }

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            BrandIcon.template(size: 36, style: style)
                .draw(in: NSRect(x: 0, y: 0, width: box, height: box))
            NSGraphicsContext.restoreGraphicsState()

            var xs: [Int] = []
            var ys: [Int] = []
            var opaque = 0
            for y in 0..<box {
                for x in 0..<box where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                    xs.append(x)
                    ys.append(y)
                    opaque += 1
                }
            }
            guard let minX = xs.min(), let maxX = xs.max(),
                  let minY = ys.min(), let maxY = ys.max() else { return nil }
            // 36 pt mark drawn into 72 px: pixels == points, so 18 pt == 18 px.
            let heightPoints = Double(maxY - minY + 1) / 2
            let widthPoints = Double(maxX - minX + 1) / 2
            let margins = minX >= 2 && minY >= 2 && maxX <= box - 3 && maxY <= box - 3
            return (widthPoints, heightPoints, margins, Double(opaque) / Double(box * box))
        }

        if let shipped = inkMetrics(BrandIcon.shippedStyle) {
            check("menu bar mark fills the box height", shipped.h >= 12.5)
            check("menu bar mark fills the box width", shipped.w >= 13)
            check("menu bar mark leaves margins on every side", shipped.margins)
            check("menu bar mark is solid enough to read", shipped.filled >= 0.20)
        } else {
            check("menu bar mark rasterises", false)
        }
        check("menu bar mark is a template image", BrandIcon.template().isTemplate)
        check("every menu bar style fills the box height",
              BrandIcon.Style.allCases.allSatisfy { (inkMetrics($0)?.h ?? 0) >= 12 })

        // Restore the user's clipboard --------------------------------------
        pasteboard.clearContents()
        if let savedClipboard {
            pasteboard.setString(savedClipboard, forType: .string)
        }
        try? FileManager.default.removeItem(at: temporaryStore)

        print("")
        if failures == 0 {
            print("ALL TESTS PASSED")
            exit(0)
        } else {
            print("\(failures) TEST(S) FAILED")
            exit(1)
        }
    }
}
