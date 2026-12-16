import SwiftUI
import Intents
import UniformTypeIdentifiers
import CoreImage
import CoreLocation
import Combine
import CoreAudio
import MediaPlayer

/// Finding, caching and reading timed lyrics for the playing song.
extension Desk {
    func readingLyrics(at position: Double) -> [(line: Line, offset: Int)] {
        guard lyrics else {return []}
        let current = (lines.lastIndex(where:{$0.at <= position}) ?? -1)
        let start = max(0,current-2), end = min(lines.count,current+3)
        return (start..<max(start,end)).map { (lines[$0],$0-current) }
    }

    /// A scrolling column of timed lines around the current one, for the lock screen lyrics view.
    func lyricColumn(at position: Double,before: Int = 2,after: Int = 6) -> [(index: Int,at: Double,words: String,offset: Int)] {
        guard lyrics,!lines.isEmpty else {return []}
        let current = lines.lastIndex(where:{$0.at <= position}) ?? -1
        let start = max(0,current - before), end = min(lines.count,current + after + 1)
        return (start..<max(start,end)).map { ($0,lines[$0].at,lines[$0].words,$0 - current) }
    }

    /// When the current line started and when the next one starts, for word-by-word highlighting.
    func lyricSpan(at position: Double) -> (start: Double,next: Double?,syllables: [LyricWord])? {
        guard lyrics,let index = lines.lastIndex(where:{$0.at <= position}) else {return nil}
        return (lines[index].at,lines.indices.contains(index + 1) ? lines[index + 1].at : nil,lines[index].syllables)
    }

    func lyric(at position: Double) -> String {
        guard lyrics else {return ""}
        return lines.isEmpty ? lyric : (lines.last(where:{$0.at <= position})?.words ?? "")
    }

    func sampleLyricsForUITest() {
        lines = parseLyrics("[00:38]The horizon fades behind us\n[00:42]In the quiet between the lights\n[00:46]We can hear the city breathe\n[00:50]There is time before the morning\n[00:54]Let the moment stay")
    }

    func importLyrics() {
        let panel = NSOpenPanel();panel.allowedContentTypes = [UTType(filenameExtension:"lrc") ?? .plainText,.plainText]
        guard panel.runModal() == .OK,let url = panel.url else {return}
        do {let imported = parseLyrics(try String(contentsOf:url,encoding:.utf8))
            guard !imported.isEmpty else {message = "This file has no LRC timestamps.";return}
            lyricTask?.cancel();lines = imported;lyric = lines.last(where:{$0.at <= track.position})?.words ?? ""
        } catch {message = error.localizedDescription}
    }

    func refreshLyrics() {refreshLyrics(keepingLines:false)}

    func refreshLyrics(keepingLines: Bool) {
        lyricTask?.cancel()
        if !keepingLines {lines = []; lyric = ""}
        lyricsLookup = nil
        let t = track
        guard lyrics, !t.title.isEmpty, !t.artist.isEmpty else {
            // Between songs, keep waiting for the next one rather than dropping the layout.
            lyricsLoading = lyrics && t.title.isEmpty && source != "Local file"
            return
        }
        if let cached = lyricsCache[Self.lyricsKey(t)] {
            lyricsLookup = (t.identity,t.duration)
            lyricsLoading = false
            lines = cached
            lyric = lines.last(where:{ $0.at <= lyricPosition })?.words ?? ""
            return
        }
        if lines.isEmpty {lyric = "Looking up lyrics…"; lyricsLoading = true}
        lyricTask = Task { @MainActor in
            // Let the player finish reporting the new song (its length often arrives just after).
            try? await Task.sleep(for:.milliseconds(500))
            guard !Task.isCancelled,self.track.identity == t.identity else { return }
            let song = self.track
            self.lyricsLookup = (song.identity,song.duration)
            let result = await findTimedLyricsRetrying(title:song.title,artist:song.artist,album:song.album,
                                                       duration:song.duration) {@MainActor in self.track.identity == song.identity}
            guard !Task.isCancelled,let result else { return }
            let found = result.lines, unreachable = result.unreachable
            self.lyricsLoading = false
            if let found {
                if self.lyricsCache.count > 80 {self.lyricsCache.removeAll()}
                self.lyricsCache[Self.lyricsKey(song)] = found
                self.lines = found
                self.lyric = found.last(where:{ $0.at <= self.lyricPosition })?.words ?? ""
            } else {
                self.lines = []
                self.lyric = unreachable ? "Couldn’t reach the lyrics sources" : "No timed lyrics for this track"
            }
        }
    }

    /// Looks again when the current song's length changes after a lookup, keeping what's shown.
    func retryLyricsIfLengthSettled(_ t: Track) {
        guard lyrics,let lookup = lyricsLookup,lookup.identity == t.identity,
              t.duration.isFinite,t.duration > 0,abs(t.duration - lookup.duration) > 1.5 else {return}
        refreshLyrics(keepingLines:true)
    }
}
