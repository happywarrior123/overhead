import SwiftUI
import Intents

let mint = Color(red:0.56,green:0.88,blue:0.77)
struct Cover: View {
    var image: NSImage?
    var cornerRadius: CGFloat = 12
    var placeholderFont: Font = .largeTitle

    var body: some View {
        Crossfade(image) { image in
            ZStack {
                if let image { Image(nsImage:image).resizable().scaledToFill() }
                else {
                    LinearGradient(colors:[Color(red:0.11,green:0.28,blue:0.26),Color(red:0.27,green:0.25,blue:0.38)],startPoint:.topLeading,endPoint:.bottomTrailing)
                    Image(systemName:"waveform.path").font(placeholderFont).foregroundStyle(mint)
                }
            }
        }
        .aspectRatio(1,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:cornerRadius))
    }
}

/// A song's title or artist that changes smoothly: the old text fades out drifting up a little
/// while the new one fades in from just below, at the covers' pace.
struct SongLine<Content: View>: View {
    private let text: String
    private let alignment: Alignment
    private let content: (String) -> Content

    init(_ text: String,alignment: Alignment = .leading,@ViewBuilder content: @escaping (String) -> Content) {
        self.text = text
        self.alignment = alignment
        self.content = content
    }

    var body: some View {
        ZStack(alignment:alignment) {
            content(text)
                .id(text)
                .transition(.asymmetric(insertion:.opacity.combined(with:.offset(y:5)),
                                        removal:.opacity.combined(with:.offset(y:-5))))
        }
        .animation(.easeInOut(duration:0.45),value:text)
    }
}

/// Pictures made from the last two covers (the old and the new one while they crossfade), so
/// neither is remade on every frame of the fade. Covers are held weakly.
struct CoverMemo<Value> {
    private final class Entry {weak var cover: NSImage?; let value: Value; init(_ cover: NSImage,_ value: Value) {self.cover = cover; self.value = value}}
    private var entries: [Entry] = []

    func value(for cover: NSImage,where matches: (Value) -> Bool = {_ in true}) -> Value? {
        entries.last {$0.cover === cover && matches($0.value)}?.value
    }
    var latest: Value? {entries.last?.value}

    mutating func store(_ value: Value,for cover: NSImage) {
        entries.removeAll {$0.cover == nil || $0.cover === cover}
        entries.append(Entry(cover,value))
        if entries.count > 2 {entries.removeFirst()}
    }
}

/// Draws `content` for an album cover; when the cover changes, the new one fades in over the old,
/// which stays fully shown underneath until it's covered (so nothing dips darker or flashes).
struct Crossfade<Content: View>: View {
    static var duration: Double { 0.6 }
    private let image: NSImage?
    private let content: (NSImage?) -> Content
    @State private var shown: NSImage?
    @State private var generation = 0

    init(_ image: NSImage?,@ViewBuilder content: @escaping (NSImage?) -> Content) {
        self.image = image
        self.content = content
        _shown = State(initialValue:image)
    }

    var body: some View {
        ZStack {
            content(shown)
                .id(generation)
                .zIndex(Double(generation))
                .transition(.asymmetric(insertion:.opacity,
                                        removal:.opacity.animation(.linear(duration:0.01).delay(Self.duration))))
        }
        .onChange(of:image.map(ObjectIdentifier.init)) {
            withAnimation(.easeInOut(duration:Self.duration)) {
                shown = image
                generation += 1
            }
        }
    }
}
struct Stage: View {
    @ObservedObject var m: Desk
    @AppStorage("ambientArt") var ambient = true
    @AppStorage("stageWidgets") var widgets = true
    @AppStorage("focusWidget") private var focusWidget = true
    @AppStorage("stageLyricsLayout") private var lyricsLayout = true
    @AppStorage("stageGlassCard") private var glassCard = true
    @AppStorage("stageCardPosition") private var cardPosition = 0.0
    @AppStorage("stageDepth") private var depth = false
    @AppStorage("animatedArtwork") private var animatedArtwork = true
    @AppStorage("backgroundBlur") private var backgroundBlur = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var splitView: Bool {lyricsLayout && m.lyrics && !m.readingLyrics.isEmpty}
    @StateObject private var motion = MotionPlayer()
    @State private var enlarged = false
    @State private var displayOpen = false

    var body: some View {
        ZStack {
            LinearGradient(colors:[Color(red:0.07,green:0.15,blue:0.16),Color(red:0.13,green:0.10,blue:0.18)],startPoint:.topLeading,endPoint:.bottomTrailing)
            if animatedArtwork && !reduceMotion,motion.clip != nil {
                MotionBackground(player:motion.player).opacity(0.38).ignoresSafeArea()
            } else if ambient,let art = m.artwork {
                GeometryReader { geo in
                    TimelineView(.animation(minimumInterval:1.0/15,paused:!movesArtwork || !m.track.playing)){ctx in
                        let phase = movesArtwork ? ctx.date.timeIntervalSinceReferenceDate / 12 : 0
                        Image(nsImage:art).resizable().scaledToFill()
                            .frame(width:geo.size.width,height:geo.size.height)
                            .scaleEffect(1.14).offset(x:sin(phase)*12,y:cos(phase)*8)
                            .blur(radius:backgroundBlur ? (depth ? 32 : 16) : 0)
                            .opacity(depth ? 0.48 : 0.34)
                    }
                }.clipped()
            }
            GeometryReader { frame in
                ScrollView {
                    VStack(spacing:15) {
                        TimelineView(.periodic(from:.now,by:1)) { timeline in
                            VStack(spacing:0) {
                                Text(timeline.date,format:.dateTime.weekday(.wide).month(.wide).day())
                                    .font(.system(size:16,weight:.semibold))
                                Text(timeline.date,style:.time)
                                    .font(.system(size:64,weight:.semibold,design:.rounded))
                            }.foregroundStyle(.white.opacity(0.9))
                        }
                        if widgets {
                            HStack(spacing:14) {
                                Label(m.power,systemImage:"battery.75percent")
                                if !m.weather.isEmpty {Label(m.weather,systemImage:"cloud")}
                                if focusWidget && m.focus == "On" {Image(systemName:"moon.fill").accessibilityLabel("Focus on")}
                            }.font(.caption).foregroundStyle(.white.opacity(0.72))
                        }
                        if splitView {
                            HStack(alignment:.center,spacing:26) {
                                VStack(spacing:10) {
                                    albumArt(width:min(enlarged ? 310 : 235,(frame.size.width-90)*0.39,max(115,frame.size.height-320)))
                                    if glassCard {
                                        ReferencePlayer(desk:m,card:true)
                                            .frame(width:min(310,(frame.size.width-75)*0.47),height:157)
                                            .padding(.top,max(0,-cardPosition))
                                            .padding(.bottom,max(0,cardPosition))
                                    }
                                }
                                TimelineView(.animation(minimumInterval:0.08,paused:!m.track.playing)) { _ in
                                    lyricColumn(position:m.lyricPosition)
                                }.frame(maxWidth:.infinity,alignment:.leading)
                            }.padding(.horizontal,24)
                        } else {
                            if enlarged {albumArt(width:220)}
                            if glassCard {
                                ReferencePlayer(desk:m,card:true).frame(width:346,height:166)
                                    .padding(.top,max(0,-cardPosition)).padding(.bottom,max(0,cardPosition))
                            }
                            if m.lyrics && !m.lyric.isEmpty {
                                TimelineView(.animation(minimumInterval:0.08,paused:!m.track.playing)) { _ in
                                    let position = m.lyricPosition
                                    let span = m.lyricSpan(at:position)
                                    LyricsView(line:m.lyric(at:position),position:position,start:span?.start,next:span?.next,
                                               syllables:span?.syllables ?? []).lineLimit(2)
                                }
                            }
                        }
                        HStack(spacing:14) {
                            if m.artwork != nil {
                                Button(enlarged ? "Shrink artwork" : "Expand artwork") {
                                    withAnimation(.easeInOut(duration:0.25)){enlarged.toggle()}
                                }
                            }
                            Menu("Display") {
                                Toggle("Ambient artwork",isOn:$ambient)
                                Toggle("Status widgets",isOn:$widgets)
                                Toggle("Side-by-side lyrics",isOn:$lyricsLayout)
                                Toggle("Synchronized lyrics",isOn:$m.lyrics)
                                Button("Choose motion video for album…"){motion.choose(playing:movesArtwork && displayOpen && m.track.playing)}
                                if motion.clip != nil {Button("Remove motion video"){motion.clear()}}
                            }.fixedSize()
                        }
                        if let message = motion.message {
                            Text(message).font(.caption).foregroundStyle(.white.opacity(0.72))
                        }
                    }.padding()
                        .frame(minHeight:frame.size.height)
                        .frame(maxWidth:.infinity)
                }.scrollIndicators(.hidden)
            }
        }.preferredColorScheme(.dark).frame(minWidth:480,minHeight:460)
        .onAppear {
            displayOpen = true
            motion.selectAlbum(m.track.motionAlbum)
            syncMotion()
        }
        .onChange(of:m.track.motionAlbum) { _,album in
            motion.selectAlbum(album)
            syncMotion()
        }
        .onChange(of:m.track.playing) { _,_ in syncMotion() }
        .onChange(of:motion.clip) { _,_ in syncMotion() }
        .onChange(of:animatedArtwork) { _,_ in syncMotion() }
        .onChange(of:reduceMotion) { _,_ in syncMotion() }
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.willCloseNotification)) { note in
            if let window = note.object as? NSWindow, window.title == "Overhead · Listening display" {
                displayOpen = false
                motion.sync(playing:false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didBecomeKeyNotification)) { note in
            if let window = note.object as? NSWindow, window.title == "Overhead · Listening display" {
                displayOpen = true
                syncMotion()
            }
        }
    }

    private var movesArtwork: Bool { animatedArtwork && !reduceMotion }

    private func syncMotion() {
        motion.sync(playing:movesArtwork && displayOpen && m.track.playing)
    }

    private func albumArt(width: CGFloat) -> some View {
        Button { withAnimation(.spring(response:0.28,dampingFraction:0.89)){enlarged.toggle()} } label: {
            Cover(image:m.artwork).frame(width:width,height:width)
                .shadow(color:.black.opacity(depth ? 0.7 : 0),radius:depth ? 26 : 0,y:13)
        }.buttonStyle(.plain)
            .accessibilityLabel(enlarged ? "Shrink artwork" : "Expand artwork")
    }

    private func lyricColumn(position: Double) -> some View {
        VStack(alignment:.leading,spacing:13) {
            ForEach(m.readingLyrics(at:position),id:\.line.at) { item in
                Button {m.seek(item.line.at - m.lyricOffset)} label: {
                    if item.offset == 0 {
                        LyricsView(line:item.line.words,position:position,start:item.line.at,next:m.lyricSpan(at:position)?.next,
                                   syllables:item.line.syllables)
                            .font(.system(size:25,weight:.bold))
                    } else {
                        Text(item.line.words)
                            .font(.system(size:21,weight:.semibold))
                            .foregroundStyle(.white.opacity(abs(item.offset) == 1 ? 0.42 : 0.22))
                    }
                }.buttonStyle(.plain).multilineTextAlignment(.leading).lineLimit(3)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
