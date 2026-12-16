import SwiftUI
import Intents
import UniformTypeIdentifiers
import CoreImage
import CoreLocation
import Combine
import CoreAudio
import MediaPlayer

/// Silence Mode, lock chimes, the per-app equalizer and the live waveform.
extension Desk {
    func setLiveWaveform(_ enabled: Bool) {
        let request = UUID()
        waveformRequest = request
        waveformStarting = enabled
        if !enabled {waveformActive = false}
        UserDefaults.standard.set(enabled,forKey:"liveWaveform")
        meterQueue.async { [weak self] in
            guard let self else {return}
            var problem: String?
            if enabled {
                do {try self.audioMeter.start()}
                catch {problem = error.localizedDescription}
            } else {
                self.audioMeter.stop()
            }
            let failure = problem
            DispatchQueue.main.async {
                guard self.waveformRequest == request else {return}
                self.waveformStarting = false
                self.waveformActive = enabled && failure == nil
                self.meterRunning = self.waveformActive
                self.lastPlayingAt = ProcessInfo.processInfo.systemUptime
                if let failure {
                    UserDefaults.standard.set(false,forKey:"liveWaveform")
                    self.message = failure
                }
            }
        }
    }

    /// The live waveform listens to system audio only while something plays, and for a few
    /// seconds after a pause (so pausing and resuming doesn't restart it). Otherwise the audio tap
    /// and its audio thread would keep running, and the Mac recording system audio, all day.
    func syncWaveformTap() {
        guard waveformActive,!waveformStarting else {return}
        let now = ProcessInfo.processInfo.systemUptime
        if track.playing {lastPlayingAt = now}
        let wanted = track.playing || now - lastPlayingAt < 8
        guard wanted != meterRunning else {return}
        meterRunning = wanted
        let meter = audioMeter
        meterQueue.async { [weak self] in
            guard wanted else {meter.stop();return}
            do {try meter.start()} catch {
                // Access was taken away since it started: turn the setting off and say why.
                let reason = error.localizedDescription
                DispatchQueue.main.async {
                    guard let self,self.meterRunning else {return}
                    self.meterRunning = false
                    self.waveformActive = false
                    UserDefaults.standard.set(false,forKey:"liveWaveform")
                    self.message = reason
                }
            }
        }
    }

    /// Settings → Equalizer → Audio Source.
    func chooseEQSource(_ choice: String) {
        eqSourceChoice = choice
        detachEQ()
        eqFailure = nil
        refreshEQRoute(reload:true)
    }

    /// The app Automatic follows: the one Overhead's player shows, while it has a song.
    var automaticEQBundle: String? {
        guard mediaPlayer,!track.title.isEmpty else {return nil}
        if !track.app.isEmpty {return track.app}
        switch track.source {
        case "Spotify": return "com.spotify.client"
        case AppleMusic.source: return AppleMusic.bundle
        default: return nil
        }
    }

    /// Attaches the equalizer to the chosen app (or the playing one, for Automatic), loading that
    /// app's saved curve. Automatic leaves the audio alone while the curve is flat, so nothing is
    /// rerouted until a band is moved.
    func refreshEQRoute(reload: Bool = false) {
        let choice = eqSourceChoice
        if choice == EQSource.local {
            detachEQ()
            if reload || eqTarget != EQSource.local {eqTarget = EQSource.local;loadGains()}
            return
        }
        guard let bundle = choice == EQSource.automatic ? automaticEQBundle : choice else {
            // Nothing playing: keep the last app's curve on screen.
            if reload {loadGains()}
            return
        }
        let name = EQSource.name(for:bundle)
        if reload || eqTarget != name {eqTarget = name;loadGains()}
        guard eqEnabled else {detachEQ();return}
        let flat = !gains.contains {abs($0) >= 0.05}
        if flat && choice == EQSource.automatic {detachEQ();return}
        if appEQ.active && eqAttachedBundle == bundle {return}
        if let failure = eqFailure,failure.bundle == bundle,Date().timeIntervalSince(failure.time) < 10 {return}
        detachEQ()
        guard let process = EQSource.process(for:bundle) else {return}
        do {
            try appEQ.startProcess(process)
            eqAttachedBundle = bundle
            eqFailure = nil
            for (index,value) in gains.enumerated() {appEQ.setBand(index,gain:value)}
        } catch {
            eqFailure = (bundle,Date())
            message = error.localizedDescription
        }
    }

    func detachEQ() {
        if appEQ.active {appEQ.stop()}
        eqAttachedBundle = nil
    }

    private func loadGains() {
        let saved = (UserDefaults.standard.array(forKey:"eq."+eqTarget) as? [NSNumber])?.map(\.floatValue) ?? []
        let restored = saved.count == 3 ? [0,saved[0],saved[1],0,saved[2]] : saved
        setGains(restored.count == equalizerFrequencies.count ? restored : Array(repeating:0,count:equalizerFrequencies.count))
    }

    func setSilence(_ enabled: Bool) {
        guard enabled != silenceEnabled else {return}
        if enabled && silence.apply() {
            lockChimes.stop()
            silenceEnabled = true
        } else {
            silenceEnabled = false
            let restored = silence.restore()
            if enabled {message = "Silence Mode is unavailable for the current audio output."}
            else if !restored {message = "Overhead will restore disconnected audio outputs when they reconnect."}
            if enabled || !restored {
                showIndicator(NotchIndicator(label:message,icon:"exclamationmark.circle"))
            }
            return
        }
    }

    func maintainSilence() {
        guard silenceEnabled,!silence.apply() else {return}
        setSilence(false)
        message = "Silence Mode turned off because the current audio output cannot be muted."
        showIndicator(NotchIndicator(label:message,icon:"exclamationmark.circle"))
    }

    func restoreAudioOnQuit() {
        silenceEnabled = false
        silence.restore()
    }

    func previewLockChime(_ locked: Bool) {
        guard !silenceEnabled else {return}
        lockChimes.play(locked:locked)
    }

    func gain(_ index: Int, _ value: Float) {
        guard gains.indices.contains(index), value.isFinite else {return}
        var next = gains
        next[index] = min(12,max(-12,value))
        setGains(next)
        // Moving the first band off flat attaches Automatic to the playing app.
        if !appEQ.active {refreshEQRoute()}
    }

    /// Settings → Equalizer → Preset: replaces the current app's curve.
    func applyEQPreset(_ preset: EQPreset) {
        setGains(preset.gains)
        if preset.gains.allSatisfy({$0 == 0}) {
            if eqSourceChoice == EQSource.automatic {detachEQ()}
        } else if !appEQ.active {refreshEQRoute()}
    }

    /// The preset the current curve matches, if any ("Custom" otherwise).
    var currentEQPreset: EQPreset? {EQPreset.all.first {zip($0.gains,gains).allSatisfy {abs($0 - $1) < 0.05}}}

    func resetEQ() {
        setGains(Array(repeating:0,count:equalizerFrequencies.count))
        if eqSourceChoice == EQSource.automatic {detachEQ()}
    }

    func setGains(_ values: [Float]) {
        gains = values
        for (index,value) in values.enumerated() {
            if appEQ.active {appEQ.setBand(index,gain:value)} else {local.eq.bands[index].gain = value}
        }
        UserDefaults.standard.set(values.map {NSNumber(value:$0)},forKey:"eq."+eqTarget)
    }
}

/// Audio Source choices and how an app is found among Core Audio's processes.
enum EQSource {
    static let automatic = "Automatic"
    static let local = "Local files"

    /// The app's name, remembered: the equalizer asks every second while it waits for audio.
    static func name(for bundle: String) -> String {
        if let known = names[bundle] {return known}
        var found: String?
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier:bundle).first,let name = app.localizedName {found = name}
        else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle) {
            found = FileManager.default.displayName(atPath:url.path).replacingOccurrences(of:".app",with:"")
        }
        guard let found else {return bundle}
        names[bundle] = found
        return found
    }
    nonisolated(unsafe) private static var names = [String:String]()

    /// The process playing for an app: the app itself, else its helpers (Chrome and other
    /// browsers play from helper processes; Safari from WebKit's), preferring one that's playing.
    static func process(for bundle: String,in processes: [[String:Any]] = FinchEQ.audioProcesses()) -> NSNumber? {
        func matches(_ candidate: String) -> Bool {
            candidate == bundle || candidate.hasPrefix(bundle + ".")
                || (bundle == "com.apple.Safari" && candidate.hasPrefix("com.apple.WebKit"))
        }
        let candidates = processes.filter {matches($0["bundle"] as? String ?? "")}
        let exactPlaying = candidates.first {($0["bundle"] as? String) == bundle && ($0["playing"] as? Bool) == true}
        let anyPlaying = candidates.first {($0["playing"] as? Bool) == true}
        let exact = candidates.first {($0["bundle"] as? String) == bundle}
        return (exactPlaying ?? anyPlaying ?? exact)?["object"] as? NSNumber
    }

    /// Apps playing audio now, by bundle ID.
    static func playingApps() -> [String:String] {
        var result = [String:String]()
        for process in FinchEQ.audioProcesses() where (process["playing"] as? Bool) == true {
            guard let bundle = process["bundle"] as? String,!bundle.isEmpty else {continue}
            result[bundle] = process["name"] as? String ?? bundle
        }
        return result
    }
}

/// Equalizer presets for the five bands (Sub 50 Hz, Low 120 Hz, Mid 1 kHz, Presence 3.5 kHz,
/// Air 8 kHz), in dB. Styles that came out nearly the same curve share one preset.
struct EQPreset: Identifiable,Equatable {
    let name: String
    let gains: [Float]
    var id: String {name}

    static let all = [
        EQPreset(name:"Flat",gains:[0,0,0,0,0]),
        EQPreset(name:"Bass Boost",gains:[7,5,0,0,0]),
        EQPreset(name:"Hip-Hop / Rap / R&B",gains:[5,4,-1,1,2]),
        EQPreset(name:"Electronic / Dance",gains:[6,2,-2,2,5]),
        EQPreset(name:"Rock / Pop",gains:[3,2,-1,3,3]),
        EQPreset(name:"Vocal / Podcast",gains:[-4,-2,3,4,1]),
        EQPreset(name:"Live",gains:[-1,1,2,3,2]),
        EQPreset(name:"Acoustic / Classical",gains:[1,2,1,0,4]),
        EQPreset(name:"Treble Boost",gains:[0,0,0,3,6]),
    ]
}
