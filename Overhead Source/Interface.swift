import SwiftUI
import Intents

let mint = Color(red:0.56,green:0.88,blue:0.77)

/// Covers aren't always square: videos, shows and films come with wide stills, tall posters and
/// title banners. They're shown whole, at their own proportions.
enum CoverShape {
    /// Width over height. Album covers that are a few pixels off square count as square.
    static func ratio(_ image: NSImage?) -> CGFloat {
        guard let size = image?.size,size.width > 0,size.height > 0 else {return 1}
        let ratio = size.width / size.height
        return abs(ratio - 1) < 0.05 ? 1 : ratio
    }

    /// The size for a cover where a square one would be `side` points: about the same area, so a
    /// wide or tall one looks as big, within the room there is.
    static func size(_ image: NSImage?,side: CGFloat,maxWidth: CGFloat,maxHeight: CGFloat) -> CGSize {
        let ratio = ratio(image)
        guard ratio != 1 else {return CGSize(width:side,height:side)}
        let width = min(side * ratio.squareRoot(),maxWidth,maxHeight * ratio)
        return CGSize(width:width,height:width / ratio)
    }

    /// Whether the cover can fill the screen without losing most of the picture.
    static func fillsScreen(_ image: NSImage?) -> Bool { (0.9...2.2).contains(ratio(image)) }
}

/// The song's cover, whole and at its own proportions, in the middle of the space it's given.
struct Cover: View {
    var image: NSImage?
    var cornerRadius: CGFloat = 12
    var placeholderFont: Font = .largeTitle

    var body: some View {
        // Covers of one shape cover each other as they crossfade; otherwise the old one fades out.
        Crossfade(image,dissolves:{CoverShape.ratio($0) != CoverShape.ratio($1)}) { image in
            Color.clear
                .aspectRatio(CoverShape.ratio(image),contentMode:.fit)
                .overlay {
                    if let image {
                        ZStack {
                            // Shows only through see-through pictures, such as title logos.
                            Color(white:0.16)
                            Image(nsImage:image).resizable().interpolation(.high).scaledToFill()
                        }
                    } else {
                        ZStack {
                            LinearGradient(colors:[Color(red:0.11,green:0.28,blue:0.26),Color(red:0.27,green:0.25,blue:0.38)],startPoint:.topLeading,endPoint:.bottomTrailing)
                            Image(systemName:"waveform.path").font(placeholderFont).foregroundStyle(mint)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius:cornerRadius))
        }
    }
}

/// A cover sized by its shape: `side` for a square one, and as large to the eye for others.
struct SizedCover: View {
    var image: NSImage?
    var side: CGFloat
    /// The most room a wide or tall cover may take (a square's side unless given).
    var maxWidth: CGFloat? = nil
    var maxHeight: CGFloat? = nil
    var cornerRadius: CGFloat = 12
    var placeholderFont: Font = .largeTitle

    var body: some View {
        let size = CoverShape.size(image,side:side,maxWidth:maxWidth ?? side,maxHeight:maxHeight ?? side)
        // Corners in proportion to the shorter side, so a slim cover doesn't turn into a pill.
        Cover(image:image,cornerRadius:cornerRadius * min(1,min(size.width,size.height) / max(1,side)),placeholderFont:placeholderFont)
            .frame(width:size.width,height:size.height)
            .animation(.easeInOut(duration:Crossfade<EmptyView>.duration),value:CoverShape.ratio(image))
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
    /// Whether the new cover leaves some of the old one uncovered, so the old one fades out instead.
    private let dissolves: (_ old: NSImage?,_ new: NSImage?) -> Bool
    @State private var shown: NSImage?
    @State private var generation = 0

    init(_ image: NSImage?,dissolves: @escaping (NSImage?,NSImage?) -> Bool = {_,_ in false},@ViewBuilder content: @escaping (NSImage?) -> Content) {
        self.image = image
        self.dissolves = dissolves
        self.content = content
        _shown = State(initialValue:image)
    }

    var body: some View {
        ZStack {
            content(shown)
                .id(generation)
                .zIndex(Double(generation))
                .transition(.asymmetric(insertion:.opacity,
                                        removal:.opacity.animation(dissolves(shown,image) ? .easeInOut(duration:Self.duration)
                                                                   : .linear(duration:0.01).delay(Self.duration))))
        }
        .onChange(of:image.map(ObjectIdentifier.init)) {
            withAnimation(.easeInOut(duration:Self.duration)) {
                shown = image
                generation += 1
            }
        }
    }
}
