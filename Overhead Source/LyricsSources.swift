import Foundation

/// Where timed lyrics come from. LRCLIB (open, community-run) is preferred. With More Lyrics
/// Sources on, NetEase Cloud Music is asked at the same time, for the same lyrics timed word by word
/// (used only when its lines match LRCLIB's words and times) or, when LRCLIB has nothing usable, for
/// any timed lyrics; Kugou comes last. A lookup where a request failed is retried. Neither extra source
/// needs an account or key, and they're what lyrics apps such as LyricsX fall back on. Only the
/// title, artist and length are sent.
///
/// The extra sources return the nearest search result, so a result is used only when its title and
/// artist match and, when the length is known, it's within 4 seconds (so the timing lines up).
/// Their credit lines ("作词 : …", "Producer: …") and title lines are removed.
enum LyricsSource: String {
    case lrclib = "LRCLIB", netease = "NetEase Cloud Music", kugou = "Kugou"

    static let allSources: [LyricsSource] = [.lrclib,.netease,.kugou]

    static var extraSourcesEnabled: Bool {
        UserDefaults.standard.object(forKey:"extraLyricsSources") as? Bool ?? true
    }
}

/// Notes whether any request in a lookup failed (no connection, a timeout, a server error), as
/// opposed to every source answering that it has nothing. A lookup that failed is tried again.
final class LyricsTrace: @unchecked Sendable {
    @TaskLocal static var current: LyricsTrace?
    private let lock = NSLock()
    private var _failed = false
    var failed: Bool {lock.lock();defer {lock.unlock()};return _failed}
    static func noteFailure() {
        guard let trace = current else {return}
        trace.lock.lock();trace._failed = true;trace.lock.unlock()
    }
}

func findTimedLyrics(title: String,artist: String,album: String,duration: Double) async -> [Line]? {
    await findTimedLyricsWithSource(title:title,artist:artist,album:album,duration:duration)?.lines
}

/// A lookup where a request failed (offline, a timeout, a busy server) is tried again after 3 and
/// then 12 seconds, rather than settling on "no lyrics". `unreachable` means it still failed.
/// Nil when cancelled or when `stillWanted` says the song changed while waiting.
func findTimedLyricsRetrying(title: String,artist: String,album: String,duration: Double,
                             stillWanted: @escaping @Sendable () async -> Bool) async -> (lines: [Line]?,unreachable: Bool,attempts: Int)? {
    for attempt in 0..<3 {
        if attempt > 0 {
            try? await Task.sleep(for:.seconds(attempt == 1 ? 3 : 12))
            guard !Task.isCancelled,await stillWanted() else {return nil}
        }
        let trace = LyricsTrace()
        let found = await LyricsTrace.$current.withValue(trace) {
            await findTimedLyrics(title:title,artist:artist,album:album,duration:duration)
        }
        if Task.isCancelled {return nil}
        if found != nil || !trace.failed || attempt == 2 {
            return (found,found == nil && trace.failed,attempt + 1)
        }
    }
    return nil
}

func findTimedLyricsWithSource(title: String,artist: String,album: String,duration: Double,
                               sources: [LyricsSource]? = nil) async -> (lines: [Line],source: LyricsSource)? {
    let order = sources ?? (LyricsSource.extraSourcesEnabled ? [.lrclib,.netease,.kugou] : [.lrclib])
    // LRCLIB and NetEase are asked at the same time, so a song LRCLIB lacks doesn't wait for all
    // of LRCLIB's searches first. Kugou is asked only when both have nothing.
    async let fromLRCLIB = order.contains(.lrclib) ? lrclibLyrics(title:title,artist:artist,album:album,duration:duration) : nil
    async let fromNetEase = order.contains(.netease) ? neteaseLyrics(title:title,artist:artist,duration:duration) : nil
    let lrclib = await fromLRCLIB ?? [], netease = await fromNetEase ?? []
    if Task.isCancelled {return nil}
    let wordTimed = netease.contains(where:{!$0.syllables.isEmpty})
    if !lrclib.isEmpty {
        // LRCLIB times lines, not words: NetEase often has the same lyrics timed word by word.
        if !lrclib.contains(where:{!$0.syllables.isEmpty}),wordTimed,LyricsMatch.sameLyrics(lrclib,netease) {
            return (netease,.netease)
        }
        return (lrclib,.lrclib)
    }
    if !netease.isEmpty {return (netease,.netease)}
    if order.contains(.kugou),let lines = await kugouLyrics(title:title,artist:artist,duration:duration),!lines.isEmpty {
        return (lines,.kugou)
    }
    return nil
}

// MARK: - Requests

/// NetEase stores a cookie on the first request and then answers searches with unrelated trending
/// songs, so the extra sources use a session that keeps no cookies or cache.
private let lyricsSession: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieAcceptPolicy = .never
    configuration.httpShouldSetCookies = false
    configuration.urlCache = nil
    configuration.timeoutIntervalForRequest = 8
    return URLSession(configuration:configuration)
}()

private func lyricsJSON(_ base: String,_ params: [(String,String)]) async throws -> [String:Any] {
    var url = URLComponents(string:base)!
    url.queryItems = params.map {URLQueryItem(name:$0.0,value:$0.1)}
    do {
        let (data,response) = try await lyricsSession.data(from:url.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {throw URLError(.badServerResponse)}
        return try JSONSerialization.jsonObject(with:data) as? [String:Any] ?? [:]
    } catch {
        if !(error is CancellationError),(error as? URLError)?.code != .cancelled {LyricsTrace.noteFailure()}
        throw error
    }
}

/// An LRCLIB request: nil when it has no such song (404) or the request failed (noted in the trace).
private func lrclibJSON(_ path: String,_ params: [String:String]) async -> Any? {
    var url = URLComponents(string:"https://lrclib.net/api/" + path)!
    url.queryItems = params.map {URLQueryItem(name:$0.key,value:$0.value)}
    var request = URLRequest(url:url.url!,timeoutInterval:10)
    request.setValue("Overhead (macOS lyrics lookup)",forHTTPHeaderField:"User-Agent")
    do {
        let (data,response) = try await URLSession.shared.data(for:request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 {return nil}
        guard status == 200 else {LyricsTrace.noteFailure();return nil}
        return try JSONSerialization.jsonObject(with:data)
    } catch {
        if !(error is CancellationError),(error as? URLError)?.code != .cancelled {LyricsTrace.noteFailure()}
        return nil
    }
}

// MARK: - Matching

enum LyricsMatch {
    /// "Song (feat. X) - Remastered 2011" → "Song".
    static func plainTitle(_ title: String) -> String {
        title.replacingOccurrences(of:#"\s*[\(\[][^\)\]]*[\)\]]"#,with:"",options:.regularExpression)
            .replacingOccurrences(of:#"\s+-\s+.*$"#,with:"",options:.regularExpression)
            .trimmingCharacters(in:.whitespaces)
    }

    /// "A, B & C feat. D" → "A".
    static func mainArtist(_ artist: String) -> String {
        artist.components(separatedBy:[",","&"]).first?
            .replacingOccurrences(of:#"\s+(feat\.?|ft\.?|x|with)\s+.*$"#,with:"",options:[.regularExpression,.caseInsensitive])
            .trimmingCharacters(in:.whitespaces) ?? artist
    }

    /// Lowercased letters and digits only, accents removed.
    static func key(_ text: String) -> String {
        let folded = text.folding(options:[.diacriticInsensitive,.caseInsensitive,.widthInsensitive],locale:nil)
        let letters = folded.unicodeScalars.filter {CharacterSet.alphanumerics.contains($0)}.map(String.init).joined()
        // Names made only of symbols ("¥$") are compared as they are, without spaces.
        return letters.isEmpty ? folded.unicodeScalars.filter {!CharacterSet.whitespacesAndNewlines.contains($0)}.map(String.init).joined() : letters
    }

    static func titleMatches(_ candidate: String,_ title: String) -> Bool {
        let a = key(plainTitle(candidate)), b = key(plainTitle(title))
        if !a.isEmpty && a == b {return true}
        // Spotify censors some titles ("Ni**as In Paris"): each run of asterisks stands for letters.
        let wanted = plainTitle(title)
        guard wanted.contains("*") else {return false}
        let parts = wanted.components(separatedBy:"*").map {key($0)}
        guard parts.joined().count >= 3 else {return false}
        let pattern = "^" + parts.map {NSRegularExpression.escapedPattern(for:$0)}.joined(separator:"[a-z0-9]*") + "$"
        return a.range(of:pattern.replacingOccurrences(of:"[a-z0-9]*[a-z0-9]*",with:"[a-z0-9]*"),options:.regularExpression) != nil
    }

    /// Every artist named in "A, B & C feat. D" (and "with E" in the title), for matching results
    /// that list the song under another of its artists.
    static func allArtists(_ artist: String,title: String = "") -> [String] {
        var names = artist.components(separatedBy:CharacterSet(charactersIn:",&"))
            .flatMap {$0.components(separatedBy:" feat. ")}.flatMap {$0.components(separatedBy:" ft. ")}
            .flatMap {$0.components(separatedBy:" x ")}.flatMap {$0.components(separatedBy:" with ")}
        if let range = title.range(of:#"[\(\[](feat\.?|ft\.?|with) ([^\)\]]+)[\)\]]"#,options:[.regularExpression,.caseInsensitive]) {
            let inner = title[range].dropFirst().dropLast()
                .replacingOccurrences(of:#"^(feat\.?|ft\.?|with)\s+"#,with:"",options:[.regularExpression,.caseInsensitive])
            names += inner.components(separatedBy:CharacterSet(charactersIn:",&"))
        }
        var seen = Set<String>()
        return names.map {$0.trimmingCharacters(in:.whitespaces)}.filter {!$0.isEmpty && seen.insert(key($0)).inserted}
    }

    static func artistMatches(_ candidates: [String],_ artist: String) -> Bool {
        let wanted = key(mainArtist(artist))
        guard !wanted.isEmpty else {return false}
        // "Young Jeezy" and "Jeezy", "The Weeknd" and "Weeknd": compare without "the"/"young"/"lil".
        func bare(_ text: String) -> String {
            key(text.replacingOccurrences(of:#"^(the|young|lil|lil')\s+"#,with:"",options:[.regularExpression,.caseInsensitive]))
        }
        let wantedBare = bare(mainArtist(artist))
        return candidates.contains { name in
            let k = key(name)
            if k.isEmpty {return false}
            if k == wanted || k.contains(wanted) || wanted.contains(k) {return true}
            let b = bare(name)
            return wantedBare.count >= 3 && b == wantedBare
        }
    }

    static func lengthMatches(_ candidate: Double,_ duration: Double) -> Bool {
        guard duration.isFinite,duration > 0,candidate > 0 else {return true}
        return abs(candidate - duration) <= 4
    }

    /// True when two sets of lyrics are the same words at the same times: at least 60% of the
    /// first set's lines have a line in the other within a second whose words match.
    static func sameLyrics(_ lines: [Line],_ other: [Line]) -> Bool {
        let sung = lines.filter {!key($0.words).isEmpty}
        guard sung.count >= 4,!other.isEmpty else {return false}
        let agreeing = sung.filter { line in
            let k = key(line.words)
            return other.contains { candidate in
                guard abs(candidate.at - line.at) <= 1 else {return false}
                let c = key(candidate.words)
                return !c.isEmpty && (c == k || c.contains(k) || k.contains(c))
            }
        }
        return Double(agreeing.count) >= Double(sung.count) * 0.6
    }

    private static let creditLabels = ["producer","produced by","composer","composed by","lyricist","lyrics by",
        "written by","writer","arranger","arranged by","mixed by","mastered by","mixing engineer","mastering engineer",
        "recording engineer","vocal producer","op","sp","isrc"]

    /// Removes the credit and title lines that NetEase and Kugou put around the lyrics.
    static func clean(_ lines: [Line],title: String,artist: String) -> [Line] {
        let titleKey = key(plainTitle(title)), artistKey = key(mainArtist(artist))
        return lines.filter { line in
            let words = line.words.trimmingCharacters(in:.whitespaces)
            if let colon = words.firstIndex(where:{$0 == ":" || $0 == "："}) {
                let label = words[..<colon].trimmingCharacters(in:.whitespaces)
                let hasCJK = label.unicodeScalars.contains {(0x3000...0x9FFF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value)}
                if label.count <= 24 && (hasCJK || creditLabels.contains(label.lowercased())) {return false}
            }
            // "Title - Artist" or "Artist - Title" at the very start.
            if line.at < 1,words.contains(" - "),!titleKey.isEmpty,!artistKey.isEmpty {
                let k = key(words)
                if k.contains(titleKey) && k.contains(artistKey) {return false}
            }
            return true
        }
    }
}

// MARK: - LRCLIB

/// The exact lookup needs the song's length within a couple of seconds, so it falls back to a
/// search that tolerates a missing or slightly different length and simpler spellings.
private func lrclibLyrics(title: String,artist: String,album: String,duration: Double) async -> [Line]? {
    let seconds = duration.isFinite && duration > 0 ? duration : 0
    if seconds > 0,let result = await lrclibJSON("get",
        ["track_name":title,"artist_name":artist,"album_name":album,"duration":String(Int(seconds.rounded()))]) as? [String:Any] {
        let lines = parseLyrics(result["syncedLyrics"] as? String ?? "")
        if !lines.isEmpty {return lines}
    }
    if Task.isCancelled {return nil}
    let plainTitle = LyricsMatch.plainTitle(title), mainArtist = LyricsMatch.mainArtist(artist)
    // Named searches first (exact, then simpler spellings, then each other artist on the song),
    // then a free-text search, whose results must match the title and an artist.
    var queries: [[String:String]] = [["track_name":title,"artist_name":artist]]
    if !plainTitle.isEmpty {
        queries.append(["track_name":plainTitle,"artist_name":mainArtist])
        for other in LyricsMatch.allArtists(artist,title:title).dropFirst().prefix(2) {
            queries.append(["track_name":plainTitle,"artist_name":other])
        }
        queries.append(["q":"\(plainTitle) \(mainArtist)"])
    }
    var tried = Set<[String:String]>()
    for query in queries where tried.insert(query).inserted {
        guard let results = await lrclibJSON("search",query) as? [[String:Any]] else {continue}
        if Task.isCancelled {return nil}
        let checked = query["q"] == nil ? results : results.filter {
            LyricsMatch.titleMatches($0["trackName"] as? String ?? "",title)
                && LyricsMatch.artistMatches([$0["artistName"] as? String ?? ""],artist)
        }
        let synced = checked.compactMap { result -> (lines: [Line],gap: Double)? in
            let lines = parseLyrics(result["syncedLyrics"] as? String ?? "")
            guard !lines.isEmpty else {return nil}
            let length = (result["duration"] as? Double) ?? 0
            return (lines,seconds > 0 && length > 0 ? abs(length - seconds) : 0)
        }
        // With a known length, only a version within a few seconds lines up with the song.
        if let best = synced.filter({$0.gap <= 4}).min(by:{$0.gap < $1.gap}) {return best.lines}
    }
    return nil
}

// MARK: - NetEase Cloud Music

/// NetEase lyrics, word-timed ("yrc") when any of the matching versions has them, otherwise the
/// first matching version's line-timed lyrics.
private func neteaseLyrics(title: String,artist: String,duration: Double) async -> [Line]? {
    let query = "\(LyricsMatch.plainTitle(title)) \(LyricsMatch.mainArtist(artist))"
    guard let found = try? await lyricsJSON("https://music.163.com/api/search/get",[("s",query),("type","1"),("limit","10")]),
          let songs = (found["result"] as? [String:Any])?["songs"] as? [[String:Any]] else {return nil}
    let matches = songs.filter { song in
        let artists = (song["artists"] as? [[String:Any]] ?? []).compactMap {$0["name"] as? String}
        let length = (song["duration"] as? Double ?? 0) / 1000
        return LyricsMatch.titleMatches(song["name"] as? String ?? "",title)
            && LyricsMatch.artistMatches(artists,artist) && LyricsMatch.lengthMatches(length,duration)
    }
    var lineTimed: [Line]?
    for song in matches.prefix(3) {
        if Task.isCancelled {return nil}
        guard let id = song["id"] as? Int,
              let result = try? await lyricsJSON("https://music.163.com/api/song/lyric",[("id",String(id)),("lv","1"),("yv","1")]) else {continue}
        if let yrc = (result["yrc"] as? [String:Any])?["lyric"] as? String {
            let lines = LyricsMatch.clean(parseWordTimedLyrics(yrc),title:title,artist:artist)
            if lines.filter({!$0.words.isEmpty}).count >= 4 && lines.contains(where:{!$0.syllables.isEmpty}) {return lines}
        }
        guard lineTimed == nil,let text = (result["lrc"] as? [String:Any])?["lyric"] as? String else {continue}
        let lines = LyricsMatch.clean(parseLyrics(text),title:title,artist:artist)
        if lines.filter({!$0.words.isEmpty}).count >= 4 {lineTimed = lines}
    }
    return lineTimed
}

// MARK: - Kugou

private func kugouLyrics(title: String,artist: String,duration: Double) async -> [Line]? {
    // Kugou's own duration filter drops results that are off by under a second, so the length is
    // checked here instead.
    let params = [("ver","1"),("man","yes"),("client","pc"),
                  ("keyword","\(LyricsMatch.mainArtist(artist)) - \(LyricsMatch.plainTitle(title))")]
    guard let found = try? await lyricsJSON("https://lyrics.kugou.com/search",params),
          let candidates = found["candidates"] as? [[String:Any]] else {return nil}
    let matches = candidates.filter { candidate in
        let length = (candidate["duration"] as? Double ?? 0) / 1000
        return LyricsMatch.titleMatches(candidate["song"] as? String ?? "",title)
            && LyricsMatch.artistMatches([candidate["singer"] as? String ?? ""],artist)
            && LyricsMatch.lengthMatches(length,duration)
    }
    for candidate in matches.prefix(2) {
        if Task.isCancelled {return nil}
        guard let id = candidate["id"].map({"\($0)"}),let key = candidate["accesskey"] as? String,
              let result = try? await lyricsJSON("https://lyrics.kugou.com/download",
                  [("ver","1"),("client","pc"),("id",id),("accesskey",key),("fmt","lrc"),("charset","utf8")]),
              let encoded = result["content"] as? String,let data = Data(base64Encoded:encoded),
              let text = String(data:data,encoding:.utf8) else {continue}
        let lines = LyricsMatch.clean(parseLyrics(text),title:title,artist:artist)
        if lines.filter({!$0.words.isEmpty}).count >= 4 {return lines}
    }
    return nil
}
