import AppKit
import IOKit.ps

/// Push notifications that replace most polling: Spotify and Music announce every playback change
/// (play, pause, skip, shuffle, repeat), and IOKit announces power source changes. A slow poll
/// stays as a safety net.
extension Desk {
    static let spotifyChanged = Notification.Name("com.spotify.client.PlaybackStateChanged")
    static let musicChanged = Notification.Name("com.apple.Music.playerInfo")

    func watchPlayerEvents() {
        for name in [Self.spotifyChanged,Self.musicChanged] {
            DistributedNotificationCenter.default().addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in
                guard let self else {return}
                self.playerEventsSeen = true
                self.lastPoll = .distantPast
                self.poll()
            }
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else {return}
            let desk = Unmanaged<Desk>.fromOpaque(context).takeUnretainedValue()
            desk.powerChanged = true
            desk.tick()
        },context)?.takeRetainedValue() {
            powerSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(),source,.defaultMode)
        }
    }

    /// How often to read players that don't push changes. Browser playback (and Automatic while
    /// the Now Playing helper is down) has no events, so it stays at 2 seconds.
    var pollInterval: TimeInterval {
        if source == "Browser" {return 2}
        if source == "Automatic" {return followsAnyApp ? 15 : (playerEventsSeen ? 4 : 2)}
        return playerEventsSeen ? 15 : 2
    }

    /// Battery and charger state, read when IOKit reports a change (and once a minute anyway).
    func refreshPowerIfNeeded() {
        let now = ProcessInfo.processInfo.systemUptime
        guard powerChanged || now - lastPowerRead > 60 else {return}
        powerChanged = false
        lastPowerRead = now
        let currentPower = powerStatus()
        guard currentPower != power else {return}
        let oldState = power.components(separatedBy:" · ").last
        let newState = currentPower.components(separatedBy:" · ").last
        if oldState != newState {
            showIndicator(NotchIndicator(label:currentPower,icon:newState == "Plugged in" ? "bolt.fill" : "battery.25percent",kind:.charger))
        }
        power = currentPower
    }
}
