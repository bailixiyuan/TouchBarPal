import AppKit

// Renders the settings window offscreen, one PNG per page plus a dark-mode
// shot, and prints the measured page geometry. Used for the docs screenshots
// and as a layout smoke test; see tools/render-settings.sh.
//
// Geometry always prints; the full view tree prints when VERBOSE=1.

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let controller = PreferencesWindowController()
guard let window = controller.window else { exit(1) }
window.setFrame(NSRect(x: 120, y: 120, width: 900, height: 680), display: true)
window.makeKeyAndOrderFront(nil)
controller.showWindow(nil)
RunLoop.main.run(until: Date().addingTimeInterval(0.6))

let outDir = ProcessInfo.processInfo.environment["SHOT_DIR"] ?? "docs/images"
let verbose = ProcessInfo.processInfo.environment["VERBOSE"] == "1"
let pages = ["bar", "phrases", "monitors", "music", "general"]
let names = ["工具栏", "快捷输入", "监控", "音乐", "通用"]

func label(_ view: NSView) -> String {
    var text = String(describing: type(of: view))
    if let field = view as? NSTextField, !field.stringValue.isEmpty {
        text += "(\(field.stringValue.prefix(16)))"
    }
    if view is SettingsRow { text += "[row]" }
    if view is CardView { text += "[card]" }
    return text
}

func walk(_ view: NSView, depth: Int) {
    let pad = String(repeating: "  ", count: depth)
    let f = view.frame
    print(String(format: "%@%@ x=%.1f y=%.1f w=%.1f h=%.1f%@",
                 pad, label(view), f.origin.x, f.origin.y, f.width, f.height,
                 view.isHidden ? " HIDDEN" : ""))
    if depth >= 9 { return }
    if let table = view as? NSTableView {
        print(pad + "  [table rows=\(table.numberOfRows)]")
        return
    }
    if let scroll = view as? NSScrollView {
        if let doc = scroll.documentView {
            print(String(format: "%@  [clip h=%.0f doc h=%.0f]",
                         pad, scroll.contentView.bounds.height, doc.frame.height))
            walk(doc, depth: depth + 2)
        }
        return
    }
    let children: [NSView] = (view as? NSStackView)?.arrangedSubviews ?? view.subviews
    for child in children { walk(child, depth: depth + 1) }
}

func capture(_ name: String, window: NSWindow) {
    guard let image = CGWindowListCreateImage(.null, .optionIncludingWindow,
                                              CGWindowID(window.windowNumber),
                                              [.boundsIgnoreFraming, .bestResolution]),
          let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        print("capture failed for \(name)")
        return
    }
    let url = URL(fileURLWithPath: outDir).appendingPathComponent("settings-\(name).png")
    try? data.write(to: url)
    print("wrote \(url.path)")
}

let root = window.contentView!
root.layoutSubtreeIfNeeded()
guard let content = root.subviews.first(where: { $0 is PageBackgroundView }) else { exit(1) }

for (index, page) in pages.enumerated() {
    controller.debugSelectTab(index)
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    root.layoutSubtreeIfNeeded()
    let column = content.subviews.first { !$0.isHidden }
    let document = column?.subviews.compactMap { $0 as? NSScrollView }.first?.documentView
    print("page \(index) \(page)  pageHeight=\(Int(document?.frame.height ?? 0))")
    if verbose, let column { walk(column, depth: 1) }
    capture(page, window: window)
}

NSApp.appearance = NSAppearance(named: .darkAqua)
controller.debugSelectTab(0)
RunLoop.main.run(until: Date().addingTimeInterval(0.4))
root.layoutSubtreeIfNeeded()
capture("dark", window: window)
print("pages: \(names.joined(separator: " / "))")
exit(0)
