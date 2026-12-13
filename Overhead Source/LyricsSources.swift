import Foundation

/// Where timed lyrics come from. LRCLIB (open, community-run) is asked first. With More Lyrics
/// Sources on, NetEase Cloud Music is also asked for the same lyrics timed word by word (used only
/// when its lines match LRCLIB's words and times). When LRCLIB has nothing usable, NetEase and then
/// Kugou are asked for any timed lyrics: neither
/// needs an account or key, and they're what lyrics apps such as LyricsX fall back on. Only the
/// title, artist and length are sent.
///
/// The extra sources return the nearest search result, so a result is used only when its title and
/// artist match and, when the length is known, it's within 4 seconds (so the timing lines up).
/// Their credit lines ("作词 : …", "Producer: …") and title lines are removed.
enum LyricsSource: String {
    case lrclib = "LRCLIB", netease = "NetEase Cloud Music", kugou = "Kugou"

    static var extraSourcesEnabled: Bool {
        UserDefaults.standard.object(forKey:"extraLyricsSources") as? Bool ?? true
    }
}

func findTimedLyrics(title: String,artist: String,album: String,duration: Double) async -> [Line]? {
    await findTimedLyricsWithSource(title:title,artist:artist,album:album,duration:duration)?.lines
}

func findTimedLyricsWithSource(title: String,artist: String,album: String,duration: Double,
                               sources: [LyricsSource]? = nil) async -> (lines: [Line],source: LyricsSource)? {
    let order = sources ?? (LyricsSource.extraSourcesEnabled ? [.lrclib,.netease,.kugou] : [.lrclib])
    for source in order {
        if Task.isCancelled {return nil}
        let lines: [Line]?
        switch source {
        case .lrclib: lines = await lrclibLyrics(title:title,artist:artist,album:album,duration:duration)
        case .netease: lines = await neteaseLyrics(title:title,artist:artist,duration:duration)
        case .kugou: lines = await kugouLyrics(title:title,artist:artist,duration:duration)
        }
        if let lines,!lines.isEmpty {
            // LRCLIB times lines, not words: NetEase often has the same lyrics timed word by word.
            if source == .lrclib,order.contains(.netease),!lines.contains(where:{!$0.syllables.isEmpty}),
               let timed = await neteaseLyrics(title:title,artist:artist,duration:duration,wordTimedOnly:true),
               LyricsMatch.sameLyrics(lines,timed) {
                return (timed,.netease)
            }
            return (lines,source)
        }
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
    let (data,response) = try await lyricsSession.data(from:url.url!)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {throw URLError(.badServerResponse)}
    return try JSONSerialization.jsonObject(with:data) as? [String:Any] ?? [:]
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
        text.folding(options:[.diacriticInsensitive,.caseInsensitive,.widthInsensitive],locale:nil)
            .unicodeScalars.filter {CharacterSet.alphanumerics.contains($0)}.map(String.init).joined()
    }

    static func titleMatches(_ candidate: String,_ title: String) -> Bool {
        let a = key(plainTitle(candidate)), b = key(plainTitle(title))
        return !a.isEmpty && a == b
    }

    static func artistMatches(_ candidates: [String],_ artist: String) -> Bool {
        let wanted = key(mainArtist(artist))
        guard !wanted.isEmpty else {return false}
        return candidates.contains { name in
            let k = key(name)
            return !k.isEmpty && (k == wanted || k.contains(wanted) || wanted.contains(k))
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
    if seconds > 0,let result = try? await json("https://lrclib.net/api/get",
        ["track_name":title,"artist_name":artist,"album_name":album,"duration":String(Int(seconds.rounded()))]) {
        let lines = parseLyrics(result["syncedLyrics"] as? String ?? "")
        if !lines.isEmpty {return lines}
    }
    if Task.isCancelled {return nil}
    let plainTitle = LyricsMatch.plainTitle(title), mainArtist = LyricsMatch.mainArtist(artist)
    var queries = [(title,artist)]
    if (plainTitle,mainArtist) != (title,artist),!plainTitle.isEmpty {queries.append((plainTitle,mainArtist))}
    for (name,by) in queries {
        guard let results = try? await jsonArray("https://lrclib.net/api/search",["track_name":name,"artist_name":by]) else {continue}
        if Task.isCancelled {return nil}
        let synced = results.compactMap { result -> (lines: [Line],gap: Double)? in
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

/// NetEase lyrics, word-timed ("yrc") when it has them. With `wordTimedOnly`, nil unless word-timed.
private func neteaseLyrics(title: String,artist: String,duration: Double,wordTimedOnly: Bool = false) async -> [Line]? {
    let query = "\(LyricsMatch.plainTitle(title)) \(LyricsMatch.mainArtist(artist))"
    guard let found = try? await lyricsJSON("https://music.163.com/api/search/get",[("s",query),("type","1"),("limit","10")]),
          let songs = (found["result"] as? [String:Any])?["songs"] as? [[String:Any]] else {return nil}
    let matches = songs.filter { song in
        let artists = (song["artists"] as? [[String:Any]] ?? []).compactMap {$0["name"] as? String}
        let length = (song["duration"] as? Double ?? 0) / 1000
        return LyricsMatch.titleMatches(song["name"] as? String ?? "",title)
            && LyricsMatch.artistMatches(artists,artist) && LyricsMatch.lengthMatches(length,duration)
    }
    for song in matches.prefix(3) {
        if Task.isCancelled {return nil}
        guard let id = song["id"] as? Int,
              let result = try? await lyricsJSON("https://music.163.com/api/song/lyric",[("id",String(id)),("lv","1"),("yv","1")]) else {continue}
        if let yrc = (result["yrc"] as? [String:Any])?["lyric"] as? String {
            let lines = LyricsMatch.clean(parseWordTimedLyrics(yrc),title:title,artist:artist)
            if lines.filter({!$0.words.isEmpty}).count >= 4 && lines.contains(where:{!$0.syllables.isEmpty}) {return lines}
        }
        guard !wordTimedOnly,let text = (result["lrc"] as? [String:Any])?["lyric"] as? String else {continue}
        let lines = LyricsMatch.clean(parseLyrics(text),title:title,artist:artist)
        if lines.filter({!$0.words.isEmpty}).count >= 4 {return lines}
    }
    return nil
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
