import AppKit
import SwiftUI
import CoreGraphics

struct NotchHUDAnchor {
    let notch: NSRect
    let geometry: NotchGeometry

    /// Width of the wing beyond the notch's side.
    static let wingWidth: CGFloat = 122

    /// The open notch already shows levels inside it, so the wing only joins the closed notch.
    var notchIsClosed: Bool {
        notch.height <= geometry.compactSurfaceHeight(showingStatus:true) + 7
    }

    /// The closed notch's side wall, where the wing joins it.
    var bodyEdge: (right: CGFloat,left: CGFloat) {
        let shoulder = geometry.hasCamera ? geometry.compactShoulder : 0
        return (notch.maxX - shoulder,notch.minX + shoulder)
    }

    /// How far the wing reaches back under the notch to fill the notch's rounded bottom corner.
    var overlap: CGFloat {geometry.hasCamera ? geometry.compactCorner.rounded(.up) + 1 : 0}

    var volumeFrame: NSRect? {
        guard notchIsClosed else {return nil}
        let screen = geometry.screen
        let margin: CGFloat = 6
        let edge = bodyEdge
        let right = screen.maxX - margin - edge.right
        let left = edge.left - (screen.minX + margin)
        let onRight = right >= Self.wingWidth || right >= left
        let width = min(Self.wingWidth,onRight ? right : left)
        guard width >= 70 else {return nil}
        if geometry.hasCamera {
            // A wing of the notch: same height, flush with the top of the screen.
            let height = geometry.cameraHeight
            // Whole points, as windows are placed; the join reaches far enough under the notch to
            // absorb the rounding.
            let x = (onRight ? edge.right - overlap : edge.left - width).rounded()
            return NSRect(x:x,y:(notch.maxY - height).rounded(),width:(width + overlap).rounded(),height:height.rounded())
        }
        // No camera housing: a pill beside the menu bar notch.
        let height: CGFloat = 24
        let x = onRight ? notch.maxX + 5 : notch.minX - 5 - width
        return NSRect(x:x,y:notch.maxY - (28 + height)/2,width:width,height:height)
    }
}

/// The level wing that grows out of the notch's side. Drawn for a wing on the notch's right; the
/// left wing is mirrored. Its inner end follows the notch's rounded bottom corner so the two read
/// as one black shape, and its outer end copies the notch's shoulder and corner.
struct NotchWingShape: Shape {
    var overlap: CGFloat
    var shoulder: CGFloat
    var corner: CGFloat
    /// 0 is tucked inside the notch, 1 fully out.
    var extent: CGFloat

    var animatableData: CGFloat {
        get {extent}
        set {extent = newValue}
    }

    func path(in rect: CGRect) -> Path {
        let h = rect.height
        let inner = overlap - 1
        // The corner fill grows in with the wing, so the notch keeps its round corner when hidden.
        let joint = max(0,inner) * min(1,max(0,extent) * 3)
        let reach = inner + max(0,rect.width - inner) * min(1.05,max(0,extent))
        let r = min(corner,h / 2,max(0,(reach - inner) / 2))
        let s = min(shoulder,max(0,(reach - inner) / 4))
        let shoulderHeight = min(shoulder,h - r)
        var p = Path()
        p.move(to:CGPoint(x:inner,y:0))
        // Along the notch's own corner, one point inside it so no seam shows.
        p.addLine(to:CGPoint(x:inner,y:h - joint))
        p.addQuadCurve(to:CGPoint(x:0,y:h),control:CGPoint(x:inner,y:h))
        p.addLine(to:CGPoint(x:reach - s - r,y:h))
        p.addQuadCurve(to:CGPoint(x:reach - s,y:h - r),control:CGPoint(x:reach - s,y:h))
        p.addLine(to:CGPoint(x:reach - s,y:shoulderHeight))
        p.addQuadCurve(to:CGPoint(x:reach,y:0),control:CGPoint(x:reach - s,y:min(2,shoulderHeight / 4)))
        p.closeSubpath()
        return p
    }
}

final class LevelHUDController: ObservableObject {
    enum Placement {case screenEdge, besideNotch}
    static let sideIdentifier = NSUserInterfaceItemIdentifier("overhead.sideVolumeHUD")

    let placement: Placement
    @Published fileprivate(set) var indicator = NotchIndicator(label:"Brightness",icon:"sun.max",level:0,kind:.brightness)
    @Published private(set) var accent: Color?
    @Published fileprivate(set) var level = 0.0
    /// Drives the entrance and exit: the pill unfurls from the notch, the slider slides in from
    /// the screen edge.
    @Published fileprivate(set) var presented = false
    /// Beside the notch: true when the pill sits to the notch's right, so it grows rightward.
    @Published fileprivate(set) var growsRightward = true
    /// Beside a camera notch: the wing's join and corner sizes. Nil draws a free-standing pill.
    @Published fileprivate(set) var wing: (overlap: CGFloat,shoulder: CGFloat,corner: CGFloat)?
    var sharing: NSWindow.SharingType = .readOnly {
        didSet {panel?.sharingType = sharing}
    }
    private var panel: NSPanel?
    private var dismiss: DispatchWorkItem?
    private var fading = false
    private var revision = 0
    private var duration: TimeInterval = 3
    /// True while the mouse is dragging the slider: Overhead sets the level itself, so updates
    /// from monitoring (which lag slightly behind) don't pull the slider back.
    @Published fileprivate(set) var dragging = false

    init(placement: Placement = .screenEdge) {self.placement = placement}

    func moveBesideNotch(_ anchor: NotchHUDAnchor) {
        guard placement == .besideNotch,let panel,panel.isVisible else {return}
        guard let frame = anchor.volumeFrame else {
            panel.orderOut(nil)
            return
        }
        if frame != panel.frame {panel.setFrame(frame,display:false,animate:false)}
    }

    @discardableResult
    func show(_ indicator: NotchIndicator,duration: TimeInterval,accent: Color?,
              anchor: NotchHUDAnchor? = nil) -> Bool {
        let frame: NSRect
        if placement == .besideNotch {
            guard let anchor,let beside = anchor.volumeFrame else {return false}
            frame = beside
            let rightward = beside.midX >= anchor.notch.midX
            if growsRightward != rightward {growsRightward = rightward}
            let geometry = anchor.geometry
            let wing: (overlap: CGFloat,shoulder: CGFloat,corner: CGFloat)? = geometry.hasCamera
                ? (anchor.overlap,geometry.compactShoulder,geometry.compactCorner) : nil
            if self.wing?.overlap != wing?.overlap || self.wing?.corner != wing?.corner {self.wing = wing}
        } else {
            guard let screen = NSScreen.screens.first(where:{ screen in
                guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {return false}
                return CGDisplayIsBuiltin(id) != 0
            }) ?? NSScreen.main else {return false}
            // Reaches the screen edge so the slider can slide in from it.
            // Room around the slider for it to swell while held.
            let room = EdgeLevelBar.room
            frame = NSRect(x:screen.frame.minX,y:screen.frame.midY - EdgeLevelBar.height / 2 - room,
                           width:EdgeLevelBar.inset + EdgeLevelBar.width + room,height:EdgeLevelBar.height + room * 2)
        }

        if dragging {
            // Keep the dragged level; take the icon and label (muted, speaker) from the update.
            var updated = indicator
            updated.level = self.indicator.level
            if self.indicator != updated {self.indicator = updated}
            return true
        }
        let panel = self.panel ?? makePanel()
        let visible = panel.isVisible
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let target = Double(min(100,max(0,indicator.level ?? 0))) / 100
        if self.indicator != indicator {self.indicator = indicator}
        if self.accent != accent {self.accent = accent}
        revision += 1
        let presentation = revision
        dismiss?.cancel()
        if reduced {
            level = target
        } else if visible {
            animateLevel(to:target)
        } else {
            level = Double(indicator.previousLevel ?? 0) / 100
            DispatchQueue.main.async { [weak self] in
                guard let self,self.revision == presentation else {return}
                self.animateLevel(to:target)
            }
        }

        if frame != panel.frame {panel.setFrame(frame,display:false,animate:false)}
        panel.alphaValue = 1
        if !visible {
            presented = false
            panel.orderFrontRegardless()
        }
        if !presented || fading {
            if reduced {
                presented = true
            } else {
                // Next run loop, so the hidden state is drawn once before animating in.
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.revision == presentation else {return}
                    withAnimation(.spring(response:0.42,dampingFraction:0.84)) {self.presented = true}
                }
            }
        }
        fading = false
        self.duration = duration
        scheduleFade(after:duration)
        return true
    }

    /// Hides after a delay, or later if the mouse is on the slider then.
    private func scheduleFade(after delay: TimeInterval) {
        dismiss?.cancel()
        let presentation = revision
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let fade = DispatchWorkItem { [weak self] in
            guard let self,let panel = self.panel,self.revision == presentation else {return}
            if self.dragging || self.mouseIsOnSlider {
                self.scheduleFade(after:0.4)
                return
            }
            self.fading = true
            if reduced {self.presented = false}
            else {withAnimation(.spring(response:0.42,dampingFraction:1)) {self.presented = false}}
            let hide = DispatchWorkItem { [weak self,weak panel] in
                guard let self,self.revision == presentation else {return}
                panel?.orderOut(nil)
            }
            self.dismiss = hide
            DispatchQueue.main.asyncAfter(deadline:.now() + (reduced ? 0 : 0.5),execute:hide)
        }
        dismiss = fade
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:fade)
    }

    /// The visible slider's area (the edge panel also covers the gap to the screen edge).
    private var mouseIsOnSlider: Bool {
        guard let panel,panel.isVisible else {return false}
        var area = panel.frame
        if placement == .screenEdge {area.origin.x += EdgeLevelBar.inset;area.size.width -= EdgeLevelBar.inset}
        return area.insetBy(dx:-4,dy:-4).contains(NSEvent.mouseLocation)
    }

    /// Tests record dragged levels here instead of changing the Mac's volume or brightness.
    static var levelHookForTests: ((NotchIndicator.Kind,Double) -> Void)?

    /// Sets the level from the mouse (0…1) and changes the system volume or brightness to match.
    fileprivate func drag(to value: Double) {
        let value = min(1,max(0,value))
        if !dragging {
            dragging = true
            dismiss?.cancel()
            fading = false
            if !presented {withAnimation(.spring(response:0.3,dampingFraction:0.85)) {presented = true}}
        }
        level = value
        let percent = Int((value * 100).rounded())
        var updated = indicator
        updated.level = percent
        if indicator.kind == .volume {
            updated = NotchIndicator(label:"Volume",icon:volumeIcon(level:percent),
                                     level:percent,kind:.volume,compact:indicator.compact,previousLevel:indicator.previousLevel)
        }
        Self.apply(indicator.kind,value)
        if indicator != updated {indicator = updated}
    }

    /// Sets the Mac's volume or brightness from a slider (0…1).
    static func apply(_ kind: NotchIndicator.Kind,_ value: Double) {
        if let hook = levelHookForTests {hook(kind,value);return}
        switch kind {
        case .volume: SystemVolume.set(level:Float(value))
        case .brightness:
            BrightnessIntent.noteKey()
            BuiltInBrightness.set(Float(value))
        default: break
        }
    }

    private var scrollEnd: DispatchWorkItem?

    /// Slides the slider off the screen now (a swipe to the left).
    fileprivate func dismissNow() {
        scrollEnd?.cancel()
        dragging = false
        revision += 1
        let presentation = revision
        dismiss?.cancel()
        fading = true
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduced {presented = false} else {withAnimation(.spring(response:0.32,dampingFraction:0.9)) {presented = false}}
        let hide = DispatchWorkItem { [weak self] in
            guard let self,self.revision == presentation else {return}
            self.panel?.orderOut(nil)
        }
        dismiss = hide
        DispatchQueue.main.asyncAfter(deadline:.now() + (reduced ? 0 : 0.34),execute:hide)
    }

    /// Scrolling over the slider: changes the level by a fraction, like a short drag.
    fileprivate func scroll(by delta: Double) {
        drag(to:level + delta)
        scrollEnd?.cancel()
        let end = DispatchWorkItem { [weak self] in self?.endDrag() }
        scrollEnd = end
        DispatchQueue.main.asyncAfter(deadline:.now() + 0.35,execute:end)
    }

    fileprivate func endDrag() {
        guard dragging else {return}
        dragging = false
        scheduleFade(after:min(duration,1.5))
    }

    private func animateLevel(to target: Double) {
        // Updates arrive every few dozen milliseconds while a level moves; a critically damped
        // spring blends them into one continuous glide instead of steps.
        withAnimation(.spring(response:0.3,dampingFraction:1)) {level = target}
    }

    private func setOpacity(_ value: CGFloat,on panel: NSPanel,duration: TimeInterval) {
        if duration == 0 {panel.alphaValue = value;return}
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            panel.animator().alphaValue = value
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.identifier = placement == .besideNotch ? Self.sideIdentifier : NSUserInterfaceItemIdentifier("overhead.brightnessHUD")
        panel.sharingType = sharing
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Takes clicks and drags on the slider, but never focus: it's a non-activating panel that
        // can't become key, so typing stays where it was.
        panel.ignoresMouseEvents = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        // Just above the notch, so the wing can cover the notch's rounded corner where they join.
        panel.level = NSWindow.Level(rawValue:NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        if placement == .besideNotch {
            panel.contentView = FirstClickHostingView(rootView:SideVolumeBar(controller:self))
        } else {
            panel.contentView = FirstClickHostingView(rootView:EdgeLevelBar(controller:self))
        }
        self.panel = panel
        return panel
    }
}

private struct SideVolumeBar: View {
    @ObservedObject var controller: LevelHUDController
    @AppStorage("theme") private var theme = "Dark"
    @AppStorage("glassTint") private var tint = 0.37
    @AppStorage("overlayLabel") private var label = "Automatic"
    @AppStorage("brightnessPercent") private var brightnessPercent = true
    @AppStorage("volumePercent") private var volumePercent = true
    private var showsPercent: Bool {controller.indicator.kind == .brightness ? brightnessPercent : volumePercent}

    private var foreground: Color {theme == "Light" ? .black : .white}

    var body: some View {
        if let wing = controller.wing {
            wingBody(wing)
        } else {
            pillBody
        }
    }

    private var content: some View {
        HStack(spacing:7) {
            if label == "Name" {
                Text(controller.indicator.label).font(.system(size:9,weight:.medium))
            } else {
                Image(systemName:controller.indicator.icon)
                    .font(.system(size:10,weight:.semibold))
                    .frame(width:14)
                    .contentTransition(.symbolEffect(.replace))
            }
            GeometryReader { track in
                ZStack(alignment:.leading) {
                    Capsule().fill(foreground.opacity(0.21))
                    Capsule()
                        .fill(controller.accent ?? foreground.opacity(0.94))
                        .frame(width:track.size.width * controller.level)
                }
                .frame(height:controller.dragging ? 7 : 5)
                .frame(maxHeight:.infinity)
                .animation(.spring(response:0.25,dampingFraction:0.8),value:controller.dragging)
                // The whole height of the pill is the drag area, not just the thin bar. AppKit's own
                // event loop follows the drag, since the panel is never key.
                .overlay {
                    MouseScrubArea(onChange:{controller.drag(to:$0)},onEnd:{_ in controller.endDrag()},
                                   onScroll:{controller.scroll(by:$0)})
                }
            }
            if showsPercent {
                RollingPercent(value:controller.indicator.level ?? 0,size:9)
                    .frame(width:25,alignment:.trailing)
            }
        }
    }

    /// Part of the notch: always black like the closed notch, with white content.
    private func wingBody(_ wing: (overlap: CGFloat,shoulder: CGFloat,corner: CGFloat)) -> some View {
        let shape = NotchWingShape(overlap:wing.overlap,shoulder:wing.shoulder,corner:wing.corner,
                                   extent:controller.presented ? 1 : 0)
        return ZStack {
            shape.fill(.black)
                .scaleEffect(x:controller.growsRightward ? 1 : -1)
            content
                .foregroundStyle(.white)
                .padding(.leading,controller.growsRightward ? wing.overlap + 6 : wing.corner + wing.shoulder + 4)
                .padding(.trailing,controller.growsRightward ? wing.corner + wing.shoulder + 4 : wing.overlap + 6)
                .opacity(controller.presented ? 1 : 0)
                .offset(x:controller.presented ? 0 : (controller.growsRightward ? -18 : 18))
                .blur(radius:controller.presented ? 0 : 2)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .environment(\.colorScheme,.dark)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(controller.indicator.description)
    }

    private var pillBody: some View {
        content
        .foregroundStyle(foreground)
        .padding(.horizontal,8)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background {
            if theme == "Liquid Glass" {
                Capsule().fill(.ultraThinMaterial)
                    .overlay {Capsule().fill(.black.opacity(min(0.85,max(0,tint))))}
            } else {
                Capsule().fill(theme == "Light" ? Color(white:0.97) : .black)
            }
        }
        .environment(\.colorScheme,theme == "Light" ? .light : .dark)
        // Unfurls out of the notch: grows from the side touching it while fading and sharpening.
        .scaleEffect(x:controller.presented ? 1 : 0.35,y:controller.presented ? 1 : 0.8,
                     anchor:controller.growsRightward ? .leading : .trailing)
        .offset(x:controller.presented ? 0 : (controller.growsRightward ? -6 : 6))
        .opacity(controller.presented ? 1 : 0)
        .blur(radius:controller.presented ? 0 : 3)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(controller.indicator.description)
    }
}

/// Lets the first click on a slider drag it straight away, even though Overhead isn't the active
/// app (the panel never activates it).
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {true}
}

enum LiquidGlass {
    static var isAvailable: Bool {
        if #available(macOS 26,*) {return true}
        return false
    }
}

private extension View {
    /// Apple's Liquid Glass behind the view (macOS 26 and later), when the strength is above 0.
    @ViewBuilder
    func liquidGlass(_ strength: Double,in shape: some Shape) -> some View {
        if #available(macOS 26,*),strength > 0.01 {
            glassEffect(.clear.interactive(),in:shape)
        } else {
            self
        }
    }
}

/// A tall, rounded slider at the screen edge, like the iPhone's Control Center brightness slider.
private struct EdgeLevelBar: View {
    static let width: CGFloat = 36
    static let height: CGFloat = 128
    /// Gap between the screen edge and the slider.
    static let inset: CGFloat = 14
    /// Space above, below and beside the slider, so it isn't clipped when it swells while held.
    static let room: CGFloat = 10
    @ObservedObject var controller: LevelHUDController
    @AppStorage("brightnessPercent") private var brightnessPercent = true
    @AppStorage("volumePercent") private var volumePercent = true
    /// How much the slider is Liquid Glass: 0 is the frosted dark slider, 1 is clear glass that
    /// shows what's behind it, with light catching its edge.
    @AppStorage("edgeGlass") private var glass = 0.7
    private var showsPercent: Bool {controller.indicator.kind == .brightness ? brightnessPercent : volumePercent}
    private var strength: Double {min(1,max(0,glass))}

    var body: some View {
        let shape = RoundedRectangle(cornerRadius:Self.width * 0.46,style:.continuous)
        ZStack(alignment:.bottom) {
            // Frost and shade fade out as the glass gets stronger; a little shade always stays
            // so the icon reads over bright windows.
            shape.fill(.ultraThinMaterial).opacity(LiquidGlass.isAvailable ? 1 - strength : 1)
            shape.fill(.black.opacity(0.32 - 0.18 * strength))
            Rectangle().fill(controller.accent ?? Color(white:0.97))
                .opacity(1 - 0.18 * strength)
                .frame(height:Self.height * controller.level)
            // Light falling on the glass from above.
            LinearGradient(colors:[.white.opacity(0.22 * strength),.clear],startPoint:.top,endPoint:UnitPoint(x:0.5,y:0.45))
                .blendMode(.plusLighter)
                .allowsHitTesting(false)
            VStack(spacing:6) {
                Spacer(minLength:0)
                if showsPercent,let level = controller.indicator.level {
                    RollingPercent(value:level,size:9,weight:.semibold)
                        .foregroundStyle(tint(at:0.24))
                }
                Image(systemName:icon)
                    .font(.system(size:14,weight:.semibold))
                    .foregroundStyle(tint(at:0.1))
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.bottom,10)
        }
        .frame(width:Self.width,height:Self.height)
        .clipShape(shape)
        .liquidGlass(strength,in:shape)
        .overlay {
            // The glass rim: brighter at the top-left and bottom-right edges, where light catches.
            shape.strokeBorder(LinearGradient(colors:[.white.opacity(0.12 + 0.5 * strength),.white.opacity(0.06),
                                                      .white.opacity(0.12 + 0.22 * strength)],
                                              startPoint:.topLeading,endPoint:.bottomTrailing),
                               lineWidth:0.5 + 0.6 * strength)
                .allowsHitTesting(false)
        }
        .overlay {
            MouseScrubArea(vertical:true,onChange:{controller.drag(to:$0)},onEnd:{_ in controller.endDrag()},
                           onScroll:{controller.scroll(by:$0)},onSwipeLeft:{controller.dismissNow()})
        }
        // Swells slightly while held, like a pressed iPhone slider.
        .scaleEffect(controller.dragging ? 1.06 : 1)
        .animation(.spring(response:0.3,dampingFraction:0.7),value:controller.dragging)
        .environment(\.colorScheme,.dark)
        // Slides in from the screen edge with a slight settle.
        .scaleEffect(controller.presented ? 1 : 0.92,anchor:.leading)
        .offset(x:controller.presented ? 0 : -(Self.inset + Self.width + 4))
        .opacity(controller.presented ? 1 : 0.4)
        .padding(.trailing,Self.room)
        .frame(width:Self.inset + Self.width + Self.room,height:Self.height + Self.room * 2,alignment:.trailing)
        .clipped()
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(controller.indicator.description)
    }

    /// The icon dims to show a dim screen, like the iPhone slider's sun.
    private var icon: String {
        guard controller.indicator.kind == .brightness else {return controller.indicator.icon}
        return controller.level < 0.35 ? "sun.min.fill" : "sun.max.fill"
    }

    /// Dark over the white fill, white over the empty track.
    private func tint(at height: Double) -> Color {
        controller.level > height ? .black.opacity(0.78) : .white
    }
}


#if OVERHEAD_TESTS
extension LevelHUDController {
    /// For tests: the volume bar and brightness slider at several levels, with and without the
    /// percentage, on a gray backdrop.
    static func previewSheet() -> NSImage? {
        func controller(_ placement: Placement,_ level: Int,brightness: Bool) -> LevelHUDController {
            let c = LevelHUDController(placement:placement)
            c.indicator = brightness ? NotchIndicator(label:"Brightness",icon:"sun.max.fill",level:level,kind:.brightness)
                                     : NotchIndicator(label:"Volume",icon:"speaker.wave.2.fill",level:level,kind:.volume)
            c.level = Double(level) / 100
            c.presented = true
            return c
        }
        func row(_ percent: Bool) -> some View {
            HStack(alignment:.center,spacing:18) {
                VStack(spacing:10) {
                    ForEach([7,42,100],id:\.self) { level in
                        SideVolumeBar(controller:controller(.besideNotch,level,brightness:false))
                            .frame(width:126,height:24)
                    }
                }
                ForEach([15,60,100],id:\.self) { level in
                    EdgeLevelBar(controller:controller(.screenEdge,level,brightness:true))
                }
                VStack(spacing:10) {
                    IndicatorView(indicator:NotchIndicator(label:"Volume",icon:"speaker.wave.2.fill",level:64,kind:.volume))
                    IndicatorView(indicator:NotchIndicator(label:"Volume",icon:"speaker.wave.2.fill",level:9,kind:.volume,compact:true))
                }
                .padding(8).background(Capsule().fill(.black))
            }
            .defaultAppStorage({
                let store = UserDefaults(suiteName:"overhead.preview.levels.\(percent)")!
                store.set(percent,forKey:"brightnessPercent")
                store.set(percent,forKey:"volumePercent")
                return store
            }())
        }
        func wingRow(_ percent: Bool) -> some View {
            let shoulder: CGFloat = 5,corner: CGFloat = 11.5,overlap: CGFloat = 12.5
            func wing(_ level: Int,brightness: Bool,rightward: Bool,extent: Bool = true) -> some View {
                let c = controller(.besideNotch,level,brightness:brightness)
                c.wing = (overlap,shoulder,corner)
                c.growsRightward = rightward
                c.presented = extent
                return SideVolumeBar(controller:c).frame(width:NotchHUDAnchor.wingWidth + overlap,height:32)
            }
            let notch = AttachedPlayerShape(attached:true,shoulder:shoulder,shoulderHeight:shoulder,bottomRadius:corner)
                .fill(.black).frame(width:200,height:32)
            return VStack(alignment:.leading,spacing:12) {
                HStack(spacing:-(shoulder + overlap)) {notch;wing(55,brightness:false,rightward:true)}
                HStack(spacing:-(shoulder + overlap)) {wing(80,brightness:true,rightward:false);notch}
            }
            .defaultAppStorage({
                let store = UserDefaults(suiteName:"overhead.preview.wings.\(percent)")!
                store.set(percent,forKey:"brightnessPercent")
                store.set(percent,forKey:"volumePercent")
                return store
            }())
        }
        let sheet = VStack(alignment:.leading,spacing:20) {
            HStack(alignment:.top,spacing:30) {wingRow(true);wingRow(false)}
            Text("Show Percentage on").font(.caption).foregroundStyle(.white)
            row(true)
            Text("Show Percentage off").font(.caption).foregroundStyle(.white)
            row(false)
        }
        .padding(24)
        .background(LinearGradient(colors:[Color(white:0.45),Color(white:0.2)],startPoint:.top,endPoint:.bottom))
        let host = NSHostingView(rootView:sheet)
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds) else {return nil}
        host.cacheDisplay(in:host.bounds,to:rep)
        let image = NSImage(size:host.bounds.size)
        image.addRepresentation(rep)
        return image
    }
}
#endif
