import SwiftUI

/// What changed in each version, newest first, shown in Settings → About. Add an entry with
/// every release.
enum Changelog {
    struct Entry: Identifiable {
        let version: String
        let date: String
        let notes: [String]
        var id: String {version}
    }

    static let entries: [Entry] = [
        Entry(version:"0.50.1",date:"December 26, 2026",notes:[
            "The screen saver shows covers that aren't square whole too, at their own shape. They used to be cropped to a square.",
            "Full-Screen Artwork pans across a wide cover from side to side, and shows a tall poster or a slim banner whole over its own colors.",
        ]),
        Entry(version:"0.50.0",date:"December 22, 2026",notes:[
            "Covers that aren't square, like video stills, show posters and title logos, now show whole at their own shape in the notch and on the lock screen. They used to be cropped, or to spill over the title, the clock or the lyrics.",
            "A tall poster or a slim banner no longer fills the lock screen cropped with Album Cover on: it's shown whole over its own blurred colors.",
        ]),
        Entry(version:"0.49.0",date:"December 17, 2026",notes:[
            "Uninstalling takes one click: Settings → General → Uninstall Overhead… puts your menu bar and sound settings back, moves Overhead, its screen saver and its files to the Trash, and quits. You can keep your settings for a later reinstall.",
            "If Overhead won't open, the website has a one-line Terminal command that does the same.",
        ]),
        Entry(version:"0.48.0",date:"December 15, 2026",notes:[
            "Lyrics no longer give up when a request fails. A slow or busy lyrics server, or a moment offline, used to leave a song on \"No timed lyrics\" for the whole play. Now the lookup tries again after 3 and 12 seconds, and if it still can't connect it says so.",
            "More songs find lyrics: LRCLIB also searches by free text and under each of a song's other artists, and every source understands Spotify's censored titles (\"Ni**as In Paris\"), \"Young Jeezy\" vs \"Jeezy\", and artists named only in symbols (\"¥$\").",
            "Lyrics show up sooner for songs LRCLIB doesn't have: NetEase Cloud Music is asked at the same time instead of after all of LRCLIB's searches.",
        ]),
        Entry(version:"0.47.0",date:"December 15, 2026",notes:[
            "Live Waveform listens to system audio only while something plays (and for a few seconds after a pause), instead of all day. That saves battery, and the Mac no longer records system audio while nothing is playing.",
            "If Overhead loses System Audio Recording access, Live Waveform turns itself off and says why, instead of showing flat bars.",
            "Cleaned up the last compiler warnings.",
        ]),
        Entry(version:"0.46.0",date:"December 15, 2026",notes:[
            "The screen saver is rebuilt with Core Animation, so it moves smoothly at your display's frame rate instead of redrawing ten times a second.",
            "Behind the cover, the song's colors slowly turn and drift. Songs cross-fade, lyrics glide up to the next line, and words light up softly as they're sung.",
            "Full-Screen Artwork slowly pans across the cover so every part of it shows. Covers are sent at up to 1400 pixels, so they're sharp on a Retina screen.",
            "Preview Full Screen in Settings → Lock Screen shows the screen saver over the whole screen. Press Esc to leave.",
            "The Clock layout has soft moving colors and stays centered, drifting a few points over a minute so nothing stays in one spot.",
            "The timeline moves smoothly, long artist names end with an ellipsis, and a fine grain keeps the soft gradients from banding.",
        ]),
        Entry(version:"0.45.0",date:"December 13, 2026",notes:[
            "The Listening Display is gone: its window, the Listening Display item in the notch's right-click menu, and the Listening display choice for the player's left button (it changes to Shuffle).",
            "Settings it alone used are gone too: Widgets, Animated Artwork (album motion videos) and Device Glyph in Media Player. Glass Card, Card Position and Depth Effect now sit under Screen Saver Card, since the screen saver uses them.",
            "Clicking the artwork in the notch still brings the app that's playing to the front.",
        ]),
        Entry(version:"0.44.5",date:"December 13, 2026",notes:[
            "On the lock screen, the lyrics view stays on until you press the lyrics button again: clicking the background no longer closes it, and it's still on at the next lock.",
            "Songs without lyrics keep the lyrics view and say so, instead of switching to the full cover.",
            "Screen saver updates take effect right away: Overhead restarts macOS's screen saver helper (only while no screen saver is showing) so it loads the new version.",
        ]),
        Entry(version:"0.44.4",date:"December 13, 2026",notes:[
            "The player preview in Settings → Music matches the notch player: your chosen button on the left, then previous, play and next.",
            "Check for Updates looks at Overhead's releases on GitHub (no feed address to enter), and About links to the website and GitHub.",
            "Settings and Setup can install the screen saver, so Overhead shows up in System Settings → Screen Saver.",
            "The screen saver follows Glass Card, Depth Effect and Background Blur again.",
            "Out-of-date notes removed or corrected in Settings and Setup.",
        ]),
        Entry(version:"0.44.3",date:"December 13, 2026",notes:[
            "The screen saver looks like the expanded lock screen player: a big cover over soft song colors, lyrics beside it, and the song card below.",
            "A small date and time sit in the top-right corner, like the menu bar's, instead of a big clock.",
        ]),
        Entry(version:"0.44.2",date:"December 13, 2026",notes:[
            "The screen saver shows a sharp album cover instead of a small, blocky one, especially in Full-Screen Artwork.",
            "The installed screen saver now updates with Overhead.",
        ]),
        Entry(version:"0.44.1",date:"December 13, 2026",notes:[
            "A changelog in Settings → About shows what's new in each version.",
        ]),
        Entry(version:"0.44.0",date:"December 13, 2026",notes:[
            "The heart likes songs in Spotify and favorites them in Apple Music with no account to connect. For Spotify, Overhead presses Spotify's own like button; if Spotify's window isn't on screen, Spotify comes forward for about half a second.",
            "Fewer permission prompts: a new install asks only for Accessibility. Spotify and Music access is asked for the first time you press the heart, shuffle or repeat.",
            "Weather uses an approximate location from your internet connection. Use Precise Location in Settings → Weather switches to Location Services.",
            "AirPods listening mode asks for Bluetooth only after Show AirPods Listening Mode in Settings → Accessories.",
        ]),
        Entry(version:"0.43.8",date:"December 12, 2026",notes:[
            "AirPods, listening mode and charger pop-ups stay up for 2 seconds by default.",
        ]),
        Entry(version:"0.43.7",date:"December 12, 2026",notes:[
            "Volume, brightness, output and Focus pop-ups stay up for 2 seconds by default.",
        ]),
        Entry(version:"0.43.6",date:"December 12, 2026",notes:[
            "Only music fills the lock screen. Videos, podcasts and audiobooks keep the compact player.",
        ]),
        Entry(version:"0.43.5",date:"December 11, 2026",notes:[
            "Song titles and artists change smoothly in the notch and on the lock screen.",
        ]),
        Entry(version:"0.43.4",date:"December 11, 2026",notes:[
            "Album covers crossfade on the lock screen and in the notch, with no blank flash between songs.",
        ]),
        Entry(version:"0.43.3",date:"December 11, 2026",notes:[
            "The Mirror keeps Center Stage's framing when the camera starts.",
        ]),
        Entry(version:"0.43.2",date:"December 11, 2026",notes:[
            "The Mirror works with Center Stage, and the Center Stage switch in the menu bar's Video Effects is remembered.",
        ]),
        Entry(version:"0.43.1",date:"December 11, 2026",notes:[
            "Automatic switches to whichever app played most recently, right away.",
        ]),
        Entry(version:"0.43.0",date:"December 9, 2026",notes:[
            "Lower CPU and memory use, and the app is half the size, with no features removed.",
        ]),
        Entry(version:"0.42.1",date:"December 9, 2026",notes:[
            "Clock styles also apply on the regular lock screen. The new macOS style keeps the system clock.",
            "Lock screen widgets sit lower, always below the clock.",
        ]),
        Entry(version:"0.42.0",date:"December 9, 2026",notes:[
            "Smoother animations: the closed notch's song details spring in and out, and pop-ups, the lock screen and the Mirror fade more gently.",
        ]),
        Entry(version:"0.41.1",date:"December 9, 2026",notes:[
            "When paused, the closed notch shows 4 dots where the waveform bars were.",
        ]),
        Entry(version:"0.41.0",date:"December 9, 2026",notes:[
            "The Mirror runs in real time, with an optional Center Stage switch.",
            "The notch reopens on Now Playing, unless you left it on a Shelf with files.",
            "Default Player setting: Spotify, Apple Music or Other.",
            "Sharper album covers on the expanded lock screen.",
        ]),
        Entry(version:"0.40.0 – 0.40.4",date:"December 9, 2026",notes:[
            "Album Cover lock screen background plays animated covers by default (Live Album Covers switch).",
            "Clock styles: Rounded, Serif, Glass Serif, Thin and Mono.",
            "Lock screen widgets in one row, and the playing lyric line centered with bigger text.",
            "The camera preview is now called the Mirror, opens smoothly and shows the picture reliably.",
        ]),
        Entry(version:"0.39.0",date:"December 9, 2026",notes:[
            "Camera preview beside the player; swipe between notch pages.",
            "Lock screen Player Size applies on the next lock, with a live preview in Settings.",
        ]),
        Entry(version:"0.38.0",date:"December 9, 2026",notes:[
            "Mirror button beside the camera for a quick look at yourself.",
            "Upcoming events page with Apple Calendar and Google calendars, and Join buttons for meetings.",
            "macOS's Now Playing in the menu bar is hidden while Overhead runs and restored when it quits.",
        ]),
        Entry(version:"0.37.0",date:"December 9, 2026",notes:[
            "Polish and performance: readable weather in light mode, a scrolling Shelf and fewer redraws.",
        ]),
        Entry(version:"0.36.0",date:"December 9, 2026",notes:[
            "File Shelf: drag files onto the notch to hold them, drag them back out or AirDrop them.",
            "Richer weather: outlook, feels-like, rain chance, sunset, the next 6 hours and 5 days, with °F/°C.",
        ]),
        Entry(version:"0.35.0",date:"December 9, 2026",notes:[
            "New lock screen player: a slim pill under the clock that expands to full screen, with lyrics beside the artwork.",
        ]),
        Entry(version:"0.34.0",date:"December 9, 2026",notes:[
            "Lock screen redesign with Liquid Glass cards and Album Cover backgrounds.",
        ]),
        Entry(version:"0.33.0",date:"December 9, 2026",notes:[
            "Notch pop-ups slide out of the sides of the notch.",
        ]),
        Entry(version:"0.32.0",date:"December 9, 2026",notes:[
            "AirPods glyphs are miniatures of the real devices.",
        ]),
        Entry(version:"0.31.0 – 0.31.1",date:"December 9, 2026",notes:[
            "AirPods listening mode pop-up, and the volume pop-up shows your AirPods.",
            "Nine equalizer presets; the notch progress bar and lyrics no longer freeze.",
            "The Notch Size slider opens and resizes the notch live.",
        ]),
        Entry(version:"0.30.0",date:"December 9, 2026",notes:[
            "The iPhone relay was removed.",
        ]),
        Entry(version:"0.28.0 – 0.29.0",date:"December 9, 2026",notes:[
            "Lyrics light up word by word, with exact timing when NetEase has it.",
        ]),
        Entry(version:"0.27.0",date:"December 9, 2026",notes:[
            "Lock screen player works on macOS 27.3; the equalizer follows whichever app is playing.",
        ]),
        Entry(version:"0.23.0 – 0.26.4",date:"December 8, 2026",notes:[
            "Liquid Glass screen-edge slider; drag or scroll the volume and brightness sliders.",
            "Glowing waveform equalizer, Notch Size, Lyrics in Notch, Blur Around Open Notch and Artwork Background.",
            "Automatic weather location.",
        ]),
        Entry(version:"0.21.0 – 0.22.0",date:"December 8, 2026",notes:[
            "Keeps working if macOS's Now Playing breaks, with a Compatibility list in Settings.",
            "Apple Music shuffle and repeat, and the heart on streamed Apple Music songs.",
            "NetEase and Kugou as backup lyrics sources.",
        ]),
        Entry(version:"0.15 – 0.20",date:"December 8, 2026",notes:[
            "The notch player, lock screen player, volume and brightness pop-ups, synced lyrics, screen saver and Chrome bridge.",
            "Automatic follows any player, and the notch opens and closes with a spring.",
        ]),
    ]
}

/// Settings → About → What's New: the latest versions' notes, with older ones behind a button.
struct ChangelogView: View {
    @State var showsAll = false
    static let recent = 3

    var body: some View {
        let entries = Changelog.entries
        VStack(alignment:.leading,spacing:14) {
            ForEach(showsAll ? entries : Array(entries.prefix(Self.recent))) { entry in
                VStack(alignment:.leading,spacing:5) {
                    HStack(alignment:.firstTextBaseline) {
                        Text("Version "+entry.version).fontWeight(.semibold)
                        Spacer()
                        Text(entry.date).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(entry.notes,id:\.self) { note in
                        HStack(alignment:.firstTextBaseline,spacing:7) {
                            Text("•").foregroundStyle(.secondary)
                            Text(note).fixedSize(horizontal:false,vertical:true)
                        }
                        .font(.callout)
                    }
                }
            }
            Button(showsAll ? "Show Less" : "Show All Versions") {
                withAnimation(.easeInOut(duration:0.25)) {showsAll.toggle()}
            }
        }
    }
}
