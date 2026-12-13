import AppKit

// A `pkill` (SIGTERM) skips -applicationWillTerminate:, which would leave a
// stale system-modal Touch Bar registered with the Touch Bar server. Turning
// termination signals into a normal -terminate: keeps the bar cleanly
// dismissed and the next launch able to present it again.
private var terminationSources: [DispatchSourceSignal] = []

private func installTerminationHandlers() {
    for number in [SIGTERM, SIGINT, SIGHUP] {
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler {
            NSApp.terminate(nil)
        }
        source.resume()
        terminationSources.append(source)
    }
}

// Headless paste check: `--paste "some text"` writes the pasteboard and posts
// ⌘V to the frontmost app (used to verify the paste path end to end).
// Ask the already-running instance to paste (exercises the live target logic).
if let index = CommandLine.arguments.firstIndex(of: "--paste-remote"),
   index + 1 < CommandLine.arguments.count {
    DistributedNotificationCenter.default().postNotificationName(
        .init("com.local.touchbarpal.pasteRemote"),
        object: CommandLine.arguments[index + 1],
        userInfo: nil,
        deliverImmediately: true
    )
    RunLoop.main.run(until: Date().addingTimeInterval(0.8))
    exit(0)
}

if let index = CommandLine.arguments.firstIndex(of: "--paste"),
   index + 1 < CommandLine.arguments.count {
    _ = NSApplication.shared
    let text = CommandLine.arguments[index + 1]
    ClipboardStore.shared.paste(ClipItem(text: text, date: Date()))
    RunLoop.main.run(until: Date().addingTimeInterval(1.2))
    exit(0)
}

// Headless import check: `--import-pet <folder>` installs a pet and prints id.
if let index = CommandLine.arguments.firstIndex(of: "--import-pet"),
   index + 1 < CommandLine.arguments.count {
    _ = NSApplication.shared
    do {
        let pet = try PetLibrary.shared.importPackage(
            from: URL(fileURLWithPath: CommandLine.arguments[index + 1])
        )
        print(pet.id)
        exit(0)
    } catch {
        FileHandle.standardError.write((error.localizedDescription + "\n").data(using: .utf8) ?? Data())
        exit(1)
    }
}

// Headless shortcut dump: `--dump-shortcuts <bundleID|pid>` prints the menu
// shortcuts Accessibility can see for that app. Used to measure coverage.
if let index = CommandLine.arguments.firstIndex(of: "--dump-shortcuts"),
   index + 1 < CommandLine.arguments.count {
    let argument = CommandLine.arguments[index + 1]
    let app: NSRunningApplication?
    if let pid = pid_t(argument) {
        app = NSRunningApplication(processIdentifier: pid)
    } else {
        app = NSRunningApplication.runningApplications(withBundleIdentifier: argument).first
    }
    guard let app else {
        FileHandle.standardError.write("app not running\n".data(using: .utf8) ?? Data())
        exit(1)
    }
    guard ShortcutReader.isTrusted else {
        FileHandle.standardError.write("accessibility not granted\n".data(using: .utf8) ?? Data())
        exit(2)
    }
    let list = ShortcutReader.shortcuts(for: app)
    for item in list {
        print("\(item.menu)\t\(item.display)\t\(item.title)")
    }
    FileHandle.standardError.write("count=\(list.count)\n".data(using: .utf8) ?? Data())
    exit(0)
}

// Headless press check: `--press-shortcut <bundleID> <title>` presses the
// first matching menu shortcut, verifying the Accessibility execution path.
if let index = CommandLine.arguments.firstIndex(of: "--press-shortcut"),
   index + 2 < CommandLine.arguments.count {
    let bundle = CommandLine.arguments[index + 1]
    let title = CommandLine.arguments[index + 2]
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else {
        FileHandle.standardError.write("app not running\n".data(using: .utf8) ?? Data())
        exit(1)
    }
    guard let match = ShortcutReader.shortcuts(for: app).first(where: { $0.title.contains(title) }) else {
        FileHandle.standardError.write("no matching shortcut\n".data(using: .utf8) ?? Data())
        exit(1)
    }
    let ok = ShortcutReader.perform(match, in: app)
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    print(ok ? "pressed \(match.display) \(match.title)" : "failed")
    exit(ok ? 0 : 1)
}

// Renders the menu bar mark on light and dark strips.
//   --dump-menubar-icon <out.png>    the shipped style (18 / 22 pt, plus 3×)
//   --dump-menubar-styles <out.png>  every style, for comparison
func dumpMenuBarMark(path: String, styles: [BrandIcon.Style]) {
    let rowHeight: CGFloat = 64
    let labelWidth: CGFloat = 120
    let canvas = NSSize(width: 460, height: rowHeight * CGFloat(styles.count * 2))

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(canvas.width * 2),
        pixelsHigh: Int(canvas.height * 2),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { exit(1) }

    rep.size = canvas
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high

    var row = 0
    for style in styles {
        for (dark, background) in [(false, NSColor.white), (true, NSColor(calibratedWhite: 0.13, alpha: 1))] {
            let strip = NSRect(x: 0, y: canvas.height - CGFloat(row + 1) * rowHeight,
                               width: canvas.width, height: rowHeight)
            background.setFill()
            strip.fill()

            let label = NSAttributedString(
                string: styles.count > 1 ? "\(style.caption)  \(dark ? "深色" : "浅色")"
                                         : "\(dark ? "深色菜单栏" : "浅色菜单栏")",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 10, weight: .medium),
                    .foregroundColor: dark ? NSColor(calibratedWhite: 0.85, alpha: 1)
                                           : NSColor(calibratedWhite: 0.25, alpha: 1)
                ]
            )
            label.draw(at: NSPoint(x: 12, y: strip.midY - 6))

            var x = labelWidth
            for (size, scale) in [(CGFloat(18), CGFloat(1)), (CGFloat(22), CGFloat(1)), (CGFloat(18), CGFloat(3))] {
                let mark = BrandIcon.template(size: size, style: style)
                mark.isTemplate = false
                let tint: NSColor = dark ? .white : .black
                let tinted = NSImage(size: mark.size, flipped: false) { bounds in
                    mark.draw(in: bounds)
                    tint.setFill()
                    bounds.fill(using: .sourceAtop)
                    return true
                }
                let drawSize = size * scale
                tinted.draw(in: NSRect(x: x, y: strip.midY - drawSize / 2,
                                       width: drawSize, height: drawSize))
                x += drawSize + 26
            }
            row += 1
        }
    }

    NSGraphicsContext.restoreGraphicsState()
    if let data = rep.representation(using: .png, properties: [:]) {
        try? data.write(to: URL(fileURLWithPath: path))
        print("wrote \(path)")
        exit(0)
    }
    exit(1)
}

if let flagIndex = CommandLine.arguments.firstIndex(of: "--dump-menubar-styles"),
   CommandLine.arguments.count > flagIndex + 1 {
    _ = NSApplication.shared
    dumpMenuBarMark(path: CommandLine.arguments[flagIndex + 1], styles: BrandIcon.Style.allCases)
}

if let flagIndex = CommandLine.arguments.firstIndex(of: "--dump-menubar-icon"),
   CommandLine.arguments.count > flagIndex + 1 {
    _ = NSApplication.shared
    dumpMenuBarMark(path: CommandLine.arguments[flagIndex + 1], styles: [BrandIcon.shippedStyle])
}

// Headless music check: `--dump-music-queue` prints what the music page would
// show for the running NetEase (needs it started with
// --remote-debugging-port=9222). Used to verify the bridge without the bar.
if CommandLine.arguments.contains("--dump-music-queue") {
    _ = NSApplication.shared
    let bridge = NetEaseBridge()
    guard bridge.isAvailable else {
        FileHandle.standardError.write(
            "netease control port 9222 is closed; start NetEase with --remote-debugging-port=9222\n"
                .data(using: .utf8) ?? Data()
        )
        exit(2)
    }
    do {
        let queue = try bridge.liveQueue()
        print("tracks=\(queue.tracks.count) current=\(queue.currentIndex.map(String.init) ?? "-")"
              + " source=\(queue.sourceTitle.isEmpty ? "-" : queue.sourceTitle)")
        for track in queue.tracks.prefix(8) {
            let marker = track.index == queue.currentIndex ? "▶" : " "
            print("\(marker) \(track.index)\t\(track.title)\t\(track.artist)\t\(Int(track.duration / 1000))s")
        }
        if let status = try? bridge.liveStatus() {
            print("playing=\(status.isPlaying) elapsed=\(status.elapsed.map { String(format: "%.1f", $0) } ?? "-")"
                  + " listVersion=\(status.listVersion)")
        }
        exit(0)
    } catch {
        FileHandle.standardError.write((error.localizedDescription + "\n").data(using: .utf8) ?? Data())
        exit(1)
    }
}

// Headless playback toggle: `--music-toggle` drives NetEase's own play/pause
// button over the control port (used to check the playback path).
if CommandLine.arguments.contains("--music-toggle") {
    _ = NSApplication.shared
    let bridge = NetEaseBridge()
    do {
        let ok = try bridge.togglePlayPause()
        print(ok ? "toggled" : "failed")
        exit(ok ? 0 : 1)
    } catch {
        FileHandle.standardError.write((error.localizedDescription + "\n").data(using: .utf8) ?? Data())
        exit(1)
    }
}

// Headless sanity check for the clipboard store and app scanner.
// Run the built binary with --selftest.
if CommandLine.arguments.contains("--selftest") {
    SelfTest.run()
    exit(0)
}

// No storyboard: the settings window is built in code and the Touch Bar bar is
// managed by TouchBarController. The delegate switches to a regular (Dock) app.
let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)

installTerminationHandlers()
application.run()
