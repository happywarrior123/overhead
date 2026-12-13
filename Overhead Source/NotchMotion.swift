import AppKit
import SwiftUI
import Combine
import QuartzCore

/// Sizing, placing and animating the notch window, plus the overlays that follow it.
extension Delegate {
    @objc func reposition() {
        screen = nil
        m.corners.update(m.rounded)
        draw()
    }

    /// The song's wings or an indicator came or went: size the notch for it.
    func layOutCompact(media: Bool,wing: CGFloat?) {
        let before = (media:showingMedia,status:showingStatus,wing:lastStatusWing)
        showingMedia = media
        showingStatus = wing != nil
        lastStatusWing = wing ?? NotchGeometry.defaultStatusWing
        let springs = holdCompactWhileResizing(from:before,media:media,status:wing != nil,wing:lastStatusWing)
        if transition.compactMedia != media {
            if springs {withAnimation(NotchGeometry.compactSpring) {transition.compactMedia = media}}
            else {transition.compactMedia = media}
        }
        draw()
    }

    /// When an indicator or the song's artwork and waveform appear in or leave the closed notch,
    /// the window briefly takes the larger of the two sizes so the notch surface can spring between
    /// them instead of snapping. Called before `draw()`, which keeps the held size meanwhile (so a
    /// shrinking notch isn't cut off for a frame).
    @discardableResult
    func holdCompactWhileResizing(from before: (media: Bool,status: Bool,wing: CGFloat),media: Bool,status: Bool,wing: CGFloat) -> Bool {
        let changed = before.status != status || (status && before.wing != wing) || (!status && before.media != media)
        guard changed,presentation == .closed,!isRunningUITest,notchMotionTarget == nil,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,let display else {return false}
        let geometry = NotchGeometry(display)
        guard geometry.hasCamera else {return false}
        let old = geometry.frame(expanded:false,showingMedia:before.media,showingStatus:before.status,statusWing:before.wing)
        let new = geometry.frame(expanded:false,showingMedia:media,showingStatus:status,statusWing:wing)
        compactHold = (compactHold ?? old).union(old).union(new)
        // The window takes the larger size and lays out before anything animates; resizing it in
        // the same update as the spring made a growing notch snap.
        if let hold = compactHold,panel.frame != hold {
            panel.setFrame(hold,display:false,animate:false)
            hosting.layoutSubtreeIfNeeded()
        }
        compactResizeSettle?.cancel()
        let settle = DispatchWorkItem { [weak self] in
            guard let self else {return}
            self.compactHold = nil
            guard self.presentation == .closed,self.notchMotionTarget == nil else {return}
            self.draw()
        }
        compactResizeSettle = settle
        DispatchQueue.main.asyncAfter(deadline:.now()+0.5,execute:settle)
        return true
    }

    /// The open notch's height below the camera for the page showing.
    var openDetailHeight: CGFloat {
        let page = pageDetailHeight
        // The player moves below the camera beside the mirror, so it needs a bit more room.
        return mirrorShowing ? max(NotchGeometry.mirrorDetailHeight,page + (m.notchPage == .player ? 14 : 0)) : page
    }

    var openExtraWidth: CGFloat { mirrorShowing ? NotchGeometry.mirrorExtraWidth : 0 }
    /// The Mirror state the open notch is sized for (the new one while it's being switched).
    private var mirrorShowing: Bool { pendingMirror ?? m.mirrorOn }

    /// The Mirror button: the window takes its new size first, without animation, then the notch
    /// widens and the Mirror appears together on one spring, staying centered under the camera.
    /// (Animating both in one SwiftUI update made the notch lurch sideways and slide back.)
    func toggleMirror(_ on: Bool) {
        guard presentation != .closed,let display,on != m.mirrorOn else {m.mirrorOn = on;return}
        let geometry = NotchGeometry(display)
        pendingMirror = on
        let next = geometry.frame(expanded:true,showingMedia:showingMedia,detailHeight:openDetailHeight,showingStatus:showingStatus,extraWidth:openExtraWidth)
        pendingMirror = nil
        guard spring == nil,!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,!restingOpen.isEmpty else {
            m.mirrorOn = on
            draw()
            return
        }
        holdForResize(next)
        withAnimation(NotchGeometry.mirrorSpring) {
            m.mirrorOn = on
            transition.expanded = next.size
        }
        scheduleOpenResizeSettle()
    }

    /// Grows the window to cover both sizes and lays the notch out in it right away, so only the
    /// size change animates afterwards.
    private func holdForResize(_ next: NSRect) {
        let hold = restingOpen.union(next)
        openBeyondNotch = openBeyondNotch.union(next.insetBy(dx:-14,dy:-15))
        if panel.frame != hold {
            panel.setFrame(hold,display:false,animate:false)
            hosting.layoutSubtreeIfNeeded()
        }
    }

    private func scheduleOpenResizeSettle() {
        openResizeSettle?.cancel()
        let settle = DispatchWorkItem { [weak self] in self?.draw() }
        openResizeSettle = settle
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45,execute:settle)
    }

    private var pageDetailHeight: CGFloat {
        switch m.notchPage {
        case .calendar where m.notchPages.contains(.calendar): return NotchGeometry.calendarDetailHeight
        case .weather where m.notchPages.contains(.weather):
            let detailed = UserDefaults.standard.object(forKey:"weatherDetailed") as? Bool ?? true
            return detailed && m.forecast != nil ? NotchGeometry.weatherDetailHeight : NotchGeometry.detailHeight
        case .shelf where m.notchPages.contains(.shelf): return NotchGeometry.detailHeight
        default: return hasNotchLyrics || showingStatus ? NotchGeometry.detailHeightWithRow : NotchGeometry.detailHeight
        }
    }

    /// Switching pages while the notch is open: the window takes the larger of the two sizes and
    /// the surface springs to the new height, then the window settles.
    func resizeOpenNotch() {
        guard presentation != .closed,let display else {return}
        let geometry = NotchGeometry(display)
        let next = geometry.frame(expanded:true,showingMedia:showingMedia,detailHeight:openDetailHeight,showingStatus:showingStatus,extraWidth:openExtraWidth)
        guard next != restingOpen else {return}
        guard spring == nil,!isRunningUITest,!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,!restingOpen.isEmpty else {draw();return}
        holdForResize(next)
        withAnimation(NotchGeometry.mirrorSpring) {transition.expanded = next.size}
        scheduleOpenResizeSettle()
    }

    func draw(animate: Bool = false) {
        guard let display else {return}
        let geometry = NotchGeometry(display)
        let expanded = presentation != .closed
        let compact = geometry.frame(expanded:false,showingMedia:showingMedia,showingStatus:showingStatus,statusWing:statusWing)
        let openFrame = geometry.frame(expanded:true,showingMedia:showingMedia,detailHeight:openDetailHeight,showingStatus:showingStatus,extraWidth:openExtraWidth)
        let trigger = geometry.hoverTarget(compact:compact,showingStatus:showingStatus)
        activationRegion = trigger
        openBeyondNotch = openFrame.insetBy(dx:-14,dy:-15).union(trigger.bounds)
        let target = expanded ? openFrame : compact
        restingCompact = compact
        restingOpen = openFrame
        hostNotch(geometry:geometry,compact:compact.size,expanded:openFrame.size)
        let canAnimate = (animate || notchMotionTarget != nil) && !isRunningUITest && panel.isVisible &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion &&
            abs(panel.frame.maxY-target.maxY) < 1 && abs(panel.frame.midX-target.midX) < 3
        if canAnimate {
            animateNotch(to:target,expanded:expanded)
        } else if target != notchMotionTarget {
            stopNotchMotion()
            transition.progress = expanded ? 1 : 0
            // While the closed notch springs between sizes, the window keeps the larger one.
            let held = !expanded ? compactHold.flatMap {$0.contains(target) ? $0 : nil} : nil
            if !expanded,held == nil {compactHold = nil}
            let frame = held ?? target
            if panel.frame != frame {panel.setFrame(frame,display:true,animate:false)}
        }
        if !panel.isVisible {panel.orderFrontRegardless()}
        updateNotchOverlays(frame:visibleNotchFrame,geometry:geometry)
        updateAdditionalNotches(excluding:display.overheadDisplayID)
    }

    func updateNotchOverlays(frame: NSRect,geometry: NotchGeometry) {
        m.repositionSideVolumeHUD(NotchHUDAnchor(notch:frame,geometry:geometry))
        notchHalo.update(notch:frame,progress:presentation == .closed && notchMotionTarget == nil ? 0 : transition.progress,
                         above:panel,sharing:panel.sharingType)
    }

    func updateAdditionalNotches(excluding activeDisplay: Int) {
        let enabled = m.notchDisplay == -1 && !isRunningUITest
        let displays = enabled ? NSScreen.screens.filter {$0.overheadDisplayID != activeDisplay} : []
        let activeIDs = Set(displays.map(\.overheadDisplayID))
        for id in Array(additionalNotches.keys) where !activeIDs.contains(id) {
            additionalNotches.removeValue(forKey:id)?.window.orderOut(nil)
        }
        for display in displays {
            let id = display.overheadDisplayID
            let geometry = NotchGeometry(display)
            let frame = geometry.frame(expanded:false,showingMedia:showingMedia,showingStatus:showingStatus,statusWing:statusWing)
            let activation = geometry.hoverTarget(compact:frame,showingStatus:showingStatus)
            if var existing = additionalNotches[id], existing.geometry == geometry {
                if existing.window.frame != frame {existing.window.setFrame(frame,display:true)}
                existing.activation = activation
                additionalNotches[id] = existing
                continue
            }
            additionalNotches[id]?.window.orderOut(nil)
            let window = Panel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.level = .statusBar
            window.hidesOnDeactivate = false
            window.collectionBehavior = notchCollectionBehavior(hideInFullscreen:m.hideInFullscreen)
            window.contentView = NotchHostingView(rootView:AnyView(NotchCompact(desk:m,geometry:geometry,onOpen:{ [weak self] in
                guard let self,let current = NSScreen.screens.first(where:{$0.overheadDisplayID == id}) else {return}
                self.screen = current
                self.setPresentation(.pinned,animated:false)
            })))
            window.orderFrontRegardless()
            additionalNotches[id] = AdditionalNotch(window:window,geometry:geometry,activation:activation)
        }
    }

    func hostNotch(geometry: NotchGeometry,compact: NSSize,expanded: NSSize) {
        if transition.compact != compact {
            // While the closed notch is held at the larger size, its outline springs to the new
            // size too (it clips the surface, so snapping it cut off the surface's own spring).
            if compactHold != nil,presentation == .closed,notchMotionTarget == nil {
                withAnimation(NotchGeometry.compactSpring) {transition.compact = compact}
            } else {
                transition.compact = compact
            }
        }
        if transition.expanded != expanded {transition.expanded = expanded}
        guard hostedGeometry != geometry else {return}
        hostedGeometry = geometry
        hosting.rootView = AnyView(MorphingNotch(desk:m,transition:transition,geometry:geometry,activate:{ [weak self] in
            self?.activateNotch()
        }))
    }

    func stopNotchMotion() {
        notchDisplayLink?.invalidate()
        notchDisplayLink = nil
        spring = nil
        notchMotionTarget = nil
    }

    func animateNotch(to target: NSRect,expanded: Bool) {
        let goal: CGFloat = expanded ? 1 : 0
        if var current = spring {
            // Reversing mid-flight keeps the current velocity, so the notch never stops dead.
            current.retarget(goal)
            spring = current
        } else {
            guard panel.frame != target || transition.progress != goal else {return}
            spring = NotchSpring(value:transition.progress,target:goal)
        }
        notchMotionTarget = target
        let canvas = motionCanvas
        if panel.frame != canvas {panel.setFrame(canvas,display:true,animate:false)}
        guard notchDisplayLink == nil else {return}
        lastMotionTick = CACurrentMediaTime()
        let link = hosting.displayLink(target:self,selector:#selector(updateNotchMotion(_:)))
        link.add(to:.main,forMode:.common)
        notchDisplayLink = link
    }

    @objc func updateNotchMotion(_ link: CADisplayLink) {
        guard var motion = spring else {return}
        let now = link.targetTimestamp
        // Cap the step so a stalled frame doesn't make the notch jump.
        let elapsed = CGFloat(min(1.0/30,max(0,now-lastMotionTick)))
        lastMotionTick = now
        motion.advance(by:elapsed)
        if motion.isSettled {
            transition.progress = motion.target
            let target = notchMotionTarget
            stopNotchMotion()
            if let target,panel.frame != target {panel.setFrame(target,display:true,animate:false)}
        } else {
            spring = motion
            transition.progress = motion.value
        }
        if let geometry = hostedGeometry {updateNotchOverlays(frame:visibleNotchFrame,geometry:geometry)}
    }
}
