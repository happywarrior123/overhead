import AppKit

/// Shuffle and repeat for Spotify and Apple Music. The button changes at once; the player's own
/// state follows on the next read.
extension Desk {
    private var controlsAppleMusic: Bool {track.app == AppleMusic.bundle || track.source == AppleMusic.source}

    func toggleShuffle() {
        if controlsAppleMusic {
            let next = !(track.shuffling ?? false)
            track.shuffling = next
            queue.async {
                do {try AppleMusic.setShuffle(next);Automation.recheck(AppleMusic.bundle)}
                catch {DispatchQueue.main.async {self.message = error.localizedDescription}}
                DispatchQueue.main.async {self.lastPoll = .distantPast;self.tick()}
            }
        } else {
            scriptCommand("set shuffling to not shuffling")
        }
    }

    /// Apple Music cycles off, all, one; Spotify toggles repeat on and off.
    func cycleRepeat() {
        if controlsAppleMusic {
            let current = track.repeatsOne ? "one" : (track.repeating == true ? "all" : "off")
            let next = AppleMusic.nextRepeat(after:current)
            AppleMusic.apply(AppleMusic.Modes(shuffling:track.shuffling ?? false,repeatMode:next),to:&track)
            queue.async {
                do {try AppleMusic.setRepeat(next);Automation.recheck(AppleMusic.bundle)}
                catch {DispatchQueue.main.async {self.message = error.localizedDescription}}
                DispatchQueue.main.async {self.lastPoll = .distantPast;self.tick()}
            }
        } else {
            scriptCommand("set repeating to not repeating")
        }
    }
}
