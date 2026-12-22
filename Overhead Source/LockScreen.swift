import AppKit
import Combine
import SwiftUI

/// Places windows above the macOS lock screen.
///
/// Apple has no public API for this. macOS draws the lock screen over the still-running session,
/// so a regular window, at any level, stays underneath it. The private SkyLight window server lets a
/// process create a space with an absolute level; level 400 is the lock screen's notification
/// layer, which draws above the lock screen and receives clicks. The technique follows the
/// MIT-licensed SkyLightWindow project. If any call is missing in a future macOS, `isAvailable`
/// is false and Overhead simply doesn't show the lock screen player.
enum LockScreenLayer {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32,Int32,Int32) -> Int32
    private typealias SetLevel = @convention(c) (Int32,Int32,Int32) -> Int32
    /// Returns nothing useful: the value left in the return register varies from run to run, so
    /// checking it made the layer randomly "unavailable" for a whole session.
    private typealias ShowSpaces = @convention(c) (Int32,CFArray) -> Void
    private typealias AddWindows = @convention(c) (Int32,Int32,CFArray,Int32) -> Int32

    static let notificationCenterAtScreenLock: Int32 = 400

    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight",RTLD_NOW)
    private static func symbol<T>(_ name: String,_ type: T.Type) -> T? {
        guard let library,let pointer = dlsym(library,name) else {return nil}
        return unsafeBitCast(pointer,to:type)
    }

    private static let space: (connection: Int32,id: Int32)? = {
        guard let main = symbol("SLSMainConnectionID",MainConnection.self),
              let create = symbol("SLSSpaceCreate",SpaceCreate.self),
              let setLevel = symbol("SLSSpaceSetAbsoluteLevel",SetLevel.self),
              let show = symbol("SLSShowSpaces",ShowSpaces.self),
              symbol("SLSSpaceAddWindowsAndRemoveFromSpaces",AddWindows.self) != nil else {return nil}
        let connection = main()
        let id = create(connection,1,0)
        guard id != 0,setLevel(connection,id,notificationCenterAtScreenLock) == 0 else {return nil}
        show(connection,[id] as CFArray)
        return (connection,id)
    }()

    static var isAvailable: Bool { space != nil }

    /// Moves the window into the lock screen layer. Returns false if the layer isn't available.
    ///
    /// The call's result isn't checked: macOS 27.3 returns 3 although the move works (a window
    /// moved this way draws above screen-saver-level windows, as before), and SkyLightWindow never
    /// checked it either. Treating it as failure hid the lock screen player on 27.3.
    @discardableResult
    static func adopt(_ window: NSWindow) -> Bool {
        guard let space,let add = symbol("SLSSpaceAddWindowsAndRemoveFromSpaces",AddWindows.self) else {return false}
        _ = add(space.connection,space.id,[window.windowNumber] as CFArray,7)
        return true
    }
}

private final class LockScreenPanel: NSPanel {
    // Never key or main: keyboard input always stays with the macOS password field.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class LockScreenHostingView: NSHostingView<AnyView> {
    required init(rootView: AnyView) {
        super.init(rootView:rootView)
        // The panel's size is fixed by Overhead. Without this, SwiftUI measures the content at
        // zero and unlimited sizes to report window constraints, and measuring real song titles
        // that way crashed inside SwiftUI's text layout the moment the Mac locked.
        sizingOptions = []
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Preferences and layout

enum LockScreenPrefs {
    static let player = "lockScreenPlayer"
    static let widgets = "lockScreenWidgets"
    static let layout = "lockScreenLayout"      // "Card" or "Album"
    /// "Wallpaper", "Artwork" (song colors), "Album Cover" (the cover over the whole screen) or
    /// "Live Album Cover" (Apple Music's animated cover where there is one).
    static let backdrop = "lockScreenBackdrop"
    /// The lyrics view on the expanded player stays on (across locks too) until the lyrics button
    /// turns it off.
    static let lyricsPinned = "lockScreenLyrics"
    /// How blurred the expanded view's album art background is, 0 (light) to 1 (fully frosted).
    static let frost = "lockScreenFrost"
    static let defaultFrost = 0.6
    /// Moves the widget row down (positive) or up, in points, to clear differently sized clocks.
    static let widgetsOffset = "lockScreenWidgetsOffset"
    static let keys = [player,widgets,layout,backdrop,frost,widgetsOffset,"lockScreenLiveCovers","lockScreenClockStyle"]

    private static var defaults: UserDefaults { .standard }
    static var showsPlayer: Bool { defaults.object(forKey:player) as? Bool ?? true }
    static var showsWidgets: Bool { defaults.object(forKey:widgets) as? Bool ?? true }
    static var startsEnlarged: Bool { defaults.string(forKey:layout) == "Album" }
    static var artworkBackdrop: Bool { defaults.string(forKey:backdrop) == "Artwork" }
    /// Album Cover plays Apple Music's animated cover when the album has one, unless Live Album
    /// Covers is off. ("Live Album Cover" was a separate choice before 0.40; it reads as Album Cover.)
    static let liveCovers = "lockScreenLiveCovers"
    static var fullCoverBackdrop: Bool { ["Album Cover","Live Album Cover"].contains(defaults.string(forKey:backdrop) ?? "") }
    static var liveCoverBackdrop: Bool { fullCoverBackdrop && (defaults.object(forKey:liveCovers) as? Bool ?? true) }
    /// Settings → Lock Screen → Clock: how the lock screen clock looks. macOS keeps the system
    /// clock on the regular lock screen; any other style is drawn by Overhead over it (and is the
    /// clock Overhead draws when the player covers the screen).
    static let clockStyle = "lockScreenClockStyle"
    static var clock: LockScreenClockStyle { LockScreenClockStyle(rawValue:defaults.string(forKey:clockStyle) ?? "") ?? .system }
    /// Whether Overhead draws its clock over the macOS one on the regular lock screen.
    static var coversClock: Bool { clock != .system && LockScreenWallpaper.canCoverClock }

    /// Expanded without lyrics, Album Cover fills the screen with the cover (animated when it can).
    /// A tall poster or a slim banner would be mostly cropped away, so it's shown whole instead,
    /// unless Apple Music has the album's own cover.
    @MainActor static func coverFillsScreen(_ desk: Desk) -> Bool {
        guard fullCoverBackdrop else {return false}
        let album = AppleMusicArtwork.shared.current
        return CoverShape.fillsScreen(album?.key == AppleMusicArtwork.key(desk.track) ? album?.cover ?? desk.artwork : desk.artwork)
    }

    /// Turns the old "Live Album Cover" choice into Album Cover with live covers on.
    static func migrate() {
        guard defaults.string(forKey:backdrop) == "Live Album Cover" else {return}
        defaults.set("Album Cover",forKey:backdrop)
        defaults.set(true,forKey:liveCovers)
    }
}

/// Where each lock screen layer goes. The macOS clock stays where it is (its font and weight are
/// set in System Settings → Wallpaper → Clock Appearance); Overhead fills the space around it.
enum LockScreenGeometry {
    /// Band between the clock and the account picture. The Card Position setting moves it up to
    /// 60 points. It is wide so the lyrics layout fits; its transparent parts let clicks through.
    /// The expanded card covers the screen with its own clock higher up, so its band reaches
    /// 44 points higher and 28 lower to give the tall card room.
    static func player(on area: NSRect,enlarged: Bool = false) -> NSRect {
        let offset = UserDefaults.standard.double(forKey:"stageCardPosition")
        let shift = offset.isFinite ? max(-60,min(60,offset)) : 0
        let width = min(area.width - 120,900)
        let bottom = area.minY + area.height * 0.21 + shift - (enlarged ? 28 : 0)
        let top = area.minY + area.height * 0.665 + shift + (enlarged ? 44 : 0)
        return NSRect(x:(area.midX - width/2).rounded(),y:bottom.rounded(),width:width.rounded(),height:(top - bottom).rounded())
    }

    /// The collapsed pill: width, artwork, and how far its bottom sits above the band's bottom
    /// (so it lands about two thirds of the way down, above the account picture).
    static let pillWidth: CGFloat = 450
    static let pillArtwork: CGFloat = 66
    static let pillBottomInset: CGFloat = 76
    static let cardHeight: CGFloat = 132

    /// The expanded player covers the screen: our clock at the top, the controls card near the
    /// bottom with the unlock hint under it, and the artwork filling the space between.
    struct Immersive {
        let artworkTop: CGFloat, cardTop: CGFloat, side: CGFloat
        init(size: CGSize) {
            let cardBottom = size.height * 0.93
            cardTop = cardBottom - LockScreenGeometry.cardHeight
            artworkTop = size.height * 0.285
            side = max(160,min(size.width - 80,cardTop - 18 - artworkTop))
        }
    }

    /// The bottom of the clock (macOS's, and Overhead's drawn in its place), from the screen top.
    static func clockBottom(height: CGFloat) -> CGFloat { height * 0.265 }
    /// The least room between the clock's base and the widget row.
    static let widgetsGap: CGFloat = 14

    /// Under the clock, with some room below its base; Widget Position moves it by up to 80
    /// points, but never up into the clock.
    static func widgets(on area: NSRect) -> NSRect {
        let size = NSSize(width:560,height:96)
        let offset = UserDefaults.standard.double(forKey:LockScreenPrefs.widgetsOffset)
        let shift = offset.isFinite ? max(-80,min(80,offset)) : 0
        // The row's line sits at the top of this frame.
        let top = max(clockBottom(height:area.height) + widgetsGap,area.height * 0.33 - size.height / 2 + 18 + shift)
        return NSRect(x:(area.midX - size.width/2).rounded(),y:(area.maxY - top - size.height).rounded(),width:size.width,height:size.height)
    }
}

// MARK: - Player

/// Lock screen state shared by the player and the widget row.
final class LockScreenState: ObservableObject {
    @Published var enlarged = LockScreenPrefs.startsEnlarged
    /// Shrunk to the pill because a video or podcast started; music takes the screen back.
    var shrunkForMedia = false
    /// Lyrics beside the artwork in the expanded view (the lyrics button on the card). Only that
    /// button turns it off; it's remembered for the next lock.
    @Published var lyrics = UserDefaults.standard.bool(forKey:LockScreenPrefs.lyricsPinned)
    /// Whether the lock screen turned the app-wide lyrics on to show them, so it can turn them back off.
    var turnedOnLyrics = false
    /// Clicking the background (or the big cover) steps back to the pill, but never out of the
    /// lyrics view: that stays until the lyrics button is pressed again.
    func stepBack() {
        if !lyrics {enlarged = false}
    }

    /// Space at the top of the player band that the widget row uses, in points.
    @Published var widgetsInset: CGFloat = 0
    /// Whether the lock screen windows are on screen. They're only hidden after unlocking, so the
    /// backdrop checks this to stop the animated cover instead of streaming it in the background.
    @Published var onScreen = false
    /// How far above the player window's bottom the pill sits: 0 in the band, and the band's
    /// height off the screen bottom while the window covers the screen (as the player expands or
    /// shrinks), so the pill stays in the same place throughout.
    @Published var pillLift: CGFloat = 0
}

/// The lock screen player. Collapsed, it's a slim pill tinted with the song's colors under the
/// clock, over the regular lock screen. Clicked, it takes over the screen: Apple Music's animated
/// cover (or the cover, per Background) fills it, or else the large artwork over a blurred cover,
/// with a small glass card of controls at the bottom. The lyrics button puts synced lyrics beside
/// the artwork. Clicking the background steps back.
struct LockScreenPlayerView: View {
    @ObservedObject var desk: Desk
    @ObservedObject var state: LockScreenState
    @ObservedObject private var appleMusic = AppleMusicArtwork.shared
    @State private var scrubDraft: Double?

    /// The lyrics layout holds while the lyrics button is on, even for a song without lyrics (the
    /// column says so) or while the next song's lyrics load.
    private var lyricsShown: Bool { state.enlarged && state.lyrics }
    /// Apple Music's 2000-pixel copy of this song's cover, once found: the players' own copies are
    /// often 300–600 pixels, which looks soft and grainy at the expanded size.
    private var sharpCover: NSImage? {
        appleMusic.current?.key == AppleMusicArtwork.key(desk.track) ? appleMusic.current?.cover : nil
    }
    private var coverFills: Bool { state.enlarged && !lyricsShown && LockScreenPrefs.coverFillsScreen(desk) }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                if state.enlarged { immersive(size) } else { pillLayout(size) }
            }
            .frame(width:size.width,height:size.height)
            .overlay(alignment:.bottom) {
                if let notice = desk.favoriteNotice {
                    Text(notice)
                        .font(.system(size:12,weight:.semibold)).foregroundStyle(.white)
                        .multilineTextAlignment(.center).lineLimit(2)
                        .padding(.horizontal,14).padding(.vertical,8)
                        .background(Capsule().fill(.black.opacity(0.55)))
                        .frame(maxWidth:420)
                        .offset(y:state.enlarged ? -size.height * 0.2 : -2 - state.pillLift)
                        .transition(.opacity.combined(with:.scale(scale:0.94)))
                }
            }
            .animation(.easeInOut(duration:0.3),value:desk.favoriteNotice)
        }
        .animation(.spring(response:0.45,dampingFraction:0.86),value:lyricsShown)
        .animation(.spring(response:0.45,dampingFraction:0.86),value:coverFills)
        .animation(.spring(response:0.42,dampingFraction:0.84),value:state.enlarged)
        .environment(\.colorScheme,.dark)
        .buttonStyle(.plain)
        .accessibilityElement(children:.contain)
        .accessibilityLabel("Overhead lock screen player")
    }

    // MARK: Collapsed

    /// The slim pill: artwork, song, progress and the three transport buttons in one row.
    private func pillLayout(_ size: CGSize) -> some View {
        HStack(spacing:12) {
            SizedCover(image:desk.artwork,side:LockScreenGeometry.pillArtwork,maxWidth:LockScreenGeometry.pillArtwork * 1.6,
                       cornerRadius:10,placeholderFont:.system(size:22))
                // The pill stays the same height whatever the cover's shape.
                .frame(height:LockScreenGeometry.pillArtwork)
                .shadow(color:.black.opacity(0.25),radius:5,y:2)
            VStack(alignment:.leading,spacing:2) {
                SongLine(desk.track.title) {Text($0).font(.system(size:13,weight:.bold)).lineLimit(1)}
                SongLine(desk.track.artist) {Text($0).font(.system(size:11.5,weight:.medium)).lineLimit(1)}
                    .foregroundStyle(.white.opacity(0.75))
                timelineRow(timeSize:9).padding(.top,5)
            }
            HStack(spacing:4) {
                transportButton("backward.fill",size:14,label:"Previous track") {desk.control("previous track")}
                transportButton(desk.track.playing ? "pause.fill" : "play.fill",size:19,
                                label:desk.track.playing ? "Pause" : "Play") {desk.control("playpause")}
                transportButton("forward.fill",size:14,label:"Next track") {desk.control("next track")}
                    .disabled(!(desk.track.source == "Spotify" || desk.track.usesSystemControls))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal,12).padding(.vertical,11)
        .frame(width:min(LockScreenGeometry.pillWidth,size.width))
        .background(Color.white.opacity(0.001))
        .contentShape(RoundedRectangle(cornerRadius:20,style:.continuous))
        .onTapGesture(perform:expand)
        .lockGlass(cornerRadius:20,tint:desk.songColor)
        .accessibilityAction(named:"Expand player",expand)
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom)
        .padding(.bottom,LockScreenGeometry.pillBottomInset + state.pillLift)
        .transition(.opacity.combined(with:.scale(scale:0.92)))
    }

    // MARK: Expanded

    private func immersive(_ size: CGSize) -> some View {
        let layout = LockScreenGeometry.Immersive(size:size)
        return ZStack(alignment:.topLeading) {
            // Clicking the background steps back: lyrics off, then the pill.
            Color.white.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture(perform:stepBack)
                .accessibilityHidden(true)
            if lyricsShown {
                // A wide cover leaves the lyrics at least the width they'd have beside a square one
                // on a small screen.
                let cover = coverSize(layout,maxWidth:max(layout.side,size.width - 56 - 80 - 420))
                let column = min(500,size.width - cover.width - 56 - 80)
                let left = (size.width - (cover.width + 56 + column)) / 2
                bigArtwork(side:layout.side,maxWidth:cover.width)
                    .frame(height:layout.side)
                    .offset(x:left,y:layout.artworkTop)
                    .transition(.opacity)
                // Centered on the screen's middle, between the clock and the controls card.
                let half = max(layout.side / 2,min(size.height * 0.24,layout.cardTop - 16 - size.height / 2))
                LockScreenLyrics(desk:desk)
                    .frame(width:column,height:half * 2)
                    .offset(x:left + cover.width + 56,y:size.height / 2 - half)
                    .transition(.opacity.combined(with:.offset(x:30)))
            } else if !coverFills {
                bigArtwork(side:layout.side,maxWidth:size.width - 80)
                    .frame(width:size.width,height:layout.side)
                    .offset(y:layout.artworkTop)
                    .transition(.opacity.combined(with:.scale(scale:0.9)))
            }
            let width = coverFills ? fittedCardWidth(minimum:340)
                : lyricsShown ? fittedCardWidth(minimum:400) : layout.side
            controlsCard(width:width)
                .frame(width:width,height:LockScreenGeometry.cardHeight)
                .offset(x:(size.width - width) / 2,y:layout.cardTop)
        }
        .frame(width:size.width,height:size.height,alignment:.topLeading)
        .transition(.opacity)
    }

    private var bigCover: NSImage? { sharpCover ?? desk.artwork }

    private func coverSize(_ layout: LockScreenGeometry.Immersive,maxWidth: CGFloat) -> CGSize {
        CoverShape.size(bigCover,side:layout.side,maxWidth:maxWidth,maxHeight:layout.side)
    }

    private func bigArtwork(side: CGFloat,maxWidth: CGFloat) -> some View {
        Button(action:stepBack) {
            SizedCover(image:bigCover,side:side,maxWidth:maxWidth,cornerRadius:max(12,side * 0.035),placeholderFont:.system(size:side * 0.22))
                .shadow(color:.black.opacity(0.35),radius:24,y:10)
        }
        .accessibilityLabel("Shrink player")
    }

    /// The small glass card: song, progress, and heart · previous · play · next · lyrics.
    private func controlsCard(width: CGFloat) -> some View {
        VStack(spacing:0) {
            SongLine(desk.track.title,alignment:.center) {Text($0).font(.system(size:14,weight:.bold)).lineLimit(1)}
            SongLine(desk.track.artist,alignment:.center) {Text($0).font(.system(size:12,weight:.medium)).lineLimit(1)}
                .foregroundStyle(.white.opacity(0.7)).padding(.top,2)
            timelineRow(timeSize:9.5).padding(.top,12)
            HStack(spacing:16) {
                heartButton
                transportButton("backward.fill",size:15,label:"Previous track") {desk.control("previous track")}
                transportButton(desk.track.playing ? "pause.fill" : "play.fill",size:21,
                                label:desk.track.playing ? "Pause" : "Play") {desk.control("playpause")}
                transportButton("forward.fill",size:15,label:"Next track") {desk.control("next track")}
                    .disabled(!(desk.track.source == "Spotify" || desk.track.usesSystemControls))
                Button(action:toggleLyrics) {
                    Image(systemName:state.lyrics ? "quote.bubble.fill" : "quote.bubble")
                        .font(.system(size:15,weight:.semibold))
                        .foregroundStyle(.white.opacity(state.lyrics ? 1 : 0.8))
                        .frame(width:30,height:30).contentShape(Rectangle())
                }
                .accessibilityLabel(state.lyrics ? "Hide lyrics" : "Show lyrics")
            }
            .padding(.top,8)
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .padding(.horizontal,18).padding(.vertical,12)
        .frame(width:width,height:LockScreenGeometry.cardHeight)
        .lockGlass(cornerRadius:18)
    }

    @ViewBuilder private var heartButton: some View {
        if PlayerShortcut.heart.isAvailable(for:desk.track) {
            let liked = desk.currentFavorite
            Button {desk.toggleFavorite()} label: {
                Image(systemName:liked ? "heart.fill" : "heart")
                    .font(.system(size:14,weight:.semibold))
                    .foregroundStyle(liked ? (desk.songColor ?? .pink) : .white.opacity(0.8))
                    .frame(width:30,height:30).contentShape(Rectangle())
            }
            .disabled(!desk.spotifyHeartReady)
            .accessibilityLabel(liked ? "Remove from favorites" : "Add to favorites")
        } else {
            Color.clear.frame(width:30,height:30)
        }
    }

    /// Card width that fits the song title on one line, within limits.
    private func fittedCardWidth(minimum: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize:14,weight:.bold)
        let title = (desk.track.title as NSString).size(withAttributes:[.font:font]).width
        return min(640,max(minimum,ceil(title) + 56))
    }

    // MARK: Pieces

    /// Elapsed time, the scrubber, and the time left, in one row.
    private func timelineRow(timeSize: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval:0.05,paused:!desk.track.playing)) { _ in
            let position = desk.playbackPosition
            HStack(spacing:8) {
                Text(Self.timestamp(scrubDraft ?? position)).frame(minWidth:26,alignment:.leading)
                PlaybackScrubber(desk:desk,tint:.white,position:position,draft:$scrubDraft,tracksMouseDirectly:true)
                    .frame(height:12)
                Text("-" + Self.timestamp(max(0,desk.track.duration - (scrubDraft ?? position))))
                    .frame(minWidth:30,alignment:.trailing)
            }
            .font(.system(size:timeSize,weight:.medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.75))
        }
    }

    private func transportButton(_ symbol: String,size: CGFloat,label: String,action: @escaping () -> Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:size,weight:.semibold))
                .frame(width:size * 1.9,height:size * 1.6).contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    static func timestamp(_ value: Double) -> String {
        guard value.isFinite,value >= 0,value < Double(Int32.max) else {return "0:00"}
        let total = Int(value)
        return "\(total / 60):\(String(format:"%02d",total % 60))"
    }

    // MARK: Actions

    private func expand() {
        // Only music fills the lock screen; videos and podcasts keep the pill.
        guard desk.track.isMusic else {return}
        withAnimation(.spring(response:0.42,dampingFraction:0.84)) {state.enlarged = true}
    }

    private func stepBack() {
        withAnimation(.spring(response:0.42,dampingFraction:0.84)) {state.stepBack()}
    }

    private func toggleLyrics() {
        withAnimation(.spring(response:0.45,dampingFraction:0.86)) {setLyrics(!state.lyrics)}
    }

    private func setLyrics(_ on: Bool) {
        state.lyrics = on
        UserDefaults.standard.set(on,forKey:LockScreenPrefs.lyricsPinned)
        if on,!desk.lyrics {
            // Lyrics load only while they're on; turn them on for now and back off later.
            state.turnedOnLyrics = true
            desk.lyrics = true
        } else if !on,state.turnedOnLyrics {
            state.turnedOnLyrics = false
            desk.lyrics = false
        }
    }
}

extension View {
    /// Liquid Glass card used on the lock screen (frosted material before macOS 26), optionally
    /// tinted with a color (the song's, for the pill).
    func lockGlass(cornerRadius: CGFloat,tint: Color? = nil) -> some View {
        modifier(LockGlass(cornerRadius:cornerRadius,tint:tint))
    }
}

/// Synced lyrics in a column beside the artwork: the previous line faint, the current line bold
/// and bright, the next ones dimmer, starting at the artwork's top edge.
struct LockScreenLyrics: View {
    @ObservedObject var desk: Desk

    var body: some View {
        TimelineView(.animation(minimumInterval:0.1,paused:!desk.track.playing)) { _ in
            let position = desk.lyricPosition
            // A few lines only: two before the playing one and two after.
            let rows = desk.lyricColumn(at:position,before:2,after:2)
            VStack(alignment:.leading,spacing:18) {
                ForEach(rows,id:\.index) { row in
                    Button {desk.seek(row.at - desk.lyricOffset)} label: {
                        Group {
                            if row.offset == 0 {
                                let span = desk.lyricSpan(at:position)
                                LyricsView(line:row.words,position:position,start:row.at,next:span?.next,syllables:span?.syllables ?? [])
                            }
                            else { Text(row.words) }
                        }
                        .font(.system(size:row.offset == 0 ? 31 : 24,weight:.bold))
                        .foregroundStyle(.white.opacity(opacity(row.offset)))
                        .lineLimit(2).multilineTextAlignment(.leading)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(row.words)
                    // The playing line's middle lines up with the middle of the column (and the screen).
                    .alignmentGuide(.playingLyric) {row.offset == 0 ? $0[VerticalAlignment.center] : $0[.top]}
                }
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:Alignment(horizontal:.leading,vertical:.playingLyric))
            .clipped()
            .overlay(alignment:.leading) {
                // While the next song's lyrics load, say so in the same place.
                if rows.isEmpty {
                    Text(desk.lyric.isEmpty ? "No lyrics for this song" : desk.lyric).font(.system(size:24,weight:.bold))
                        .foregroundStyle(.white.opacity(0.5)).lineLimit(2)
                }
            }
            .shadow(color:.black.opacity(0.25),radius:5)
            .animation(.spring(response:0.5,dampingFraction:0.9),value:rows.first(where:{$0.offset == 0})?.index)
            .mask(LinearGradient(stops:[.init(color:.clear,location:0),.init(color:.black,location:0.22),
                                        .init(color:.black,location:0.78),.init(color:.clear,location:1)],
                                 startPoint:.top,endPoint:.bottom))
        }
    }

    private func opacity(_ offset: Int) -> Double {
        if offset == 0 {return 1}
        return offset < 0 ? max(0.22,0.42 - Double(-offset - 1) * 0.07) : max(0.3,0.62 - Double(offset) * 0.05)
    }
}

extension VerticalAlignment {
    private enum PlayingLyric: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[VerticalAlignment.center] }
    }
    /// Where the lock screen lyrics column puts the line that's playing.
    static let playingLyric = VerticalAlignment(PlayingLyric.self)
}

// MARK: - Widgets

/// Connected headphones' battery, read from System Information's Bluetooth report.
final class HeadphoneBattery: ObservableObject {
    struct Reading: Equatable { var name: String; var level: Int }
    @Published private(set) var reading: Reading?
    private var timer: Timer?
    private let queue = DispatchQueue(label:"overhead.headphone.battery",qos:.utility)

    func start() {
        guard timer == nil else {return}
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval:60,repeats:true) { [weak self] _ in self?.refresh() }
    }

    func stop() { timer?.invalidate(); timer = nil }

    var symbol: String {
        let name = reading?.name.lowercased() ?? ""
        if name.contains("airpods max") {return "airpodsmax"}
        if name.contains("airpods pro") {return "airpodspro"}
        if name.contains("airpods") {return "airpods"}
        return "headphones"
    }

    private func refresh() {
        queue.async {
            let reading = Self.read()
            DispatchQueue.main.async { if self.reading != reading {self.reading = reading} }
        }
    }

    static func read() -> Reading? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath:"/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType","-json","-detailLevel","basic"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else {return nil}
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let root = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let report = (root["SPBluetoothDataType"] as? [[String:Any]])?.first,
              let connected = report["device_connected"] as? [[String:Any]] else {return nil}
        for entry in connected {
            for (name,value) in entry {
                guard let info = value as? [String:Any] else {continue}
                func level(_ key: String) -> Int? {
                    (info[key] as? String).flatMap {Int($0.replacingOccurrences(of:"%",with:"").trimmingCharacters(in:.whitespaces))}
                }
                let buds = [level("device_batteryLevelLeft"),level("device_batteryLevelRight")].compactMap {$0}
                if let lowest = buds.min() {return Reading(name:name,level:lowest)}
                if let main = level("device_batteryLevelMain"),
                   (info["device_minorType"] as? String)?.lowercased().contains("head") == true {
                    return Reading(name:name,level:main)
                }
            }
        }
        return nil
    }
}

/// One line under the clock, like the iPhone and macOS lock screen widgets: weather, Mac battery
/// and headphones, each a small symbol and its value in soft, glassy white.
struct LockScreenWidgets: View {
    @ObservedObject var desk: Desk
    @ObservedObject var headphones: HeadphoneBattery
    @ObservedObject var state: LockScreenState

    var body: some View {
        HStack(spacing:30) {
            if let forecast = desk.forecast {
                item(forecast.conditions.icon,"\(forecast.temperature)°")
                    .accessibilityLabel("\(forecast.city), \(forecast.temperature) degrees, \(forecast.conditions.name)")
            }
            if let battery {
                item(battery.charging ? "bolt.fill" : battery.level <= 20 ? "battery.25percent" : "battery.75percent","\(battery.level)%")
                    .accessibilityLabel("Battery \(battery.level) percent\(battery.charging ? ", charging" : "")")
            }
            if let reading = headphones.reading {
                item(headphones.symbol,"\(reading.level)%")
                    .accessibilityLabel("\(reading.name) \(reading.level) percent")
            }
        }
        .font(.system(size:21,weight:.semibold,design:.rounded))
        .foregroundStyle(.white.opacity(0.78))
        .shadow(color:.black.opacity(0.18),radius:6)
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        // The expanded card and the lyrics layout use this space.
        .opacity(hasTrack && state.enlarged ? 0 : 1)
        .animation(.easeInOut(duration:0.2),value:state.enlarged)
        .animation(.easeInOut(duration:0.2),value:desk.showsLyricsLayout)
    }

    private func item(_ symbol: String,_ value: String) -> some View {
        HStack(spacing:7) {
            Image(systemName:symbol).symbolRenderingMode(.monochrome).font(.system(size:18,weight:.semibold))
            Text(value).monospacedDigit()
        }
        .fixedSize()
    }

    private var hasTrack: Bool { LockScreenPrefs.showsPlayer && desk.mediaPlayer && !desk.track.title.isEmpty }

    private var battery: (level: Int,charging: Bool)? {
        let parts = desk.power.components(separatedBy:" · ")
        guard let level = Int(parts.first?.replacingOccurrences(of:"%",with:"") ?? "") else {return nil}
        return (level,parts.last == "Plugged in")
    }
}

// MARK: - Backdrop

/// Optional wash of the album art's colors across the lock screen, fading out above the account
/// picture so the password field shows the normal lock screen. It never receives clicks.
struct LockScreenBackdrop: View {
    @ObservedObject var desk: Desk
    @ObservedObject var state: LockScreenState
    /// Overrides the Background setting (for previews).
    var songColors: Bool?
    @AppStorage(LockScreenPrefs.backdrop) private var backdropPreference = "Wallpaper"
    @AppStorage(LockScreenPrefs.frost) private var frost = LockScreenPrefs.defaultFrost

    private var showsSongColors: Bool { songColors ?? (backdropPreference == "Artwork") }
    @AppStorage(LockScreenPrefs.liveCovers) private var liveCovers = true
    @AppStorage(LockScreenPrefs.clockStyle) private var clockStyle = LockScreenClockStyle.rounded.rawValue
    private var live: Bool { LockScreenPrefs.fullCoverBackdrop && liveCovers }
    @ObservedObject private var appleMusic = AppleMusicArtwork.shared

    /// The expanded player takes over the whole screen; the pill sits on the regular lock screen.
    /// (The backdrop also shows with nothing playing when Overhead draws the clock.)
    private var immersive: Bool { state.enlarged && state.onScreen }
    private var coversClock: Bool { (LockScreenClockStyle(rawValue:clockStyle) ?? .system) != .system && LockScreenWallpaper.canCoverClock }
    /// The lyrics layout holds while the lyrics button is on, even for a song without lyrics (the
    /// column says so) or while the next song's lyrics load.
    private var lyricsShown: Bool { state.enlarged && state.lyrics }
    /// Expanded without lyrics: the cover (still or animated, per Background) fills the screen.
    private var showsFullCover: Bool { songColors == nil && immersive && !lyricsShown && LockScreenPrefs.coverFillsScreen(desk) }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if showsFullCover {
                    fullCover(proxy.size)
                        .transition(.opacity)
                } else if immersive,let frosted = Self.frosted(desk.artwork,amount:frost) {
                    // A frosted copy of the cover over the whole screen, as on iPhone. It's opaque,
                    // so it hides the macOS clock and login prompt; Overhead draws its own.
                    ZStack {
                        Color.black
                        Crossfade(desk.artwork) { artwork in
                            Image(nsImage:Self.frosted(artwork,amount:frost) ?? frosted).resizable().interpolation(.high).scaledToFill()
                        }
                            .frame(width:proxy.size.width,height:proxy.size.height).clipped()
                        // A little darker behind lyrics so white lines stay readable on bright covers.
                        Color.black.opacity(0.1 + 0.22 * frost + (lyricsShown ? 0.12 : 0))
                        LockScreenClock(size:proxy.size)
                    }
                    .transition(.opacity)
                } else {
                    regularLockScreen(proxy.size)
                        .transition(.opacity)
                }
            }
            .frame(width:proxy.size.width,height:proxy.size.height)
            .animation(.easeInOut(duration:0.35),value:immersive)
            .animation(.easeInOut(duration:0.45),value:showsFullCover)
            .animation(.easeInOut(duration:0.35),value:clockStyle)
        }
        .ignoresSafeArea()
        .onAppear(perform:requestCover)
        .onChange(of:AppleMusicArtwork.key(desk.track)) {requestCover()}
        .onChange(of:backdropPreference) {requestCover()}
        .onChange(of:liveCovers) {requestCover()}
    }

    /// The pill on the regular lock screen: the song's colors (if chosen) and Overhead's clock.
    @ViewBuilder private func regularLockScreen(_ size: CGSize) -> some View {
        ZStack {
            if coversClock {LockScreenClockCover(size:size)}
            if showsSongColors,state.onScreen {
                songColorWash
                        .frame(width:size.width,height:size.height)
                        // Light at the top so the macOS clock shows through, clear above the account
                        // picture so the password field always looks normal.
                        .mask(LinearGradient(stops:[.init(color:.black.opacity(0.6),location:0),
                                                    .init(color:.black.opacity(0.75),location:0.3),
                                                    .init(color:.black.opacity(0.96),location:0.42),
                                                    .init(color:.black.opacity(0.96),location:0.68),
                                                    .init(color:.clear,location:0.84)],
                                             startPoint:.top,endPoint:.bottom))
                    .transition(.opacity)
            }
            if coversClock {LockScreenClock(size:size,style:LockScreenClockStyle(rawValue:clockStyle) ?? .system,hint:false)}
        }
        .frame(width:size.width,height:size.height)
    }

    private func requestCover() {
        guard songColors == nil,LockScreenPrefs.fullCoverBackdrop,desk.track.isMusic else {return}
        AppleMusicArtwork.shared.request(desk.track,motion:live)
    }

    /// The album cover over the whole screen, sharp: a large copy from Apple Music when found
    /// (the player's own copy until then), and the animated cover on top when Live is chosen.
    private func fullCover(_ size: CGSize) -> some View {
        let album = appleMusic.current?.key == AppleMusicArtwork.key(desk.track) ? appleMusic.current : nil
        return ZStack {
            Color.black
            Crossfade(album?.cover ?? desk.artwork) { cover in
                if let cover {Image(nsImage:cover).resizable().interpolation(.high).scaledToFill()}
            }
                .frame(width:size.width,height:size.height).clipped()
            if live,state.onScreen,let motion = album?.motion {
                LoopingVideo(url:motion).frame(width:size.width,height:size.height).clipped()
                    .id(motion)
                    .transition(.opacity)
            }
            // Slightly darker at the top and bottom so the clock and unlock hint stay readable.
            LinearGradient(stops:[.init(color:.black.opacity(0.3),location:0),.init(color:.clear,location:0.3),
                                  .init(color:.clear,location:0.75),.init(color:.black.opacity(0.3),location:1)],
                           startPoint:.top,endPoint:.bottom)
            LockScreenClock(size:size)
        }
        .animation(.easeInOut(duration:Crossfade<EmptyView>.duration),value:live && state.onScreen ? album?.motion : nil)
    }

    private var songColorWash: some View {
        Crossfade(desk.artwork) { artwork in songColorWash(artwork)}
    }

    private func songColorWash(_ artwork: NSImage?) -> some View {
        ZStack {
            if let colors = Self.palette(artwork) {
                // The cover's colors in a 3×3 grid, blended smoothly across the screen.
                MeshGradient(width:3,height:3,points:[
                    [0,0],[0.5,0],[1,0],[0,0.5],[0.5,0.5],[1,0.5],[0,1],[0.5,1],[1,1]
                ],colors:colors,smoothsColors:true)
                .saturation(1.25)
            }
            (desk.songColor ?? Color(white:0.1)).opacity(artwork == nil ? 0.8 : 0.3)
            LinearGradient(colors:[.black.opacity(0.1),.black.opacity(0.4)],startPoint:.top,endPoint:.bottom)
        }
    }

    private static var frostCache = CoverMemo<(amount: Double,image: NSImage)>()
    private static let frostContext = CIContext(options:[.cacheIntermediates:false])

    /// The cover blurred with Core Image at a small size, so stretching it over the screen is cheap.
    static func frosted(_ artwork: NSImage?,amount: Double) -> NSImage? {
        // Between songs the cover is briefly missing; keep the last one rather than flashing the
        // wallpaper.
        guard let artwork else {return frostCache.latest?.image}
        let amount = amount.isFinite ? min(1,max(0,amount)) : LockScreenPrefs.defaultFrost
        if let cached = frostCache.value(for:artwork,where:{abs($0.amount - amount) < 0.005}) {return cached.image}
        guard let cgImage = artwork.cgImage(forProposedRect:nil,context:nil,hints:nil) else {return nil}
        let input = CIImage(cgImage:cgImage)
        let longest = max(input.extent.width,input.extent.height)
        // Light settings keep the cover's full resolution so it stays sharp; heavier blurs work
        // on a small copy, which is cheaper and looks the same.
        let side = amount < 0.3 ? longest : min(longest,400)
        let scale = side / longest
        let small = input.transformed(by:CGAffineTransform(scaleX:scale,y:scale))
        let extent = small.extent
        // 0 is the untouched cover; 1 leaves only soft color. Measured against a 400-pixel cover.
        let radius = amount * 40 * side / 400
        var softened = small
        if radius > 0.1,let blur = CIFilter(name:"CIGaussianBlur",parameters:[kCIInputImageKey:small.clampedToExtent(),
                                                                                 kCIInputRadiusKey:radius])?.outputImage {
            softened = blur
        }
        guard let saturate = CIFilter(name:"CIColorControls",parameters:[kCIInputImageKey:softened,
                                                                         kCIInputSaturationKey:1 + 0.2 * amount]),
              let output = saturate.outputImage?.cropped(to:extent),
              let result = frostContext.createCGImage(output,from:extent) else {return nil}
        let image = NSImage(cgImage:result,size:extent.size)
        frostCache.store((amount,image),for:artwork)
        return image
    }

    private static var cache = CoverMemo<[Color]>()
    /// Average colors of a 3×3 grid over the cover.
    static func palette(_ artwork: NSImage?) -> [Color]? {
        guard let artwork,let cgImage = artwork.cgImage(forProposedRect:nil,context:nil,hints:nil) else {return nil}
        if let colors = cache.value(for:artwork) {return colors}
        guard let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:3,pixelsHigh:3,bitsPerSample:8,samplesPerPixel:4,
                                         hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
              let context = NSGraphicsContext(bitmapImageRep:rep) else {return nil}
        context.imageInterpolation = .high
        context.cgContext.draw(cgImage,in:CGRect(x:0,y:0,width:3,height:3))
        context.flushGraphics()
        // Bitmap rows run top to bottom, matching the mesh's point order.
        let colors = (0..<9).map { index -> Color in
            let color = rep.colorAt(x:index % 3,y:index / 3) ?? .black
            return Color(nsColor:color)
        }
        cache.store(colors,for:artwork)
        return colors
    }
}

/// The looks for Overhead's lock screen clock.
enum LockScreenClockStyle: String, CaseIterable, Identifiable {
    case system = "System", rounded = "Rounded", serif = "Serif", glass = "Glass", thin = "Thin", mono = "Mono"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "macOS"
        case .rounded: "Rounded"
        case .serif: "Serif"
        case .glass: "Glass Serif"
        case .thin: "Thin"
        case .mono: "Monospaced"
        }
    }

    func timeFont(_ size: CGFloat) -> Font {
        switch self {
        case .rounded,.system: .system(size:size,weight:.bold,design:.rounded)
        case .serif,.glass: .system(size:size * 1.04,weight:.semibold,design:.serif)
        case .thin: .system(size:size * 1.06,weight:.thin)
        case .mono: .system(size:size * 0.9,weight:.medium,design:.monospaced)
        }
    }

    func dateFont(_ size: CGFloat) -> Font {
        switch self {
        case .serif,.glass: .system(size:size * 1.1,weight:.semibold,design:.serif)
        case .thin: .system(size:size,weight:.regular)
        case .mono: .system(size:size * 0.92,weight:.medium,design:.monospaced)
        case .rounded,.system: .system(size:size,weight:.semibold)
        }
    }
}

/// The desktop picture as macOS shows it behind the lock screen, used to cover the macOS clock
/// so Overhead's clock style can show in its place.
enum LockScreenWallpaper {
    private static var cache: (url: URL,image: NSImage?)?

    static var screen: NSScreen? { NSScreen.screens.first }

    /// The picture, when it's a still one that can be matched exactly. Moving (aerial) and
    /// time-of-day wallpapers change under the patch, so they keep the macOS clock.
    static var image: NSImage? {
        guard let screen,let url = NSWorkspace.shared.desktopImageURL(for:screen) else {return nil}
        if let cache,cache.url == url {return cache.image}
        var image: NSImage?
        let path = url.path
        let moving = path.contains("/.wallpapers/") || path.contains("idleassetsd") || path.contains("Aerial")
        if !moving,let source = CGImageSourceCreateWithURL(url as CFURL,nil),CGImageSourceGetCount(source) == 1 {
            image = NSImage(contentsOf:url)
        }
        cache = (url,image)
        return image
    }

    static var canCoverClock: Bool { image != nil }

    /// Drawn the way the desktop picture is set to fill the screen.
    @ViewBuilder static func picture(_ image: NSImage,size: CGSize) -> some View {
        let options = screen.flatMap {NSWorkspace.shared.desktopImageOptions(for:$0)} ?? [:]
        let scaling = (options[.imageScaling] as? NSNumber).flatMap {NSImageScaling(rawValue:$0.uintValue)} ?? .scaleProportionallyUpOrDown
        let clips = (options[.allowClipping] as? NSNumber)?.boolValue ?? true
        let fill = (options[.fillColor] as? NSColor).map {Color(nsColor:$0)} ?? .black
        ZStack {
            fill
            switch scaling {
            case .scaleAxesIndependently: Image(nsImage:image).resizable().interpolation(.high)
            case .scaleNone: Image(nsImage:image)
            default:
                if clips {Image(nsImage:image).resizable().interpolation(.high).scaledToFill()}
                else {Image(nsImage:image).resizable().interpolation(.high).scaledToFit()}
            }
        }
        .frame(width:size.width,height:size.height).clipped()
    }
}

/// Overhead's clock on the regular lock screen: the desktop picture over the macOS clock, faded
/// out at its edges so it blends in, with the chosen clock style on top.
struct LockScreenClockCover: View {
    var size: CGSize

    var body: some View {
        if let image = LockScreenWallpaper.image {
            LockScreenWallpaper.picture(image,size:size)
                .mask {
                    // Clear of the menu bar's status items; covers the date and the large clock.
                    RoundedRectangle(cornerRadius:80,style:.continuous)
                        .frame(width:min(size.width - 80,max(560,size.width * 0.46)),height:size.height * 0.25)
                        .position(x:size.width / 2,y:size.height * 0.165)
                        .blur(radius:26)
                }
                .accessibilityHidden(true)
        }
    }
}

/// Date, time and the unlock hint, drawn over the opaque artwork backdrop in place of the macOS
/// ones it covers. Placed where macOS draws them; the look follows Settings → Lock Screen → Clock.
struct LockScreenClock: View {
    var size: CGSize
    var style: LockScreenClockStyle = LockScreenPrefs.clock
    /// The unlock hint (macOS shows its own on the regular lock screen).
    var hint = true

    private static let date: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return f
    }()
    private static let time: DateFormatter = {
        let f = DateFormatter()
        // The locale's hours and minutes, without AM/PM, like the macOS lock screen.
        let format = DateFormatter.dateFormat(fromTemplate:"jmm",options:0,locale:.current) ?? "h:mm"
        f.dateFormat = format.replacingOccurrences(of:"a",with:"").trimmingCharacters(in:.whitespaces)
        return f
    }()

    var body: some View {
        TimelineView(.everyMinute) { context in
            ZStack {
                VStack(spacing:style == .thin ? 2 : -2) {
                    Text(Self.date.string(from:context.date))
                        .font(style.dateFont(max(16,size.height * 0.024)))
                        .foregroundStyle(.white.opacity(0.92))
                    time(Self.time.string(from:context.date))
                }
                .position(x:size.width / 2,y:size.height * 0.17)
                if hint {
                    Text("Touch ID or type your password to unlock").font(.system(size:11,weight:.medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .position(x:size.width / 2,y:size.height * 0.955)
                }
            }
            .shadow(color:.black.opacity(0.25),radius:8)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func time(_ text: String) -> some View {
        let label = Text(text).font(style.timeFont(max(64,size.height * 0.13))).monospacedDigit()
        if style == .glass {
            // Clear glass digits, like the newer macOS and iPhone lock screen clocks: a frosted
            // fill with a bright rim of light along the top edge.
            label.foregroundStyle(.clear)
                .overlay {
                    LinearGradient(colors:[.white.opacity(0.85),.white.opacity(0.35),.white.opacity(0.6)],startPoint:.top,endPoint:.bottom)
                        .mask(label)
                }
                .overlay {
                    LinearGradient(colors:[.white,.clear],startPoint:.top,endPoint:.center)
                        .mask(label.blur(radius:0.6)).opacity(0.7).blendMode(.plusLighter)
                }
        } else {
            label.foregroundStyle(.white.opacity(0.92))
        }
    }
}

// MARK: - Controller

/// Shows Overhead's lock screen layers above the macOS lock screen: the player while a track is
/// loaded, the widget row, and the optional artwork backdrop.
final class LockScreenPlayer {
    static let preferenceKey = LockScreenPrefs.player
    static var enabled: Bool { LockScreenPrefs.showsPlayer }

    private enum Layer { case backdrop,widgets,player }

    private let desk: Desk
    private let headphones = HeadphoneBattery()
    private let state = LockScreenState()
    private var panels = [Layer:LockScreenPanel]()
    /// Layers whose content was let go while hidden (it's rebuilt when they show again), so the
    /// lock screen doesn't keep redrawing and holding full-screen images while the Mac is in use.
    private var emptied = Set<Layer>()
    /// The layers that should be on screen. A hidden layer fades out before its window goes.
    private var shown = Set<Layer>()
    private var fades = [Layer:Int]()
    /// Until then, a shrinking player keeps its full-screen window so the shrink can play out.
    private var shrinkUntil: CFTimeInterval = 0
    private var shrinkSettle: DispatchWorkItem?
    private(set) var locked = false
    private var screenSaverRunning = false
    private var trackGapTimer: Timer?
    private var trackGapExpired = false
    private var observers = [NSObjectProtocol]()
    /// Resizes the player band when the card expands or shrinks.
    private var enlargedObserver: AnyCancellable?
    private var subscriptions = Set<AnyCancellable>()

    init(desk: Desk) { self.desk = desk }

    var isShowing: Bool { shown.contains(.player) && panels[.player]?.isVisible == true }
    var frame: NSRect? { panels[.player]?.frame }
    var widgetsShowing: Bool { shown.contains(.widgets) && panels[.widgets]?.isVisible == true }
    var backdropShowing: Bool { shown.contains(.backdrop) && panels[.backdrop]?.isVisible == true }
    var playerWindow: NSWindow? { panels[.player] }
    /// For tests: every hidden layer has let its content go.
    var hiddenContentReleased: Bool { panels.keys.allSatisfy {shown.contains($0) || emptied.contains($0)} }
    /// For tests: expand or shrink the artwork.
    func setEnlarged(_ enlarged: Bool) { state.enlarged = enlarged }
    var isEnlarged: Bool { state.enlarged }

    func start() {
        let center = DistributedNotificationCenter.default()
        let events: [(String,(LockScreenPlayer) -> Void)] = [
            // Player Size applies from the moment of locking, so a change made in Settings shows on
            // the very next lock (it used to wait for the next unlock).
            ("com.apple.screenIsLocked",{ player in
                if !player.locked {player.state.enlarged = LockScreenPrefs.startsEnlarged;player.state.shrunkForMedia = false;player.resumeLyrics()}
                player.locked = true
            }),
            ("com.apple.screenIsUnlocked",{$0.locked = false;$0.screenSaverRunning = false;$0.resetForNextLock()}),
            // The screen saver has its own artwork and lyrics; don't stack these on top of it.
            ("com.apple.screensaver.didstart",{$0.screenSaverRunning = true}),
            ("com.apple.screensaver.didstop",{$0.screenSaverRunning = false}),
        ]
        for (name,change) in events {
            observers.append(center.addObserver(forName:Notification.Name(name),object:nil,queue:.main) { [weak self] _ in
                guard let self else {return}
                change(self)
                self.update()
            })
        }
        desk.$track.map {[!$0.title.isEmpty,$0.isMusic]}.removeDuplicates().receive(on:RunLoop.main)
            .sink { [weak self] _ in self?.update() }.store(in:&subscriptions)
        observers.append(NotificationCenter.default.addObserver(forName:UserDefaults.didChangeNotification,object:nil,queue:.main) { [weak self] _ in
            self?.update()
        })
        observers.append(NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main) { [weak self] _ in
            self?.update()
        })
        enlargedObserver = state.$enlarged.dropFirst().removeDuplicates().receive(on:DispatchQueue.main).sink { [weak self] enlarged in
            guard let self else {return}
            self.shrinkSettle?.cancel()
            if !enlarged,!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                // Shrink once the spring has played (about half a second) inside the big window.
                self.shrinkUntil = CACurrentMediaTime() + 0.55
                let settle = DispatchWorkItem { [weak self] in self?.update() }
                self.shrinkSettle = settle
                DispatchQueue.main.asyncAfter(deadline:.now()+0.57,execute:settle)
            } else {
                self.shrinkUntil = 0
            }
            self.update()
        }
    }

    /// After unlocking: the next lock starts collapsed (or per Player Size), and the app-wide
    /// lyrics go back off if the lock screen turned them on. The lyrics view stays as it was.
    private func resetForNextLock() {
        if state.turnedOnLyrics {desk.lyrics = false; state.turnedOnLyrics = false}
        state.enlarged = LockScreenPrefs.startsEnlarged
        state.shrunkForMedia = false
    }

    /// On locking with the lyrics view left on: lyrics load only while they're on, so turn them
    /// on again for the lock (and back off after unlocking).
    func resumeLyrics() {
        guard state.lyrics,!desk.lyrics else {return}
        state.turnedOnLyrics = true
        desk.lyrics = true
    }

    /// For tests: behave as if macOS reported a lock or unlock.
    func simulate(locked: Bool) {
        if locked,!self.locked {state.enlarged = LockScreenPrefs.startsEnlarged;state.shrunkForMedia = false;resumeLyrics()}
        self.locked = locked
        update()
    }

    private func update() {
        let active = locked && !screenSaverRunning && LockScreenLayer.isAvailable
        let hasTrack = LockScreenPrefs.showsPlayer && desk.mediaPlayer && !desk.track.title.isEmpty
        let showsWidgets = active && LockScreenPrefs.showsWidgets
        guard let area = (NSScreen.screens.first ?? NSScreen.main)?.frame else {return}
        // Only music takes over the screen. A video or podcast shrinks it to the pill, and the
        // expanded player comes back when music plays again.
        if hasTrack {
            if !desk.track.isMusic,state.enlarged {
                state.shrunkForMedia = true
                withAnimation(.spring(response:0.42,dampingFraction:0.84)) {state.enlarged = false}
            } else if desk.track.isMusic,state.shrunkForMedia {
                state.shrunkForMedia = false
                withAnimation(.spring(response:0.42,dampingFraction:0.84)) {state.enlarged = true}
            }
        }
        // Players can report no song for a moment between tracks. Keep the player up briefly
        // so a song change doesn't flash the plain lock screen.
        var showsPlayer = active && hasTrack
        if showsPlayer {
            trackGapTimer?.invalidate(); trackGapTimer = nil
        } else if active && isShowing && LockScreenPrefs.showsPlayer {
            if trackGapTimer == nil {
                trackGapTimer = Timer.scheduledTimer(withTimeInterval:2,repeats:false) { [weak self] _ in
                    self?.trackGapTimer = nil
                    self?.trackGapExpired = true
                    self?.update()
                    self?.trackGapExpired = false
                }
            }
            showsPlayer = !trackGapExpired
        }
        // The backdrop also carries Overhead's clock, which shows with nothing playing too.
        set(.backdrop,visible:showsPlayer || (active && LockScreenPrefs.coversClock),frame:area)
        if state.onScreen != showsPlayer {state.onScreen = showsPlayer}
        let widgetsFrame = LockScreenGeometry.widgets(on:area)
        // Expanded, the player covers the screen (the backdrop under it is opaque then).
        let band = LockScreenGeometry.player(on:area)
        var playerFrame = hasTrack && state.enlarged ? area : band
        if playerFrame == band,showsPlayer,CACurrentMediaTime() < shrinkUntil,panels[.player]?.frame == area {playerFrame = area}
        let lift = playerFrame == area ? max(0,band.minY - area.minY) : 0
        if state.pillLift != lift {state.pillLift = lift}
        // The large cover from Apple Music for the expanded player (and Album Cover's background).
        if showsPlayer,desk.track.isMusic,LockScreenPrefs.fullCoverBackdrop || state.enlarged {
            let track = desk.track,live = LockScreenPrefs.liveCoverBackdrop
            MainActor.assumeIsolated {AppleMusicArtwork.shared.request(track,motion:live)}
        }
        let inset = showsWidgets ? max(0,band.maxY - widgetsFrame.minY + 6) : 0
        if state.widgetsInset != inset {state.widgetsInset = inset}
        set(.widgets,visible:showsWidgets,frame:widgetsFrame)
        set(.player,visible:showsPlayer,frame:playerFrame)
        if showsWidgets {headphones.start()} else {headphones.stop()}
    }

    /// Shows or hides a layer. Layers fade in and out rather than popping.
    private func set(_ layer: Layer,visible: Bool,frame: NSRect) {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard visible else {
            guard shown.remove(layer) != nil,let panel = panels[layer],panel.isVisible else {return}
            let fade = (fades[layer] ?? 0) + 1
            fades[layer] = fade
            if reduced {panel.orderOut(nil);releaseContent(layer);return}
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.32
                context.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut)
                panel.animator().alphaValue = 0
            },completionHandler:{ [weak self,weak panel] in
                guard let self,self.fades[layer] == fade,!self.shown.contains(layer) else {return}
                panel?.orderOut(nil)
                panel?.alphaValue = 1
                self.releaseContent(layer)
            })
            return
        }
        guard let panel = panel(for:layer,frame:frame) else {return}
        if emptied.remove(layer) != nil,let host = panel.contentView as? LockScreenHostingView {
            host.rootView = content(for:layer)
        }
        if panel.frame != frame {
            panel.setFrame(frame,display:true)
            panel.contentView?.layoutSubtreeIfNeeded()
        }
        panel.sharingType = desk.overlaySharing
        guard !shown.contains(layer) else {
            if !panel.isVisible {panel.orderFrontRegardless()}
            return
        }
        shown.insert(layer)
        fades[layer] = (fades[layer] ?? 0) + 1
        if reduced {
            panel.alphaValue = 1
            if !panel.isVisible {panel.orderFrontRegardless()}
            return
        }
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.38
            context.timingFunction = CAMediaTimingFunction(name:.easeOut)
            panel.animator().alphaValue = 1
        }
    }

    private func content(for layer: Layer) -> AnyView {
        switch layer {
        case .backdrop: AnyView(LockScreenBackdrop(desk:desk,state:state))
        case .widgets: AnyView(LockScreenWidgets(desk:desk,headphones:headphones,state:state))
        case .player: AnyView(LockScreenPlayerView(desk:desk,state:state))
        }
    }

    /// Lets a hidden layer's content go; the window itself stays, adopted into the lock screen.
    private func releaseContent(_ layer: Layer) {
        guard !shown.contains(layer),let host = panels[layer]?.contentView as? LockScreenHostingView else {return}
        host.rootView = AnyView(Color.clear)
        emptied.insert(layer)
    }

    private func panel(for layer: Layer,frame: NSRect) -> LockScreenPanel? {
        if let panel = panels[layer] {return panel}
        let root = content(for:layer)
        // Created at its real size so the content's first layout is the one it will show.
        let panel = LockScreenPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.canBecomeVisibleWithoutLogin = true
        panel.collectionBehavior = [.fullScreenAuxiliary,.stationary,.canJoinAllSpaces,.ignoresCycle]
        // The backdrop sits under the other layers and never takes clicks.
        panel.level = NSWindow.Level(rawValue:Int(Int32.max - (layer == .backdrop ? 3 : 2)))
        panel.ignoresMouseEvents = layer == .backdrop
        panel.animationBehavior = .none
        // Attached empty, with the content added on the next turn of the run loop. Attaching a
        // hosting view that already holds wrapped lyrics made SwiftUI measure that text inside
        // viewDidMoveToWindow, which crashed in its text layout when the Mac locked.
        let host = LockScreenHostingView(rootView:AnyView(Color.clear))
        host.frame = NSRect(origin:.zero,size:frame.size)
        host.autoresizingMask = [.width,.height]
        panel.contentView = host
        DispatchQueue.main.async { host.rootView = root }
        guard LockScreenLayer.adopt(panel) else {return nil}
        panels[layer] = panel
        return panel
    }

    // MARK: Test preview

    enum PreviewLayout { case card,album,lyrics }

    /// Renders the whole lock screen arrangement over the desktop picture, with a stand-in for the
    /// macOS clock, so placement can be checked without locking the Mac.
    static func preview(desk: Desk,layout: PreviewLayout,backdrop: Bool) -> NSImage? {
        guard let screen = NSScreen.screens.first else {return nil}
        let area = screen.frame
        let wallpaper = NSWorkspace.shared.desktopImageURL(for:screen).flatMap {NSImage(contentsOf:$0)}
        func place(_ rect: NSRect) -> CGPoint { CGPoint(x:rect.midX - area.minX,y:area.maxY - rect.midY) }
        let band = LockScreenGeometry.player(on:area)
        let player = layout == .card ? band : area
        let widgets = LockScreenGeometry.widgets(on:area)
        let state = LockScreenState()
        state.onScreen = true
        state.enlarged = layout != .card
        state.lyrics = layout == .lyrics
        state.widgetsInset = LockScreenPrefs.showsWidgets ? max(0,band.maxY - widgets.minY + 6) : 0
        let scene = ZStack {
            Group {
                if let wallpaper {Image(nsImage:wallpaper).resizable().scaledToFill()} else {Color(red:0.15,green:0.2,blue:0.45)}
            }
            .frame(width:area.width,height:area.height).clipped()
            VStack(spacing:0) {
                Text("Mon Dec 8").font(.system(size:22,weight:.semibold))
                Text("9:41").font(.system(size:112,weight:.bold,design:.rounded))
            }
            .foregroundStyle(.white.opacity(0.85))
            .position(x:area.width/2,y:area.height * 0.17)
            // The macOS login hint sits under Overhead's layers, like on the real lock screen.
            VStack(spacing:6) {
                Circle().fill(.white.opacity(0.5)).frame(width:56,height:56)
                Text("Touch ID or Enter Password").font(.system(size:13,weight:.medium))
            }
            .foregroundStyle(.white.opacity(0.85))
            .position(x:area.width/2,y:area.height * 0.87)
            LockScreenBackdrop(desk:desk,state:state,songColors:LockScreenPrefs.fullCoverBackdrop ? nil : backdrop)
            if LockScreenPrefs.showsWidgets {
                LockScreenWidgets(desk:desk,headphones:HeadphoneBattery(),state:state)
                    .frame(width:widgets.width,height:widgets.height).position(place(widgets))
            }
            // Clipped like its window, so anything that wouldn't fit shows as cut off.
            LockScreenPlayerView(desk:desk,state:state)
                .frame(width:player.width,height:player.height).clipped().position(place(player))
        }
        .frame(width:area.width,height:area.height).clipped()
        .environment(\.lockScreenSnapshot,true)
        let host = NSHostingView(rootView:scene)
        host.frame = NSRect(origin:.zero,size:area.size)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds) else {return nil}
        host.cacheDisplay(in:host.bounds,to:rep)
        let image = NSImage(size:area.size)
        image.addRepresentation(rep)
        return image
    }
}

private struct LockScreenSnapshotKey: EnvironmentKey {static let defaultValue = false}
extension EnvironmentValues {
    /// Set while rendering previews: Liquid Glass is drawn by the window server, so offscreen
    /// snapshots show the frosted fallback instead.
    var lockScreenSnapshot: Bool {
        get {self[LockScreenSnapshotKey.self]}
        set {self[LockScreenSnapshotKey.self] = newValue}
    }
}

private struct LockGlass: ViewModifier {
    let cornerRadius: CGFloat
    var tint: Color?
    @Environment(\.lockScreenSnapshot) private var snapshot

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius:cornerRadius,style:.continuous)
        if #available(macOS 26,*),!snapshot {
            // Tinted a little dark (or with the song's color) so white text stays readable.
            content
                .glassEffect(.regular.tint(tint?.opacity(0.7) ?? .black.opacity(0.18)),in:shape)
                .shadow(color:.black.opacity(0.22),radius:20,y:8)
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        if let tint {
                            shape.fill(LinearGradient(colors:[tint.opacity(0.95),tint.opacity(0.6)],startPoint:.leading,endPoint:.trailing))
                        } else {
                            shape.fill(.black.opacity(0.24))
                        }
                        shape.stroke(.white.opacity(0.14),lineWidth:0.6)
                    }
                }
                .clipShape(shape)
                .shadow(color:.black.opacity(0.28),radius:24,y:10)
        }
    }
}
