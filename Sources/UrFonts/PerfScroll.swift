import AppKit
import SwiftUI

/// Drives the real browser window for Instruments scroll traces.
///
/// Launched only with `--perf-scroll <ready-file>`; normal launches never reach
/// this path. The ready file tells the recording script when the window is shown.
enum PerfScroll {
    static func run() -> Never {
        let arguments = CommandLine.arguments
        let readyPath: String? = {
            guard let index = arguments.firstIndex(of: "--perf-scroll"),
                  index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }()

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        app.activate(ignoringOtherApps: true)

        let model = AppModel()
        if CommandLine.arguments.contains("--grid") {
            model.viewMode = .grid
        }
        Task { @MainActor in await model.start() }
        let loadDeadline = Date().addingTimeInterval(20)
        while model.isLoading, Date() < loadDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1150, height: 740),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Ur Fonts Scroll Perf"
        window.center()
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.makeKeyAndOrderFront(nil)
        window.displayIfNeeded()

        let settle = Date().addingTimeInterval(2)
        while Date() < settle {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }

        if let readyPath {
            try? Data().write(to: URL(fileURLWithPath: readyPath))
        }

        // Give xctrace time to attach after the ready file appears.
        let attachDelay = Date().addingTimeInterval(3)
        while Date() < attachDelay {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }

        guard let content = window.contentView,
              let scrollView = largestScrollView(in: content),
              let document = scrollView.documentView else {
            exit(2)
        }
        let clip = scrollView.contentView
        let maxY = max(0, document.frame.height - clip.bounds.height)
        let duration: TimeInterval = 40
        let started = CACurrentMediaTime()
        var y: CGFloat = 0
        while CACurrentMediaTime() - started < duration {
            let step = PerfSignposts.scroll.beginInterval("scrollStep")
            y = min(maxY, y + 8)
            clip.scroll(to: NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(clip)
            content.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            PerfSignposts.scroll.endInterval("scrollStep", step)
            RunLoop.current.run(until: Date().addingTimeInterval(1.0 / 60.0))
            if y >= maxY { y = 0 }
        }
        exit(0)
    }

    private static func largestScrollView(in view: NSView) -> NSScrollView? {
        var found: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView { found.append(scroll) }
            for child in view.subviews { walk(child) }
        }
        walk(view)
        return found.max { $0.frame.width < $1.frame.width }
    }
}
