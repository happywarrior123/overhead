import AppKit
import ApplicationServices

/// Apple Music's Favorite flag for the current song.
///
/// Songs in the library are read and changed through AppleScript directly. Songs streamed from the
/// Apple Music catalog report as "URL track" on macOS 26, and Music ignores `favorited` on them.
/// What works (tested on macOS 26 with the user's approval): `duplicate` the playing song to the
/// library *source* (not a playlist, which fails with "Can only duplicate subscription tracks to
/// library source"), then set `favorited` on the library copy. The streamed reference keeps
/// reporting false, so the library copy is the source of truth for reading the heart too.
/// Radio stations can't be added, so they still can't be favorited; for those Overhead brings
/// Music forward with the song selected (AppleMusic.revealCurrentSong).
enum AppleMusicFavorite {
    static let bundle = AppleMusic.bundle

    struct State: Equatable {
        var favorited: Bool?
        /// Music couldn't add the song to the library (a radio station), so only Music can
        /// favorite it.
        var notInLibrary = false
    }

    /// Reads the current song's state. Call off the main thread.
    static func read() -> State {
        state(from:run(action:"read"))
    }

    /// Sets the current song's state and returns what Music reports afterwards. Favoriting a
    /// streamed song adds it to the library first, as Music does by default when you favorite;
    /// unfavoriting leaves it in the library. Call off the main thread.
    static func set(_ favorited: Bool) -> State {
        state(from:run(action:favorited ? "favorite" : "unfavorite"))
    }

    private static func state(from result: String?) -> State {
        switch result {
        case "true": State(favorited:true)
        case "false": State(favorited:false)
        case "unavailable": State(notInLibrary:true)
        default: State()
        }
    }

    /// One script for every action, so the song can't change between finding and setting it.
    /// Returns "true" or "false" (the favorite afterwards), "unavailable" when a streamed song
    /// can't be added to the library, or nil when nothing is playing or Music didn't answer.
    private static func run(action: String) -> String? {
        let script = """
        with timeout of 12 seconds
        tell application "Music"
            if player state is stopped then return "stopped"
            set t to current track
            if (class of t as text) is not "URL track" then
                if "\(action)" is "favorite" then set favorited of t to true
                if "\(action)" is "unfavorite" then set favorited of t to false
                return favorited of t as text
            end if
            set n to name of t
            set a to artist of t
            set al to album of t
            set matches to (every track of library playlist 1 whose name is n and artist is a and album is al)
            if matches is {} then set matches to (every track of library playlist 1 whose name is n and artist is a)
            if matches is {} then
                if "\(action)" is not "favorite" then return "false"
                try
                    duplicate t to (first source whose kind is library)
                end try
                repeat 16 times
                    set matches to (every track of library playlist 1 whose name is n and artist is a)
                    if matches is not {} then exit repeat
                    delay 0.5
                end repeat
                if matches is {} then return "unavailable"
            end if
            set libraryCopy to item 1 of matches
            if "\(action)" is "favorite" then set favorited of libraryCopy to true
            if "\(action)" is "unfavorite" then set favorited of libraryCopy to false
            return favorited of libraryCopy as text
        end tell
        end timeout
        """
        guard let result = try? readScript(script).stringValue,result != "stopped" else {return nil}
        return result
    }
}
