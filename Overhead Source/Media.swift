import AppKit
import AVFoundation
import Combine

struct Track: Equatable {
    var title = "", artist = "", album = "", source = ""
    var position = 0.0, duration = 0.0
    var playing = false
    var cover = ""
    var spotifyID = ""
    var shuffling: Bool?
    var repeating: Bool?
    /// Apple Music's repeat-one mode (repeating is also true).
    var repeatsOne = false
    /// Bundle identifier when the track comes from the system Now Playing session.
    var app = ""
    /// Identifies artwork supplied by the system Now Playing session instead of a URL.
    var artworkKey = ""
    var identity: [String] { [source, artist, album, title] }
    /// Controlled through system Now Playing commands rather than AppleScript or the extension.
    var usesSystemControls: Bool { !app.isEmpty }
    /// A song, rather than a video, podcast or audiobook. Music apps count unless they say it's an
    /// episode; video, podcast and book apps don't; anything else (a browser tab, another app)
    /// counts when it names an album, as music players do and video sites don't.
    var isMusic: Bool {
        if spotifyID.hasPrefix("spotify:episode:") || spotifyID.hasPrefix("spotify:show:") {return false}
        let bundle = app.isEmpty ? ["Spotify":"com.spotify.client",AppleMusic.source:AppleMusic.bundle][source] ?? "" : app
        if Self.musicApps.contains(bundle) {return true}
        if Self.otherMediaApps.contains(bundle) {return false}
        return !album.trimmingCharacters(in:.whitespaces).isEmpty
    }
    static let musicApps: Set<String> = ["com.spotify.client",AppleMusic.bundle,"com.apple.iTunes","com.tidal.desktop",
                                         "com.deezer.deezer-desktop","com.amazon.music","com.coppertino.Vox","com.sonos.macController2"]
    static let otherMediaApps: Set<String> = ["com.apple.podcasts","com.apple.TV","com.apple.QuickTimePlayerX","com.apple.iBooksX",
                                              "com.apple.audible","com.colliderli.iina","org.videolan.vlc","com.firecore.infuse",
                                              "com.netflix.Netflix","com.pocketcasts.mac","au.com.shiftyjelly.PocketCasts","com.overcast.macos"]
    var motionAlbum: String {
        guard !album.isEmpty else {return ""}
        return [source,album,cover.isEmpty ? artist : cover].joined(separator:"\u{001F}")
    }
}

/// Without the system Now Playing session: the source that's playing, else the first one with a
/// song loaded (Spotify, then Apple Music, then the browser).
func pickActiveTrack(spotify: Track,music: Track? = nil,browser: Track?) -> Track {
    let candidates = [spotify,music ?? Track(),browser ?? Track()]
    return candidates.first {$0.playing} ?? candidates.first {!$0.title.isEmpty} ?? Track()
}

/// Automatic with a system Now Playing session: the session's app, unless it's paused while
/// another source is playing (a player macOS didn't register, like a web player read through the
/// browser extension). Then whatever plays now wins.
func pickAutomaticTrack(session: Track,others: [Track]) -> Track {
    guard !session.playing,let playing = others.first(where:{$0.playing && !$0.title.isEmpty}) else {return session}
    return playing
}

struct PlaybackClock {
    private(set) var anchor = ProcessInfo.processInfo.systemUptime

    mutating func receiveSample(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        anchor = time
    }

    /// Where the song is now: the last reported position, run forward while it plays. `limit` is
    /// how far to run ahead without a new report; it must outlast the gap between reads, or the
    /// progress bar and lyrics stop until the player next reports (players that push changes are
    /// only read every 15 seconds).
    func position(for track: Track, at time: TimeInterval = ProcessInfo.processInfo.systemUptime,
                  limit: TimeInterval = 2.75) -> Double {
        guard track.position.isFinite else {return 0}
        let elapsed = track.playing ? max(0,min(limit,time-anchor)) : 0
        let position = max(0,track.position+elapsed)
        return track.duration.isFinite && track.duration > 0 ? min(track.duration,position) : position
    }
}

let equalizerFrequencies = [50,120,1000,3500,8000]
let equalizerLabels = ["Sub","Low","Mid","Pres","Air"]

final class LocalPlayer {
    let engine = AVAudioEngine(), node = AVAudioPlayerNode(), eq = AVAudioUnitEQ(numberOfBands: equalizerFrequencies.count)
    var file: AVAudioFile?, offset: AVAudioFramePosition = 0
    var sequence = 0, looping = false
    init() {
        engine.attach(node); engine.attach(eq)
        for (band, hz) in zip(eq.bands, equalizerFrequencies) {
            band.filterType = .parametric; band.frequency = Float(hz)
            band.bandwidth = 1.5; band.bypass = false
        }
    }
    func load(_ url: URL) throws {
        let next = try AVAudioFile(forReading: url)
        guard next.length > 0, next.length <= Int64(UInt32.max) else { throw CocoaError(.fileReadTooLarge) }
        sequence += 1; node.stop(); engine.stop()
        engine.disconnectNodeOutput(node); engine.disconnectNodeOutput(eq)
        engine.connect(node, to: eq, format: next.processingFormat)
        engine.connect(eq, to: engine.mainMixerNode, format: next.processingFormat)
        file = next; try engine.start(); seek(0, play: true)
    }
    var seconds: Double {
        guard let f = file else { return 0 }
        let elapsed = node.lastRenderTime.flatMap { node.playerTime(forNodeTime: $0)?.sampleTime } ?? 0
        return Double(offset + elapsed) / f.processingFormat.sampleRate
    }
    var duration: Double { file.map { Double($0.length) / $0.processingFormat.sampleRate } ?? 0 }
    func seek(_ t: Double, play: Bool) {
        guard let f = file else { return }
        sequence += 1; let token = sequence
        node.stop(); offset = min(f.length - 1, max(0, Int64(t * f.processingFormat.sampleRate)))
        node.scheduleSegment(f, startingFrame: offset, frameCount: UInt32(f.length - offset), at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.sequence == token else { return }
                self.seek(0, play: self.looping)
            }
        }
        if play { node.play() }
    }
    func toggle() { if node.isPlaying { node.pause() } else { node.play() } }
}

func readScript(_ script: String) throws -> NSAppleEventDescriptor {
    var error: NSDictionary?
    let result = NSAppleScript(source: script)?.executeAndReturnError(&error)
    if let error { throw NSError(domain: "Automation", code: error[NSAppleScript.errorNumber] as? Int ?? -1,
                                  userInfo: [NSLocalizedDescriptionKey: error[NSAppleScript.errorMessage] as? String ?? "Automation unavailable"]) }
    return result ?? NSAppleEventDescriptor.null()
}

func readSpotifyTrack() throws -> Track {
    let source = "Spotify"
    let script = """
    with timeout of 3 seconds
    tell application "\(source)"
        if player state is stopped then return {}
        return {name of current track, artist of current track, album of current track, player position, duration of current track, player state is playing, artwork url of current track, id of current track, shuffling, repeating}
    end tell
    end timeout
    """
    let r = try readScript(script)
    guard r.numberOfItems == 10 else { return Track() }
    func s(_ i: Int) -> String { r.atIndex(i)?.stringValue ?? "" }
    return Track(title: s(1), artist: s(2), album: s(3), source: source,
                 position: r.atIndex(4)?.doubleValue ?? 0,
                 duration: (r.atIndex(5)?.doubleValue ?? 0) / 1000,
                 playing: r.atIndex(6)?.booleanValue ?? false, cover: s(7), spotifyID: s(8),
                 shuffling: r.atIndex(9)?.booleanValue, repeating: r.atIndex(10)?.booleanValue)
}
