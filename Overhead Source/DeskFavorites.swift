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
        return spotify.connected ? spotify.liked == true : favorites.contains(track.spotifyID)
    }

    /// Whether the heart can be pressed right now (false while a change is saving).
    var spotifyHeartReady: Bool {
        if isAppleMusicTrack {return !musicFavoriteSaving}
        return !spotify.connected || (!spotify.saving && spotify.liked != nil)
    }

    var isAppleMusicTrack: Bool { track.app == AppleMusic.bundle || track.source == AppleMusic.source }

    func refreshMusicFavorite() {
        let identity = track.identity
        musicFavoriteQueue.async {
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
        let id = track.spotifyID
        guard !id.isEmpty else {return}
        if spotify.connected {
            spotify.toggleLike()
            return
        }
        if !favorites.insert(id).inserted {favorites.remove(id)}
        UserDefaults.standard.set(favorites.sorted(),forKey:"spotifyFavorites")
    }
}
