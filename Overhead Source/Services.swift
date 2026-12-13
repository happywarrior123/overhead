import IOBluetooth
import CoreBluetooth
import AppKit
import IOKit.ps
import Intents
import CoreAudio
import AudioToolbox

func powerStatus() -> String {
    guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
          let first = sources.first,
          let d = IOPSGetPowerSourceDescription(blob, first)?.takeUnretainedValue() as? [String:Any],
          let n = d[kIOPSCurrentCapacityKey] as? Int else { return "External power" }
    let ac = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
    return "\(n)% · " + (ac ? "Plugged in" : n <= 20 ? "Low battery" : "On battery")
}
struct Output: Identifiable { let id: AudioDeviceID; let name: String }
func isBluetoothOutput(_ id: AudioDeviceID) -> Bool {
    var transport = UInt32(0)
    var size = UInt32(MemoryLayout<UInt32>.size)
    var address = audioAddress(kAudioDevicePropertyTransportType)
    guard AudioObjectGetPropertyData(id,&address,0,nil,&size,&transport) == noErr else {return false}
    return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
}

/// The volume pop-up's icon: the AirPods (Pro, Max) when they're the output, otherwise a speaker.
func volumeIcon(level: Int,muted: Bool = false,output: String? = nil) -> String {
    let name = output ?? OutputState().name
    if name.localizedCaseInsensitiveContains("airpods") {return outputGlyph(for:name)}
    if muted {return "speaker.slash.fill"}
    return level == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill"
}

func outputGlyph(for name: String) -> String {
    let name = name.lowercased()
    if name.contains("airpods max") {return "airpods.max"}
    if name.contains("airpods pro") {return "airpods.pro"}
    if name.contains("airpods") {return "airpods"}
    if name.contains("homepod") {return "homepod"}
    if name.contains("speaker") {return "speaker.wave.2"}
    return "headphones"
}

enum HeadphoneListeningMode: String, CaseIterable {
    case noiseCancellation = "Noise Cancellation"
    case transparency = "Transparency"
    case adaptive = "Adaptive"
    case off = "Off"

    init?(reportedName: String) {
        let name = reportedName.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        switch name {
        case "noise cancellation","noise cancelling","noise canceling","active noise cancellation": self = .noiseCancellation
        case "transparency","transparency mode": self = .transparency
        case "adaptive","adaptive audio": self = .adaptive
        case "off","noise control off": self = .off
        default: return nil
        }
    }

    /// IOBluetoothDevice's listeningMode, as macOS reports it for AirPods.
    init?(bluetoothValue: Int) {
        switch bluetoothValue {
        case 1: self = .off
        case 2: self = .noiseCancellation
        case 3: self = .transparency
        case 4: self = .adaptive
        default: return nil
        }
    }

    private static var device: (name: String,device: IOBluetoothDevice)?

    /// Reading the mode needs Bluetooth permission. It's read once macOS allows it, or after the
    /// person turns it on in Settings (which asks), so connecting AirPods never prompts by itself.
    static var allowed: Bool {
        CBManager.authorization == .allowedAlways || UserDefaults.standard.bool(forKey:askKey)
    }
    static let askKey = "listeningModeAllowed"
    static var needsAsking: Bool { CBManager.authorization == .notDetermined && !UserDefaults.standard.bool(forKey:askKey) }

    /// The connected AirPods' listening mode, from macOS's Bluetooth framework (the same value
    /// Control Center shows). Only asked for AirPods, so Bluetooth permission is requested only
    /// from people who use them. Core Audio doesn't report it.
    static func read(name: String) -> Self? {
        guard name.localizedCaseInsensitiveContains("airpods") else {return nil}
        #if OVERHEAD_TESTS
        // The test app never asks for Bluetooth permission.
        guard ProcessInfo.processInfo.environment["OVERHEAD_BLUETOOTH_TEST"] != nil else {return nil}
        #else
        // Asking happens only from Settings → AirPods → Show Listening Mode.
        guard allowed else {return nil}
        #endif
        if device?.name != name || device?.device.isConnected() != true {
            let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
            let match = paired.first {$0.isConnected() && $0.name == name}
                ?? paired.first {$0.isConnected() && ($0.name ?? "").localizedCaseInsensitiveContains("airpods")}
            device = match.map {(name,$0)}
        }
        guard let bluetooth = device?.device,bluetooth.responds(to:Selector(("listeningMode"))),
              let value = bluetooth.value(forKey:"listeningMode") as? NSNumber else {return nil}
        return Self(bluetoothValue:value.intValue)
    }
}
func audioAddress(_ key: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: key, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}
func outputs() -> [Output] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var a = audioAddress(kAudioHardwarePropertyDevices), size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
    var ids = [AudioDeviceID](repeating: 0, count: Int(size)/4)
    guard !ids.isEmpty, AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
    return ids.compactMap { id in
        var streams = audioAddress(kAudioDevicePropertyStreams,kAudioDevicePropertyScopeOutput), bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id,&streams,0,nil,&bytes) == noErr, bytes > 0 else { return nil }
        var key = audioAddress(kAudioObjectPropertyName), name: Unmanaged<CFString>?
        bytes = UInt32(MemoryLayout.size(ofValue: name))
        guard AudioObjectGetPropertyData(id,&key,0,nil,&bytes,&name) == noErr, let name else { return nil }
        return Output(id:id,name:name.takeRetainedValue() as String)
    }
}
func route(_ id: AudioDeviceID) -> Bool {
    var key = audioAddress(kAudioHardwarePropertyDefaultOutputDevice), device = id
    return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject),&key,0,nil,4,&device) == noErr
}
/// One timed lyric line: plain text, plus each word's start time when the source has them.
struct Line {
    let at: Double, words: String
    var syllables: [LyricWord] = []
}
func parseLyrics(_ input: String) -> [Line] {
    let re = try! NSRegularExpression(pattern: #"\[(\d+):(\d+(?:\.\d+)?)\]"#)
    return input.components(separatedBy: .newlines).flatMap { row -> [Line] in
        let s = row as NSString, matches = re.matches(in: row,range:NSRange(location:0,length:s.length))
        guard let last = matches.last else { return [] }
        let raw = s.substring(from:NSMaxRange(last.range)).trimmingCharacters(in:.whitespaces)
        // Enhanced LRC ("<00:12.30>word") keeps its word times beside the plain text.
        let syllables = timedWords(raw)
        let words = syllables.isEmpty ? raw : syllables.map(\.text).joined().trimmingCharacters(in:.whitespaces)
        return matches.compactMap { m in
            guard let min = Double(s.substring(with:m.range(at:1))), let sec = Double(s.substring(with:m.range(at:2))) else { return nil }
            return Line(at:min*60+sec, words:words, syllables:syllables)
        }
    }.sorted { $0.at < $1.at }
}
func json(_ base: String, _ params: [String:String]) async throws -> [String:Any] {
    var u = URLComponents(string:base)!
    u.queryItems = params.map { URLQueryItem(name:$0.key,value:$0.value) }
    let (data,response) = try await URLSession.shared.data(from:u.url!)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
    return try JSONSerialization.jsonObject(with:data) as? [String:Any] ?? [:]
}

func jsonArray(_ base: String, _ params: [String:String]) async throws -> [[String:Any]] {
    var u = URLComponents(string:base)!
    u.queryItems = params.map { URLQueryItem(name:$0.key,value:$0.value) }
    let (data,response) = try await URLSession.shared.data(from:u.url!)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
    return try JSONSerialization.jsonObject(with:data) as? [[String:Any]] ?? []
}

struct OutputState {
    private static let scope = kAudioObjectPropertyScopeOutput
    private static let mainVolume = audioAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume,scope)
    private static let deviceVolume = audioAddress(kAudioDevicePropertyVolumeScalar,scope)
    private static let mute = audioAddress(kAudioDevicePropertyMute,scope)
    private static let channelVolumes = [1,2].map {
        AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyVolumeScalar,mScope:scope,mElement:UInt32($0))
    }
    static var observedProperties: [AudioObjectPropertyAddress] {
        [mainVolume,deviceVolume,mute,audioAddress(kAudioDevicePropertyDataSource,scope)] + channelVolumes
    }

    var id: AudioDeviceID = 0
    var volume: Float?
    var name = ""
    var muted = false

    init() {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var defaultDevice = audioAddress(kAudioHardwarePropertyDefaultOutputDevice)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system,&defaultDevice,0,nil,&size,&id) == noErr else {return}
        volume = readFloat(Self.mainVolume) ?? readFloat(Self.deviceVolume)
        if volume == nil {
            let channels = Self.channelVolumes.compactMap {readFloat($0)}
            if !channels.isEmpty {volume = channels.reduce(0,+) / Float(channels.count)}
        }
        var muteAddress = Self.mute
        var muteValue: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(id,&muteAddress,0,nil,&size,&muteValue) == noErr {muted = muteValue != 0}
        var nameAddress = audioAddress(kAudioObjectPropertyName)
        var nameRef: Unmanaged<CFString>?
        size = UInt32(MemoryLayout.size(ofValue:nameRef))
        if AudioObjectGetPropertyData(id,&nameAddress,0,nil,&size,&nameRef) == noErr, let nameRef {
            name = nameRef.takeRetainedValue() as String
        }
    }

    private func readFloat(_ property: AudioObjectPropertyAddress) -> Float? {
        var address = property
        var level: Float = 0
        var size = UInt32(MemoryLayout<Float>.size)
        guard AudioObjectGetPropertyData(id,&address,0,nil,&size,&level) == noErr, level.isFinite else {return nil}
        return level
    }
}

struct LyricWord {
    let time:Double
    let text:String
}

/// Words with the time each is sung. Uses the line's own word times (enhanced LRC "<mm:ss.xx>")
/// when it has them; otherwise spreads the words over the line by length, at a natural singing
/// pace (about 12 characters a second), finishing before the next line. Text without spaces
/// (Chinese, Japanese) is spread character by character.
func lyricWords(_ text: String,start: Double,next: Double?,timed: [LyricWord] = []) -> [LyricWord] {
    if !timed.isEmpty {return timed}
    let tagged = timedWords(text)
    if !tagged.isEmpty {return tagged}
    let spaced = try! NSRegularExpression(pattern:#"\S+\s*"#)
    let ns = text as NSString
    var pieces = spaced.matches(in:text,range:NSRange(location:0,length:ns.length)).map {ns.substring(with:$0.range)}
    if pieces.count == 1,text.count > 4,!text.contains(" ") {pieces = text.map(String.init)}
    let lengths = pieces.map {Double($0.trimmingCharacters(in:.whitespaces).count)}
    let total = lengths.reduce(0,+)
    guard total > 0 else {return []}
    let natural = max(0.8,total * 0.085)
    let duration = next.map {min(natural,max(0.3,($0 - start) * 0.92))} ?? natural
    var time = start
    var result = [LyricWord]()
    for (piece,length) in zip(pieces,lengths) {
        result.append(LyricWord(time:time,text:piece))
        time += duration * length / total
    }
    return result
}
/// NetEase's word-timed lyrics ("yrc"): "[27360,1290](27360,240,0)I've (27600,90,0)been …", times in
/// milliseconds. Credit lines written as JSON ("{"t":0,…}") are skipped.
func parseWordTimedLyrics(_ input: String) -> [Line] {
    let lineTag = try! NSRegularExpression(pattern:#"^\[(\d+),(\d+)\]"#)
    let wordTag = try! NSRegularExpression(pattern:#"\((\d+),(\d+),-?\d+\)"#)
    return input.components(separatedBy:.newlines).compactMap { row -> Line? in
        let s = row as NSString
        guard let head = lineTag.firstMatch(in:row,range:NSRange(location:0,length:s.length)),
              let start = Double(s.substring(with:head.range(at:1))) else {return nil}
        let body = NSRange(location:NSMaxRange(head.range),length:s.length - NSMaxRange(head.range))
        let tags = wordTag.matches(in:row,range:body)
        var syllables = [LyricWord]()
        for (index,tag) in tags.enumerated() {
            let end = index + 1 < tags.count ? tags[index + 1].range.location : s.length
            let text = s.substring(with:NSRange(location:NSMaxRange(tag.range),length:end - NSMaxRange(tag.range)))
            guard let time = Double(s.substring(with:tag.range(at:1))),!text.isEmpty else {continue}
            syllables.append(LyricWord(time:time / 1000,text:text))
        }
        let words = (syllables.isEmpty ? s.substring(with:body) : syllables.map(\.text).joined()).trimmingCharacters(in:.whitespaces)
        return Line(at:start / 1000,words:words,syllables:syllables)
    }.sorted {$0.at < $1.at}
}

func timedWords(_ text:String)->[LyricWord] {
    let exp = try! NSRegularExpression(pattern:#"<(\d+):(\d+(?:\.\d+)?)>([^<]*)"#)
    let line = text as NSString
    return exp.matches(in:text,range:NSRange(location:0,length:line.length)).compactMap{match in
        guard let minute = Double(line.substring(with:match.range(at:1))),let second = Double(line.substring(with:match.range(at:2))) else {return nil}
        return LyricWord(time:minute*60+second,text:line.substring(with:match.range(at:3)))
    }
}

/// Whether macOS lets Overhead control an app with Apple Events (Spotify's and Music's
/// AppleScript), checked without asking. Overhead reads Spotify and Music this way only once it's
/// allowed; the prompt comes the first time someone uses a feature that needs it (the heart,
/// shuffle or repeat), so a new install asks for nothing up front.
enum Automation {
    private static let lock = NSLock()
    private static var checked: [String:(allowed: Bool,at: TimeInterval)] = [:]

    /// Call off the main thread. Rechecked every 20 seconds until allowed (it may be allowed in
    /// System Settings meanwhile); once allowed, kept.
    static func allowed(_ bundle: String) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if let last = checked[bundle],last.allowed || now - last.at < 20 {lock.unlock();return last.allowed}
        lock.unlock()
        #if OVERHEAD_TESTS
        let allowed = ProcessInfo.processInfo.environment["OVERHEAD_AUTOMATION_DENIED"] == nil
        #else
        let target = NSAppleEventDescriptor(bundleIdentifier:bundle)
        let allowed = target.aeDesc.map {AEDeterminePermissionToAutomateTarget($0,typeWildCard,typeWildCard,false) == noErr} ?? false
        #endif
        lock.lock(); checked[bundle] = (allowed,now); lock.unlock()
        return allowed
    }

    /// Forgets the last check, after the person used a feature that asked.
    static func recheck(_ bundle: String) {
        lock.lock(); checked[bundle] = nil; lock.unlock()
    }
}
