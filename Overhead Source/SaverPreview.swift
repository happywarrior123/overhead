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
        window.isReleasedWhenClosed = false
        window.contentView = saver
        saver.autoresizingMask = [.width,.height]
        super.init(window:window)
        window.delegate = self
        window.center()
    }

    required init?(coder: NSCoder) {return nil}

    func show(layout: SaverLayout?) {
        self.layout = layout
        nextSnapshot = 0
        refresh()
        showWindow(nil)
        NSApp.activate(ignoringOtherApps:true)
        window?.makeKeyAndOrderFront(nil)
        if timer == nil {
            let timer = Timer(timeInterval:0.1,repeats:true) { [weak self] _ in self?.refresh() }
            timer.tolerance = 0.02
            RunLoop.main.add(timer,forMode:.common)
            self.timer = timer
        }
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        guard let desk else {return}
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextSnapshot {
            OverheadUpdateSaverPreview(saver,desk.saverSnapshot(includeMedia:true,layout:layout))
            nextSnapshot = now + 1
        } else {
            saver.needsDisplay = true
        }
    }
}
