import SwiftUI
import Intents
import UniformTypeIdentifiers
import CoreImage
import CoreLocation
import Combine

final class Desk: ObservableObject {
    let spotify = SpotifyLibrary()
    var spotifyObserver: AnyCancellable?
    let appEQ = FinchEQ()
    let audioMeter = OverheadAudioMeter()
    @Published var waveformActive = false
    @Published var waveformStarting = false
    let meterQueue = DispatchQueue(label:"overhead.audio-meter",qos:.userInitiated)
    var waveformRequest = UUID()
    /// Whether the waveform's audio tap is running: only while something plays (see syncWaveformTap).
    var meterRunning = false
    var lastPlayingAt = TimeInterval(0)

    /// The app whose curve is shown and saved ("Local files" is Overhead's own player).
    @Published var eqTarget = "Local files"
    /// Apps playing audio right now, by bundle ID, for the Audio Source menu.
    @Published var eqSources = [String:String]()
    /// Settings → Equalizer → Audio Source: "Automatic", "Local files" or an app's bundle ID.
    @Published var eqSourceChoice = UserDefaults.standard.string(forKey:"eqSource") ?? EQSource.automatic {
        didSet {UserDefaults.standard.set(eqSourceChoice,forKey:"eqSource")}
    }
    @Published var peak = Float(0)
    /// The app the equalizer is attached to, and the last app it couldn't attach to (and when).
    var eqAttachedBundle: String?
    var eqFailure: (bundle: String,time: Date)?
    @Published var eqEnabled = UserDefaults.standard.object(forKey:"eqEnabled") as? Bool ?? true {
        didSet {
            guard eqEnabled != oldValue else {return}
            UserDefaults.standard.set(eqEnabled,forKey:"eqEnabled")
            local.eq.bypass = !eqEnabled
            if eqEnabled {refreshEQRoute()}
            else {detachEQ(); peak = 0}
        }
    }
    let corners = Corners()
    @Published var rounded = UserDefaults.standard.bool(forKey:"rounded")
    @Published var hud: NotchIndicator?
    var hideHUD: DispatchWorkItem?
    /// The mouse is dragging the level shown in the notch.
    var notchLevelDragging = false
    var notchLevelDuration: TimeInterval = 3
    let indicators = SystemIndicators()
    let brightnessHUD = LevelHUDController()
    lazy var sideVolumeHUD: LevelHUDController = {
        let controller = LevelHUDController(placement:.besideNotch)
        controller.sharing = overlaySharing
        return controller
    }()
    var notchHUDAnchor: (() -> NotchHUDAnchor?)?

    let silence = SilenceMode()
    let lockChimes = LockChimes()
    @Published var silenceEnabled = false

    @Published var notchDisplay = UserDefaults.standard.integer(forKey:"notchDisplay") {
        didSet {UserDefaults.standard.set(notchDisplay,forKey:"notchDisplay")}
    }
    @Published var hideInFullscreen = UserDefaults.standard.object(forKey:"hideInFullscreen") as? Bool ?? false {
        didSet {UserDefaults.standard.set(hideInFullscreen,forKey:"hideInFullscreen")}
    }
    /// How big the open notch is, 85% to 130% (everything in it scales together).
    @Published var notchScale = UserDefaults.standard.object(forKey:"notchScale") as? Double ?? 1 {
        didSet {
            UserDefaults.standard.set(notchScale,forKey:"notchScale")
            if notchScale != oldValue {onNotchScaleChange?()}
        }
    }
    /// Called right away, not through the run loop: while a slider is held the run loop is in
    /// event-tracking mode, and run-loop-scheduled updates wait until it's let go.
    var onNotchScaleChange: (() -> Void)?
    /// Lyrics under the controls in the open notch (the lock screen and screen saver have their own).
    @Published var notchLyrics = UserDefaults.standard.object(forKey:"notchLyrics") as? Bool ?? true {
        didSet {UserDefaults.standard.set(notchLyrics,forKey:"notchLyrics")}
    }
    @Published var menuBarIcon = UserDefaults.standard.object(forKey:"menuBarIcon") as? Bool ?? true {
        didSet {UserDefaults.standard.set(menuBarIcon,forKey:"menuBarIcon")}
    }
    @Published var hideFromCapture = UserDefaults.standard.bool(forKey:"hideFromCapture") {
        didSet {
            UserDefaults.standard.set(hideFromCapture,forKey:"hideFromCapture")
            brightnessHUD.sharing = overlaySharing
            sideVolumeHUD.sharing = overlaySharing
        }
    }
    var overlaySharing: NSWindow.SharingType {hideFromCapture ? .none : .readOnly}
    @Published var mediaPlayer = UserDefaults.standard.object(forKey:"mediaPlayer") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(mediaPlayer,forKey:"mediaPlayer")
            updateCompactMedia()
        }
    }
    @Published var favorites = Set(UserDefaults.standard.stringArray(forKey:"spotifyFavorites") ?? [])
    @Published var musicFavorite = AppleMusicFavorite.State()
    @Published var musicFavoriteSaving = false
    /// Spotify Liked Songs read from the Spotify app's own like button (no account needed).
    @Published var spotifyLike: SpotifyLikeButton.State?
    @Published var spotifyLikeSaving = false
    var spotifyLikeRead = Date.distantPast
    let musicFavoriteQueue = DispatchQueue(label:"overhead.music.favorite",qos:.userInitiated)

    /// Short explanation shown on the lock screen when the heart can't work yet.
    @Published var favoriteNotice: String?

    @Published var systemPlayback = UserDefaults.standard.object(forKey:"systemPlayback") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(systemPlayback,forKey:"systemPlayback")
            publishSystemPlayback()
        }
    }

    @Published var notchPinned = false
    var notchPopoverOpen = false
    let systemPlayer = SystemPlayer()
    @Published var accessories = ""
    @Published var audioOutputName = ""
    @Published var listeningMode: HeadphoneListeningMode?
    /// Read only by Copy Diagnostics, so not published (publishing it redrew the notch every second).
    var cpuPercent = 0.0
    var cpuSample = (time: ProcessInfo.processInfo.systemUptime, usage: cpuSeconds())
    var accessoryCheckPending = false
    var lastAccessoryCheck = Date.distantPast
    var onSetup: (() -> Void)?
    var onSettings: (() -> Void)?

    @Published var track = Track() {
        didSet {
            if track.identity != oldValue.identity || track.playing != oldValue.playing {
                updateCompactMedia()
            }
            // Automatic equalizer: follow the app that's playing.
            if track.app != oldValue.app || track.source != oldValue.source || track.title.isEmpty != oldValue.title.isEmpty {
                refreshEQRoute()
            }
        }
    }
    @Published var compactMediaVisible = false
    @Published var collapseOnPause = UserDefaults.standard.bool(forKey:"collapseOnPause") {
        didSet {
            UserDefaults.standard.set(collapseOnPause,forKey:"collapseOnPause")
            updateCompactMedia()
        }
    }
    @Published var pauseDelay = UserDefaults.standard.integer(forKey:"pauseDelay") {
        didSet {
            UserDefaults.standard.set(pauseDelay,forKey:"pauseDelay")
            updateCompactMedia()
        }
    }
    var hideCompactMedia: DispatchWorkItem?

    func updateCompactMedia() {
        hideCompactMedia?.cancel()
        hideCompactMedia = nil
        let hasMedia = mediaPlayer && !track.title.isEmpty
        let shouldHide = collapseOnPause && !track.playing
        let delay = max(0,min(10,pauseDelay))
        if hasMedia && shouldHide && delay > 0 && compactMediaVisible {
            let task = DispatchWorkItem { [weak self] in self?.compactMediaVisible = false }
            hideCompactMedia = task
            DispatchQueue.main.asyncAfter(deadline:.now() + Double(delay),execute:task)
        } else {
            let visible = hasMedia && !shouldHide
            if compactMediaVisible != visible {compactMediaVisible = visible}
        }
    }

    var playbackClock = PlaybackClock()
    var playbackPosition: Double { playbackClock.position(for:track,limit:pollInterval + 3) }
    var lyricPosition: Double { max(0,playbackPosition + lyricOffset) }
    @Published var lyricOffset = UserDefaults.standard.double(forKey:"lyricOffset") {
        didSet {UserDefaults.standard.set(lyricOffset,forKey:"lyricOffset")}
    }
    @Published var power = powerStatus()
    @Published var focus = "Unavailable"
    var showFocusWidget: Bool {
        focus == "On" && (UserDefaults.standard.object(forKey:"focusWidget") as? Bool ?? true)
    }
    @Published var weather = ""
    @Published var forecast: NotchWeather?
    /// Which page the open notch shows: the player, the weather, or the file shelf.
    @Published var notchPage = NotchPage.player
    var showingWeather: Bool { notchPage == .weather }
    /// The camera mirror in the open notch (the button right of the camera). Off when the notch closes.
    @Published var mirrorOn = false {
        didSet {
            guard mirrorOn != oldValue else {return}
            if mirrorOn {CameraMirror.shared.start()} else {CameraMirror.shared.stop()}
        }
    }
    static var mirrorButton: Bool { UserDefaults.standard.object(forKey:"notchMirror") as? Bool ?? true }
    /// Set by the notch, which widens itself and shows the Mirror in one smooth step.
    var onMirrorToggle: ((Bool) -> Void)?
    func setMirror(_ on: Bool) {
        if let onMirrorToggle {onMirrorToggle(on)} else {mirrorOn = on}
    }
    @Published var message = ""
    @Published var lyric = ""
    @Published var gains = [Float](repeating:0,count:equalizerFrequencies.count)
    @Published var repeatOne = false
    @Published var city = UserDefaults.standard.string(forKey:"city") ?? ""
    @Published var source: String = {
        let saved = UserDefaults.standard.string(forKey:"source")
        return ["Spotify","Browser","Automatic"].first { $0 == saved } ?? "Automatic"
    }()
    /// Follows whichever app is playing: Apple Music, Spotify, browsers, Podcasts and others.
    let nowPlaying = SystemNowPlayingMonitor()
    /// Automatic follows the system Now Playing session while its helper works; if macOS breaks it,
    /// Automatic falls back to reading Spotify, Apple Music and Chrome directly.
    var followsAnyApp: Bool {source == "Automatic" && SystemNowPlayingMonitor.isAvailable && !nowPlaying.health.isFailing}
    @Published var lyrics = UserDefaults.standard.bool(forKey:"lyrics") {
        didSet {
            guard oldValue != lyrics else { return }
            UserDefaults.standard.set(lyrics, forKey: "lyrics")
            refreshLyrics()
        }
    }
    @Published var awake = UserDefaults.standard.bool(forKey:"awake") {
        didSet {
            UserDefaults.standard.set(awake,forKey:"awake")
            syncAwake()
        }
    }
    @Published var awakeLimit = UserDefaults.standard.integer(forKey:"awakeLimit") {
        didSet {
            UserDefaults.standard.set(awakeLimit,forKey:"awakeLimit")
            syncAwake()
        }
    }
    @Published var haptic = UserDefaults.standard.object(forKey:"haptic") as? Bool ?? true
    /// Clears a cover left over from the previous song if the new song's cover never arrives.
    var artClear: DispatchWorkItem?
    @Published var artwork: NSImage? {
        didSet {
            saverArt = artwork.flatMap(makeSaverThumbnail)
            saverCover = artwork.flatMap(makeSaverCover)
            saverCoverID += 1
            songColor = saverArt.flatMap { data in
                guard let input = CIImage(data:data),
                      let filter = CIFilter(name:"CIAreaAverage",parameters:[kCIInputImageKey:input,kCIInputExtentKey:CIVector(cgRect:input.extent)]),
                      let output = filter.outputImage else {return nil}
                var pixel = [UInt8](repeating:0,count:4)
                colorContext.render(output,toBitmap:&pixel,rowBytes:4,bounds:CGRect(x:0,y:0,width:1,height:1),
                                    format:.RGBA8,colorSpace:CGColorSpace(name:CGColorSpace.sRGB))
                let average = NSColor(srgbRed:CGFloat(pixel[0])/255,green:CGFloat(pixel[1])/255,blue:CGFloat(pixel[2])/255,alpha:1)
                return Color(nsColor:average.blended(withFraction:0.35,of:.white) ?? average)
            }
        }
    }
    lazy var colorContext = CIContext(options:[.cacheIntermediates:false])
    var songColor: Color?
    var saverArt: Data?
    /// The sharp cover the screen saver draws (up to 1400 px), sent when it changes, on request, and every few seconds.
    var saverCover: Data?
    var saverCoverID = 0
    var saverCoverSent = (id:-1,at:TimeInterval(0))
    var saverCoverRequests: NSObjectProtocol?
    var readingLyrics: [(line: Line, offset: Int)] { readingLyrics(at:lyricPosition) }
    var hasTimedLyrics: Bool { lyrics && !lines.isEmpty }
    /// The lock screen's lyrics layout: timed lyrics showing, or being found for a new song.
    var showsLyricsLayout: Bool { lyrics && (!lines.isEmpty || lyricsLoading) }
    let local = LocalPlayer()
    var timer: Timer?, lastPoll = Date.distantPast, lastWeather = Date.distantPast, readingFocus = false
    let queue = DispatchQueue(label:"finch.players")
    /// Spotify or Music has announced a change, so their state can be read on demand instead of
    /// every two seconds.
    var playerEventsSeen = false
    var powerChanged = true
    var lastPowerRead: TimeInterval = 0
    var powerSource: CFRunLoopSource?
    /// A player change arrived while a read was still running: read again as soon as it ends.
    var pollAgain = false
    var pending = false, lines = [Line](), lyricTask: Task<Void,Never>?, artTask: Task<Void,Never>?
    var activity: NSObjectProtocol?, localTitle = "", weatherID = UUID()
    var awakeWindow = PlaybackAwakeWindow()
    var onExpand: (() -> Void)?
    var onSaverPreview: ((SaverLayout,Bool) -> Void)?
    func start() {
        corners.update(rounded)
        brightnessHUD.sharing = overlaySharing
        sideVolumeHUD.sharing = overlaySharing
        silence.restore()
        lockChimes.start { [weak self] in self?.silenceEnabled ?? true }
        if UserDefaults.standard.bool(forKey:"liveWaveform") {setLiveWaveform(true)}
        // Portal (the iPhone relay) was removed in 0.30.0: drop its saved settings.
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("portal") {
            UserDefaults.standard.removeObject(forKey:key)
        }
        spotifyObserver = spotify.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        spotify.load()
        nowPlaying.onChange = { [weak self] in self?.systemSessionChanged() }
        nowPlaying.start()
        watchPlayerEvents()
        local.eq.bypass = !eqEnabled
        indicators.emit = { [weak self] indicator in
            if indicator.kind == .volume,self?.silenceEnabled == true {return}
            self?.showIndicator(indicator)
            if indicator.kind == .accessory {self?.checkAccessories()}
        }
        indicators.outputChanged = { [weak self] output in
            self?.audioOutputName = output.name
        }
        indicators.listeningModeChanged = { [weak self] mode in self?.listeningMode = mode }
        indicators.audioChanged = { [weak self] in
            guard let self else {return}
            if self.silenceEnabled {self.maintainSilence()}
            else {self.silence.restore()}
        }
        indicators.start()
        refreshEQRoute(reload:true)
        listenForSaverCoverRequests()
        timer = Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in self?.tick() }
        tick()
    }
    @Published var saverSharing = UserDefaults.standard.bool(forKey:"saverSharing") {
        didSet {
            UserDefaults.standard.set(saverSharing,forKey:"saverSharing")
            broadcastSaver()
        }
    }
    var saverWidgets: Bool { UserDefaults.standard.object(forKey:"saverWidgets") as? Bool ?? true }

    /// Tests replace real seeking so they never move the user's music.
    var seekHandlerForTests: ((Double) -> Void)?

    /// True while lyrics are on and Overhead is still finding them for the current song, including
    /// the moment between songs, so the lock screen keeps its lyrics layout instead of flickering.
    @Published var lyricsLoading = false
    /// Timed lyrics already found this session, by song and length, so going back to a song
    /// shows them at once.
    var lyricsCache = [String:[Line]]()
    /// The song and length the last lookup used. Players often report a new title before its
    /// length, or keep the old length for a moment, so a length change looks the lyrics up again.
    var lyricsLookup: (identity: [String],duration: Double)?

    static func lyricsKey(_ t: Track) -> String {
        (t.identity + [String(Int(t.duration.isFinite ? t.duration.rounded() : 0))]).joined(separator:"\u{1F}")
    }

    lazy var weatherLocation = WeatherLocation()
    var weatherLocationCoordinates: CLLocationCoordinate2D?
    @Published var locatingWeather = false
    @Published var nearbyWeather = false
    /// Automatic location: the place's name, and how it was found (shown in Settings).
    var weatherPlaceName: String?
    @Published var weatherLocationSource = ""

    func resetSettings() {
        let defaults = UserDefaults.standard
        let keys = [
            "rounded","notchDisplay","hideInFullscreen","menuBarIcon","collapseOnPause","pauseDelay",
            "lyricOffset","city","source","lyrics","awake","awakeLimit","haptic","saverSharing",
            "edgeBrightnessHUD","brightnessStyle","volumeStyle","chargerStyle","hoverNotch","theme",
            "leftPlayerButton","syllableTiming","saverWidgets","saverLayout","saverArtworkMotion",
            "glassTint","overlayDuration","brightnessPercent","volumePercent","replaceSystemHUD","brightnessOverlay","volumeOverlay","chargerOverlay",
            "outputOverlay","accessoryOverlay","accessoryOverlayDuration","focusOverlay",
            "focusAllowSensory","focusAllowBattery","focusAllowAccessories","focusWidget","notchWeather",
            "overlayLabel","chargerOverlayDuration","stageGlassCard","stageGlassStyle",
            "lockSound","unlockSound","lockSoundVolume",
            "hideFromCapture","mediaPlayer","liveWaveform","heartSongColor","sensorySongColor",
            "stageCardPosition","stageDepth","weatherDetailed","weatherUnit","notchShelf","shelfOpensOnDrag","notchMirror","mirrorCenterStage","defaultPlayer","notchCalendar","calendarDays","hideSystemNowPlaying",
            "eqEnabled","accessoryStyle","backgroundBlur","spatialAccessoryGlyph","listeningModeOverlay",
            "systemPlayback","explicitTrackTag","explicitSongColor","automaticUpdateChecks","releaseFeed",
            "lastUpdateCheck","lastUpdateFeed","lockScreenPlayer","lockScreenWidgets","lockScreenLayout","lockScreenBackdrop","lockScreenFrost","lockScreenWidgetsOffset","lockScreenLyrics"
        ]
        setSilence(false)
        lockChimes.stop()
        setLiveWaveform(false)
        for key in keys {defaults.removeObject(forKey:key)}
        rounded = false
        corners.update(false)
        notchDisplay = 0
        hideInFullscreen = false
        menuBarIcon = true
        hideFromCapture = false
        mediaPlayer = true
        systemPlayback = true
        eqSourceChoice = EQSource.automatic
        eqEnabled = true
        refreshEQRoute(reload:true)
        collapseOnPause = false
        pauseDelay = 0
        lyricOffset = 0
        lyrics = false
        awake = false
        awakeLimit = 0
        haptic = true
        saverSharing = false
        city = ""
        fetchWeather()
        showNotchWeather(false)
        if source != "Spotify" {select("Spotify")}
    }
}

struct PlaybackAwakeWindow {
    private var started: TimeInterval?

    mutating func shouldHold(playing: Bool,limit: Int,at now: TimeInterval) -> Bool {
        guard playing else {
            started = nil
            return false
        }
        let start = started ?? now
        started = start
        return limit <= 0 || now - start < Double(limit) * 60
    }
}
