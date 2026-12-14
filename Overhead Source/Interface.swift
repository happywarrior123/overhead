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
