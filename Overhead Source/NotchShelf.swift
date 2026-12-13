import AppKit
import SwiftUI
import UniformTypeIdentifiers
import QuickLookThumbnailing

enum NotchPage: String, CaseIterable, Identifiable {
    case player, weather, calendar, shelf
    var id: String { rawValue }
    var title: String {
        switch self {
        case .player: "Now Playing"
        case .weather: "Weather"
        case .calendar: "Upcoming"
        case .shelf: "Shelf"
        }
    }
    var icon: String {
        switch self {
        case .player: "music.note"
        case .weather: "cloud.sun.fill"
        case .calendar: "calendar"
        case .shelf: "tray.fill"
        }
    }
}

/// Files dropped on the notch, kept until removed (also across launches). The shelf only
/// remembers where each file is; it never copies or moves anything.
final class NotchShelf: ObservableObject {
    static let shared = NotchShelf()
    static let defaultsKey = "shelfItems"
    static let limit = 40

    @Published private(set) var items: [URL] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        items = (defaults.stringArray(forKey:Self.defaultsKey) ?? []).map {URL(fileURLWithPath:$0)}
        prune()
    }

    private let defaults: UserDefaults

    /// Adds files (folders too), skipping ones already on the shelf. Returns how many were added.
    @discardableResult func add(_ urls: [URL]) -> Int {
        var known = Set(items.map(\.standardizedFileURL.path))
        var added = 0
        for url in urls where url.isFileURL {
            let path = url.standardizedFileURL.path
            guard FileManager.default.fileExists(atPath:path),known.insert(path).inserted else {continue}
            items.append(URL(fileURLWithPath:path))
            added += 1
        }
        if items.count > Self.limit {items.removeFirst(items.count - Self.limit)}
        if added > 0 {save()}
        return added
    }

    func remove(_ url: URL) {
        items.removeAll {$0.standardizedFileURL.path == url.standardizedFileURL.path}
        save()
    }

    func clear() {items = [];save()}

    /// Drops files that were moved, renamed or deleted since they were shelved (dragging a file
    /// out of the shelf into another folder on the same disk moves it).
    func prune() {
        let kept = items.filter {FileManager.default.fileExists(atPath:$0.path)}
        if kept.count != items.count {items = kept;save()}
    }

    private func save() {defaults.set(items.map(\.path),forKey:Self.defaultsKey)}

    /// File URLs from a drop.
    nonisolated static func loadURLs(from providers: [NSItemProvider],completion: @escaping @MainActor ([URL]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var urls = [URL]()
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            _ = provider.loadObject(ofClass:URL.self) { url,_ in
                if let url {lock.lock();urls.append(url);lock.unlock()}
                group.leave()
            }
        }
        group.notify(queue:.main) {MainActor.assumeIsolated {completion(urls)}}
    }

    /// Whether a drag in progress carries files (read from the system drag pasteboard).
    nonisolated static func dragCarriesFiles() -> Bool {
        NSPasteboard(name:.drag).canReadObject(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true])
    }
}

/// The shelf page of the open notch: dropped files in a row, ready to drag out again.
struct NotchShelfView: View {
    /// How many files fit across the open notch before the row scrolls.
    static let visibleTiles = 4
    @ObservedObject var shelf: NotchShelf
    let foreground: Color
    var targeted = false

    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:8) {
                Text(shelf.items.isEmpty ? "Shelf" : "Shelf · \(shelf.items.count) \(shelf.items.count == 1 ? "item" : "items")")
                    .font(.system(size:11,weight:.semibold)).foregroundStyle(foreground.opacity(0.6))
                Spacer()
                if !shelf.items.isEmpty {
                    Button {share(shelf.items,service:.sendViaAirDrop)} label: {Image(systemName:"square.and.arrow.up")}
                    .help("AirDrop All")
                    .accessibilityLabel("AirDrop all")
                    Button {shelf.clear()} label: {Image(systemName:"xmark.circle.fill")}
                        .help("Clear Shelf")
                        .accessibilityLabel("Clear shelf")
                }
            }
            .buttonStyle(.plain)
            .font(.system(size:12,weight:.semibold))
            .foregroundStyle(foreground.opacity(0.7))
            if shelf.items.isEmpty {
                dropZone
            } else {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:6) {
                        ForEach(shelf.items,id:\.self) { url in
                            ShelfTile(url:url,foreground:foreground,shelf:shelf)
                                .transition(.opacity.combined(with:.scale(scale:0.7)))
                        }
                        if targeted {
                            RoundedRectangle(cornerRadius:12,style:.continuous)
                                .strokeBorder(style:StrokeStyle(lineWidth:1.5,dash:[5,4]))
                                .foregroundStyle(Color.accentColor)
                                .frame(width:62,height:70)
                                .overlay(Image(systemName:"plus").font(.system(size:16,weight:.semibold)).foregroundStyle(Color.accentColor))
                                .transition(.opacity.combined(with:.scale(scale:0.85)))
                        }
                    }
                    .animation(.spring(response:0.32,dampingFraction:0.9),value:shelf.items)
                    .animation(.easeInOut(duration:0.22),value:targeted)
                }
                .frame(height:72)
            }
        }
        .onAppear {shelf.prune()}
    }

    private var dropZone: some View {
        RoundedRectangle(cornerRadius:14,style:.continuous)
            .strokeBorder(style:StrokeStyle(lineWidth:1.5,dash:[6,5]))
            .foregroundStyle(targeted ? Color.accentColor : foreground.opacity(0.25))
            .background(RoundedRectangle(cornerRadius:14,style:.continuous).fill(targeted ? Color.accentColor.opacity(0.14) : .clear))
            .overlay {
                VStack(spacing:4) {
                    Image(systemName:targeted ? "tray.and.arrow.down.fill" : "tray.and.arrow.down")
                        .font(.system(size:20,weight:.medium))
                    Text(targeted ? "Drop to add to the shelf" : "Drop files here to keep them handy")
                        .font(.system(size:11,weight:.medium))
                }
                .foregroundStyle(targeted ? Color.accentColor : foreground.opacity(0.5))
            }
            .frame(height:70)
    }
}

/// Shares files with a system service (AirDrop), or opens the share menu when it isn't available.
@MainActor func share(_ urls: [URL],service: NSSharingService.Name) {
    if let service = NSSharingService(named:service),service.canPerform(withItems:urls) {
        service.perform(withItems:urls)
    } else {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}

private struct ShelfTile: View {
    let url: URL
    let foreground: Color
    @ObservedObject var shelf: NotchShelf
    @State private var thumbnail: NSImage?
    @State private var hovering = false

    var body: some View {
        VStack(spacing:4) {
            Image(nsImage:thumbnail ?? NSWorkspace.shared.icon(forFile:url.path))
                .resizable().interpolation(.high).scaledToFit()
                .frame(width:40,height:40)
                .shadow(color:.black.opacity(0.25),radius:2,y:1)
            Text(url.lastPathComponent)
                .font(.system(size:9.5,weight:.medium))
                .foregroundStyle(foreground.opacity(0.85))
                .lineLimit(2).multilineTextAlignment(.center).truncationMode(.middle)
                .frame(width:58,height:24,alignment:.top)
        }
        .padding(.top,4)
        .frame(width:62,height:70)
        .background(RoundedRectangle(cornerRadius:12,style:.continuous).fill(foreground.opacity(hovering ? 0.12 : 0.06)))
        .overlay(alignment:.topTrailing) {
            if hovering {
                Button {withAnimation(.spring(response:0.32,dampingFraction:0.9)) {shelf.remove(url)}} label: {
                    Image(systemName:"xmark.circle.fill").font(.system(size:12)).symbolRenderingMode(.hierarchical)
                }
                .buttonStyle(.plain).foregroundStyle(foreground).padding(2)
                .accessibilityLabel("Remove \(url.lastPathComponent) from the shelf")
            }
        }
        .contentShape(Rectangle())
        .onHover {hovering = $0}
        .onTapGesture(count:2) {NSWorkspace.shared.open(url)}
        .onDrag {
            NSItemProvider(contentsOf:url) ?? NSItemProvider()
        }
        .help(url.path)
        .contextMenu {
            Button("Open") {NSWorkspace.shared.open(url)}
            Button("Show in Finder") {NSWorkspace.shared.activateFileViewerSelecting([url])}
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([url as NSURL])
            }
            Button("AirDrop") {share([url],service:.sendViaAirDrop)}
            Divider()
            Button("Remove from Shelf") {shelf.remove(url)}
        }
        .accessibilityElement(children:.combine)
        .accessibilityLabel(url.lastPathComponent)
        .task(id:url) {thumbnail = await Self.thumbnail(url)}
    }

    /// A Quick Look preview (photos, PDFs, documents); the Finder icon until it arrives or if none.
    static func thumbnail(_ url: URL) async -> NSImage? {
        let request = QLThumbnailGenerator.Request(fileAt:url,size:CGSize(width:80,height:80),
                                                   scale:NSScreen.main?.backingScaleFactor ?? 2,representationTypes:.thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for:request).nsImage
    }
}

/// The Mirror button, right of the camera: shows or hides a small live view of yourself.
struct NotchMirrorButton: View {
    @ObservedObject var desk: Desk
    let foreground: Color
    var width: CGFloat = 22

    var body: some View {
        Button {
            desk.setMirror(!desk.mirrorOn)
        } label: {
            Image(systemName:desk.mirrorOn ? "web.camera.fill" : "web.camera")
                .font(.system(size:10.5,weight:.semibold))
                .frame(width:width,height:18)
                .background(Capsule().fill(foreground.opacity(desk.mirrorOn ? 0.18 : 0)))
                .foregroundStyle(desk.mirrorOn ? Color.green : foreground.opacity(0.45))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(desk.mirrorOn ? "Hide Mirror" : "Show Mirror")
        .accessibilityLabel(desk.mirrorOn ? "Hide mirror" : "Show mirror")
    }
}

/// Dragging files toward the notch opens it on the shelf, ready for the drop.
extension Delegate {
    /// What the drag under way is, decided once at its first movement: mouse-drag events arrive
    /// many times a second from every app, so most are dismissed with one comparison.
    enum FileDrag { case undecided, files, other }

    func watchFileDrags() {
        let handle: (NSEvent) -> Void = { [weak self] event in
            guard let self else {return}
            switch event.type {
            case .leftMouseDown:
                self.dragChangeCount = NSPasteboard(name:.drag).changeCount
                self.fileDrag = .undecided
            case .leftMouseDragged: self.fileDragMoved(to:NSEvent.mouseLocation)
            default: self.fileDragEnded()
            }
        }
        let events: NSEvent.EventTypeMask = [.leftMouseDown,.leftMouseDragged,.leftMouseUp]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching:events,handler:handle) {dragMonitors.append(monitor)}
        if let monitor = NSEvent.addLocalMonitorForEvents(matching:events,handler:{handle($0);return $0}) {dragMonitors.append(monitor)}
    }

    /// The area around the closed notch that a file drag has to reach to open the shelf.
    var shelfDragZone: NSRect? {
        activationRegion.map {$0.bounds.insetBy(dx:-50,dy:-36)}
    }

    func fileDragMoved(to point: NSPoint) {
        if fileDrag == .undecided {
            // A new drag since the button went down, carrying files (not text, or a window move).
            let pasteboard = NSPasteboard(name:.drag)
            guard pasteboard.changeCount != dragChangeCount else {return}
            let enabled = m.notchPages.contains(.shelf) && UserDefaults.standard.object(forKey:"shelfOpensOnDrag") as? Bool ?? true
            fileDrag = enabled && NotchShelf.dragCarriesFiles() ? .files : .other
        }
        guard fileDrag == .files else {return}
        if presentation == .closed {
            guard shelfDragZone?.contains(point) == true else {return}
            shelfOpenedByDrag = m.notchPage
            m.notchPage = .shelf
            setPresentation(.hover)
        } else if shelfOpenedByDrag != nil,presentation == .hover,!openBeyondNotch.insetBy(dx:-40,dy:-40).contains(point) {
            // Dragged away again without dropping.
            fileDragEnded(cancelled:true)
        } else if m.notchPage != .shelf,openBeyondNotch.contains(point) {
            m.showNotchPage(.shelf)
        }
    }

    func fileDragEnded(cancelled: Bool = false) {
        if !cancelled {fileDrag = .other}
        guard let previous = shelfOpenedByDrag else {return}
        shelfOpenedByDrag = nil
        // Dropped on the notch: stay on the shelf. Otherwise close and go back.
        if !cancelled,openBeyondNotch.contains(NSEvent.mouseLocation) {return}
        if presentation == .hover {setPresentation(.closed)}
        m.notchPage = previous
    }
}
