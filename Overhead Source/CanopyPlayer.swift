import SwiftUI
import AppKit

enum PlayerAppearance: String, CaseIterable {
    case dark = "Dark", light = "Light", glass = "Liquid Glass"
}

struct AttachedPlayerShape: Shape {
    let attached: Bool
    var shoulder: CGFloat = 12
    var shoulderHeight: CGFloat = 20
    var bottomRadius: CGFloat = 29

    func path(in bounds: CGRect) -> Path {
        let w = bounds.width
        let h = bounds.height
        let shoulder = min(attached ? self.shoulder : 0,w / 10)
        let radius = min(bottomRadius,h / 2,w / 5)
        let shoulderHeight = min(self.shoulderHeight,h - radius)
        let shoulderControl = min(2,shoulderHeight / 4)
        var p = Path()
        if attached {
            p.move(to:.zero)
            p.addQuadCurve(to:CGPoint(x:shoulder,y:shoulderHeight),control:CGPoint(x:shoulder,y:shoulderControl))
            p.addLine(to:CGPoint(x:shoulder,y:h-radius))
        } else {
            p.move(to:CGPoint(x:0,y:radius))
            p.addLine(to:CGPoint(x:0,y:h-radius))
        }
        p.addQuadCurve(to:CGPoint(x:shoulder+radius,y:h),control:CGPoint(x:shoulder,y:h))
        p.addLine(to:CGPoint(x:w-shoulder-radius,y:h))
        p.addQuadCurve(to:CGPoint(x:w-shoulder,y:h-radius),control:CGPoint(x:w-shoulder,y:h))
        if attached {
            p.addLine(to:CGPoint(x:w-shoulder,y:shoulderHeight))
            p.addQuadCurve(to:CGPoint(x:w,y:0),control:CGPoint(x:w-shoulder,y:shoulderControl))
        } else {
            p.addLine(to:CGPoint(x:w,y:radius))
            p.addQuadCurve(to:CGPoint(x:w-radius,y:0),control:CGPoint(x:w,y:0))
            p.addLine(to:CGPoint(x:radius,y:0))
            p.addQuadCurve(to:CGPoint(x:0,y:radius),control:.zero)
        }
        p.closeSubpath()
        return p
    }
}

struct ReferencePlayer: View {
    @ObservedObject var desk: Desk
    var cameraHeight: CGFloat = 0
    var cameraArtworkSide: CGFloat = 48
    var card = false
    var drawsShell = true
    /// Above the macOS lock screen: only playback controls. Settings, the output picker and the
    /// context menu are hidden because their windows can't appear over the lock screen.
    var lockScreen = false
    /// When set, tapping the artwork calls this instead of opening the listening display.
    var onArtworkTap: (() -> Void)?
    /// The artwork is shown large elsewhere, so the small cover in the track row is left out.
    var hidesArtwork = false
    /// Lets the small cover morph into a large one drawn by the parent view.
    var artworkNamespace: Namespace.ID?
    var onNotchTap: (() -> Void)?
    /// The camera's width (in the player's own points), so the Mirror button sits beside it.
    var cameraWidth: CGFloat = 0
    @ObservedObject private var shelf = NotchShelf.shared
    @ObservedObject private var upcoming = UpcomingEvents.shared
    @State private var dropTargeted = false
    @AppStorage("leftPlayerButton") private var shortcut = PlayerShortcut.shuffle
    @AppStorage("theme") private var theme = "Dark"
    @AppStorage("glassTint") private var glassTint = 0.37
    @AppStorage("notchWeather") private var notchWeather = true
    @AppStorage("stageGlassStyle") private var stageGlassStyle = "Frosted"
    @AppStorage("deviceGlyph") private var deviceGlyph = true
    @AppStorage("spatialAccessoryGlyph") private var spatialAccessoryGlyph = false
    @AppStorage("heartSongColor") private var heartSongColor = false
    @AppStorage("explicitTrackTag") private var explicitTrackTag = true
    @AppStorage("explicitSongColor") private var explicitSongColor = false
    @AppStorage("sensorySongColor") private var sensorySongColor = false
    @State private var showOutput = false
    @State private var audioOutputs = [Output]()
    @State private var currentOutput = OutputState()
    @State private var scrubPreview: Double?
    private var appearance: PlayerAppearance { card ? .glass : PlayerAppearance(rawValue:theme) ?? .dark }
    private var hasTrack: Bool { !desk.track.title.isEmpty }
    private var hasLyrics: Bool { !card && desk.lyrics && desk.notchLyrics && hasTrack && !desk.lyric.isEmpty }
    /// The weather page always sits on its sky, so it's drawn light-on-dark in every theme.
    private var onSky: Bool { weatherOpen && desk.forecast != nil }
    private var foreground: Color { appearance == .light && !onSky ? .black : .white }
    private var weatherOpen: Bool { !card && !lockScreen && notchWeather && desk.showingWeather }
    private var mirrorShowing: Bool { desk.mirrorOn && !card && !lockScreen && cameraHeight > 0 }
    private var shelfOpen: Bool { !card && !lockScreen && desk.notchPage == .shelf && desk.notchPages.contains(.shelf) }

    var body: some View {
        let shape = AttachedPlayerShape(attached: !card && cameraHeight > 0)
        VStack(spacing:card || lockScreen ? 8 : 6) {
            if !card,!lockScreen,desk.notchPage == .calendar,desk.notchPages.contains(.calendar) {
                NotchCalendarView(calendar:upcoming,foreground:foreground)
                    .padding(.top,cameraHeight > 0 ? 12 : 0)
            } else if shelfOpen {
                NotchShelfView(shelf:shelf,foreground:foreground,targeted:dropTargeted)
                    .padding(.top,cameraHeight > 0 ? 12 : 0)
            } else if weatherOpen {
                NotchWeatherView(forecast:desk.forecast,status:desk.weather,showPlayer:cameraHeight > 0 ? nil : {desk.showNotchWeather(false)},
                                 openSettings:{desk.onSettings?()},foreground:foreground)
                    .padding(.top,cameraHeight > 0 ? 12 : 0)
            } else if card || desk.mediaPlayer {
                // Beside the mirror the notch is wider, so the song title would sit under the camera:
                // the player moves just below it instead.
                if mirrorShowing {Color.clear.frame(height:14)}
                trackRow
                timeline
                transport
                if let indicator = desk.hud, !card {
                    IndicatorView(indicator:indicator,foreground:foreground,defaultShowName:true,
                                  accent:sensorySongColor && indicator.kind.isSensory ? desk.songColor : nil,
                                  onScrub:card ? nil : desk.scrubNotchLevel)
                        .frame(maxWidth:.infinity)
                } else if hasLyrics {
                    TimelineView(.animation(minimumInterval:0.08,paused:!desk.track.playing)) { _ in
                        let position = desk.lyricPosition
                        let span = desk.lyricSpan(at:position)
                        LyricsView(line:desk.lyric(at:position),position:position,start:span?.start,next:span?.next,syllables:span?.syllables ?? [])
                            .font(.system(size:11,weight:.medium))
                            .foregroundStyle(foreground.opacity(0.64))
                            .lineLimit(1)
                            .frame(maxWidth:.infinity)
                    }
                }
            } else {
                if let indicator = desk.hud {
                    IndicatorView(indicator:indicator,foreground:foreground,defaultShowName:true,
                                  accent:sensorySongColor && indicator.kind.isSensory ? desk.songColor : nil,
                                  onScrub:card ? nil : desk.scrubNotchLevel)
                }
                Button("Settings…") {desk.onSettings?()}.buttonStyle(.plain)
            }
        }
        // Clear of the camera: the song title sits a few points below the notch.
        .padding(.top,card ? 15 : max(12,cameraHeight-10))
        .padding(.horizontal,card ? 26 : 22)
        .padding(.trailing,mirrorShowing ? NotchGeometry.mirrorExtraWidth - 8 : 0)
        .padding(.bottom,card || lockScreen ? 14 : 10)
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        .overlay(alignment:.topTrailing) {
            // The camera mirror, right beside the player.
            if mirrorShowing {
                CameraMirrorPanel(foreground:foreground)
                    .padding(.top,cameraHeight + 6)
                    .padding(.trailing,14)
                    // Grows in from the right just behind the notch widening, and fades out quickly.
                    .transition(.asymmetric(
                        insertion:.opacity.combined(with:.scale(scale:0.88,anchor:.trailing))
                            .animation(.spring(duration:0.42,bounce:0.1).delay(0.06)),
                        removal:.opacity.combined(with:.scale(scale:0.94,anchor:.trailing)).animation(.easeInOut(duration:0.26))))
            }
        }
        .foregroundStyle(foreground)
        .background { if drawsShell {backdrop(shape)} }
        .clipShape(drawsShell ? AnyShape(shape) : AnyShape(Rectangle()))
        .overlay(alignment:.top) {
            if cameraHeight > 0 {
                Button { onNotchTap?() } label: {
                    Color.clear.frame(width:110,height:8).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top,cameraHeight)
                .accessibilityLabel(desk.notchPinned ? "Close notch" : "Keep notch open")
            }
        }
        // Files dragged onto the open notch go on the shelf.
        .onChange(of:dropTargeted) { _,targeted in if targeted {desk.showNotchPage(.shelf)} }
        .onDrop(of:card || lockScreen ? [] : [.fileURL],isTargeted:$dropTargeted) { providers in
            NotchShelf.loadURLs(from:providers) { urls in
                if shelf.add(urls) > 0 || !urls.isEmpty {desk.showNotchPage(.shelf)}
            }
            return true
        }
        // Empty space in the open notch is transparent here (the notch draws the shell), so give
        // the whole surface a hit area: a right-click anywhere on it opens the menu.
        .contentShape(Rectangle())
        .contextMenu {
          if !lockScreen {
            if card {
                Button(desk.silenceEnabled ? "Turn Off Silence Mode" : "Turn On Silence Mode") {
                    desk.setSilence(!desk.silenceEnabled)
                }
                Button("Settings…") { desk.onSettings?() }
            } else {
                NotchMenuItems(desk:desk,pinToggle:{onNotchTap?()})
            }
          }
        }
        .environment(\.colorScheme,appearance == .light && !onSky ? .light : .dark)
        .onChange(of:showOutput) { _,value in if !card {desk.notchPopoverOpen = value} }
        .onDisappear {if !card {desk.notchPopoverOpen = false}}
    }

    @ViewBuilder
    private func backdrop(_ shape: AttachedPlayerShape) -> some View {
        switch appearance {
        case .dark:
            shape.fill(.black)
        case .light:
            shape.fill(Color(white:0.97))
        case .glass:
            if card && stageGlassStyle == "Clear" {
                shape.fill(.black.opacity(0.19)).overlay {shape.stroke(.white.opacity(0.14),lineWidth:0.5)}
            } else {
                shape.fill(.ultraThinMaterial)
                    .overlay {shape.fill(.black.opacity(lockScreen ? 0.12 : card ? 0.22 : min(0.85,max(0,glassTint))))}
                    .overlay {if lockScreen {shape.stroke(.white.opacity(0.16),lineWidth:0.6)}}
            }
        }
    }

    private var trackRow: some View {
        HStack(alignment:.center,spacing:14) {
            if !hidesArtwork {
                Button {
                    if let onArtworkTap { onArtworkTap(); return }
                    if !hasTrack && desk.openDefaultPlayer() {}
                    else if !hasTrack && desk.canOpenSpotifyFromPlayer { desk.openSpotify() }
                    // Bring the app that's playing to the front; files Overhead plays itself
                    // open the Listening display instead.
                    else if hasTrack && desk.openPlayingApp() {}
                    else if !card { desk.onStage?() }
                } label: {
                    Cover(image:desk.artwork)
                        .sharedArtwork(artworkNamespace)
                        .frame(width:card ? 56 : cameraArtworkSide,height:card ? 56 : cameraArtworkSide)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(onArtworkTap != nil ? "Enlarge artwork" :
                                    (!hasTrack && desk.defaultPlayerApp != nil ? "Open \(desk.defaultPlayerApp ?? "")" :
                                     !hasTrack && desk.canOpenSpotifyFromPlayer ? "Open Spotify" :
                                        hasTrack ? desk.playingAppName.map {"Open \($0)"} ?? "Album artwork" : "Album artwork"))
                .help(onArtworkTap == nil && hasTrack ? desk.playingAppName.map {"Open \($0)"} ?? "" : "")
            }
            VStack(alignment:.leading,spacing:2) {
                HStack(spacing:4) {
                    SongLine(hasTrack ? desk.track.title : "Nothing playing") {
                        Text($0).font(.system(size:13,weight:.semibold)).lineLimit(1)
                    }
                    if explicitTrackTag,desk.spotify.explicit == true {
                        Image(systemName:"e.square.fill")
                            .font(.system(size:10,weight:.medium))
                            .foregroundStyle(explicitSongColor ? desk.songColor ?? foreground.opacity(0.65) : foreground.opacity(0.65))
                            .accessibilityLabel("Explicit")
                    }
                }
                SongLine(hasTrack ? desk.track.artist : desk.source == "Automatic" ? desk.defaultPlayerApp ?? desk.source : desk.source) {
                    Text($0).font(.system(size:11,weight:.medium)).lineLimit(1)
                }
                    // On the lock screen the artist takes the song's color, as in Canopy.
                    .foregroundStyle(lockScreen ? desk.songColor ?? foreground.opacity(0.6) : foreground.opacity(0.45))
            }
            .frame(maxWidth:.infinity,alignment:.leading)
            .padding(.top,cameraHeight > 0 ? 17 : 0)
            NotchMeter(playing:desk.track.playing,tint:foreground.opacity(0.55),
                       live:desk.waveformActive ? desk.audioMeter : nil)
        }
    }

    private func timestamp(_ value: Double) -> String {
        guard value.isFinite, value >= 0, value < Double(Int32.max) else {return "0:00"}
        let total = Int(value)
        return "\(total / 60):\(String(format:"%02d",total % 60))"
    }

    private var timeline: some View {
        TimelineView(.animation(minimumInterval:0.05,paused:!desk.track.playing)) { _ in
            let position = desk.playbackPosition
            HStack(spacing:9) {
                Text(timestamp(scrubPreview ?? position)).frame(width:28,alignment:.leading)
                PlaybackScrubber(desk:desk,tint:foreground,position:position,draft:$scrubPreview,tracksMouseDirectly:lockScreen)
                Text(timestamp(desk.track.duration)).frame(width:28,alignment:.trailing)
            }
            .font(.system(size:10,weight:.medium).monospacedDigit())
            .foregroundStyle(foreground.opacity(0.43))
            .frame(height:17)
        }
    }

    private var transport: some View {
        HStack(spacing:0) {
            HStack(spacing:3) {
                if lockScreen {
                    // Settings can't open over the lock screen, so this slot turns lyrics on and off.
                    Button {desk.lyrics.toggle()} label: {
                        sideIcon(desk.lyrics ? "quote.bubble.fill" : "quote.bubble",
                                 tint:desk.lyrics ? foreground : foreground.opacity(0.57))
                    }
                    .accessibilityLabel(desk.lyrics ? "Hide lyrics" : "Show lyrics")
                    .accessibilityAddTraits(desk.lyrics ? .isSelected : [])
                } else if card {
                    Button {desk.onSettings?()} label: {
                        sideIcon("ellipsis",tint:foreground.opacity(0.57))
                    }
                    .accessibilityLabel("Settings")
                    .help("Settings")
                }
                if shortcut.hasSideIcon {
                    let active = shortcut.isToggled(in:desk)
                    Button {shortcut.activate(desk)} label: {
                        let activeColor = shortcut == .heart ? (heartSongColor ? desk.songColor ?? .pink : .pink) : .green
                        sideIcon(shortcut == .heart && active ? "heart.fill"
                                 : shortcut == .repeatTrack && desk.track.repeatsOne ? "repeat.1" : shortcut.icon,
                                 tint:active ? activeColor : foreground.opacity(0.76))
                    }
                    .accessibilityLabel(shortcut.rawValue)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .help(shortcut == .heart && desk.spotify.connected ? "Spotify Liked Songs" : shortcut.rawValue)
                    .disabled(!shortcut.isAvailable(for:desk.track) || (shortcut == .heart && !desk.spotifyHeartReady))
                }
            }
            .frame(width:51,alignment:.leading)
            Spacer(minLength:4)
            Button {desk.control("previous track")} label: {icon("backward.fill",size:18)}
                .accessibilityLabel("Previous track")
                .disabled(!PlayerShortcut.previous.isAvailable(for:desk.track))
            Spacer(minLength:5)
            Button {
                if hasTrack {desk.control("playpause")}
                else if desk.canStartDefaultPlayer {desk.startDefaultPlayer()}
                else if desk.canOpenSpotifyFromPlayer {desk.openSpotify()}
            } label: {icon(desk.track.playing ? "pause.fill" : "play.fill",size:25)}
                .accessibilityLabel(desk.track.playing ? "Pause" : hasTrack ? "Play" :
                                    desk.defaultPlayerApp.map {"Play in \($0)"} ?? (desk.canResumeFromPlayer ? "Play" : "Open Spotify"))
                .disabled(!hasTrack && !desk.canStartDefaultPlayer && !desk.canOpenSpotifyFromPlayer)
            Spacer(minLength:5)
            Button {desk.control("next track")} label: {icon("forward.fill",size:18)}
                .accessibilityLabel("Next track")
                .disabled(!(desk.track.source == "Spotify" || desk.track.usesSystemControls))
            Spacer(minLength:4)
            if lockScreen {
                // The output picker can't open over the lock screen; this slot enlarges the artwork.
                Button {onArtworkTap?()} label: {
                    Image(systemName:hidesArtwork ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size:14,weight:.semibold))
                        .foregroundStyle(foreground.opacity(0.7))
                        .frame(width:28,height:36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hidesArtwork ? "Shrink artwork" : "Enlarge artwork")
                .frame(width:51,alignment:.trailing)
            } else if !card {
                // The output picker lives in the notch's right-click menu.
                Color.clear.frame(width:51,height:36)
            } else {
            Button {
                audioOutputs = outputs()
                currentOutput = OutputState()
                showOutput.toggle()
            } label: {
                AccessoryGlyph(symbol:outputIcon,spatial:spatialAccessoryGlyph,
                               fallback:foreground.opacity(0.45))
                    .frame(width:28,height:36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Audio output")
            .frame(width:51,alignment:.trailing)
            .popover(isPresented:$showOutput,arrowEdge:.bottom) {
                VStack(alignment:.leading,spacing:9) {
                    Text("Audio Output").font(.headline)
                    if audioOutputs.isEmpty {Text("No audio outputs available").foregroundStyle(.secondary)}
                    ForEach(audioOutputs) { output in
                        Button {
                            if route(output.id) {currentOutput = OutputState(); showOutput = false}
                            else {desk.message = "Could not switch the audio output."}
                        } label: {
                            HStack {
                                Text(output.name)
                                Spacer(minLength:10)
                                if currentOutput.id == output.id {Image(systemName:"checkmark")}
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if !desk.message.isEmpty {Text(desk.message).font(.caption).foregroundStyle(.secondary)}
                }.padding(14).frame(minWidth:200)
            }
            }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onAppear {currentOutput = OutputState()}
    }

    private var outputIcon: String {
        deviceGlyph ? outputGlyph(for:desk.audioOutputName.isEmpty ? currentOutput.name : desk.audioOutputName) : "headphones"
    }

    private func icon(_ name: String,size: CGFloat) -> some View {
        Image(systemName:name).font(.system(size:size,weight:.semibold))
            .frame(width:35,height:37).contentShape(Rectangle())
    }

    private func sideIcon(_ name: String,tint: Color) -> some View {
        Image(systemName:name).font(.system(size:14,weight:.semibold))
            .foregroundStyle(tint)
            .frame(width:24,height:36).contentShape(Rectangle())
    }
}


extension View {
    /// Joins the artwork morph between the player's small cover and an enlarged cover.
    @ViewBuilder
    func sharedArtwork(_ namespace: Namespace.ID?) -> some View {
        if let namespace { matchedGeometryEffect(id:"artwork",in:namespace) } else { self }
    }
}
