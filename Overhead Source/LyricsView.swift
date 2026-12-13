import SwiftUI

/// The current lyric line, lit word by word as it's sung (Syllable Timing). With `start` (and the
/// next line's time) it works for every song; without, only for lyrics that carry word times.
struct LyricsView:View {
    let line:String,position:Double
    var start:Double? = nil
    var next:Double? = nil
    var syllables:[LyricWord] = []
    @AppStorage("syllableTiming") private var syllableTiming = true
    var body:some View {
        let words = start.map {lyricWords(line,start:$0,next:next,timed:syllables)} ?? (syllables.isEmpty ? timedWords(line) : syllables)
        if words.isEmpty {Text(line)}
        else if !syllableTiming {Text(words.map(\.text).joined())}
        else {
            Text(words.reduce(into:AttributedString()){result,item in
                var segment = AttributedString(item.text)
                segment.foregroundColor = position >= item.time ? .primary : .secondary
                result += segment
            })
        }
    }
}
