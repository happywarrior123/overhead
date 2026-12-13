import AppKit
import SwiftUI
import Combine

/// Overhead's other windows: setup, settings, the listening display and the screen saver preview.
extension Delegate {
    func showSetup() {
        if setup == nil {
            let w = NSWindow(contentRect:NSRect(x:0,y:0,width:420,height:330),styleMask:[.titled,.closable],backing:.buffered,defer:false)
            w.title = "Overhead Setup"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView:SetupView(desk:m))
            w.center()
            setup = w
        }
        NSApp.activate(ignoringOtherApps:true)
        setup?.makeKeyAndOrderFront(nil)
    }

    func showSettings() {
        if settings == nil {
            let availableHeight = NSScreen.main?.visibleFrame.height ?? 820
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:600,height:min(870,availableHeight-30)),
                                  styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],
                                  backing:.buffered,defer:false)
            window.title = "Overhead Settings"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.backgroundColor = .clear
            window.sharingType = m.overlaySharing
            window.contentView = NSHostingView(rootView:SettingsView(desk:m,updates:updates))
            window.center()
            settings = window
            releaseOnClose(window) { [weak self] in self?.settings = nil }
        }
        dismiss()
        NSApp.activate(ignoringOtherApps:true)
        settings?.makeKeyAndOrderFront(nil)
    }

    func showStage(){
        if stage == nil {
            stage = NSWindow(contentRect:NSRect(x:0,y:0,width:860,height:630),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
            stage?.title = "Overhead · Listening display"; stage?.isReleasedWhenClosed = false; stage?.contentView = NSHostingView(rootView:Stage(m:m)); stage?.center()
            if let stage {releaseOnClose(stage) { [weak self] in self?.stage = nil }}
        }
        dismiss(); NSApp.activate(ignoringOtherApps:true); stage?.makeKeyAndOrderFront(nil)
    }

    /// A closed window is let go (its views otherwise keep updating and holding images in the
    /// background); opening it again builds it afresh.
    private func releaseOnClose(_ window: NSWindow,_ forget: @escaping () -> Void) {
        var token: NSObjectProtocol?
        token = NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:window,queue:.main) { _ in
            if let token {NotificationCenter.default.removeObserver(token)}
            // After the close finishes, so the window isn't torn down mid-close.
            DispatchQueue.main.async {
                window.contentView = nil
                forget()
            }
        }
    }

    func showSaverPreview(_ layout: SaverLayout) {
        if saverPreview == nil {saverPreview = SaverPreviewWindow(desk:m)}
        guard let saverPreview else {
            m.message = "The Overhead screen saver is missing from this app bundle."
            return
        }
        saverPreview.show(layout:layout)
    }
}
