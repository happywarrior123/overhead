import SwiftUI
import Intents
import UniformTypeIdentifiers
import CoreImage
import CoreLocation
import Combine
import CoreAudio
import MediaPlayer

/// Reading the playing song from each source, and sending play, pause, skip and seek back.
extension Desk {
    var canOpenSpotifyFromPlayer: Bool {source == "Spotify" || (source == "Automatic" && !SystemNowPlayingMonitor.isAvailable)}

    /// With nothing playing in Automatic, the play button resumes the last app that played.
    var canResumeFromPlayer: Bool {followsAnyApp}

    /// Settings → Media → Default Player: what the play button starts when nothing is playing.
    /// "Spotify", "Apple Music", or "Other" (whichever app played last).
    static var defaultPlayer: String {
        let saved = UserDefaults.standard.string(forKey:"defaultPlayer") ?? "Other"
        return ["Spotify","Apple Music","Other"].contains(saved) ? saved : "Other"
    }
    private static var defaultPlayerBundle: String? {
        switch defaultPlayer {
        case "Spotify": "com.spotify.client"
        case "Apple Music": AppleMusic.bundle
        default: nil
        }
    }
    /// The app the play button starts with nothing playing, when it's Spotify or Apple Music.
    var defaultPlayerApp: String? {
        guard let bundle = Self.defaultPlayerBundle,NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle) != nil else {return nil}
        return Self.defaultPlayer
    }
    var canStartDefaultPlayer: Bool {defaultPlayerApp != nil || canResumeFromPlayer}

    /// Starts music with nothing playing: opens the default player and tells it to play, or for
    /// Other resumes whichever app played last.
    func startDefaultPlayer() {
        guard let bundle = Self.defaultPlayerBundle,defaultPlayerApp != nil,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle) else {
            if canResumeFromPlayer {resumeLastPlayer()}
            return
        }
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier:bundle).isEmpty
        let play = {
            DispatchQueue.global(qos:.userInitiated).async {
                _ = try? readScript("tell application id \"\(bundle)\" to play")
                DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {self.lastPoll = .distantPast;self.tick()}
            }
        }
        if running {play();return}
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at:url,configuration:configuration) { _,_ in
            // Give the app a moment to finish launching before asking it to play.
            DispatchQueue.main.asyncAfter(deadline:.now()+1.5,execute:play)
        }
    }

    /// Clicking the artwork with nothing playing brings up the default player.
    func openDefaultPlayer() -> Bool {
        guard let bundle = Self.defaultPlayerBundle,defaultPlayerApp != nil,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle) else {return false}
        NSWorkspace.shared.openApplication(at:url,configuration:NSWorkspace.OpenConfiguration())
        return true
    }

    func resumeLastPlayer() {
        nowPlaying.send("play")
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {self.lastPoll = .distantPast; self.tick()}
    }

    func tick() {
        maintainSilence()
        indicators.pollListeningMode()
        let now = ProcessInfo.processInfo.systemUptime
        let usage = cpuSeconds()
        if now - cpuSample.time >= 1 {
            let current = max(0, (usage - cpuSample.usage) / (now - cpuSample.time) * 100)
            if abs(cpuPercent - current) >= 0.1 {cpuPercent = current}
            cpuSample = (now, usage)
        }
        refreshPowerIfNeeded()

        if appEQ.active {
            let level = appEQ.peak
            if abs(peak-level) >= 0.01 {peak = level}
            // The output changed or the app quit: let go, and attach again below.
            if !appEQ.routeStillAvailable {detachEQ()}
        }
        // Picks up an app that starts playing, restarts, or moves to a new output.
        if eqEnabled,!appEQ.active,eqSourceChoice != EQSource.local {refreshEQRoute()}
        readFocusStatus()
        if Date().timeIntervalSince(lastWeather) > 1800 {
            if weatherFollowsLocation {
                // Also at launch: finds the location again, in case the Mac has moved.
                lastWeather = Date()
                refreshWeatherLocation()
            } else if !city.isEmpty {
                updateWeather()
            }
        }
        if source == "Local file", local.file != nil {
            var next = Track(); next.title = localTitle; next.source = "Local file"
            next.duration = local.duration; next.position = local.seconds; next.playing = local.node.isPlaying
            apply(next)
        } else if Date().timeIntervalSince(lastPoll) >= pollInterval && !pending {
            poll()
        }
        syncAwake()
        syncWaveformTap()
        if saverSharing { broadcastSaver() }
    }

    /// Focus on or off. Reading it is a synchronous call to the Do Not Disturb service that took
    /// about 4 ms, so it runs off the main thread, one read at a time.
    private func readFocusStatus() {
        guard !readingFocus else {return}
        readingFocus = true
        Self.focusQueue.async { [weak self] in
            let center = INFocusStatusCenter.default
            let status = center.authorizationStatus == .authorized
                ? center.focusStatus.isFocused.map { $0 ? "On" : "Off" } ?? "Unavailable" : nil
            DispatchQueue.main.async {
                guard let self else {return}
                self.readingFocus = false
                guard let status,self.focus != status else {return}
                if self.focus != "Unavailable" {
                    self.showIndicator(NotchIndicator(label:"Focus "+status.lowercased(),icon:"moon.fill",kind:.focus))
                }
                self.focus = status
            }
        }
    }
    private static let focusQueue = DispatchQueue(label:"overhead.focus",qos:.utility)

    /// The system Now Playing session changed (a new song, play or pause, or another app took
    /// over): read it now instead of waiting for the next regular check.
    func systemSessionChanged() {
        guard followsAnyApp else {return}
        lastPoll = .distantPast
        poll()
    }

    func poll() {
        // A change that arrives mid-read (Spotify's AppleScript can take a moment) used to be
        // dropped, leaving the notch on the old app until the next regular check (15 seconds
        // in Automatic). Now it's read again right after.
        guard !pending else { pollAgain = true; return }
        let mode = source
        // In Automatic, the system Now Playing session decides which app to follow. Spotify still
        // goes through AppleScript so shuffle, repeat and Liked Songs keep working.
        let system = followsAnyApp ? nowPlaying.current : nil
        let systemIsSpotify = system?.bundle == "com.spotify.client"
        // A paused session: also check the other sources, in case something else is playing.
        let systemPaused = system.map {!$0.playing} ?? false
        let spotifyRunning = (mode == "Spotify" || (mode == "Automatic" && (system == nil || systemIsSpotify || systemPaused))) &&
            !NSRunningApplication.runningApplications(withBundleIdentifier:"com.spotify.client").isEmpty
        // Music is read directly when the system session is unavailable (the helper broke), and
        // asked for shuffle and repeat when the session says Music is playing.
        let helperDown = mode == "Automatic" && !followsAnyApp
        let musicRunning = AppleMusic.isRunning
        let readMusic = helperDown && musicRunning
        let readMusicModes = system?.bundle == AppleMusic.bundle && musicRunning
        // With the system session working in Automatic, Spotify's and Music's AppleScript only adds
        // extras (shuffle, repeat, likes), so it's used only once macOS allows it; that way a new
        // install isn't asked until someone presses one of those buttons. Choosing Spotify as the
        // source, or the helper breaking, needs AppleScript to show anything, so it's used then.
        let scriptRequired = mode != "Automatic" || helperDown
        lastPoll = Date(); pending = true
        queue.async {
            var spotify = Track(), problem = ""
            let browser = mode == "Browser" || (mode == "Automatic" && (system == nil || systemPaused)) ? BrowserBridge.track() : nil
            if spotifyRunning,scriptRequired || Automation.allowed("com.spotify.client") {
                do { spotify = try readSpotifyTrack() } catch { problem = error.localizedDescription }
            }
            let music = readMusic ? try? AppleMusic.readTrack() : nil
            let next: Track
            switch mode {
            case "Browser": next = browser ?? Track()
            case "Automatic":
                if let system,!(systemIsSpotify && !spotify.title.isEmpty) {
                    var track = system.track()
                    if readMusicModes,Automation.allowed(AppleMusic.bundle),let modes = AppleMusic.readModes() {AppleMusic.apply(modes,to:&track)}
                    next = pickAutomaticTrack(session:track,others:[spotify,browser ?? Track()])
                }
                else {next = pickActiveTrack(spotify:spotify,music:music,browser:browser)}
            default: next = spotify
            }
            DispatchQueue.main.async {
                self.pollFinished(mode:mode,system:system,next:next,problem:problem)
            }
        }
    }

    /// Takes a finished read. If the system session moved to another app meanwhile, the read is
    /// stale: it's dropped and the new app is read straight away, so switching from one player
    /// to another (Spotify to Apple Music, say) shows in the notch at once.
    func pollFinished(mode: String,system: SystemNowPlaying?,next: Track,problem: String) {
        pending = false
        let again = pollAgain
        pollAgain = false
        guard source == mode else {return}
        let switched = followsAnyApp && nowPlaying.current?.bundle != system?.bundle
        if !switched {
            apply(next)
            if !problem.isEmpty && next.title.isEmpty {message = problem}
        }
        if again || switched {
            lastPoll = .distantPast
            poll()
        }
    }

    func select(_ s: String) {
        if source == "Local file" && local.node.isPlaying { local.node.pause() }
        source = s; UserDefaults.standard.set(s,forKey:"source")
        lastPoll = .distantPast; apply(Track()); tick()
    }

    /// For tests: take a player update as if it came from the player.
    func applyForTests(_ t: Track) { apply(t) }

    func apply(_ t: Track) {
        let changed = track.identity != t.identity
        let artworkChanged = track.artworkKey != t.artworkKey
        if track != t {
            playbackClock.receiveSample()
            track = t
            if t.playing {syncWaveformTap()}
        }
        spotify.updateTrack(t.spotifyID)
        if isSpotifyTrack,!spotify.connected {refreshSpotifyLike(soon:changed)}
        if changed {
            musicFavorite = AppleMusicFavorite.State()
            if t.app == AppleMusic.bundle || t.source == AppleMusic.source {refreshMusicFavorite()}
        }
        publishSystemPlayback()
        if !changed {retryLyricsIfLengthSettled(t)}
        if changed {
            refreshLyrics(); artTask?.cancel()
            // The old cover stays until the new one arrives, so it crossfades instead of flashing
            // the placeholder in between; a song without a cover clears it shortly after.
            let previous = artwork
            artClear?.cancel()
            if previous != nil {
                let clear = DispatchWorkItem { [weak self] in
                    guard let self,self.artwork === previous else {return}
                    self.artwork = nil
                }
                artClear = clear
                DispatchQueue.main.asyncAfter(deadline:.now() + 1.5,execute:clear)
            }
            if let url = URL(string:t.cover), url.scheme == "https" {
                artTask = Task { @MainActor in
                    guard let (data,_) = try? await URLSession.shared.data(from:url), !Task.isCancelled else { return }
                    self.artwork = NSImage(data:data)
                }

            }
        }
        // Artwork from the system session can arrive a moment after the title.
        if (changed || artworkChanged),t.cover.isEmpty,!t.artworkKey.isEmpty,let data = nowPlaying.artworkData(t.artworkKey) {
            artTask?.cancel()
            artwork = NSImage(data:data)
        }
        if !lines.isEmpty {
            let current = lines.last(where:{ $0.at <= lyricPosition })?.words ?? ""
            if lyric != current {lyric = current}
        }
    }

    func publishSystemPlayback() {
        systemPlayer.publish(systemPlayback ? track : Track(),control:{ [weak self] action in
            guard let self,self.track.source == "Local file" else {return}
            if action == "toggle" || (action == "play" && !self.local.node.isPlaying) || (action == "pause" && self.local.node.isPlaying) {self.local.toggle();self.tick()}
        },seek:{[weak self] value in if self?.track.source == "Local file" {self?.seek(value)} })
    }

    func control(_ action: String) {
        if haptic { NSHapticFeedbackManager.defaultPerformer.perform(.alignment,performanceTime:.now) }
        guard !track.title.isEmpty else { message = "Play something in any music app, or open an audio file."; return }
        if track.source == "Local file" {
            if action == "playpause" { local.toggle() } else { local.seek(0,play:local.node.isPlaying) }
            tick(); return
        }
        if track.usesSystemControls {
            let command = ["playpause":"toggle","next track":"next","previous track":"previous"][action] ?? action
            if command == "toggle" {
                // Flip the button right away; the app's confirmation follows within a moment.
                playbackClock.receiveSample()
                track.position = playbackPosition
                track.playing.toggle()
            }
            nowPlaying.send(command)
            return
        }
        if track.source == "Browser" { if action == "playpause" { BrowserBridge.send(action) }; return }
        scriptCommand(action)
    }

    func scriptCommand(_ command: String, confirmedPosition: Double? = nil) {
        let name = track.source
        guard name == "Spotify" || name == AppleMusic.source else {return}
        let identity = track.identity
        queue.async {
            do { _ = try readScript("with timeout of 3 seconds\ntell application \"\(name)\" to \(command)\nend timeout")
                // It may have just been allowed (the first press asks), so reading starts now.
                Automation.recheck(name == "Spotify" ? "com.spotify.client" : AppleMusic.bundle)
                DispatchQueue.main.async {
                    if let confirmedPosition, self.track.identity == identity {
                        self.playbackClock.receiveSample()
                        self.track.position = confirmedPosition
                    }
                    self.lastPoll = .distantPast
                    self.tick()
                }
            } catch { DispatchQueue.main.async { self.message = error.localizedDescription } }
        }
    }

    func seek(_ seconds: Double) {
        guard seconds.isFinite, track.duration > 0 else { return }
        let seconds = min(track.duration, max(0, seconds))
        if let seekHandlerForTests { seekHandlerForTests(seconds); return }
        if source == "Local file" { local.seek(seconds,play:local.node.isPlaying); tick() }
        else if track.source == "Browser" { BrowserBridge.send("seek",position:seconds) }
        else if track.usesSystemControls {
            playbackClock.receiveSample()
            track.position = seconds
            nowPlaying.send("seek",value:seconds)
        }
        else { scriptCommand("set player position to \(seconds)",confirmedPosition:seconds) }
    }

    /// The app playing the current song: the system Now Playing app, or the player Overhead
    /// reads directly (Spotify, or Chrome through the browser extension).
    var playingAppURL: URL? {
        let bundle = !track.app.isEmpty ? track.app :
            ["Spotify":"com.spotify.client","Browser":"com.google.Chrome",AppleMusic.source:AppleMusic.bundle][track.source] ?? ""
        guard !bundle.isEmpty else {return nil}
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle)
    }

    var playingAppName: String? {
        playingAppURL.map {FileManager.default.displayName(atPath:$0.path).replacingOccurrences(of:".app",with:"")}
    }

    /// Brings the playing app to the front, reopening its window if it was closed. Returns false
    /// when there's no app to open (nothing playing, or a file Overhead plays itself).
    @discardableResult func openPlayingApp() -> Bool {
        guard !track.title.isEmpty,let url = playingAppURL else {return false}
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at:url,configuration:configuration)
        return true
    }

    func openSpotify() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.spotify.client") else {message = "Spotify Desktop is unavailable.";return}
        if source != "Spotify" && source != "Automatic" {select("Spotify")}
        NSWorkspace.shared.openApplication(at:app,configuration:NSWorkspace.OpenConfiguration())
    }

    func openAudio() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.audio]
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try local.load(url); localTitle = url.deletingPathExtension().lastPathComponent
            source = "Local file"; tick(); message = ""
        } catch { message = error.localizedDescription }
    }

    func repeatFile() { repeatOne.toggle(); local.looping = repeatOne }
}
