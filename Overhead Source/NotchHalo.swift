import AppKit

/// A soft blur of what's behind the open notch, just around its edges, fading out with distance
/// (Settings → General → Blur Around Open Notch). It's a separate click-through window under the
/// notch that follows its size as it opens and closes.
final class NotchHalo {
    /// How far the blur reaches beyond the notch's sides and bottom.
    static let spread: CGFloat = 26
    private static let radius: CGFloat = 29
    private var panel: NSPanel?

    static var enabled: Bool {UserDefaults.standard.object(forKey:"notchHalo") as? Bool ?? true}

    func update(notch frame: NSRect,progress: CGFloat,above window: NSWindow,sharing: NSWindow.SharingType) {
        let amount = min(1,max(0,progress))
        guard Self.enabled,amount > 0.01,!frame.isEmpty else {
            panel?.orderOut(nil)
            return
        }
        let spread = Self.spread
        let target = NSRect(x:frame.minX - spread,y:frame.minY - spread,width:frame.width + spread * 2,height:frame.height + spread)
        let panel = self.panel ?? makePanel()
        panel.sharingType = sharing
        if panel.frame != target {panel.setFrame(target,display:false)}
        // Subtle: at most half strength, so what's behind stays readable, just softened.
        panel.alphaValue = amount * 0.5
        // Ordered just under the notch when it appears; the notch coming forward later keeps it there.
        if !panel.isVisible {panel.order(.below,relativeTo:window.windowNumber)}
    }

    func hide() {panel?.orderOut(nil)}

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.stationary]
        let blur = NSVisualEffectView()
        // Lighter than a HUD material, so it softens without darkening much.
        blur.material = .fullScreenUI
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.appearance = NSAppearance(named:.darkAqua)
        blur.maskImage = Self.mask()
        panel.contentView = blur
        self.panel = panel
        return panel
    }

    /// A stretchable mask: opaque over the notch, fading to clear over `spread` at the sides and
    /// bottom, and flush with the top of the screen.
    private static func mask() -> NSImage {
        let spread = Self.spread,radius = Self.radius
        let edge = spread + radius
        let size = NSSize(width:edge * 2 + 2,height:edge + 2 + spread)
        let image = NSImage(size:size,flipped:false) { bounds in
            let steps = 28
            for step in 0..<steps {
                // From the outer edge inward, each ring adds a little opacity.
                let outset = spread * (1 - CGFloat(step) / CGFloat(steps))
                let rect = NSRect(x:spread - outset,y:spread - outset,
                                  width:bounds.width - (spread - outset) * 2,height:bounds.height - spread + outset + radius)
                let path = NSBezierPath(roundedRect:rect,xRadius:radius + outset,yRadius:radius + outset)
                // A gentler ramp, so the blur thins out sooner away from the notch.
                NSColor(white:0,alpha:0.09).setFill()
                path.fill()
            }
            return true
        }
        image.capInsets = NSEdgeInsets(top:2,left:edge,bottom:edge,right:edge)
        image.resizingMode = .stretch
        return image
    }
}
