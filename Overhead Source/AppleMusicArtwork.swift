import AppKit
import AVFoundation
import SwiftUI

/// Full-screen album covers for the lock screen background: a large copy of the cover from Apple
/// Music, and its animated ("motion") version when Apple Music has one.
///
/// The album is found with Apple's public iTunes Search API (artist and album, or artist and title
/// when the player gives no album), so it works whichever app is playing. The animated cover is
/// listed on the album's public music.apple.com page as a streaming (HLS) video. Only the artist,
/// album and song names are sent, and only while the background is showing.
@MainActor
final class AppleMusicArtwork: ObservableObject {
    static let shared = AppleMusicArtwork()

    struct Album: Equatable {
        var key: String
        var cover: NSImage?
        var motion: URL?
    }

    /// The album shown now. Stays on the previous song's until the next one has loaded.
    @Published private(set) var current: Album?
    private var cache: [String: Album] = [:]
    /// Most recent first. Covers are 2000 pixels (about 16 MB each once drawn), so only the last
    /// few albums are kept; older ones are looked up again if they come back.
    private var recent: [String] = []
    private static let keep = 6

    private func remember(_ album: Album,as slot: String) {
        cache[slot] = album
        recent.removeAll {$0 == slot}
        recent.insert(slot,at:0)
        while recent.count > Self.keep {cache.removeValue(forKey:recent.removeLast())}
    }
    private var task: Task<Void,Never>?
    private var requested: String?
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.httpAdditionalHeaders = ["User-Agent":"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"]
        return URLSession(configuration:configuration)
    }()

    static func key(_ track: Track) -> String {
        [track.artist,track.album.isEmpty ? track.title : track.album].map {$0.lowercased()}.joined(separator:"|")
    }

    /// Finds the cover (and the animated cover when `motion` is set) for the track, once per album.
    func request(_ track: Track,motion: Bool) {
        guard !track.artist.isEmpty,!(track.album.isEmpty && track.title.isEmpty) else {return}
        let key = Self.key(track),slot = key + (motion ? "#motion" : "")
        if let cached = cache[slot] {
            if current != cached {current = cached}
            return
        }
        guard requested != slot else {return}
        requested = slot
        task?.cancel()
        task = Task { [weak self] in
            guard let self else {return}
            let album = await self.lookUp(track,key:key,motion:motion)
            guard !Task.isCancelled,let album else {return}
            self.remember(album,as:slot)
            self.current = album
        }
    }

    private func lookUp(_ track: Track,key: String,motion: Bool) async -> Album? {
        let country = (Locale.current.region?.identifier ?? "US").lowercased()
        let byAlbum = !track.album.isEmpty
        var components = URLComponents(string:"https://itunes.apple.com/search")!
        components.queryItems = [
            .init(name:"term",value:"\(track.artist) \(byAlbum ? Self.plainName(track.album) : track.title)"),
            .init(name:"entity",value:byAlbum ? "album" : "song"),
            .init(name:"limit",value:"10"),
            .init(name:"country",value:country),
        ]
        guard let url = components.url,let (data,_) = try? await session.data(from:url),
              let results = (try? JSONSerialization.jsonObject(with:data) as? [String:Any])?["results"] as? [[String:Any]],
              let match = Self.bestMatch(results,artist:track.artist,album:byAlbum ? track.album : nil,title:track.title)
        else {return nil}
        var album = cache[key] ?? cache[key + "#motion"] ?? Album(key:key)
        if album.cover == nil,let small = match["artworkUrl100"] as? String,
           let large = URL(string:small.replacingOccurrences(of:"100x100bb",with:"2000x2000bb")),
           let (imageData,_) = try? await session.data(from:large) {
            album.cover = NSImage(data:imageData)
        }
        if motion,let page = (match["collectionViewUrl"] as? String)?.components(separatedBy:"?").first,
           let pageURL = URL(string:page),let (pageData,_) = try? await session.data(from:pageURL),
           let html = String(data:pageData,encoding:.utf8) {
            album.motion = Self.motionURL(inPage:html)
            // Play one sharp version directly: left to choose, the player starts on a small
            // (486-pixel) version and only steps up later, which looked grainy full screen.
            if let master = album.motion,let (listData,_) = try? await session.data(from:master),
               let list = String(data:listData,encoding:.utf8),let sharp = Self.sharpestVariant(in:list,base:master) {
                album.motion = sharp
            }
        }
        return album
    }

    // MARK: Matching (static, so the self-test can check it)

    /// An album name without edition labels, for searching and comparing.
    nonisolated static func plainName(_ name: String) -> String {
        var name = name
        for suffix in [" - Single"," - EP"] where name.hasSuffix(suffix) {name.removeLast(suffix.count)}
        // "Album (Deluxe Edition)" and "Album [Remastered]" match "Album".
        name = name.replacingOccurrences(of:#"\s*[\(\[][^\)\]]*[\)\]]"#,with:"",options:.regularExpression)
        return name.trimmingCharacters(in:.whitespaces)
    }

    nonisolated static func bestMatch(_ results: [[String:Any]],artist: String,album: String?,title: String) -> [String:Any]? {
        func norm(_ s: String) -> String {
            plainName(s).lowercased().folding(options:[.diacriticInsensitive,.widthInsensitive],locale:nil)
                .replacingOccurrences(of:"’",with:"'")
        }
        let wantArtist = norm(artist)
        let artistMatches = results.filter {
            let name = norm($0["artistName"] as? String ?? "")
            return !name.isEmpty && (name.contains(wantArtist) || wantArtist.contains(name))
        }
        if let album {
            // The exact edition first, then the same album under another edition's name.
            let exact = album.lowercased()
            let want = norm(album)
            return artistMatches.first {($0["collectionName"] as? String ?? "").lowercased() == exact}
                ?? artistMatches.first {norm($0["collectionName"] as? String ?? "") == want}
                ?? artistMatches.first {norm($0["collectionName"] as? String ?? "").hasPrefix(want)}
        }
        let want = norm(title)
        return artistMatches.first {norm($0["trackName"] as? String ?? "") == want}
    }

    /// The square animated cover's video from an album page, if it has one.
    /// From an HLS master playlist: the largest standard-range H.264/HEVC version, at the highest
    /// bitrate up to 16 Mbps (it loops, so the very top bitrate isn't worth downloading).
    nonisolated static func sharpestVariant(in playlist: String,base: URL) -> URL? {
        struct Variant { let size: Int; let bandwidth: Int; let url: URL }
        var variants: [Variant] = []
        let lines = playlist.components(separatedBy:.newlines)
        for (index,line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF:") {
            func value(_ key: String) -> String? {
                guard let range = line.range(of:key + "=") else {return nil}
                let rest = line[range.upperBound...]
                if rest.hasPrefix("\"") {return rest.dropFirst().components(separatedBy:"\"").first}
                return rest.components(separatedBy:",").first
            }
            let codecs = value("CODECS") ?? ""
            guard value("VIDEO-RANGE").map({$0 == "SDR"}) ?? true,
                  codecs.isEmpty || codecs.contains("avc1") || codecs.contains("hvc1"),
                  let resolution = value("RESOLUTION"),let width = Int(resolution.components(separatedBy:"x").first ?? ""),
                  let next = lines.dropFirst(index + 1).first(where:{!$0.isEmpty && !$0.hasPrefix("#")}),
                  let url = URL(string:next.trimmingCharacters(in:.whitespaces),relativeTo:base)?.absoluteURL else {continue}
            variants.append(Variant(size:width,bandwidth:Int(value("BANDWIDTH") ?? "") ?? 0,url:url))
        }
        guard let largest = variants.map(\.size).max() else {return nil}
        let top = variants.filter {$0.size == largest}
        return (top.filter {$0.bandwidth <= 16_000_000}.max {$0.bandwidth < $1.bandwidth} ?? top.min {$0.bandwidth < $1.bandwidth})?.url
    }

    nonisolated static func motionURL(inPage html: String) -> URL? {
        guard let start = html.range(of:"\"videoArtwork\":{") else {return nil}
        let segment = String(html[start.lowerBound...].prefix(8000)).replacingOccurrences(of:"\\u002F",with:"/")
        let from = segment.range(of:"motionDetailSquare")?.lowerBound ?? segment.startIndex
        let rest = segment[from...]
        guard let match = rest.range(of:#"https://[^"\s]+?\.m3u8"#,options:.regularExpression) else {return nil}
        return URL(string:String(rest[match]))
    }
}

/// A silent, looping video filling its frame (cropping as needed). Fades in once the first frame
/// is ready, so the still cover under it shows until then.
struct LoopingVideo: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> LoopingVideoView { LoopingVideoView(url:url) }
    func updateNSView(_ view: LoopingVideoView,context: Context) { view.load(url) }
    static func dismantleNSView(_ view: LoopingVideoView,coordinator: ()) { view.stop() }
}

final class LoopingVideoView: NSView {
    private let playerLayer = AVPlayerLayer()
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var readyObservation: NSKeyValueObservation?
    private var url: URL?

    init(url: URL) {
        super.init(frame:.zero)
        wantsLayer = true
        layer = CALayer()
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.opacity = 0
        layer?.addSublayer(playerLayer)
        load(url)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    func load(_ url: URL) {
        guard url != self.url else {return}
        stop()
        self.url = url
        let player = AVQueuePlayer()
        player.isMuted = true
        // A background on the lock screen must never keep the display awake.
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        looper = AVPlayerLooper(player:player,templateItem:AVPlayerItem(url:url))
        playerLayer.player = player
        readyObservation = playerLayer.observe(\.isReadyForDisplay,options:[.new]) { [weak self] layer,_ in
            guard layer.isReadyForDisplay else {return}
            DispatchQueue.main.async {
                guard let self else {return}
                let fade = CABasicAnimation(keyPath:"opacity")
                fade.fromValue = 0; fade.toValue = 1; fade.duration = 0.6
                self.playerLayer.add(fade,forKey:"fade")
                self.playerLayer.opacity = 1
            }
        }
        self.player = player
        player.play()
    }

    func stop() {
        readyObservation = nil
        player?.pause()
        looper?.disableLooping()
        looper = nil
        player = nil
        playerLayer.player = nil
        playerLayer.opacity = 0
        url = nil
    }
}
