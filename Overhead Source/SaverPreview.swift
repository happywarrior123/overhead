import AppKit

enum SaverLayout: String, CaseIterable, Identifiable {
    case artworkAndLyrics = "artworkAndLyrics"
    case fullArtwork = "fullArtwork"
    case clock = "clock"

    var id: String {rawValue}
    var title: String {
        switch self {
        case .artworkAndLyrics: "Artwork & Lyrics"
        case .fullArtwork: "Full-Screen Artwork"
        case .clock: "Clock"
        }
    }
}

final class SaverPreviewWindow: NSWindowController, NSWindowDelegate {
    private weak var desk: Desk?
    private let saver: NSView
    private var timer: Timer?
    private var nextSnapshot: TimeInterval = 0
    private var layout: SaverLayout?
    private var escape: Any?

    init?(desk: Desk) {
        let bounds = NSRect(x:0,y:0,width:920,height:580)
        guard let url = Bundle.main.url(forResource:"Overhead",withExtension:"saver"),
              let saver = OverheadCreateSaverPreview(url,bounds) else {return nil}
        self.desk = desk
        self.saver = saver
        let window = NSWindow(contentRect:bounds,styleMask:[.titled,.closable,.resizable,.miniaturizable],
                              backing:.buffered,defer:false)
        window.title = "Overhead · Screen Saver Preview"
        window.contentMinSize = NSSize(width:420,height:300)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.contentView = saver
        saver.autoresizingMask = [.width,.height]
        super.init(window:window)
        window.delegate = self
        window.center()
    }

    required init?(coder: NSCoder) {return nil}

    func show(layout: SaverLayout?,fullScreen: Bool = false) {
        self.layout = layout
        nextSnapshot = 0
        refresh()
        showWindow(nil)
        NSApp.activate(ignoringOtherApps:true)
        window?.makeKeyAndOrderFront(nil)
        if let window,fullScreen != window.styleMask.contains(.fullScreen) {window.toggleFullScreen(nil)}
        if escape == nil {
            // Esc leaves full screen, or closes the preview when it's in a window.
            escape = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
                guard event.keyCode == 53,let window = self?.window,window.isKeyWindow else {return event}
                if window.styleMask.contains(.fullScreen) {window.toggleFullScreen(nil)} else {window.close()}
                return nil
            }
        }
        if timer == nil {
            let timer = Timer(timeInterval:0.25,repeats:true) { [weak self] _ in self?.refresh() }
            timer.tolerance = 0.02
            RunLoop.main.add(timer,forMode:.common)
            self.timer = timer
        }
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        if let escape {NSEvent.removeMonitor(escape)}
        escape = nil
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    private func refresh() {
        guard let desk else {return}
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextSnapshot {
            OverheadUpdateSaverPreview(saver,desk.saverSnapshot(includeMedia:true,layout:layout))
            nextSnapshot = now + 1
        }
    }
}
