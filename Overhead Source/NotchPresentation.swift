import AppKit
import SwiftUI
import Combine
import QuartzCore

/// Opening and closing the notch: hover, clicks, the menu bar icon, Escape and full screen apps.
extension Delegate {
    @objc func toggleFromMenu() {
        if NSApp.currentEvent?.type == .rightMouseUp,let button = status.button {
            let menu = NSMenu()
            let item = menu.addItem(withTitle:"Silence Mode",action:#selector(toggleSilenceFromMenu),keyEquivalent:"")
            item.target = self
            item.state = m.silenceEnabled ? .on : .off
            let settingsItem = menu.addItem(withTitle:"Settings…",action:#selector(showSettingsFromMenu),keyEquivalent:"")
            settingsItem.target = self
            menu.popUp(positioning:nil,at:NSPoint(x:0,y:button.bounds.minY),in:button)
            return
        }
        screen = NSScreen.screens.first{$0.frame.contains(NSEvent.mouseLocation)}
        if presentation == .pinned { dismiss() } else { setPresentation(.pinned) }
    }

    @objc func toggleSilenceFromMenu() {m.setSilence(!m.silenceEnabled)}

    @objc func showSettingsFromMenu() {showSettings()}

    func toggle() {
        if presentation == .closed { setPresentation(.pinned) } else { dismiss() }
    }

    @objc func showExistingInstance() { setPresentation(.pinned) }

    @objc func spaceChanged() {
        if presentation == .hover { setPresentation(.closed) }
        else { draw() }
    }

    func configureFullscreen(hide: Bool) {
        let behavior = notchCollectionBehavior(hideInFullscreen:hide)
        panel.collectionBehavior = behavior
        for notch in additionalNotches.values {notch.window.collectionBehavior = behavior}
    }

    func notchCollectionBehavior(hideInFullscreen: Bool) -> NSWindow.CollectionBehavior {
        hideInFullscreen ? [.canJoinAllSpaces,.ignoresCycle] : [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
    }

    func activateNotch() {
        if presentation == .pinned { dismiss() } else { setPresentation(.pinned) }
    }

    func dismiss() {
        setPresentation(.closed)
        hover.reset(suppressOpening:acceptsNotchPointer(NSEvent.mouseLocation))
    }

    func setPresentation(_ next: Presentation,animated: Bool = true) {
        let changed = (presentation == .closed) != (next == .closed)
        if changed && next != .closed && m.haptic && !isRunningUITest {
            // A light tick on the trackpad as the notch opens, like Haptic Touch.
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment,performanceTime:.now)
        }
        presentation = next
        // The camera runs only while the open notch shows it.
        if next == .closed,m.mirrorOn {m.mirrorOn = false}
        // Reopening starts on Now Playing, except a Shelf that has files stays where it was left.
        // Done once the closing animation is over, so the page doesn't switch while it shrinks;
        // a file drag that opens the notch picks the Shelf after this.
        pageReset?.cancel()
        if next == .closed {
            let reset = DispatchWorkItem { [weak self] in
                guard let self,self.presentation == .closed else {return}
                let keepShelf = self.m.notchPage == .shelf && !NotchShelf.shared.items.isEmpty
                if self.m.notchPage != .player,!keepShelf {self.m.notchPage = .player}
            }
            pageReset = reset
            DispatchQueue.main.asyncAfter(deadline:.now()+0.6,execute:reset)
        }
        hover.reset()
        scheduleHoverCheck(at:nil,now:0)
        m.notchPinned = next == .pinned
        draw(animate:changed && animated)
        if next == .pinned { panel.makeKey() }
    }

    func samplePointer() {
        guard NSApp.modalWindow == nil, NSEvent.pressedMouseButtons == 0 else {return}
        let mouse = NSEvent.mouseLocation
        let hoverEnabled = UserDefaults.standard.object(forKey:"hoverNotch") as? Bool ?? true
        if hoverEnabled && presentation != .pinned && !m.notchPopoverOpen,
           let host = additionalNotches.first(where:{$0.value.activation.contains(mouse)}),
           let target = NSScreen.screens.first(where:{$0.overheadDisplayID == host.key}) {
            screen = target
            setPresentation(.closed,animated:false)
        }
        updatePointer(at:mouse,time:ProcessInfo.processInfo.systemUptime,hoverEnabled:hoverEnabled)
    }

    func scheduleHoverCheck(at deadline: TimeInterval?, now: TimeInterval) {
        if hoverDeadline == deadline {return}
        nextHoverCheck?.invalidate()
        hoverDeadline = deadline
        guard let deadline else {return}
        let timer = Timer(timeInterval:max(0.001,deadline-now),repeats:false) { [weak self] _ in
            self?.hoverDeadline = nil
            self?.samplePointer()
        }
        RunLoop.main.add(timer,forMode:.default)
        nextHoverCheck = timer
    }

    func acceptsNotchPointer(_ point: NSPoint) -> Bool {
        activationRegion?.contains(point) == true
    }

    /// Settings → Notch Size: opens the notch and resizes it with the slider, then closes it again
    /// a moment after the slider is let go (unless it was already open, or the pointer is on it).
    func previewNotchSize() {
        sizePreview?.invalidate()
        if presentation == .closed {
            sizePreviewOpened = true
            setPresentation(.hover)
        } else {
            draw(animate:true)
        }
        scheduleSizePreviewEnd()
    }

    private func scheduleSizePreviewEnd() {
        // A common-modes timer, so it also runs while the slider is held.
        let end = Timer(timeInterval:1.2,repeats:false) { [weak self] _ in
            guard let self else {return}
            // Still holding the slider: keep showing.
            if NSEvent.pressedMouseButtons != 0 {self.scheduleSizePreviewEnd();return}
            self.sizePreview = nil
            let opened = self.sizePreviewOpened
            self.sizePreviewOpened = false
            // Closes unless the pointer is on the notch itself. (The wider area around the notch that
            // keeps a hovered notch open used to count, so with Settings near the top of the screen
            // the preview stayed open.) A notch open on hover before the slider moved closes too
            // once the pointer is away from it, as hovering would have done.
            let pointer = NSEvent.mouseLocation
            guard self.presentation == .hover,!self.panel.frame.contains(pointer) else {return}
            if opened || !self.openBeyondNotch.contains(pointer) {self.setPresentation(.closed)}
        }
        sizePreview = end
        RunLoop.main.add(end,forMode:.common)
    }

    func updatePointer(at point: NSPoint, time: TimeInterval, hoverEnabled: Bool? = nil) {
        // The Notch Size preview holds the notch open while the pointer is over in Settings.
        guard presentation != .pinned, !m.notchPopoverOpen, sizePreview == nil else {return}
        let enabled = hoverEnabled ?? (UserDefaults.standard.object(forKey:"hoverNotch") as? Bool ?? true)
        // While a volume or brightness level shows in the closed notch, hovering leaves it closed
        // so the level can be dragged.
        let levelShowing = presentation == .closed && m.hud?.kind.isSensory == true && m.hud?.level != nil
        let action = hover.update(near:acceptsNotchPointer(point) && !levelShowing,inside:openBeyondNotch.contains(point),
                                  open:presentation == .hover,enabled:enabled,time:time)
        switch action {
        case .open: setPresentation(.hover)
        case .close: setPresentation(.closed)
        case nil: break
        }
        if !isRunningUITest {scheduleHoverCheck(at:hover.nextCheck,now:time)}
    }
}
