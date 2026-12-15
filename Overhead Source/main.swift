import AppKit
import SwiftUI
import Combine
import QuartzCore

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
}
extension NSScreen {
    var overheadDisplayID: Int {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue ?? 0
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    let m = Desk()
    let updates = OverheadUpdates()
    var panel: Panel!, setup: NSWindow?, settings: NSWindow?, status: NSStatusItem!, screen: NSScreen?
    enum Presentation: Equatable { case closed, hover, pinned }
    var presentation = Presentation.closed
    var hover = NotchHover()
    var hoverTimer: Timer?
    var nextHoverCheck: Timer?
    var hoverDeadline: TimeInterval?
    var localPointer: Any?
    var globalPointer: Any?
    var hostedGeometry: NotchGeometry?
    let transition = NotchTransition()
    var openBeyondNotch = NSRect.zero
    var activationRegion: NotchHoverArea?
    var hosting: NotchHostingView!
    var keys: Any?
    var scroll: Any?
    var horizontalScroll = 0.0
    var lastPageSwipe = 0.0
    var handledPageSwipe = false
    var mediaLayout: AnyCancellable?
    var showingMedia = false
    var notchDisplayLink: CADisplayLink?
    var spring: NotchSpring?
    var lastMotionTick: CFTimeInterval = 0
    var restingCompact = NSRect.zero
    var restingOpen = NSRect.zero
    var notchMotionTarget: NSRect?
    var hasNotchLyrics = false
    var observers = Set<AnyCancellable>()
    var showingStatus = false
    /// Width of each side of the closed notch for the pop-up showing now (see NotchGeometry.statusWing).
    var statusWing: CGFloat {NotchGeometry.statusWing(for:m.hud) ?? NotchGeometry.defaultStatusWing}
    var lastStatusWing = NotchGeometry.defaultStatusWing
    let notchHalo = NotchHalo()
    /// While the Notch Size slider moves, the notch stays open to show the size.
    var sizePreview: Timer?
    var sizePreviewOpened = false
    var isRunningUITest = false
    var lockPlayer: LockScreenPlayer?
    var saverPreview: SaverPreviewWindow?
    struct AdditionalNotch {
        let window: Panel
        let geometry: NotchGeometry
        var activation: NotchHoverArea
    }
    var additionalNotches = [Int:AdditionalNotch]()
    var display: NSScreen? {
        NSScreen.screens.first {m.notchDisplay > 0 && $0.overheadDisplayID == m.notchDisplay}
            ?? screen ?? NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main
    }


    func applicationDidFinishLaunching(_ notification: Notification) {
        // Web responses (weather, lyrics, artwork) are cached in a small space: 2 MB in memory and
        // 10 MB on disk. The default let the disk cache grow without a set limit.
        URLCache.shared = URLCache(memoryCapacity:2_000_000,diskCapacity:10_000_000,directory:nil)
        if Bundle.main.bundleIdentifier == "local.finch.desktop" {
            DispatchQueue.global(qos:.utility).async {ScreenSaverInstall.refresh()}
        }
        let defaults = UserDefaults.standard
        // "Previous track" is already a transport button, and the Listening Display is gone (0.45.0).
        if [PlayerShortcut.previous.rawValue,"Listening display"].contains(defaults.string(forKey:"leftPlayerButton")) {
            defaults.set(PlayerShortcut.shuffle.rawValue,forKey:"leftPlayerButton")
        }
        // Settings that only the Listening Display used (removed in 0.45.0), including its album
        // motion-video bookmarks.
        for key in ["ambientArt","stageWidgets","stageLyricsLayout","animatedArtwork","deviceGlyph","albumMotionBookmarks"] {
            defaults.removeObject(forKey:key)
        }
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName:"rectangle.topthird.inset.filled",accessibilityDescription:"Open Overhead")
        status.button?.target = self; status.button?.action = #selector(toggleFromMenu)
        status.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
        status.isVisible = m.menuBarIcon
        panel = Panel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.level = .statusBar
        panel.sharingType = m.overlaySharing
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        configureFullscreen(hide:m.hideInFullscreen)
        hosting = NotchHostingView(rootView:AnyView(EmptyView()))
        hosting.focusRingType = .none
        panel.contentView = hosting
        keys = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            if event.type == .keyDown, event.keyCode == 53 {
                self.dismiss()
                return nil
            }
            return event
        }
        m.onExpand = { [weak self] in self?.toggle() }
        m.onSetup = { [weak self] in self?.showSetup() }
        m.onSettings = { [weak self] in self?.showSettings() }
        m.notchHUDAnchor = { [weak self] in
            guard let self,let geometry = self.hostedGeometry,self.panel.isVisible else {return nil}
            return NotchHUDAnchor(notch:self.visibleNotchFrame,geometry:geometry)
        }
        m.onSaverPreview = { [weak self] layout,fullScreen in self?.showSaverPreview(layout,fullScreen:fullScreen) }
        NotificationCenter.default.addObserver(self,selector:#selector(reposition),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        // Before the launch tests so they exercise it too. (It once sat inside the test-only block,
        // so the installed app never resized the notch from the slider.)
        m.onNotchScaleChange = { [weak self] in self?.previewNotchSize() }
        #if OVERHEAD_TESTS
        if runLaunchTests() {return}
        #endif
        mediaLayout = m.$compactMediaVisible.removeDuplicates()
            .combineLatest(m.$hud.map {NotchGeometry.statusWing(for:$0)}.removeDuplicates())
            .receive(on:RunLoop.main)
            .sink { [weak self] media, wing in self?.layOutCompact(media:media,wing:wing) }
        m.$menuBarIcon.removeDuplicates().sink { [weak self] visible in self?.status.isVisible = visible }.store(in:&observers)
        m.$hideFromCapture.removeDuplicates().sink { [weak self] hidden in
            guard let self else {return}
            let sharing: NSWindow.SharingType = hidden ? .none : .readOnly
            self.panel.sharingType = sharing
            for notch in self.additionalNotches.values {notch.window.sharingType = sharing}
        }.store(in:&observers)
        m.$hideInFullscreen.removeDuplicates().sink { [weak self] hidden in self?.configureFullscreen(hide:hidden) }.store(in:&observers)
        m.$notchDisplay.dropFirst().removeDuplicates().receive(on:RunLoop.main)
            .sink { [weak self] _ in self?.reposition() }.store(in:&observers)
        scroll = NSEvent.addLocalMonitorForEvents(matching:.scrollWheel) { [weak self] event in
            guard let self, event.window === self.panel, self.presentation != .closed,
                  !self.m.notchPopoverOpen, event.momentumPhase.isEmpty,
                  self.m.notchPages.count > 1 else {return event}
            if event.phase.contains(.began) || event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                self.horizontalScroll = 0
                self.handledPageSwipe = false
            }
            guard abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else {return event}
            // A full shelf scrolls sideways itself (swiping still switches pages).
            if self.m.notchPage == .shelf,NotchShelf.shared.items.count > NotchShelfView.visibleTiles {return event}
            guard !self.handledPageSwipe else {return nil}
            self.horizontalScroll += event.scrollingDeltaX
            let now = ProcessInfo.processInfo.systemUptime
            if abs(self.horizontalScroll) >= 12 && now - self.lastPageSwipe >= 0.55 {
                self.lastPageSwipe = now
                self.horizontalScroll = 0
                self.handledPageSwipe = !event.phase.isEmpty && !event.phase.contains(.ended)
                // Natural scrolling: swiping left (negative delta) moves to the next page.
                self.m.swipeNotchPage(forward:event.scrollingDeltaX < 0)
            }
            return nil
        }
        let firstLaunch = !UserDefaults.standard.bool(forKey:"opened")
        UserDefaults.standard.set(true,forKey:"opened")
        setPresentation(firstLaunch ? .pinned : .closed)
        DistributedNotificationCenter.default().addObserver(self,selector:#selector(showExistingInstance),
            name:Notification.Name("local.finch.desktop.reopen"),object:nil,suspensionBehavior:.deliverImmediately)
        // Opens Settings (used to check Settings behavior, like the Notch Size preview, in the installed app).
        DistributedNotificationCenter.default().addObserver(self,selector:#selector(showSettingsFromMenu),
            name:Notification.Name("local.finch.desktop.settings"),object:nil,suspensionBehavior:.deliverImmediately)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(spaceChanged),
            name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
        m.$lyric.combineLatest(m.$lyrics,m.$mediaPlayer,m.$notchLyrics).map { !$0.0.isEmpty && $0.1 && $0.2 && $0.3 }
            .removeDuplicates().receive(on:RunLoop.main)
            .sink { [weak self] visible in
                guard let self else {return}
                let previous = self.hasNotchLyrics
                self.hasNotchLyrics = visible
                if self.presentation != .closed && previous != visible {self.draw()}
            }.store(in:&observers)
        // Each page has its own height (the weather forecast is taller).
        m.$notchPage.removeDuplicates().dropFirst().receive(on:RunLoop.main)
            .sink { [weak self] _ in self?.resizeOpenNotch() }.store(in:&observers)
        m.onMirrorToggle = { [weak self] on in self?.toggleMirror(on) }
        m.$mirrorOn.removeDuplicates().dropFirst().receive(on:RunLoop.main)
            .sink { [weak self] _ in self?.resizeOpenNotch() }.store(in:&observers)
        LockScreenPrefs.migrate()
        UpcomingEvents.shared.start()
        SystemNowPlayingActivity.apply()
        // A terminate signal (kill, logout scripts) quits normally, so settings Overhead changed
        // while running (the menu bar's Now Playing activity, the audio route) are put back.
        signal(SIGTERM,SIG_IGN)
        let terminate = DispatchSource.makeSignalSource(signal:SIGTERM,queue:.main)
        terminate.setEventHandler {NSApp.terminate(nil)}
        terminate.resume()
        terminateSignal = terminate
        m.$forecast.map {$0 != nil}.removeDuplicates().dropFirst().receive(on:RunLoop.main)
            .sink { [weak self] _ in if self?.m.notchPage == .weather {self?.resizeOpenNotch()} }.store(in:&observers)
        watchFileDrags()
        globalPointer = NSEvent.addGlobalMonitorForEvents(matching:[.mouseMoved,.leftMouseUp,.rightMouseUp]) { [weak self] _ in
            self?.samplePointer()
        }
        localPointer = NSEvent.addLocalMonitorForEvents(matching:[.mouseMoved,.leftMouseUp,.rightMouseUp]) { [weak self] event in
            self?.samplePointer()
            return event
        }
        let timer = Timer(timeInterval:0.25,repeats:true) { [weak self] _ in self?.samplePointer() }
        timer.tolerance = 0.055
        RunLoop.main.add(timer,forMode:.default)
        hoverTimer = timer
        m.start()
        updates.start()
        let player = LockScreenPlayer(desk:m)
        player.start()
        lockPlayer = player
        #if OVERHEAD_TESTS
        if CommandLine.arguments.contains("--live-lock-test") {startLiveLockTest(player)}
        #endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showExistingInstance()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !CommandLine.arguments.contains("--ui-test") && !CommandLine.arguments.contains("--settings-preview") &&
           !CommandLine.arguments.contains("--lock-screen-test") && !CommandLine.arguments.contains("--lock-input-test") &&
           !CommandLine.arguments.contains("--lyrics-flow-test") && !CommandLine.arguments.contains("--open-app-test") &&
           !CommandLine.arguments.contains("--notch-pages-test") {
            m.restoreAudioOnQuit()
            SystemNowPlayingActivity.restore()
        }
    }

    var compactResizeSettle: DispatchWorkItem?
    /// The window size the closed notch keeps while it springs between two sizes.
    var compactHold: NSRect?
    var openResizeSettle: DispatchWorkItem?
    var terminateSignal: DispatchSourceSignal?
    var pendingMirror: Bool?
    var pageReset: DispatchWorkItem?
    /// File drags toward the notch open the shelf (see watchFileDrags).
    var dragMonitors = [Any]()
    var dragChangeCount = 0
    var fileDrag = FileDrag.other
    var shelfOpenedByDrag: NotchPage?

    /// Where the notch is drawn right now. While it moves, the panel is a larger fixed canvas,
    /// so overlays follow this frame rather than the window's.
    var visibleNotchFrame: NSRect {
        guard spring != nil, !restingCompact.isEmpty, !restingOpen.isEmpty else {return panel.frame}
        return NotchSpring.frame(compact:restingCompact,expanded:restingOpen,progress:transition.progress)
    }

    /// One window size that holds every frame of the motion, including the spring's overshoot.
    /// Resizing the window on every display refresh forces a full relayout each frame, which is
    /// what made the earlier animation stutter. The window now changes size at most twice.
    var motionCanvas: NSRect {
        let overshoot = NotchSpring.frame(compact:restingCompact,expanded:restingOpen,progress:1+NotchSpring.maximumOvershoot)
        let canvas = restingCompact.union(restingOpen).union(overshoot)
        let screen = display?.frame ?? canvas
        return canvas.intersection(screen).isEmpty ? canvas : canvas.intersection(screen)
    }

}

if CommandLine.arguments.dropFirst().first?.hasPrefix("chrome-extension://") == true {
    BrowserBridge.run()
} else {
    #if OVERHEAD_TESTS
    runCommandLineTests()
    let preview = isLaunchTest
    #else
    let preview = false
    #endif
    if !preview, !acquireOverheadInstance() { exit(0) }
    if !preview {LevelPercentMigration.run();MediaKeys.start()}
    let app = NSApplication.shared, delegate = Delegate()
    app.delegate = delegate; app.setActivationPolicy(.accessory); app.run()
}
