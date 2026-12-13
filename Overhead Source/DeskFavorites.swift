import SwiftUI
import Intents
import UniformTypeIdentifiers
import CoreImage
import CoreLocation
import Combine
import CoreAudio
import MediaPlayer

/// The heart: Spotify Liked Songs and Apple Music favorites.
extension Desk {
    var currentFavorite: Bool {
        if isAppleMusicTrack {return musicFavorite.favorited == true}
        if spotify.connected,!track.spotifyID.isEmpty {return spotify.liked == true}
        return spotifyLike?.title == track.title && spotifyLike?.liked == true
    }

    /// Whether the heart can be pressed right now (false while a change is saving).
    var spotifyHeartReady: Bool {
        if isAppleMusicTrack {return !musicFavoriteSaving}
        if spotify.connected,!track.spotifyID.isEmpty {return !spotify.saving && spotify.liked != nil}
        return !spotifyLikeSaving
    }

    var isAppleMusicTrack: Bool { track.app == AppleMusic.bundle || track.source == AppleMusic.source }
    var isSpotifyTrack: Bool { track.source == "Spotify" || track.app == SpotifyLikeButton.bundle }

    /// Reads whether the playing Spotify song is liked, from the Spotify app's like button: on a
    /// song change (soon) and otherwise every few seconds, so a like made in Spotify shows too.
    func refreshSpotifyLike(soon: Bool = false) {
        guard !spotifyLikeSaving,soon || Date().timeIntervalSince(spotifyLikeRead) > 4 else {return}
        spotifyLikeRead = Date()
        let title = track.title
        // Spotify fills its bar a moment after the song changes.
        musicFavoriteQueue.asyncAfter(deadline:.now() + (soon ? 0.6 : 0)) {
            let state = SpotifyLikeButton.read()
            DispatchQueue.main.async {
                guard !self.spotifyLikeSaving,self.track.title == title,let state,state.title == title else {return}
                if self.spotifyLike != state {self.spotifyLike = state}
            }
        }
    }

    /// The heart for Spotify without a connected account: presses Spotify's own like button.
    func toggleSpotifyLike() {
        guard !spotifyLikeSaving,!track.title.isEmpty else {return}
        let title = track.title,previous = spotifyLike,next = !currentFavorite
        spotifyLikeSaving = true
        spotifyLike = SpotifyLikeButton.State(title:title,liked:next)
        musicFavoriteQueue.async {
            let state = SpotifyLikeButton.set(next,title:title)
            DispatchQueue.main.async {
                self.spotifyLikeSaving = false
                self.spotifyLikeRead = Date()
                guard self.track.title == title else {return}
                if let state {
                    self.spotifyLike = state
                } else {
                    self.spotifyLike = previous
                    self.message = AXIsProcessTrusted()
                        ? "Couldn't reach Spotify's like button. Try again in a moment."
                        : "Allow Overhead in System Settings → Privacy & Security → Accessibility to like songs in Spotify."
                }
            }
        }
    }

    func refreshMusicFavorite() {
        let identity = track.identity
        musicFavoriteQueue.async {
            // Not read until macOS allows controlling Music; pressing the heart asks.
            guard Automation.allowed(AppleMusic.bundle) else {return}
            let state = AppleMusicFavorite.read()
            DispatchQueue.main.async {
                if self.track.identity == identity && !self.musicFavoriteSaving {self.musicFavorite = state}
            }
        }
    }

    /// Apple doesn't let other apps favorite streamed songs (see AppleMusicFavorite). Over the
    /// lock screen this explains why; otherwise Music comes forward with the song selected, so its
    /// star is one click away.
    func showFavoriteNotice() {
        let locked = (CGSessionCopyCurrentDictionary() as? [String:Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        let revealed = !locked && AppleMusic.revealCurrentSong()
        let notice = revealed
            ? "Music couldn't add this to your library (radio stations can't be). Click the star in Music."
            : "Music couldn't add this to your library (radio stations can't be). Favorite it in Music."
        message = notice
        favoriteNotice = notice
        DispatchQueue.main.asyncAfter(deadline:.now()+6) { [weak self] in
            if self?.favoriteNotice == notice {self?.favoriteNotice = nil}
        }
    }

    func toggleMusicFavorite() {
        guard !musicFavoriteSaving else {return}
        if musicFavorite.notInLibrary {
            showFavoriteNotice()
            return
        }
        let next = !(musicFavorite.favorited ?? false)
        let identity = track.identity
        musicFavoriteSaving = true
        musicFavorite.favorited = next
        musicFavoriteQueue.async {
            let state = AppleMusicFavorite.set(next)
            Automation.recheck(AppleMusic.bundle)
            DispatchQueue.main.async {
                self.musicFavoriteSaving = false
                guard self.track.identity == identity else {return}
                self.musicFavorite = state
                if state.notInLibrary {self.showFavoriteNotice()}
            }
        }
    }

    func toggleFavorite() {
        if isAppleMusicTrack {toggleMusicFavorite();return}
        if spotify.connected,!track.spotifyID.isEmpty {
            spotify.toggleLike()
            return
        }
        if isSpotifyTrack {toggleSpotifyLike()}
    }
}
