import AppKit
import SwiftUI
import CoreImage
import Darwin

struct NotchGeometry: Equatable {
    let screen: NSRect
    let center: CGFloat
    let cameraWidth: CGFloat
    let cameraHeight: CGFloat
    let top: CGFloat

    init(screen: NSRect, visibleTop: CGFloat, inset: CGFloat, left: NSRect?, right: NSRect?) {
        self.screen = screen
        if inset > 0, let left, let right, right.minX > left.maxX {
            cameraWidth = right.minX - left.maxX
            cameraHeight = inset
            center = (right.minX + left.maxX) / 2
            top = screen.maxY
        } else {
            cameraWidth = 0
            cameraHeight = 0
            center = screen.midX
            top = min(visibleTop, screen.maxY)
        }
    }

    init(_ display: NSScreen) {
        self.init(screen:display.frame,visibleTop:display.visibleFrame.maxY,inset:display.safeAreaInsets.top,
                  left:display.auxiliaryTopLeftArea,right:display.auxiliaryTopRightArea)
    }

    var hasCamera: Bool { cameraWidth > 0 && cameraHeight > 0 }

    var cameraFrame: NSRect {
        NSRect(x:center-cameraWidth/2,y:top-cameraHeight,width:cameraWidth,height:cameraHeight)
    }

    var wing: CGFloat { min(24,max(16,(cameraHeight * 0.64).rounded())) }
    // Scale the closed outline to the camera housing, including its curved shoulders.
    var compactShoulder: CGFloat { (cameraHeight * 0.16).rounded() }
    var compactCorner: CGFloat { cameraHeight * 0.36 }
    /// Pop-ups grow out of the notch's sides, so the closed notch keeps the camera's height.
    func compactSurfaceHeight(showingStatus: Bool) -> CGFloat {
        hasCamera ? cameraHeight : 28
    }

    /// Width of each side of the closed notch while a pop-up shows: room for the icon (and name)
    /// on the left or the text or level on the right, whichever is wider, so the notch stays centred.
    static let defaultStatusWing: CGFloat = 60
    static func statusWing(for indicator: NotchIndicator?) -> CGFloat? {
        guard let indicator else {return nil}
        let sides = NotchStatusSides(indicator)
        let font = NSFont.systemFont(ofSize:10,weight:.medium)
        func width(_ text: String?) -> CGFloat {
            text.map {ceil(($0 as NSString).size(withAttributes:[.font:font]).width)} ?? 0
        }
        let leading = NotchStatusSides.iconWidth + (sides.leading == nil ? 0 : 6 + width(sides.leading))
        let trailing = sides.levelWidth ?? width(sides.trailing)
        return min(176,max(44,max(leading,trailing) + NotchStatusSides.outerInset + NotchStatusSides.innerInset))
    }
    var minimumPlayerWidth: CGFloat { min(screen.width,max(340,cameraWidth + 150)) }
    var playerArtworkSide: CGFloat {
        guard hasCamera else {return 48}
        // Sized as before the notch got wider, so the track row (and the notch) stays short.
        let clearWidth = (min(screen.width,max(300,cameraWidth + 100))-cameraWidth)/2 - 24
        return min(48,max(28,clearWidth))
    }

    /// Settings → General → Notch Size: the open notch and its contents scale together.
    static var openScale: CGFloat {
        CGFloat(min(1.3,max(0.85,UserDefaults.standard.object(forKey:"notchScale") as? Double ?? 1)))
    }

    /// The open player's height below the camera, without and with the lyrics or status row.
    static let detailHeight: CGFloat = 117, detailHeightWithRow: CGFloat = 137
    /// The weather page with the hourly and weekly forecast.
    static let weatherDetailHeight: CGFloat = 250
    /// The Upcoming page: a few events, scrolling for more.
    static let calendarDetailHeight: CGFloat = 168

    /// The camera mirror beside the open player: its size, and the width it adds to the notch.
    static let mirrorSize = CGSize(width:184,height:138)
    static let mirrorExtraWidth: CGFloat = mirrorSize.width + 14
    /// Room below the camera for the mirror (and the player moved down beside it).
    static let mirrorDetailHeight: CGFloat = mirrorSize.height + 20
    /// The notch's own resize spring (see resizeOpenNotch), shared by the Mirror's layout change.
    /// The closed notch springing between sizes as indicators and the song's wings come and go.
    static let compactSpring = Animation.spring(response:0.42,dampingFraction:0.84)
    static let mirrorSpring = Animation.spring(duration:0.38,bounce:0.12)

    func frame(expanded: Bool, showingMedia: Bool, detailHeight: CGFloat = NotchGeometry.detailHeight, showingStatus: Bool = false,
               statusWing: CGFloat = NotchGeometry.defaultStatusWing, extraWidth: CGFloat = 0) -> NSRect {
        let desiredWidth: CGFloat
        let desiredHeight: CGFloat
        if expanded {
            let scale = Self.openScale
            desiredWidth = ((minimumPlayerWidth + extraWidth) * scale).rounded()
            desiredHeight = (detailHeight * scale).rounded() + cameraHeight
        } else if hasCamera {
            desiredWidth = cameraWidth + 2 * (compactShoulder + (showingStatus ? statusWing : showingMedia ? wing : 0))
            // The extra six points below the compact surface carry the click target.
            desiredHeight = compactSurfaceHeight(showingStatus:showingStatus) + 6
        } else {
            desiredWidth = showingMedia || showingStatus ? 228 : 138
            desiredHeight = compactSurfaceHeight(showingStatus:showingStatus)
        }
        let width = min(screen.width,desiredWidth)
        let height = min(screen.height,desiredHeight)
        let x = min(max(screen.minX,center-width/2),screen.maxX-width)
        return NSRect(x:x,y:top-height,width:width,height:height)
    }

    func hoverTarget(compact: NSRect,showingStatus: Bool = false) -> NotchHoverArea {
        let height = min(compact.height,compactSurfaceHeight(showingStatus:showingStatus))
        let visible = NSRect(x:compact.minX,y:compact.maxY-height,width:compact.width,height:height)
        let shape = CompactNotchShape(geometry:self,showingStatus:showingStatus)
        return NotchHoverArea(bounds:visible,path:shape.path(in:NSRect(origin:.zero,size:visible.size)))
    }
}

struct CompactNotchShape: Shape {
    let geometry: NotchGeometry
    let showingStatus: Bool

    func path(in rect: CGRect) -> Path {
        guard geometry.hasCamera else {return RoundedRectangle(cornerRadius:9).path(in:rect)}
        // Pop-ups widen the same outline the artwork and waveform use.
        return AttachedPlayerShape(attached:true,shoulder:geometry.compactShoulder,
                                   shoulderHeight:geometry.compactShoulder,bottomRadius:geometry.compactCorner)
            .path(in:rect)
    }
}

struct NotchHoverArea {
    let bounds: NSRect
    let path: Path

    func contains(_ point: NSPoint) -> Bool {
        guard !bounds.isEmpty, (bounds.minX...bounds.maxX).contains(point.x),
              (bounds.minY...bounds.maxY).contains(point.y) else {return false}
        // Screen coordinates are bottom-up. The drawn shape starts at the screen's top edge.
        let y = min(max(bounds.maxY-point.y,0.001),bounds.height-0.001)
        return path.contains(NSPoint(x:point.x-bounds.minX,y:y))
    }
}

final class NotchHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct NotchHover {
    enum Action: Equatable { case open, close }

    private var enteredAt: TimeInterval?
    private var exitedAt: TimeInterval?
    private var suppressed = false
    var nextCheck: TimeInterval? {
        if let enteredAt {return enteredAt + 0.045}
        if let exitedAt {return exitedAt + 0.15}
        return nil
    }

    mutating func reset(suppressOpening: Bool = false) {
        enteredAt = nil
        exitedAt = nil
        suppressed = suppressOpening
    }

    mutating func update(near: Bool, inside: Bool, open: Bool, enabled: Bool, time: TimeInterval) -> Action? {
        if !near { suppressed = false }

        if open {
            enteredAt = nil
            guard !inside else { exitedAt = nil; return nil }
            if exitedAt == nil { exitedAt = time }
            return time >= (exitedAt ?? time) + 0.15 ? .close : nil
        }

        exitedAt = nil
        guard enabled, near, !suppressed else { enteredAt = nil; return nil }
        if enteredAt == nil { enteredAt = time }
        return time >= (enteredAt ?? time) + 0.045 ? .open : nil
    }
}

struct NotchMeter: View {
    let playing: Bool
    var tint: Color = .white.opacity(0.62)
    var live: OverheadAudioMeter?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Drawn in a Canvas: changing bar frames instead made SwiftUI lay out the whole notch on
        // every frame. Now each frame only redraws these four bars.
        TimelineView(.animation(minimumInterval:1.0/15,paused:!playing || reduceMotion)) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate * 5
            let level = live.map {Double($0.peak)}
            let moving = playing && !reduceMotion
            Canvas { context,size in
                // Paused: a flat row of four dots, where the four bars stand while playing.
                guard playing else {
                    let dot: CGFloat = 2
                    for index in 0..<4 {
                        let rect = CGRect(x:CGFloat(index) * 4 + 2,y:(size.height - dot) / 2,width:dot,height:dot)
                        context.fill(Circle().path(in:rect),with:.color(tint))
                    }
                    return
                }
                for bar in 0..<4 {
                    let wave = (1 + sin(phase + Double(bar) * 1.3)) / 2
                    let height = moving ? level.map { 3 + min(1,sqrt(max(0,$0))) * (6 + wave * 7) } ?? (4 + wave * 10)
                                        : 4 + Double(bar % 2) * 3   // Reduce Motion while playing
                    let rect = CGRect(x:CGFloat(bar) * 4 + 2,y:(size.height - height) / 2,width:2,height:height)
                    context.fill(Capsule().path(in:rect),with:.color(tint))
                }
            }
        }
        .frame(width:18,height:16).accessibilityHidden(true)
    }
}

struct NotchCompact: View {
    @ObservedObject var desk: Desk
    let geometry: NotchGeometry
    var onOpen: (() -> Void)?
    /// Overrides whether the song's wings show (the main notch, which animates the change).
    var mediaShown: Bool?
    @AppStorage("sensorySongColor") private var sensorySongColor = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func overlayAccent(_ indicator: NotchIndicator) -> Color? {
        sensorySongColor && indicator.kind.isSensory ? desk.songColor : nil
    }

    private var hasMedia: Bool { mediaShown ?? desk.compactMediaVisible }
    private var status: String { desk.hud?.description ?? (hasMedia ? desk.track.title : "Overhead") }

    var body: some View {
        Button {(onOpen ?? desk.onExpand)?()} label:{
            GeometryReader { frame in
                let showingStatus = desk.hud != nil
                let outline = CompactNotchShape(geometry:geometry,showingStatus:showingStatus)
                if geometry.hasCamera {
                    // Sized from the notch geometry rather than the window, so the window can hold
                    // the larger size while the surface springs between the two.
                    let statusWing = NotchGeometry.statusWing(for:desk.hud) ?? NotchGeometry.defaultStatusWing
                    let surfaceWidth = min(frame.size.width,
                        geometry.frame(expanded:false,showingMedia:hasMedia,showingStatus:showingStatus,statusWing:statusWing).width)
                    cameraBand
                        .frame(width:surfaceWidth,height:geometry.compactSurfaceHeight(showingStatus:showingStatus),alignment:.top)
                        .background(.black)
                        .clipShape(outline)
                        // The surface springs whenever its width changes: an indicator, or the song's
                        // artwork and waveform, arriving or leaving.
                        .animation(reduceMotion ? nil : NotchGeometry.compactSpring,value:surfaceWidth)
                        .frame(width:frame.size.width,height:frame.size.height,alignment:.top)
                } else {
                    fallback.frame(width:frame.size.width,height:frame.size.height)
                        .background(.black,in:outline)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .foregroundStyle(.white)
        .accessibilityLabel(hasMedia || desk.hud != nil ? "Open Overhead, \(status)" : "Open Overhead")
        .help(status)
        .contextMenu {NotchMenuItems(desk:desk)}
    }

    private var cameraBand: some View {
        VStack(spacing:0) {
            HStack(spacing:0) {
                if hasMedia && desk.hud == nil {
                    Cover(image:desk.artwork,cornerRadius:4,placeholderFont:.system(size:8,weight:.semibold))
                        .frame(width:geometry.wing-5,height:geometry.wing-5)
                        .clipped()
                        .frame(width:geometry.wing)
                        .transition(.opacity.combined(with:.scale(scale:0.6)))
                }
                if let indicator = desk.hud {
                    // The pop-up slides out from behind the camera to either side.
                    let wing = NotchGeometry.statusWing(for:indicator) ?? NotchGeometry.defaultStatusWing
                    IndicatorView(indicator:indicator,accent:overlayAccent(indicator),part:.leading)
                        .padding(.leading,geometry.compactShoulder + NotchStatusSides.outerInset).padding(.trailing,NotchStatusSides.innerInset)
                        .frame(width:wing + geometry.compactShoulder,alignment:.leading)
                        .transition(.offset(x:wing * 0.7).combined(with:.opacity))
                }
                Color.clear.frame(width:geometry.cameraWidth)
                if hasMedia && desk.hud == nil {
                    NotchMeter(playing:desk.track.playing,live:desk.waveformActive ? desk.audioMeter : nil)
                        .scaleEffect(0.80).frame(width:geometry.wing)
                        .transition(.opacity.combined(with:.scale(scale:0.6)))
                }
                if let indicator = desk.hud {
                    let wing = NotchGeometry.statusWing(for:indicator) ?? NotchGeometry.defaultStatusWing
                    IndicatorView(indicator:indicator,accent:overlayAccent(indicator),onScrub:desk.scrubNotchLevel,part:.trailing)
                        .padding(.trailing,geometry.compactShoulder + NotchStatusSides.outerInset).padding(.leading,NotchStatusSides.innerInset)
                        .frame(width:wing + geometry.compactShoulder,alignment:.trailing)
                        .transition(.offset(x:-wing * 0.7).combined(with:.opacity))
                }
            }.frame(height:geometry.cameraHeight)
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
    }

    private var fallback: some View {
        HStack(spacing:7) {
            Image(systemName:"rectangle.topthird.inset.filled").foregroundStyle(mint)
            if let indicator = desk.hud {IndicatorView(indicator:indicator,accent:overlayAccent(indicator),onScrub:desk.scrubNotchLevel)}
            else {
                Text(status).lineLimit(1).font(.system(size:11,weight:.medium))
                if hasMedia {NotchMeter(playing:desk.track.playing,live:desk.waveformActive ? desk.audioMeter : nil)}
            }
        }.padding(.horizontal,9)
    }
}


func acquireOverheadInstance() -> Bool {
    let folder = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("Overhead",isDirectory:true)
    do { try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true) }
    catch { return true }
    let descriptor = open(folder.appendingPathComponent("instance.lock").path,O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_RDWR,0o600)
    guard descriptor >= 0 else {return true}
    if flock(descriptor,LOCK_EX | LOCK_NB) == 0 {
        // Keep the descriptor open until the main process exits.
        return true
    }
    let alreadyRunning = errno == EWOULDBLOCK
    close(descriptor)
    if alreadyRunning {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("local.finch.desktop.reopen"),object:nil,userInfo:nil,deliverImmediately:true
        )
    }
    return !alreadyRunning
}

/// Damped spring that drives the notch between closed (0) and open (1), in the style of
/// Dynamic Island: a quick start, a small overshoot when opening, and a settle that keeps its
/// velocity when the pointer reverses direction mid-flight.
struct NotchSpring {
    var value: CGFloat
    var velocity: CGFloat = 0
    private(set) var target: CGFloat
    private var response: CGFloat
    private var damping: CGFloat

    // Opening is slightly underdamped (about 3% overshoot). Closing is nearly critically damped
    // so the panel never dips below the camera housing.
    static func tuning(opening: Bool) -> (response: CGFloat, damping: CGFloat) {
        opening ? (0.38, 0.74) : (0.30, 0.90)
    }

    /// Largest overshoot past the target, as a fraction of the travel. Used to size the canvas.
    static let maximumOvershoot: CGFloat = 0.05

    init(value: CGFloat, target: CGFloat) {
        self.value = value
        self.target = target
        (response,damping) = Self.tuning(opening:target > value)
    }

    mutating func retarget(_ next: CGFloat) {
        guard next != target else {return}
        target = next
        (response,damping) = Self.tuning(opening:next > value)
    }

    mutating func advance(by elapsed: CGFloat) {
        let stiffness = pow(2 * .pi / response,2)
        let friction = 4 * .pi * damping / response
        // Fixed substeps keep the integration stable on 60 Hz and 120 Hz displays alike.
        let steps = max(1,Int((elapsed / (1.0/480)).rounded(.up)))
        let dt = elapsed / CGFloat(steps)
        for _ in 0..<steps {
            let force = -stiffness * (value - target) - friction * velocity
            velocity += force * dt
            value += velocity * dt
        }
    }

    var isSettled: Bool { abs(value - target) < 0.004 && abs(velocity) < 0.05 }

    /// Interpolates the visible notch between its resting frames. Values past 0...1 extrapolate.
    static func frame(compact: NSRect, expanded: NSRect, progress: CGFloat) -> NSRect {
        let p = max(0,progress)
        let width = compact.width + (expanded.width - compact.width) * p
        let height = compact.height + (expanded.height - compact.height) * p
        let center = compact.midX + (expanded.midX - compact.midX) * p
        let top = compact.maxY + (expanded.maxY - compact.maxY) * p
        return NSRect(x:center-width/2,y:top-height,width:width,height:height)
    }
}

/// The open notch's artwork background: the cover blurred once, like a 30-point blur over the
/// open notch's width, then drawn as a plain picture.
enum NotchArtworkBlur {
    private static var cache = CoverMemo<NSImage>()
    private static let context = CIContext(options:[.cacheIntermediates:false])

    static func blurred(_ artwork: NSImage?) -> NSImage? {
        guard let artwork else {return nil}
        if let image = cache.value(for:artwork) {return image}
        guard let cgImage = artwork.cgImage(forProposedRect:nil,context:nil,hints:nil) else {return nil}
        let input = CIImage(cgImage:cgImage)
        // A small copy is plenty once blurred.
        let side: CGFloat = 160
        let scale = side / max(1,max(input.extent.width,input.extent.height))
        let small = input.transformed(by:CGAffineTransform(scaleX:scale,y:scale))
        // 30 points over the open notch (about 340 points wide, the cover filling it).
        let radius = 21 * small.extent.width / 340
        guard let blur = CIFilter(name:"CIGaussianBlur",parameters:[kCIInputImageKey:small.clampedToExtent(),
                                                                    kCIInputRadiusKey:radius])?.outputImage,
              let result = context.createCGImage(blur.cropped(to:small.extent),from:small.extent) else {return nil}
        let image = NSImage(cgImage:result,size:small.extent.size)
        cache.store(image,for:artwork)
        return image
    }
}

final class NotchTransition: ObservableObject {
    @Published var progress: CGFloat = 0
    @Published var compact = NSSize.zero
    @Published var expanded = NSSize.zero
    /// Whether the closed notch shows the song's artwork and waveform. Set by the notch layout
    /// (after the window has taken its new size) rather than read straight from the player, so
    /// the change can spring. nil (tests without the layout running): follow the player.
    @Published var compactMedia: Bool?
}

struct MorphingNotch: View {
    @ObservedObject var desk: Desk
    @ObservedObject var transition: NotchTransition
    let geometry: NotchGeometry
    let activate: () -> Void
    @AppStorage("theme") private var theme = "Dark"
    @AppStorage("glassTint") private var tint = 0.37
    @AppStorage("notchArtworkBackground") private var artworkBackground = false

    var body: some View {
        let scale = NotchGeometry.openScale
        GeometryReader { proxy in
            // The spring may run slightly past 0...1. Size follows it so the overshoot is visible;
            // everything else uses the clamped value.
            let raw = max(0,transition.progress)
            let progress = min(1,raw)
            let hasStatus = desk.hud != nil
            let padding = max(0,transition.compact.height - geometry.compactSurfaceHeight(showingStatus:hasStatus))
            // The window may be a larger, fixed canvas while the notch moves, so the surface is
            // sized from the transition instead of from the window.
            let width = min(proxy.size.width,transition.compact.width + (transition.expanded.width-transition.compact.width)*raw)
            let height = min(proxy.size.height,transition.compact.height + (transition.expanded.height-transition.compact.height)*raw)
            let surface = max(0,height - padding * (1-progress))
            let radius = geometry.hasCamera ? geometry.compactCorner : 9
            let shoulder = geometry.compactShoulder
            let shape = AttachedPlayerShape(attached:geometry.hasCamera,
                shoulder:shoulder + (12-shoulder)*progress,
                shoulderHeight:geometry.compactShoulder+(20-geometry.compactShoulder)*progress,
                bottomRadius:radius+(29-radius)*progress)
            // Eased at both ends, so the player fades in and out softly rather than linearly.
            let linear = min(1,max(0,(progress-0.12)/0.58))
            let reveal = linear * linear * (3 - 2 * linear)
            ZStack(alignment:.top) {
                if progress < 1 {
                    NotchCompact(desk:desk,geometry:geometry,mediaShown:transition.compactMedia)
                        .frame(width:transition.compact.width,height:transition.compact.height)
                        .scaleEffect(1+0.12*progress,anchor:.top)
                        .blur(radius:5*progress)
                        .opacity({let t = min(1,progress*3.1);return 1 - t * t * (3 - 2 * t)}())
                        .allowsHitTesting(progress <= 0.05)
                        .accessibilityHidden(progress > 0.05)
                }
                if progress > 0 {
                    // Laid out at the standard size, then scaled to Notch Size; the camera band stays
                    // its real height.
                    ReferencePlayer(desk:desk,cameraHeight:geometry.cameraHeight / scale,cameraArtworkSide:geometry.playerArtworkSide,
                                    drawsShell:false,onNotchTap:activate,cameraWidth:geometry.cameraWidth / scale)
                        .frame(width:transition.expanded.width / scale,height:transition.expanded.height / scale)
                        .scaleEffect(scale * (0.9+0.1*reveal),anchor:.top)
                        .blur(radius:7*(1-reveal))
                        .opacity(reveal)
                        .allowsHitTesting(progress > 0.75)
                        .accessibilityHidden(progress <= 0.75)
                }
            }
            .frame(width:width,height:surface,alignment:.top)
            .background {
                Color.black
                if theme == "Light" {
                    Color(white:0.97).opacity(progress)
                } else if theme == "Liquid Glass" {
                    Rectangle().fill(.ultraThinMaterial)
                        .overlay(Color.black.opacity(tint))
                        .opacity(progress)
                }
                // Behind the weather: the sky for the current conditions, black under the camera.
                if desk.notchPage == .weather,let sky = desk.forecast?.sky {
                    let band = min(0.4,geometry.cameraHeight / max(1,surface))
                    LinearGradient(stops:[.init(color:.black,location:0),.init(color:.black,location:band),
                                          .init(color:sky[0].opacity(0.9),location:min(1,band + 0.22)),
                                          .init(color:sky[1].opacity(0.85),location:1)],
                                   startPoint:.top,endPoint:.bottom)
                        .opacity(progress)
                        .transition(.opacity)
                }
                // A deep blur of the album art in vivid color, darkened just enough under the camera
                // and the controls to stay readable. Only behind the player, not the weather page.
                if artworkBackground,theme != "Light",NotchArtworkBlur.blurred(desk.artwork) != nil {
                    // Blurred once per cover (a live 30-point blur was redone on every frame).
                    Crossfade(desk.artwork) { artwork in
                        if let art = NotchArtworkBlur.blurred(artwork) {
                            Image(nsImage:art).resizable().interpolation(.high).scaledToFill()
                        }
                    }
                        .frame(width:width,height:surface)
                        .saturation(2.3)
                        .contrast(1.14)
                        .brightness(0.03)
                        .overlay(LinearGradient(stops:[.init(color:.black.opacity(0.4),location:0),
                                                       .init(color:.black.opacity(0.08),location:0.45),
                                                       .init(color:.black.opacity(0.18),location:1)],
                                                startPoint:.top,endPoint:.bottom))
                        .clipped()
                        .opacity(desk.notchPage == .player ? progress : 0)
                        .animation(.easeInOut(duration:0.25),value:desk.notchPage)
                }
            }
            .clipShape(shape)
            .frame(width:proxy.size.width,height:proxy.size.height,alignment:.top)
            .overlay(alignment:.topLeading) {
                // The Mirror button, placed from the camera itself (the window stays centered on it),
                // so it never rides the notch's resize animation.
                if geometry.hasCamera,Desk.mirrorButton,reveal > 0 {
                    NotchMirrorButton(desk:desk,foreground:theme == "Light" && desk.notchPage != .weather ? .black : .white)
                        .scaleEffect(scale)
                        .position(x:proxy.size.width / 2 + geometry.cameraWidth / 2 + (6 + 11) * scale,y:geometry.cameraHeight / 2)
                        .opacity(reveal)
                        .allowsHitTesting(progress > 0.75)
                        .transaction {$0.animation = nil}
                }
            }
        }
    }
}


/// The notch's right-click menu, shared by the closed and open notch.
struct NotchMenuItems: View {
    @ObservedObject var desk: Desk
    var pinToggle: (() -> Void)?

    var body: some View {
        if let pinToggle {Button(desk.notchPinned ? "Close Notch" : "Keep Notch Open",action:pinToggle)}
        if pinToggle != nil,desk.notchPages.count > 1 {
            ForEach(desk.notchPages.filter {$0 != desk.notchPage}) { page in
                Button(page.title) {desk.showNotchPage(page)}
            }
        }
        Menu("Audio Output") {
            let current = OutputState().id
            ForEach(outputs()) { output in
                Button {
                    if !route(output.id) {desk.message = "Could not switch the audio output."}
                } label: {
                    if output.id == current {Label(output.name,systemImage:"checkmark")} else {Text(output.name)}
                }
            }
        }
        Button(desk.silenceEnabled ? "Turn Off Silence Mode" : "Turn On Silence Mode") {
            desk.setSilence(!desk.silenceEnabled)
        }
        Divider()
        Button("Listening Display") {desk.onStage?()}
        Button("Settings…") {desk.onSettings?()}
    }
}
