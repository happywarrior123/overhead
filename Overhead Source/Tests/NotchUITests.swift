import AppKit
import SwiftUI
import Combine
import QuartzCore

#if OVERHEAD_TESTS
/// Checks used by the UI test run: frames captured mid-motion and the final notch checks.
extension Delegate {
    /// Saves the panel as it looks right now next to the UI test's output, e.g. `ui.opening.png`.
    func captureMotionFrame(_ name: String) {
        guard let i = CommandLine.arguments.firstIndex(of:"--ui-test"),CommandLine.arguments.indices.contains(i+1),
              let view = panel.contentView,let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else {return}
        view.cacheDisplay(in:view.bounds,to:bitmap)
        let url = URL(fileURLWithPath:CommandLine.arguments[i+1]).deletingPathExtension().appendingPathExtension("\(name).png")
        try? bitmap.representation(using:.png,properties:[:])?.write(to:url)
    }

    func verifyNotchMotion(geometry: NotchGeometry) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            finishUITest(geometry:geometry)
            return
        }
        // Start from the plain closed notch: a pop-up widens its sides, sometimes past the open width.
        m.hud = nil
        showingStatus = false
        draw()
        let start = panel.frame
        isRunningUITest = false
        setPresentation(.pinned)
        guard let target = notchMotionTarget, target.width > start.width else {exit(14)}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.09) {
            let middle = self.visibleNotchFrame
            guard middle.width > start.width, middle.width < target.width, abs(middle.maxY-start.maxY) < 1,
                  self.panel.frame.width >= target.width else {exit(15)}
            self.captureMotionFrame("opening")
            // Checks where it lands, so allow for frames delayed under the suite's load.
            DispatchQueue.main.asyncAfter(deadline:.now()+1.2) {
                let landed = self.panel.frame
                let close = abs(landed.midX-target.midX) <= 0.5 && abs(landed.maxY-target.maxY) <= 0.5
                    && abs(landed.width-target.width) <= 0.5 && abs(landed.height-target.height) <= 0.5
                guard close,self.notchMotionTarget == nil else {
                    print("Notch did not settle at \(target); observed \(landed)")
                    exit(16)
                }
                guard self.transition.progress == 1 else {exit(16)}
                self.setPresentation(.closed)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.075) {
                    let shrinking = self.visibleNotchFrame
                    guard shrinking.width < target.width, shrinking.width > start.width,
                          abs(shrinking.maxY-target.maxY) < 1 else {exit(22)}
                    self.captureMotionFrame("closing")
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.40) {
                        guard self.panel.frame == start, self.transition.progress == 0,
                              self.notchMotionTarget == nil else {exit(23)}
                        self.isRunningUITest = true
                        print("Verified intermediate and final frames of the display-synchronized opening and closing")
                        self.finishUITest(geometry:geometry)
                    }
                }
            }
        }
    }

    /// Changes Notch Size while the run loop is in event-tracking mode, the way it is while the
    /// Settings slider is held, and checks the notch opens and grows right then.
    func runNotchSizeSliderTest(geometry: NotchGeometry) {
        setPresentation(.closed,animated:false)
        let closed = visibleNotchFrame
        var steps = 0
        let drag = Timer(timeInterval:0.12,repeats:true) { [weak self] timer in
            guard let self else {return}
            steps += 1
            self.m.notchScale = min(1.3,1 + 0.05 * Double(steps))
            if steps == 6 {timer.invalidate()}
        }
        RunLoop.main.add(drag,forMode:.common)
        // Hold the run loop in tracking mode for a second, like a held slider.
        let held = Date().addingTimeInterval(1)
        var openedWhileHeld = false,grewWhileHeld = false
        while Date() < held {
            _ = RunLoop.main.run(mode:.eventTracking,before:Date().addingTimeInterval(0.05))
            if presentation == .hover {openedWhileHeld = true}
            if visibleNotchFrame.height > closed.height + 40 {grewWhileHeld = true}
        }
        guard openedWhileHeld else {print("Notch stayed closed while the slider was held");exit(43)}
        guard grewWhileHeld else {print("Notch didn't open on screen while the slider was held: \(visibleNotchFrame)");exit(44)}
        let expected = geometry.frame(expanded:true,showingMedia:showingMedia,detailHeight:hasNotchLyrics || showingStatus ? NotchGeometry.detailHeightWithRow : NotchGeometry.detailHeight,
                                      showingStatus:showingStatus)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.5) {
            guard self.visibleNotchFrame.isNear(expected),expected.width >= (geometry.minimumPlayerWidth * 1.3).rounded() - 1 else {
                print("Open notch \(self.visibleNotchFrame.size), expected \(expected.size) at 130%");exit(47)
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+2.5) {
                guard self.presentation == .closed else {print("Notch stayed open after letting go");exit(45)}
                self.m.notchScale = 1
                print("Verified the notch opens and grows while the Notch Size slider is held, then closes after it's let go")
                exit(0)
            }
        }
    }

    func finishUITest(geometry: NotchGeometry) {
        if CommandLine.arguments.contains("--notch-size-slider-test") {runNotchSizeSliderTest(geometry:geometry);return}
        if CommandLine.arguments.contains("--notch-size-test") {
            setPresentation(.closed,animated:false)
            m.notchScale = 1.2
            DispatchQueue.main.asyncAfter(deadline:.now()+0.7) {
                guard self.presentation == .hover else {print("Notch Size didn't open the notch: \(self.presentation) preview \(self.sizePreview != nil) opened \(self.sizePreviewOpened) scale \(self.m.notchScale) pressed \(NSEvent.pressedMouseButtons)");exit(31)}
                let expected = geometry.frame(expanded:true,showingMedia:true,detailHeight:self.hasNotchLyrics || self.showingStatus ? NotchGeometry.detailHeightWithRow : NotchGeometry.detailHeight,
                                              showingStatus:self.showingStatus)
                guard abs(self.visibleNotchFrame.width - expected.width) < 1,abs(self.visibleNotchFrame.height - expected.height) < 1,
                      expected.width >= (geometry.minimumPlayerWidth * 1.2).rounded() - 1
                else {print("Open notch \(self.visibleNotchFrame.size), expected \(expected.size)");exit(32)}
                // Closes 1.2 s after the last change once no mouse button is down; leave room for a
                // click elsewhere on the Mac while the checks run.
                DispatchQueue.main.asyncAfter(deadline:.now()+2.5) {
                    guard self.presentation == .closed else {print("Notch stayed open after the slider stopped");exit(33)}
                    // Pinned open with real animation: the black area follows the new size.
                    self.isRunningUITest = false
                    self.setPresentation(.pinned)
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
                        self.m.notchScale = 0.9
                        DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
                            let smaller = geometry.frame(expanded:true,showingMedia:true,detailHeight:self.hasNotchLyrics || self.showingStatus ? NotchGeometry.detailHeightWithRow : NotchGeometry.detailHeight,
                                                         showingStatus:self.showingStatus)
                            guard self.presentation == .pinned,self.visibleNotchFrame.isNear(smaller),self.panel.frame.isNear(smaller) else {
                                print("Pinned notch \(self.visibleNotchFrame.size) in \(self.panel.frame.size), expected \(smaller.size) at 90%");exit(34)
                            }
                            self.m.notchScale = 1
                            print("Verified Notch Size opens the notch at the new size, closes it, and resizes a pinned notch")
                            exit(0)
                        }
                    }
                }
            }
            return
        }
        showSetup()
        guard setup?.isVisible == true else {exit(6)}
        showSettings()
        guard settings?.isVisible == true else {exit(12)}
        showSaverPreview(.artworkAndLyrics)
        guard saverPreview?.window?.isVisible == true else {exit(21)}
        let idle = geometry.frame(expanded:false,showingMedia:false)
        let compactPlayer = geometry.frame(expanded:false,showingMedia:true)
        let visibleHeight = geometry.hasCamera ? geometry.cameraHeight : idle.height
        print("Verified closed notch: \(idle.width) × \(visibleHeight) points idle, \(compactPlayer.width) × \(visibleHeight) with media")
        print("Verified hover on the notch and at the built-in screen edge, no opening beside or below, pinned player, settings, and screen saver preview")
        NSApp.terminate(nil)
    }
}
#endif
