import SwiftUI
import AVKit
import UniformTypeIdentifiers

enum PlayerShortcut: String, CaseIterable, Identifiable {
    case previous = "Previous track", lyrics = "Toggle lyrics", display = "Listening display"
    case heart = "Heart", shuffle = "Shuffle", repeatTrack = "Repeat", none = "None"
    var id: String { rawValue }
    var hasSideIcon: Bool {self != .previous && self != .none}
    var icon: String {
        switch self {
        case .previous: "backward.fill"
        case .lyrics: "quote.bubble"
        case .display: "rectangle.expand.vertical"
        case .shuffle: "shuffle"
        case .heart: "heart"
        case .repeatTrack: "repeat"
        case .none: "minus"
        }
    }
    func activate(_ desk: Desk) {
        switch self {
        case .previous: desk.control("previous track")
        case .lyrics: desk.lyrics.toggle()
        case .display: desk.onStage?()
        case .shuffle: desk.toggleShuffle()
        case .heart: desk.toggleFavorite()
        case .repeatTrack: desk.cycleRepeat()
        case .none: break
        }
    }

    func isAvailable(for track: Track) -> Bool {
        switch self {
        case .previous: !track.title.isEmpty && track.source != "Browser"
        // Shuffle and repeat state comes from Spotify's and Music's AppleScript; other apps don't
        // expose it. They show before macOS allows that too: the first press asks.
        case .shuffle, .repeatTrack:
            track.source == "Spotify" || track.app == "com.spotify.client" || track.app == AppleMusic.bundle || track.source == AppleMusic.source
        // Spotify (Liked Songs, through the Spotify app or a connected account) and Apple Music (Favorites).
        case .heart: track.source == "Spotify" || track.app == "com.spotify.client" || track.app == AppleMusic.bundle || track.source == AppleMusic.source
        default: true
        }
    }

    func isToggled(in desk: Desk) -> Bool {
        switch self {
        case .shuffle: desk.track.shuffling == true
        case .heart: desk.currentFavorite
        case .repeatTrack: desk.track.repeating == true
        case .lyrics: desk.lyrics
        default: false
        }
    }
}

struct MotionBackground: NSViewRepresentable {
    var player: AVPlayer
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        (view.layer as? AVPlayerLayer)?.player = player
    }
}

final class MotionPlayer: ObservableObject {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private let preference = "albumMotionBookmarks"
    private var album = ""
    @Published private(set) var message: String?
    @Published private(set) var clip: String?
    init() { player.isMuted = true }

    func selectAlbum(_ key: String) {
        album = key
        let bookmarks = UserDefaults.standard.dictionary(forKey:preference) as? [String:Data] ?? [:]
        guard let data = bookmarks[key] else {setVideo(nil);return}
        do {
            var stale = false
            let url = try URL(resolvingBookmarkData:data,options:[.withoutUI],relativeTo:nil,bookmarkDataIsStale:&stale)
            guard FileManager.default.isReadableFile(atPath:url.path) else {throw CocoaError(.fileReadNoSuchFile)}
            setVideo(url)
            if stale {try save(url)}
        } catch {
            setVideo(nil)
            message = "Choose a new motion video to replace the unavailable file."
        }
    }

    func choose(playing: Bool) {
        let picker = NSOpenPanel()
        picker.message = album.isEmpty ? "Choose a background video for tracks without album information." :
            "Choose a background video for this album."
        picker.allowedContentTypes = [.movie]
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            try save(url)
            setVideo(url)
            sync(playing:playing)
        } catch {message = error.localizedDescription}
    }

    func clear() {
        var bookmarks = UserDefaults.standard.dictionary(forKey:preference) as? [String:Data] ?? [:]
        bookmarks.removeValue(forKey:album)
        UserDefaults.standard.set(bookmarks,forKey:preference)
        setVideo(nil)
    }

    private func save(_ url: URL) throws {
        var bookmarks = UserDefaults.standard.dictionary(forKey:preference) as? [String:Data] ?? [:]
        bookmarks[album] = try url.bookmarkData(options:.minimalBookmark,includingResourceValuesForKeys:nil,relativeTo:nil)
        UserDefaults.standard.set(bookmarks,forKey:preference)
    }

    private func setVideo(_ url: URL?) {
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
        if let url {looper = AVPlayerLooper(player:player,templateItem:AVPlayerItem(url:url))}
        clip = url?.lastPathComponent
        message = nil
    }
    func sync(playing: Bool) {
        if playing, clip != nil { player.play() } else { player.pause() }
    }
}

struct PlaybackScrubber: View {
    @ObservedObject var desk: Desk
    var tint: Color = .white
    var position: Double
    @Binding var draft: Double?
    /// Track the mouse with AppKit instead of a SwiftUI drag gesture. Used above the lock screen,
    /// where the window never becomes key.
    var tracksMouseDirectly = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var duration: Double {
        desk.track.duration.isFinite ? max(0,desk.track.duration) : 0
    }
    private var progress: Double {
        guard duration > 0 else {return 0}
        let position = draft ?? position
        return position.isFinite ? min(1,max(0,position/duration)) : 0
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment:.leading) {
                Capsule().fill(tint.opacity(0.13))
                Capsule().fill(tint.opacity(draft == nil ? 0.37 : 0.75))
                    .frame(width:geo.size.width * progress)
            }
            .frame(height:draft == nil ? 5 : 8)
            .frame(maxHeight:.infinity)
            .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:draft != nil)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0).onChanged { value in
                guard !tracksMouseDirectly, duration > 0, geo.size.width > 0 else {return}
                draft = min(1,max(0,value.location.x/geo.size.width)) * duration
            }.onEnded { _ in
                guard !tracksMouseDirectly else {return}
                if let draft { desk.seek(draft) }
                draft = nil
            })
            .overlay {
                if tracksMouseDirectly {
                    MouseScrubArea { fraction in
                        guard duration > 0 else {return}
                        draft = fraction * duration
                    } onEnd: { fraction in
                        guard duration > 0 else {return}
                        desk.seek(fraction * duration)
                        draft = nil
                    }
                }
            }
        }
        .frame(height:17)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(Int(progress * 100)) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: desk.seek(min(duration,position + 5))
            case .decrement: desk.seek(max(0,position - 5))
            @unknown default: break
            }
        }
    }
}


/// Follows a click or drag with AppKit's own event loop. A window above the lock screen is never
/// key, and pulling the drag events directly doesn't depend on SwiftUI's gesture routing.
struct MouseScrubArea: NSViewRepresentable {
    /// Up and down (bottom is 0) instead of left to right.
    var vertical = false
    var onChange: (Double) -> Void
    var onEnd: (Double) -> Void
    /// Scrolling over the area: the change as a fraction of its length, up (or right) positive.
    var onScroll: ((Double) -> Void)? = nil
    /// A sideways two-finger swipe to the left (once per gesture). When set, sideways scrolling
    /// no longer changes the level, and a swipe to the right does nothing.
    var onSwipeLeft: (() -> Void)? = nil

    func makeNSView(context: Context) -> TrackingView { TrackingView() }

    func updateNSView(_ view: TrackingView,context: Context) {
        view.vertical = vertical
        view.onChange = onChange
        view.onEnd = onEnd
        view.onScroll = onScroll
        view.onSwipeLeft = onSwipeLeft
    }

    final class TrackingView: NSView {
        var vertical = false
        var onChange: ((Double) -> Void)?
        var onEnd: ((Double) -> Void)?
        var onScroll: ((Double) -> Void)?
        var onSwipeLeft: (() -> Void)?
        private var sideways: CGFloat = 0
        private var swiped = false

        override func scrollWheel(with event: NSEvent) {
            guard let onScroll else {super.scrollWheel(with:event);return}
            // Physical direction, whatever the natural scrolling setting: up is positive, and
            // sideways, fingers moving left is positive.
            let flip: CGFloat = event.isDirectionInvertedFromDevice ? -1 : 1
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) {sideways = 0;swiped = false}
            if let onSwipeLeft,abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
                // Momentum after a swipe is ignored; so is a swipe to the right.
                guard event.momentumPhase.isEmpty,!swiped else {return}
                sideways += event.scrollingDeltaX * flip
                if sideways > (event.hasPreciseScrollingDeltas ? 24 : 1) {
                    swiped = true
                    onSwipeLeft()
                }
                return
            }
            let delta = (abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : -event.scrollingDeltaX) * flip
            guard delta != 0 else {return}
            // Trackpads report points: about a screen's worth of travel spans the range. A mouse
            // wheel reports lines: each notch is one key press's step (1/16).
            onScroll(event.hasPreciseScrollingDeltas ? Double(delta) / 300 : Double(delta.sign == .minus ? -1 : 1) / 16)
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            var fraction = self.fraction(event)
            onChange?(fraction)
            while let next = window?.nextEvent(matching:[.leftMouseDragged,.leftMouseUp],
                                               until:.distantFuture,inMode:.eventTracking,dequeue:true) {
                fraction = self.fraction(next)
                if next.type == .leftMouseUp { break }
                onChange?(fraction)
            }
            onEnd?(fraction)
        }

        private func fraction(_ event: NSEvent) -> Double {
            let point = convert(event.locationInWindow,from:nil)
            if vertical {
                guard bounds.height > 0 else {return 0}
                let y = isFlipped ? bounds.height - point.y : point.y
                return min(1,max(0,Double(y / bounds.height)))
            }
            guard bounds.width > 0 else {return 0}
            return min(1,max(0,Double(point.x / bounds.width)))
        }
    }
}
