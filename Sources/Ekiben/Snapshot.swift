import AppKit
import SwiftUI

/// `--snapshot <folder>`: once the cards have data, saves the panel and the add-widget screen as PNGs in light
/// and dark mode, then quits. For reviewing the UI and for the e2e test.
@MainActor
enum Snapshot {
    static func take(model: AppModel, to folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for _ in 0..<40 where model.state.samples.count < model.widgets.count || model.widgets.isEmpty {
            try? await Task.sleep(for: .milliseconds(250))
        }
        try? await Task.sleep(for: .seconds(1))
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            await save(PanelView(model: model).background(.background), name: "panel-\(name)", appearance: appearance, to: folder)
            for (page, section) in [("add", WindowSection.presets(nil)), ("agents", .agents), ("general", .general)] {
                model.section = section
                await save(MainWindow(model: model), name: "\(page)-\(name)", appearance: appearance, to: folder)
            }
        }
        exit(0)
    }

    /// AppKit controls draw only in a window that is on screen, so the window is shown for a moment.
    static func save(_ view: some View, name: String, appearance: NSAppearance.Name, to folder: URL) async {
        let host = NSHostingView(rootView: view)
        host.frame.size = host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(600))
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "\(name).png"))
        }
        window.orderOut(nil)
    }
}
