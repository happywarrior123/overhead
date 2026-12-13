import AppKit

/// One snapshot of macOS's system Now Playing session, from whichever app is playing.
struct SystemNowPlaying: Equatable {
    var bundle = "", title = "", artist = "", album = ""
    var duration = 0.0, elapsed = 0.0, rate = 0.0
    var timestamp = 0.0
    var playing = false
    var artworkID = ""

    init() {}

    init?(json: [String:Any]) {
        guard json["error"] == nil else {return nil}
        bundle = json["bundle"] as? String ?? ""
        title = json["title"] as? String ?? ""
        artist = json["artist"] as? String ?? ""
        album = json["album"] as? String ?? ""
        duration = (json["duration"] as? NSNumber)?.doubleValue ?? 0
        elapsed = (json["elapsed"] as? NSNumber)?.doubleValue ?? 0
        rate = (json["rate"] as? NSNumber)?.doubleValue ?? 0
        timestamp = (json["timestamp"] as? NSNumber)?.doubleValue ?? 0
        playing = (json["playing"] as? NSNumber)?.boolValue ?? false
        artworkID = json["artworkID"] as? String ?? ""
    }

    /// Playback position now, advanced from the last reported elapsed time.
    func position(at now: Double = Date().timeIntervalSince1970) -> Double {
        let speed = playing ? (rate > 0 ? rate : 1) : 0
        let position = max(0,elapsed + max(0,now - timestamp) * speed)
        return duration > 0 ? min(duration,position) : position
    }

    /// The name people know the app by, such as "Music" or "Safari".
    var appName: String { SystemNowPlayingMonitor.displayName(for:bundle) }

    func track(at now: Double = Date().timeIntervalSince1970) -> Track {
        Track(title:title,artist:artist,album:album,source:appName,position:position(at:now),duration:duration,
              playing:playing,app:bundle,artworkKey:artworkID)
    }
}

/// Follows the system Now Playing session through a helper hosted by /usr/bin/perl
/// (see NowPlaying/OverheadNowPlaying.m) and sends playback commands to the playing app.
final class SystemNowPlayingMonitor {
    /// Whether the helper is actually delivering the Now Playing session. It relies on private
    /// macOS behavior (MediaRemote, hosted by /usr/bin/perl), so a macOS update can break it;
    /// Overhead then reads Spotify, Apple Music and Chrome directly instead.
    enum Health: Equatable {
        case unavailable(String), starting, working, failing(String)
        var isWorking: Bool {self == .working}
        var isFailing: Bool {if case .failing = self {true} else {false}}
        var summary: String {
            switch self {
            case .unavailable(let why),.failing(let why): why
            case .starting: "Starting"
            case .working: "Working"
            }
        }
    }
    private(set) var health: Health = SystemNowPlayingMonitor.isAvailable ? .starting : .unavailable(SystemNowPlayingMonitor.missingReason)
    private var exitsWithoutData = 0
    private var responseCheck: DispatchWorkItem?
    private(set) var latest: SystemNowPlaying?
    private var artwork: (id: String,data: Data)?
    var onChange: (() -> Void)?

    private var process: Process?
    private var input: Pipe?
    private var buffer = Data()
    private var running = false
    private var restartDelay = 1.0
    private let decoder = DispatchQueue(label:"overhead.nowplaying.decode")

    private static let perl = URL(fileURLWithPath:"/usr/bin/perl")
    private static var script: URL? { Bundle.main.url(forResource:"overhead-nowplaying",withExtension:"pl") }
    private static var library: URL? { Bundle.main.url(forResource:"OverheadNowPlaying",withExtension:"dylib") }
    /// Checked once: the app's helper files and /usr/bin/perl don't change while Overhead runs
    /// (this was asked on every animation frame, and each check went to the disk).
    static let isAvailable: Bool = script != nil && library != nil && FileManager.default.isExecutableFile(atPath:perl.path)
    private static var missingReason: String {
        FileManager.default.isExecutableFile(atPath:perl.path) ? "Helper files are missing from the app" : "macOS no longer includes /usr/bin/perl"
    }

    /// Snapshot to show, ignoring Overhead's own Now Playing entry for local files.
    var current: SystemNowPlaying? {
        guard let latest,!latest.title.isEmpty,latest.bundle != Bundle.main.bundleIdentifier else {return nil}
        return latest
    }

    func artworkData(_ id: String) -> Data? { artwork?.id == id ? artwork?.data : nil }

    func start() {
        guard !running,Self.isAvailable else {return}
        running = true
        health = .starting
        launch()
        // The helper reports the current session as soon as it starts, even when nothing plays.
        let check = DispatchWorkItem { [weak self] in
            guard let self,self.health == .starting else {return}
            self.health = .failing("The helper isn't responding")
            self.onChange?()
        }
        responseCheck = check
        DispatchQueue.main.asyncAfter(deadline:.now()+8,execute:check)
    }

    #if OVERHEAD_TESTS
    /// For tests: stop the real helper and report this session as if it had sent it.
    func receiveForTests(_ state: SystemNowPlaying) {
        stop()
        responseCheck?.cancel()
        health = .working
        latest = state
        onChange?()
    }
    #endif

    func stop() {
        running = false
        try? input?.fileHandleForWriting.close()
        process?.terminate()
        process = nil
        input = nil
    }

    /// Sends play, pause, toggle, next, previous, or seek (with seconds) to the playing app.
    func send(_ command: String,value: Double? = nil) {
        guard Self.isAvailable,let script = Self.script,let library = Self.library else {return}
        let task = Process()
        task.executableURL = Self.perl
        task.arguments = [script.path,library.path]
        var environment = ["OVERHEAD_NP_MODE":"send","OVERHEAD_NP_COMMAND":command]
        if let value {environment["OVERHEAD_NP_VALUE"] = String(value)}
        task.environment = environment
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try? task.run()
    }

    private func launch() {
        guard running,let script = Self.script,let library = Self.library else {return}
        let task = Process(), output = Pipe(), input = Pipe()
        task.executableURL = Self.perl
        task.arguments = [script.path,library.path]
        task.environment = ["OVERHEAD_NP_MODE":"stream"]
        task.standardOutput = output
        task.standardInput = input
        task.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            self?.decoder.async { self?.receive(data) }
        }
        task.terminationHandler = { [weak self] finished in
            output.fileHandleForReading.readabilityHandler = nil
            NSLog("Overhead Now Playing helper exited with status %d", finished.terminationStatus)
            DispatchQueue.main.async {
                guard let self,self.running,self.process === task else {return}
                // Restart after a crash, backing off so a broken helper can't spin.
                self.process = nil
                self.exitsWithoutData += 1
                if self.exitsWithoutData >= 3 && !self.health.isFailing {
                    self.health = .failing("The helper keeps stopping")
                    self.onChange?()
                }
                let delay = self.restartDelay
                self.restartDelay = min(30,self.restartDelay * 2)
                DispatchQueue.main.asyncAfter(deadline:.now()+delay) {self.launch()}
            }
        }
        do {
            try task.run()
            process = task
            self.input = input
        } catch {
            NSLog("Overhead couldn't start the Now Playing helper: %@", error.localizedDescription)
            running = false
        }
    }

    private func receive(_ data: Data) {
        guard !data.isEmpty else {return}
        buffer.append(data)
        while let newline = buffer.firstIndex(of:0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            guard let json = try? JSONSerialization.jsonObject(with:line) as? [String:Any] else {continue}
            if let problem = json["error"] as? String {
                DispatchQueue.main.async {
                    self.health = .failing(problem == "MediaRemote is unavailable" ? "macOS blocked access to Now Playing" : problem)
                    self.onChange?()
                }
                continue
            }
            guard let state = SystemNowPlaying(json:json) else {continue}
            let image = (json["artwork"] as? String).flatMap {Data(base64Encoded:$0)}
            DispatchQueue.main.async {
                self.restartDelay = 1
                self.exitsWithoutData = 0
                self.health = .working
                if let image,!state.artworkID.isEmpty {self.artwork = (state.artworkID,image)}
                self.latest = state
                self.onChange?()
            }
        }
        if buffer.count > 4_000_000 {buffer.removeAll()}
    }

    private static var names = [String:String]()
    static func displayName(for bundle: String) -> String {
        guard !bundle.isEmpty else {return ""}
        if let name = names[bundle] {return name}
        var name = bundle
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle) {
            name = (Bundle(url:url)?.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String)
                ?? FileManager.default.displayName(atPath:url.path).replacingOccurrences(of:".app",with:"")
        }
        names[bundle] = name
        return name
    }
}
