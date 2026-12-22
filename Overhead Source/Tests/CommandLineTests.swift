import AVFoundation
import AppKit
import SwiftUI
import Combine

#if OVERHEAD_TESTS
/// Command-line checks that run without the app's windows. Each exits the process when done;
/// returns only when no test flag was given.
func runCommandLineTests() {
    let arguments = CommandLine.arguments
    if arguments.contains("--self-test") {selfTest()}
    if arguments.contains("--now-playing-probe") {nowPlayingProbe()}
    if arguments.contains("--music-probe") {
        // Reads (never changes) what Music is playing and its shuffle and repeat.
        guard AppleMusic.isRunning else {print("Music isn't running");exit(0)}
        do {
            let track = try AppleMusic.readTrack()
            print(track.title.isEmpty ? "Music is stopped" :
                  "\(track.title) — \(track.artist) · \(Int(track.position))/\(Int(track.duration))s · shuffle \(track.shuffling == true) · repeat \(track.repeatsOne ? "one" : track.repeating == true ? "all" : "off")")
            exit(0)
        } catch {print("Couldn't read Music: \(error.localizedDescription)");exit(1)}
    }
    if CommandLine.arguments.contains("--album-cover-test") {
        // A real album with an animated cover on Apple Music: the large cover and the animated one
        // load, and the video plays (its first frame becomes ready).
        _ = NSApplication.shared
        MainActor.assumeIsolated {
            let artwork = AppleMusicArtwork.shared
            artwork.request(Track(title:"vampire",artist:"Olivia Rodrigo",album:"GUTS"),motion:true)
            var view: LoopingVideoView?
            var waited = 0.0
            Timer.scheduledTimer(withTimeInterval:0.25,repeats:true) { timer in
                waited += 0.25
                if waited > 40 {print("Timed out: cover \(artwork.current?.cover != nil), motion \(String(describing:artwork.current?.motion))");exit(1)}
                guard let album = artwork.current else {return}
                guard let cover = album.cover,cover.size.width >= 1000 else {print("No large cover");exit(2)}
                guard let motion = album.motion else {print("No animated cover found");exit(3)}
                if view == nil {view = LoopingVideoView(url:motion); view?.frame = NSRect(x:0,y:0,width:400,height:400)}
                guard let layer = view?.layer?.sublayers?.first as? AVPlayerLayer,layer.isReadyForDisplay else {return}
                timer.invalidate()
                print("Album cover \(Int(cover.size.width))px and animated cover playing (\(motion.lastPathComponent))")
                exit(0)
            }
        }
        RunLoop.main.run()
    }
    if CommandLine.arguments.contains("--weather-location-test") {
        // The approximate location from the internet connection, and a forecast for it.
        Task {
            guard let found = await approximateLocation() else {print("No approximate location");exit(1)}
            let lat = (found.coordinates.latitude*100).rounded()/100, lon = (found.coordinates.longitude*100).rounded()/100
            guard let data = try? await json("https://api.open-meteo.com/v1/forecast",[
                "latitude":String(lat),"longitude":String(lon),"temperature_unit":"fahrenheit","timezone":"auto",
                "current":"temperature_2m,weather_code,is_day,wind_speed_10m","wind_speed_unit":"mph","forecast_days":"2",
                "hourly":"temperature_2m,weather_code,is_day","daily":"temperature_2m_max,temperature_2m_min,uv_index_max"]),
                  let forecast = NotchWeather(query:"Current location",city:found.name ?? "Current location",data:data)
            else {print("No forecast for the location");exit(1)}
            print("Approximate location found; forecast \(forecast.city) · \(forecast.temperature)°F")
            exit(0)
        }
        RunLoop.main.run()
    }
    if CommandLine.arguments.contains("--lyrics-test") {
        // Looks up real songs with a missing, a stale and the right length, as players report them
        // around a song change. Each should find timed lyrics.
        let cases: [(String,String,String,Double)] = [
            ("STAYING ALIVE (feat. Drake & Lil Baby)","DJ Khaled","GOD DID",0),
            ("STAYING ALIVE (feat. Drake & Lil Baby)","DJ Khaled","GOD DID",213),
            ("STAYING ALIVE (feat. Drake & Lil Baby)","DJ Khaled","GOD DID",178),
            ("MIDDLE CHILD","J. Cole","Revenge of the Dreamers III: Director's Cut",0),
            ("MIDDLE CHILD","J. Cole","Revenge of the Dreamers III: Director's Cut",213.047),
            ("God's Plan","Drake","Scorpion",0),
        ]
        Task {
            var failures = 0
            for (title,artist,album,duration) in cases {
                let lines = await findTimedLyrics(title:title,artist:artist,album:album,duration:duration)
                print("\(title) — length \(Int(duration)): \(lines.map {"\($0.count) timed lines"} ?? "none")")
                // A stale length may match another version; the app looks again once the real
                // length arrives, so only the others must succeed.
                if duration != 213 && lines == nil {failures += 1}
            }
            // Each extra source on its own, for songs it's known to have.
            for (title,artist,duration,source) in [("Snooze","SZA",201.8,LyricsSource.netease),
                                                   ("Telephones","Vacations",212.5,LyricsSource.kugou)] {
                let found = await findTimedLyricsWithSource(title:title,artist:artist,album:"",duration:duration,sources:[source])
                let credits = found?.lines.contains {$0.words.contains("作词") || $0.words.contains("作曲")} ?? false
                print("\(title) from \(source.rawValue): \(found.map {"\($0.lines.count) timed lines, first “\($0.lines.first(where:{!$0.words.isEmpty})?.words ?? "")”"} ?? "none")")
                if found == nil || credits {failures += 1}
            }
            // LRCLIB lyrics get NetEase's word times when the two agree.
            if let found = await findTimedLyricsWithSource(title:"Blinding Lights",artist:"The Weeknd",album:"After Hours",duration:200) {
                let timed = found.lines.filter {!$0.syllables.isEmpty}.count
                let credits = found.lines.contains {$0.words.contains("作词") || $0.words.contains("制作人")}
                print("Blinding Lights from \(found.source.rawValue): \(timed) of \(found.lines.count) lines timed word by word")
                if timed < 10 || credits {failures += 1}
            } else {failures += 1}
            // A song nobody has must come back empty, not as another song's lyrics.
            if await findTimedLyricsWithSource(title:"Zzqx Unwritten Song",artist:"Nobody Qqz",album:"",duration:200) != nil {failures += 1}
            exit(failures == 0 ? 0 : 1)
        }
        RunLoop.main.run()
    }
    if let i = CommandLine.arguments.firstIndex(of:"--eq-preview"),CommandLine.arguments.indices.contains(i+1) {
        // The Settings equalizer, flat and with a curve, over Settings' dark card.
        _ = NSApplication.shared
        let flat = Desk(), shaped = Desk()
        shaped.gains = [6,-3,0,4,-7]
        let levels = (0..<EqualizerWave.barCount).map { bar -> Double in
            let i = Double(bar)
            return max(0.1,min(1,0.45 + 0.25 * sin(i * 0.33 + 0.6) * cos(i * 0.11) + 0.12 * sin(i * 1.7)))
        }
        func card(_ desk: Desk) -> some View {
            EqualizerWave(desk:desk,frozenLevels:levels)
                .padding(19)
                .background(Color.white.opacity(0.065),in:RoundedRectangle(cornerRadius:21))
                .frame(width:400)
        }
        let sheet = VStack(spacing:24) {card(flat);card(shaped)}
            .padding(24).background(Color(white:0.37)).environment(\.colorScheme,.dark)
        MainActor.assumeIsolated {
            let renderer = ImageRenderer(content:sheet)
            renderer.scale = 2
            guard let image = renderer.nsImage,let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:]) else {exit(1)}
            try? png.write(to:URL(fileURLWithPath:CommandLine.arguments[i+1]))
        }
        print("Saved the equalizer preview")
        exit(0)
    }
    if let i = CommandLine.arguments.firstIndex(of:"--popup-preview"),CommandLine.arguments.indices.contains(i+1) {
        // Each kind of pop-up in the closed notch of a 14-inch-style display.
        _ = NSApplication.shared
        UserDefaults.standard.set(true,forKey:"spatialAccessoryGlyph")
        let geometry = NotchGeometry(screen:NSRect(x:0,y:0,width:1470,height:956),visibleTop:924,inset:32,
                                     left:NSRect(x:0,y:924,width:640,height:32),right:NSRect(x:830,y:924,width:640,height:32))
        let samples = [
            NotchIndicator(label:"Shubhan’s AirPods Pro connected",icon:"airpods.pro",kind:.accessory),
            NotchIndicator(label:"Noise Cancellation",icon:"airpods.pro",kind:.listeningMode),
            NotchIndicator(label:"Volume",icon:"speaker.wave.2.fill",level:45,kind:.volume),
            NotchIndicator(label:"Plugged in · 82% · 1:05 until full",icon:"bolt.fill",kind:.charger),
            NotchIndicator(label:"Focus on",icon:"moon.fill",kind:.focus),
        ]
        MainActor.assumeIsolated {
            let rows = VStack(spacing:14) {
                ForEach(samples.indices,id:\.self) { index in
                    let desk = Desk()
                    let _ = desk.hud = samples[index]
                    let frame = geometry.frame(expanded:false,showingMedia:false,showingStatus:true,
                                               statusWing:NotchGeometry.statusWing(for:samples[index]) ?? 60)
                    NotchCompact(desk:desk,geometry:geometry).frame(width:frame.width,height:frame.height)
                }
            }
            .padding(20).frame(width:640).background(Color(white:0.55))
            let renderer = ImageRenderer(content:rows)
            renderer.scale = 2
            guard let image = renderer.nsImage,let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:]) else {exit(1)}
            try? png.write(to:URL(fileURLWithPath:CommandLine.arguments[i+1]))
        }
        print("Saved the pop-up preview")
        exit(0)
    }
    if let i = CommandLine.arguments.firstIndex(of:"--glyph-preview"),CommandLine.arguments.indices.contains(i+1) {
        // The 3D AirPods glyphs, large and at the sizes the app uses.
        _ = NSApplication.shared
        let view = VStack(spacing:18) {
            ForEach([96.0,27.0,17.0],id:\.self) { size in
                HStack(spacing:size * 0.6) {
                    ForEach(["airpods","airpods.pro","airpods.max"],id:\.self) {AccessoryGlyph(symbol:$0,spatial:true,size:size)}
                }
            }
        }
        .padding(24).background(Color(white:0.12))
        MainActor.assumeIsolated {
            let renderer = ImageRenderer(content:view)
            renderer.scale = 2
            guard let image = renderer.nsImage,let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:]) else {exit(1)}
            try? png.write(to:URL(fileURLWithPath:CommandLine.arguments[i+1]))
        }
        print("Saved the glyph preview")
        exit(0)
    }
    if let i = CommandLine.arguments.firstIndex(of:"--lyric-words-preview"),CommandLine.arguments.indices.contains(i+1) {
        // One lyric line at moments through it, as the lock screen shows the current line.
        _ = NSApplication.shared
        let view = VStack(alignment:.leading,spacing:14) {
            ForEach([46.2,46.7,47.3,47.9],id:\.self) { position in
                LyricsView(line:"We can hear the city breathe",position:position,start:46,next:50)
                    .font(.system(size:32,weight:.bold))
            }
        }
        .padding(30).background(Color(red:0.45,green:0.3,blue:0.28)).environment(\.colorScheme,.dark)
        MainActor.assumeIsolated {
            let renderer = ImageRenderer(content:view)
            renderer.scale = 2
            guard let image = renderer.nsImage,let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:]) else {exit(1)}
            try? png.write(to:URL(fileURLWithPath:CommandLine.arguments[i+1]))
        }
        print("Saved the lyric words preview")
        exit(0)
    }
    if let i = CommandLine.arguments.firstIndex(of:"--notch-art-preview"),CommandLine.arguments.indices.contains(i+1) {
        // The open notch with Artwork Background, over a desktop-like backdrop.
        _ = NSApplication.shared
        UserDefaults.standard.set(true,forKey:"notchArtworkBackground")
        let desk = Desk()
        desk.track = Track(title:"Bestfriends",artist:"Sample artist",album:"Sample album",source:"Spotify",position:85,duration:132,playing:true)
        desk.artwork = NSImage(size:NSSize(width:600,height:600),flipped:false) { rect in
            NSGradient(colors:[NSColor(red:0.15,green:0.25,blue:0.55,alpha:1),NSColor(red:0.75,green:0.78,blue:0.85,alpha:1)])?.draw(in:rect,angle:70)
            NSColor(white:0.1,alpha:1).setFill()
            NSBezierPath(rect:rect.insetBy(dx:200,dy:120).offsetBy(dx:0,dy:-60)).fill()
            return true
        }
        let geometry = NotchGeometry(screen:NSRect(x:0,y:0,width:1280,height:832),visibleTop:800,inset:32,
                                     left:NSRect(x:0,y:800,width:550.5,height:32),right:NSRect(x:729.5,y:800,width:550.5,height:32))
        let transition = NotchTransition()
        transition.compact = geometry.frame(expanded:false,showingMedia:true).size
        transition.expanded = geometry.frame(expanded:true,showingMedia:true).size
        transition.progress = 1
        let view = MorphingNotch(desk:desk,transition:transition,geometry:geometry,activate:{})
            .frame(width:transition.expanded.width,height:transition.expanded.height)
            .padding(30).background(Color(white:0.22))
        MainActor.assumeIsolated {
            let renderer = ImageRenderer(content:view)
            renderer.scale = 2
            guard let image = renderer.nsImage,let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:]) else {exit(1)}
            try? png.write(to:URL(fileURLWithPath:CommandLine.arguments[i+1]))
        }
        print("Saved the artwork background preview")
        exit(0)
    }
    if let i = CommandLine.arguments.firstIndex(of:"--level-hud-preview"),CommandLine.arguments.indices.contains(i+1) {
        _ = NSApplication.shared
        guard let image = LevelHUDController.previewSheet(),let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:]) else {exit(1)}
        try? png.write(to:URL(fileURLWithPath:CommandLine.arguments[i+1]))
        exit(0)
    }
    if CommandLine.arguments.contains("--lock-sound-test") {
        // Finds the iPhone lock click and checks it loads, without playing it.
        guard let url = LockChimes.iPhoneLockSound,let sound = NSSound(contentsOf:url,byReference:true) else {
            print("iPhone lock click unavailable; Tink plays instead");exit(1)
        }
        print("Lock click: \(url.path) (\(String(format:"%.2f",sound.duration)) s)")
        // Choosing an unlock file, rejecting a non-sound, and going back to the padlock sound.
        guard LockChimes.customUnlockSound == nil else {print("Skipped unlock check: you have your own unlock sound");exit(0)}
        let sample = URL(fileURLWithPath:"/System/Library/Sounds/Pop.aiff")
        let problem = LockChimes.setUnlockSound(from:sample)
        let chosen = LockChimes.customUnlockSound
        let rejected = LockChimes.setUnlockSound(from:URL(fileURLWithPath:"/etc/hosts")) != nil
        LockChimes.clearUnlockSound()
        let cleared = LockChimes.customUnlockSound == nil
        print("Unlock file: \(chosen?.lastPathComponent ?? "none") \(problem ?? ""), rejects non-sound: \(rejected), back to padlock: \(cleared)")
        exit(problem == nil && chosen != nil && rejected && cleared ? 0 : 1)
    }
}

/// Fast checks of geometry, parsing and state logic.
private func selfTest() -> Never {
    let spotifyID = "7a3LWj5xSFhFRYmztS8wgK"
    let spotifyURI = "spotify:track:"+spotifyID
    precondition(SpotifyTrackURI(spotifyID) == SpotifyTrackURI(spotifyURI))
    precondition(SpotifyTrackURI("spotify:episode:"+spotifyID) == nil && SpotifyTrackURI(spotifyID+"/") == nil)
    precondition(HeadphoneListeningMode(reportedName:"Adaptive Audio") == .adaptive)
    precondition(HeadphoneListeningMode(reportedName:"Default") == nil)
    // GitHub's latest-release answer: only Overhead's own release pages are opened.
    let release = try! JSONDecoder().decode(OverheadRelease.self,from:Data(
        #"{"tag_name":"v0.45.0","html_url":"https://github.com/happywarrior123/overhead/releases/tag/v0.45.0","body":"Notes","draft":false,"prerelease":false}"#.utf8))
    precondition(release.version == "0.45.0" && release.pageURL != nil)
    let elsewhere = try! JSONDecoder().decode(OverheadRelease.self,from:Data(
        #"{"tag_name":"v9","html_url":"https://example.com/overhead.zip","draft":false,"prerelease":false}"#.utf8))
    precondition(elsewhere.pageURL == nil)
    print("Spotify track IDs, accessory modes and update links verified")
    var awakeWindow = PlaybackAwakeWindow()
    precondition(awakeWindow.shouldHold(playing:true,limit:15,at:10))
    precondition(awakeWindow.shouldHold(playing:true,limit:15,at:909))
    precondition(!awakeWindow.shouldHold(playing:true,limit:15,at:910))
    precondition(!awakeWindow.shouldHold(playing:false,limit:15,at:911))
    precondition(awakeWindow.shouldHold(playing:true,limit:15,at:912))
    precondition(awakeWindow.shouldHold(playing:true,limit:0,at:10_000))
    let notched = NotchGeometry(screen:NSRect(x:-1450,y:100,width:1450,height:900),visibleTop:961,inset:36,
                                left:NSRect(x:-1450,y:964,width:629,height:36),right:NSRect(x:-629,y:964,width:629,height:36))
    let resting = notched.frame(expanded:false,showingMedia:false)
    let open = notched.frame(expanded:true,showingMedia:false)
    precondition(notched.cameraWidth == 192 && resting.midX == -725 && resting.maxY == 1000 && open.maxY == resting.maxY)
    precondition(resting.width == notched.cameraFrame.width + 12 && resting.height == notched.cameraFrame.height + 6)
    let restingTrigger = notched.hoverTarget(compact:resting)
    precondition(restingTrigger.contains(NSPoint(x:-725,y:1000)))
    precondition(restingTrigger.contains(NSPoint(x:-725,y:965)))
    precondition(!restingTrigger.contains(NSPoint(x:-725,y:963)))
    let m5 = NotchGeometry(screen:NSRect(x:0,y:0,width:1280,height:832),visibleTop:800,inset:32,
                           left:NSRect(x:0,y:800,width:550.5,height:32),right:NSRect(x:729.5,y:800,width:550.5,height:32))
    precondition(m5.cameraFrame == NSRect(x:550.5,y:800,width:179,height:32))
    let m5Idle = m5.frame(expanded:false,showingMedia:false)
    let m5Playing = m5.frame(expanded:false,showingMedia:true)
    let volumeNextToIdle = NotchHUDAnchor(notch:m5Idle,geometry:m5).volumeFrame
    let volumeNextToPlaying = NotchHUDAnchor(notch:m5Playing,geometry:m5).volumeFrame
    // The level wing joins the notch's side wall (reaching back under its rounded corner) and is
    // flush with the top of the screen at the camera band's height.
    let join = m5.compactShoulder + NotchHUDAnchor(notch:m5Idle,geometry:m5).overlap
    // Within a point: the wing is placed on whole points, like windows.
    func near(_ a: CGFloat?,_ b: CGFloat) -> Bool {a.map {abs($0 - b) <= 1} ?? false}
    precondition(near(volumeNextToIdle?.minX,m5Idle.maxX - join) && volumeNextToIdle?.height == m5.cameraHeight)
    precondition(near(volumeNextToPlaying?.minX,m5Playing.maxX - join) && volumeNextToPlaying?.maxY == m5.cameraFrame.maxY)
    let nearRight = m5Playing.offsetBy(dx:450,dy:0)
    precondition(near(NotchHUDAnchor(notch:nearRight,geometry:m5).volumeFrame?.maxX,nearRight.minX + join))
    let m5Open = m5.frame(expanded:true,showingMedia:true)
    precondition(NotchHUDAnchor(notch:m5Open,geometry:m5).volumeFrame == nil)
    precondition(m5Idle.width == 189 && m5Playing.width == 229 && m5Playing.height == m5Idle.height)
    precondition(m5Playing.midX == m5.cameraFrame.midX && m5Playing.maxY == m5.cameraFrame.maxY)
    let playingTrigger = m5.hoverTarget(compact:m5Playing)
    precondition(playingTrigger.contains(NSPoint(x:m5Playing.minX+12,y:816)))
    precondition(!playingTrigger.contains(NSPoint(x:m5Playing.minX+1,y:806)))
    let statusPanel = m5.frame(expanded:false,showingMedia:false,showingStatus:true)
    // Pop-ups widen the notch to the sides at camera height; nothing drops below it.
    let statusTrigger = m5.hoverTarget(compact:statusPanel,showingStatus:true)
    precondition(statusPanel.height == m5Idle.height && statusPanel.width == m5.cameraWidth + 2 * (m5.compactShoulder + NotchGeometry.defaultStatusWing))
    precondition(statusTrigger.contains(NSPoint(x:statusPanel.minX + 20,y:m5.cameraFrame.midY)))
    precondition(!statusTrigger.contains(NSPoint(x:640,y:m5.cameraFrame.minY - 8)))
    let connected = NotchIndicator(label:"Shubhan’s AirPods Pro connected",icon:"airpods.pro",kind:.accessory)
    precondition(NotchStatusSides(connected).leading == "Shubhan’s AirPods Pro" && NotchStatusSides(connected).trailing == "Connected")
    precondition((NotchGeometry.statusWing(for:connected) ?? 0) > (NotchGeometry.statusWing(for:NotchIndicator(label:"Muted",icon:"speaker.slash.fill")) ?? 0))
    precondition(!playingTrigger.contains(NSPoint(x:640,y:799)))
    precondition(m5.playerArtworkSide + 22 <= (m5.minimumPlayerWidth - m5.cameraWidth)/2)
    let silhouette = AttachedPlayerShape(attached:true,shoulder:m5.compactShoulder,shoulderHeight:m5.compactShoulder,
                                         bottomRadius:m5.compactCorner)
        .path(in:CGRect(x:0,y:0,width:m5Playing.width,height:m5.cameraHeight))
    precondition(silhouette.contains(CGPoint(x:1,y:0.25)) && !silhouette.contains(CGPoint(x:1,y:8)))
    precondition(!silhouette.contains(CGPoint(x:8,y:30)) && silhouette.contains(CGPoint(x:40,y:31)))
    let plain = NotchGeometry(screen:NSRect(x:0,y:0,width:1920,height:1080),visibleTop:1056,inset:0,left:nil,right:nil)
    precondition(plain.frame(expanded:false,showingMedia:true).maxY == 1056)
    let external = NotchGeometry(screen:NSRect(x:1280,y:200,width:1920,height:1080),visibleTop:1256,inset:0,left:nil,right:nil)
    let externalCompact = external.frame(expanded:false,showingMedia:true)
    precondition(externalCompact.midX == 2240 && externalCompact.maxY == 1256)
    precondition(external.hoverTarget(compact:externalCompact).contains(NSPoint(x:2240,y:1240)))
    let externalTrigger = external.hoverTarget(compact:externalCompact)
    precondition(!externalTrigger.contains(NSPoint(x:externalCompact.maxX-1,y:externalCompact.maxY-1)))
    precondition(!externalTrigger.bounds.intersects(playingTrigger.bounds))
    precondition(NotchSpring.frame(compact:resting,expanded:open,progress:0) == resting)
    precondition(NotchSpring.frame(compact:resting,expanded:open,progress:1) == open)
    var opening = NotchSpring(value:0,target:1)
    var openingPeak: CGFloat = 0
    var openingElapsed: CGFloat = 0
    var reachedMostOfTheWay: CGFloat?
    while !opening.isSettled && openingElapsed < 2 {
        opening.advance(by:1.0/120)
        openingElapsed += 1.0/120
        openingPeak = max(openingPeak,opening.value)
        if reachedMostOfTheWay == nil && opening.value >= 0.9 {reachedMostOfTheWay = openingElapsed}
    }
    // Opens most of the way in under 0.2 s, overshoots slightly, and settles within half a second.
    precondition((reachedMostOfTheWay ?? 1) < 0.2 && openingPeak > 1.01 && openingPeak < 1+NotchSpring.maximumOvershoot)
    precondition(opening.isSettled && openingElapsed < 0.5)
    let middle = NotchSpring.frame(compact:resting,expanded:open,progress:0.5)
    precondition(abs(middle.maxY-open.maxY) < 0.01 && middle.width > resting.width && middle.width < open.width)
    var closing = NotchSpring(value:1,target:0)
    var closingLow: CGFloat = 1
    var closingElapsed: CGFloat = 0
    while !closing.isSettled && closingElapsed < 2 {
        closing.advance(by:1.0/60)
        closingElapsed += 1.0/60
        closingLow = min(closingLow,closing.value)
    }
    precondition(closing.isSettled && closingElapsed < 0.45 && closingLow > -0.01)
    var reversed = NotchSpring(value:0,target:1)
    for _ in 0..<12 {reversed.advance(by:1.0/120)}
    reversed.retarget(0)
    precondition(reversed.velocity > 0)
    print("Verified the notch spring opens quickly with a small overshoot, closes without dipping, and reverses smoothly")
    // Syllable timing for lyrics without word times: spread over the line at a singing pace.
    let spread = lyricWords("We can hear the city breathe",start:46,next:50)
    precondition(spread.map(\.text).joined() == "We can hear the city breathe" && spread.count == 6)
    precondition(spread.first?.time == 46 && spread.last!.time < 50 && zip(spread,spread.dropFirst()).allSatisfy {$0.time < $1.time})
    precondition(spread.last!.time - 46 < 2.2)   // a natural pace, not stretched over the whole gap
    let rushed = lyricWords("A very long line that has to fit before the next one",start:10,next:11)
    precondition(rushed.last!.time < 11)
    precondition(lyricWords("我们一起走过",start:0,next:4).count == 6)
    precondition(lyricWords("<00:01.00>Hel<00:01.50>lo",start:0,next:4).map(\.time) == [1,1.5])  // its own word times win
    precondition(lyricWords("   ",start:0,next:4).isEmpty)
    print("Verified syllable timing spreads words over a line, by character for text without spaces, and keeps real word times")
    // NetEase word-timed lyrics, and enhanced LRC kept as plain text plus word times.
    let yrc = parseWordTimedLyrics("""
    {"t":0,"c":[{"tx":"作词: "},{"tx":"Someone"}]}
    [27360,1290](27360,240,0)I've (27600,90,0)been (27690,360,0)tryna (28050,600,0)call
    [30150,2610](30150,240,0)(oh (30390,210,0)no) (30600,120,0)on
    """)
    precondition(yrc.count == 2 && yrc[0].at == 27.36 && yrc[0].words == "I've been tryna call","\(yrc.map(\.words))")
    precondition(yrc[0].syllables.map(\.time) == [27.36,27.6,27.69,28.05] && yrc[1].words == "(oh no) on")
    let enhanced = parseLyrics("[00:01.00]<00:01.00>Hel<00:01.50>lo")
    precondition(enhanced.first?.words == "Hello" && enhanced.first?.syllables.map(\.time) == [1,1.5])
    precondition(lyricWords("Hello",start:1,next:3,timed:enhanced[0].syllables).map(\.time) == [1,1.5])
    let lrclib = parseLyrics("[00:27.40]I've been tryna call\n[00:30.10](Oh no) on\n[00:33]a\n[00:36]b\n[00:40]c")
    let netease = parseWordTimedLyrics("[27360,1](27360,1,0)I've been tryna call\n[30150,1](30150,1,0)(oh no) on\n[33000,1](33000,1,0)a\n[36400,1](36400,1,0)b\n[40100,1](40100,1,0)c")
    precondition(LyricsMatch.sameLyrics(lrclib,netease))
    precondition(!LyricsMatch.sameLyrics(lrclib,netease.map {Line(at:$0.at + 3,words:$0.words)}))  // another version's timing
    print("Verified NetEase word-timed lyrics parse, and are only used when they match LRCLIB's words and times")
    // Equalizer presets: in range, one per band, and no two nearly the same curve.
    // Apple Music album matching and the animated cover on an album page.
    precondition(AppleMusicArtwork.plainName("Midnights (3am Edition)") == "Midnights"
                 && AppleMusicArtwork.plainName("Espresso - Single") == "Espresso")
    let found: [[String:Any]] = [["artistName":"Someone Else","collectionName":"GUTS"],
                                 ["artistName":"Olivia Rodrigo","collectionName":"GUTS (spilled)"],
                                 ["artistName":"Olivia Rodrigo","collectionName":"GUTS"]]
    precondition(AppleMusicArtwork.bestMatch(found,artist:"Olivia Rodrigo",album:"GUTS",title:"vampire")?["collectionName"] as? String == "GUTS")
    let page = #"x"videoArtwork":{"dictionary":{"motionDetailSquare":{"video":"https://mvod.itunes.apple.com/a/P1_default.m3u8"},"motionDetailTall":{"video":"https://mvod.itunes.apple.com/b/P2_default.m3u8"}}}"#
    precondition(AppleMusicArtwork.motionURL(inPage:page)?.absoluteString == "https://mvod.itunes.apple.com/a/P1_default.m3u8")
    precondition(AppleMusicArtwork.motionURL(inPage:#""videoArtwork":null"#) == nil)
    // The 3D glyphs use macOS's own product renders; each must load on this Mac.
    for symbol in DeviceRender.sources.keys {precondition(DeviceRender.parts(for:symbol) != nil,"missing render for \(symbol)")}
    for preset in EQPreset.all {precondition(preset.gains.count == equalizerFrequencies.count && preset.gains.allSatisfy {abs($0) <= 12})}
    for (i,a) in EQPreset.all.enumerated() {
        for b in EQPreset.all.dropFirst(i + 1) {
            let distance = zip(a.gains,b.gains).map {abs($0 - $1)}.reduce(0,+)
            precondition(distance >= 6,"\(a.name) and \(b.name) are too similar")
        }
    }
    print("Verified \(EQPreset.all.count) equalizer presets are in range and distinct")
    // Automatic equalizer: which Core Audio process plays for an app.
    func process(_ object: Int,_ bundle: String,_ playing: Bool) -> [String:Any] {
        ["object":NSNumber(value:object),"bundle":bundle,"name":bundle,"playing":playing]
    }
    let processes = [process(1,"com.apple.Music",true),process(2,"com.google.Chrome",false),
                     process(3,"com.google.Chrome.helper",true),process(4,"com.apple.WebKit.GPU",true),
                     process(5,"com.spotify.client",false),process(6,"com.spotify.client.helper",false)]
    precondition(EQSource.process(for:"com.apple.Music",in:processes) == 1)
    precondition(EQSource.process(for:"com.google.Chrome",in:processes) == 3)   // the helper that's playing
    precondition(EQSource.process(for:"com.apple.Safari",in:processes) == 4)    // WebKit plays for Safari
    precondition(EQSource.process(for:"com.spotify.client",in:processes) == 5)  // nothing playing: the app itself
    precondition(EQSource.process(for:"com.example.none",in:processes) == nil)
    print("Verified the automatic equalizer finds the process playing for Music, Chrome, Safari and Spotify")
    // A flat curve follows the player on screen but never reroutes its audio.
    do {
        let desk = Desk()
        UserDefaults.standard.removeObject(forKey:"eq.Music")
        desk.eqSourceChoice = EQSource.automatic
        desk.track = Track(title:"Song",artist:"Artist",source:AppleMusic.source,playing:true)
        precondition(desk.eqTarget == "Music" && !desk.appEQ.active && desk.eqAttachedBundle == nil)
        desk.track = Track()
        precondition(desk.eqTarget == "Music" && !desk.appEQ.active)
        print("Verified Automatic shows the playing app's curve and leaves its audio alone while flat")
    }
    var clock = PlaybackClock()
    clock.receiveSample(at:10)
    let playing = Track(title:"Test",position:12,duration:14,playing:true)
    precondition(clock.position(for:playing,at:11) == 13 && clock.position(for:playing,at:20) == 14)
    let paused = Track(title:"Test",position:12,duration:45,playing:false)
    precondition(clock.position(for:paused,at:20) == 12)
    // Players that push changes are read every 15 s: the position keeps moving until the next read.
    let long = Track(title:"Test",position:12,duration:100,playing:true)
    precondition(clock.position(for:long,at:24,limit:18) == 26 && clock.position(for:long,at:40,limit:18) == 30)
    let web = Track(title:"Web",source:"Browser",playing:true)
    precondition(pickActiveTrack(spotify:playing,browser:web) == playing)
    precondition(pickActiveTrack(spotify:paused,browser:web) == web)
    precondition(pickActiveTrack(spotify:paused,browser:nil) == paused)
    precondition(NotchIndicator.Kind.brightness.focusPreference == "focusAllowSensory" &&
                 NotchIndicator.Kind.charger.focusPreference == "focusAllowBattery" &&
                 NotchIndicator.Kind.accessory.focusPreference == "focusAllowAccessories" &&
                 NotchIndicator.Kind.focus.focusPreference == nil)
    let weatherData = Data("""
    {"current":{"time":"2026-12-07T18:15","temperature_2m":64.2,"weather_code":0,"is_day":0,"wind_speed_10m":11.1},
     "daily":{"temperature_2m_max":[72.2],"temperature_2m_min":[50.8],"uv_index_max":[3.7]},
     "hourly":{"time":["2026-12-07T18:00","2026-12-07T19:00","2026-12-07T20:00"],
               "temperature_2m":[65,63,null],"weather_code":[0,3,20],"is_day":[0,0,0]}}
    """.utf8)
    let weatherJSON = try! JSONSerialization.jsonObject(with:weatherData) as! [String:Any]
    let forecast = NotchWeather(query:"Phoenix",city:"Phoenix",data:weatherJSON)
    precondition(forecast?.temperature == 64 && forecast?.conditions.icon == "moon.stars.fill")
    precondition(forecast?.range == "H 72°  L 51°" && forecast?.uvIndex == 4 && forecast?.wind == 11)
    precondition(forecast?.hours.count == 1 && forecast?.hours.first?.time == "7 PM" && forecast?.hours.first?.temperature == 63)
    print("Notch geometry, anchored animation, playback timing, and source priority verified")
    let week = NotchWeather(query:"Cupertino",city:"Cupertino",data:sampleWeekForecast())
    precondition(week?.days.count == 6 && week?.days.first?.name == "Today" && week?.days[1].high == 61)
    precondition(week?.feelsLike == 50 && week?.sunEvent?.text == "Sunset 4:52 PM" && week?.unit == "°F")
    precondition(week?.outlook == "Rain likely around 3 PM" && week?.hours.first?.precipitation == 25)
    precondition(week?.hours.count == 6 && week?.sky.count == 2)
    let parameters = Desk.forecastParameters(latitude:37.32,longitude:-122.03,celsius:true)
    precondition(parameters["temperature_unit"] == "celsius" && parameters["daily"]?.contains("sunset") == true)
    print("Weather conditions, daily range, hourly and weekly forecast, sunset and outlook verified")
    // The shelf: adds files once, skips missing ones, forgets deleted ones, and remembers the rest.
    MainActor.assumeIsolated {
        let suite = UserDefaults(suiteName:"overhead.shelf.selftest")!
        suite.removePersistentDomain(forName:"overhead.shelf.selftest")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("overhead-shelf-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let a = folder.appendingPathComponent("a.txt"),b = folder.appendingPathComponent("b.txt")
        try! Data("a".utf8).write(to:a); try! Data("b".utf8).write(to:b)
        let shelf = NotchShelf(defaults:suite)
        precondition(shelf.add([a,b,a,folder.appendingPathComponent("missing.txt")]) == 2 && shelf.items.count == 2)
        precondition(shelf.add([URL(fileURLWithPath:a.path + "/../a.txt")]) == 0)
        try! FileManager.default.removeItem(at:b)
        precondition(NotchShelf(defaults:suite).items.map(\.lastPathComponent) == ["a.txt"])
        shelf.clear()
        precondition(NotchShelf(defaults:suite).items.isEmpty)
        try? FileManager.default.removeItem(at:folder)
        suite.removePersistentDomain(forName:"overhead.shelf.selftest")
    }
    print("Shelf adding, de-duplicating, pruning and saving verified")
    // The camera button sits just right of the camera and inside the open notch, at every Notch
    // Size, with and without the mirror showing.
    for scale in stride(from:CGFloat(0.85),through:1.3,by:0.05) {
        for extra in [CGFloat(0),NotchGeometry.mirrorExtraWidth] {
            let camera: CGFloat = 179 / scale, notch = (max(340,179 + 150) + extra)
            let left = notch / 2 + (camera + 22) / 2 + 6 - 11
            precondition(left >= notch / 2 + camera / 2 + 4 && left + 22 <= notch - 8,"camera button at \(scale) \(extra)")
        }
    }
    print("Camera button sits beside the camera at every notch size")
    precondition(UpcomingEvent.joinLink(url:nil,location:"https://us02web.zoom.us/j/123456",notes:nil)?.host == "us02web.zoom.us")
    precondition(UpcomingEvent.joinLink(url:nil,location:"Room 4",notes:"Join: https://meet.google.com/abc-defg-hij thanks")?.host == "meet.google.com")
    precondition(UpcomingEvent.joinLink(url:URL(string:"https://example.com"),location:"Cafe",notes:"see https://apple.com") == nil)
    print("Video call links found in event locations and notes")
    let master = """
    #EXTM3U
    #EXT-X-STREAM-INF:BANDWIDTH=1101855,VIDEO-RANGE=SDR,CODECS="hvc1.2.4.L90",RESOLUTION=486x486
    small.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=9471228,VIDEO-RANGE=SDR,CODECS="hvc1.2.20000000.H150.B0",RESOLUTION=2160x2160
    https://example.com/sharp-9.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=15397144,VIDEO-RANGE=SDR,CODECS="hvc1.2.20000000.H150.B0",RESOLUTION=2160x2160
    sharp-15.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=24667440,VIDEO-RANGE=SDR,CODECS="hvc1.2.20000000.H150.B0",RESOLUTION=2160x2160
    sharp-24.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=30000000,VIDEO-RANGE=PQ,CODECS="dvh1.05.06",RESOLUTION=2880x2880
    hdr.m3u8
    """
    precondition(AppleMusicArtwork.sharpestVariant(in:master,base:URL(string:"https://cdn.example.com/a/master.m3u8")!)?.absoluteString
                 == "https://cdn.example.com/a/sharp-15.m3u8")
    print("Live album covers play their sharpest version")
    precondition(parseLyrics("[00:01.50][00:05.00]Overhead")[1].at == 5)
    print("Lyrics parser OK · Power: "+powerStatus()+" · Audio outputs: "+outputs().map(\.name).joined(separator:", "))
    var sample = SystemNowPlaying(json:["bundle":"com.apple.Music","title":"Song","artist":"Artist","duration":200,
                                        "elapsed":30,"rate":1,"timestamp":1000,"playing":true,"artworkID":"abc"])!
    precondition(sample.position(at:1010) == 40 && sample.position(at:5000) == 200)
    sample.playing = false
    precondition(sample.position(at:1010) == 30)
    precondition(sample.track(at:1000).usesSystemControls && sample.track(at:1000).artworkKey == "abc")
    precondition(SystemNowPlaying(json:["error":"MediaRemote is unavailable"]) == nil)
    print("System Now Playing snapshots, positions and errors verified")
    // Without the system session, the playing source wins, then the first with a song loaded.
    let idleSpotify = Track(title:"A",source:"Spotify")
    var playingMusic = Track(title:"B",source:AppleMusic.source); playingMusic.playing = true
    precondition(pickActiveTrack(spotify:idleSpotify,music:playingMusic,browser:nil).title == "B")
    precondition(pickActiveTrack(spotify:idleSpotify,music:Track(),browser:nil).title == "A")
    precondition(pickActiveTrack(spotify:Track(),music:nil,browser:nil).title.isEmpty)
    // Automatic: the session's app, unless it's paused and another source is playing.
    var pausedSession = Track(); pausedSession.title = "Paused in Music"
    var playingSession = pausedSession; playingSession.playing = true
    var playingWeb = Track(); playingWeb.title = "Playing on the web"; playingWeb.playing = true
    var pausedSpotify = Track(); pausedSpotify.title = "Paused in Spotify"
    precondition(pickAutomaticTrack(session:pausedSession,others:[pausedSpotify,playingWeb]).title == "Playing on the web")
    precondition(pickAutomaticTrack(session:playingSession,others:[playingWeb]).title == "Paused in Music")
    precondition(pickAutomaticTrack(session:pausedSession,others:[pausedSpotify,Track()]).title == "Paused in Music")
    // The heart, shuffle and repeat show for Spotify and Music from the system session, before
    // Spotify's AppleScript has been read (no account or prompt needed to see them).
    let sessionSpotify = Track(title:"Song",artist:"Artist",album:"Album",source:"Spotify",app:"com.spotify.client")
    precondition(PlayerShortcut.heart.isAvailable(for:sessionSpotify))
    precondition(PlayerShortcut.shuffle.isAvailable(for:sessionSpotify) && PlayerShortcut.repeatTrack.isAvailable(for:sessionSpotify))
    precondition(PlayerShortcut.heart.isAvailable(for:Track(title:"Song",source:"Music",app:"com.apple.Music")))
    precondition(!PlayerShortcut.heart.isAvailable(for:Track(title:"Video",source:"Chrome",app:"com.google.Chrome")))
    // An installed screen saver is replaced when it differs from the app's, and never installed fresh.
    do {
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent("saver-install-\(ProcessInfo.processInfo.processIdentifier)")
        defer {try? files.removeItem(at:dir)}
        let bundled = dir.appendingPathComponent("app/Overhead.saver"),installed = dir.appendingPathComponent("lib/Overhead.saver")
        let binary = "Contents/MacOS/OverheadSaver"
        try? files.createDirectory(at:bundled.appendingPathComponent("Contents/MacOS"),withIntermediateDirectories:true)
        try? Data("new".utf8).write(to:bundled.appendingPathComponent(binary))
        precondition(!ScreenSaverInstall.refresh(bundled:bundled,installed:installed))
        precondition(!files.fileExists(atPath:installed.path),"The screen saver was installed without being chosen")
        try? files.createDirectory(at:installed.appendingPathComponent("Contents/MacOS"),withIntermediateDirectories:true)
        try? Data("old".utf8).write(to:installed.appendingPathComponent(binary))
        precondition(ScreenSaverInstall.refresh(bundled:bundled,installed:installed))
        precondition(files.contents(atPath:installed.appendingPathComponent(binary).path) == Data("new".utf8))
        precondition(!ScreenSaverInstall.refresh(bundled:bundled,installed:installed))
    }
    // Updates compare versions by number, with or without a leading v.
    precondition(OverheadReleases.isNewer("v0.44.10",than:"0.44.9"))
    precondition(OverheadReleases.isNewer("0.45",than:"0.44.9"))
    precondition(!OverheadReleases.isNewer("v0.44.4",than:"0.44.4"))
    precondition(!OverheadReleases.isNewer("0.44.3",than:"0.44.4"))
    precondition(OverheadReleases.isNewer("1.0.0",than:"0.99.99"))
    // Lock screen lyrics view: clicking the background never turns it off, only the lyrics button.
    do {
        let state = LockScreenState()
        state.enlarged = true
        state.lyrics = true
        state.stepBack()
        precondition(state.enlarged && state.lyrics,"Clicking the background left the lyrics view")
        state.lyrics = false
        state.stepBack()
        precondition(!state.enlarged,"Clicking the background didn't step back to the pill")
    }
    // The changelog in Settings → About starts with this version (add an entry with every release).
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    precondition(Changelog.entries.first?.version == version,"Changelog.swift has no entry for \(version)")
    precondition(Set(Changelog.entries.map(\.version)).count == Changelog.entries.count)
    // Only music fills the lock screen.
    precondition(Track(title:"Song",album:"Album",source:"Spotify").isMusic)
    precondition(Track(title:"Radio",source:"Music",app:"com.apple.Music").isMusic)
    precondition(!Track(title:"Episode",album:"Show",source:"Spotify",spotifyID:"spotify:episode:1").isMusic)
    precondition(!Track(title:"Episode",album:"Show",source:"Podcasts",app:"com.apple.podcasts").isMusic)
    precondition(!Track(title:"Playback | Movie night",source:"Chrome",app:"com.google.Chrome").isMusic)
    precondition(Track(title:"Song",artist:"Artist",album:"Album",source:"Chrome",app:"com.google.Chrome").isMusic)
    precondition(!Track(title:"Video",artist:"Channel",source:"Browser").isMusic)
    print("Automatic follows whatever plays most recently")
    // The Mirror's frames keep the camera format's shape (4:3 for Center Stage framing).
    precondition(CameraMirror.frameSize(for:CMVideoDimensions(width:1760,height:1328)) == (480,362))
    precondition(CameraMirror.frameSize(for:CMVideoDimensions(width:1280,height:720)) == (480,270))
    precondition(CameraMirror.frameSize(for:nil) == (480,270))
    print("Mirror frames keep the camera's shape")
    // Apple Music's repeat cycles like its own button, and maps onto the shortcut's states.
    precondition(AppleMusic.nextRepeat(after:"off") == "all" && AppleMusic.nextRepeat(after:"all") == "one"
                 && AppleMusic.nextRepeat(after:"one") == "off")
    var modes = Track()
    AppleMusic.apply(AppleMusic.Modes(shuffling:true,repeatMode:"one"),to:&modes)
    precondition(modes.shuffling == true && modes.repeating == true && modes.repeatsOne)
    AppleMusic.apply(AppleMusic.Modes(shuffling:false,repeatMode:"off"),to:&modes)
    precondition(modes.repeating == false && !modes.repeatsOne)
    var musicTrack = Track(); musicTrack.app = AppleMusic.bundle
    precondition(PlayerShortcut.shuffle.isAvailable(for:musicTrack) && PlayerShortcut.repeatTrack.isAvailable(for:musicTrack))
    precondition(!PlayerShortcut.shuffle.isAvailable(for:Track(title:"Video",source:"Browser")))
    precondition(SystemNowPlayingMonitor.Health.failing("x").isFailing && !SystemNowPlayingMonitor.Health.working.isFailing)
    print("Apple Music fallback, shuffle and repeat, and helper health verified")
    // The extra lyrics sources only accept matching songs, and lose their credit and title lines.
    precondition(LyricsMatch.titleMatches("Snooze","Snooze") && LyricsMatch.titleMatches("Ma meilleure ennemie","Ma Meilleure Ennemie (from Arcane)"))
    precondition(!LyricsMatch.titleMatches("Snooze (Remix)","Snooze Acoustic"))
    precondition(LyricsMatch.artistMatches(["Justin Bieber","SZA"],"SZA") && LyricsMatch.artistMatches(["ROSÉ","Bruno Mars"],"Rosé & Bruno Mars"))
    precondition(!LyricsMatch.artistMatches(["Vintora"],"Vacations"))
    precondition(LyricsMatch.titleMatches("Niggas In Paris","Ni**as In Paris") && !LyricsMatch.titleMatches("Nights In Paris","Ni**as In Paris x"))
    precondition(LyricsMatch.artistMatches(["Young Jeezy"],"Jeezy") && LyricsMatch.artistMatches(["Weeknd"],"The Weeknd"))
    precondition(!LyricsMatch.artistMatches(["Lil Wayne"],"Lil Baby"))
    precondition(LyricsMatch.artistMatches(["¥$"],"¥$") && !LyricsMatch.artistMatches(["Kanye West"],"¥$"))
    precondition(LyricsMatch.allArtists("Metro Boomin, The Weeknd & 21 Savage") == ["Metro Boomin","The Weeknd","21 Savage"])
    precondition(LyricsMatch.allArtists("The Weeknd",title:"Timeless (with Playboi Carti)") == ["The Weeknd","Playboi Carti"])
    precondition(LyricsMatch.lengthMatches(203,201) && !LyricsMatch.lengthMatches(245,212) && LyricsMatch.lengthMatches(245,0))
    let raw = parseLyrics("[00:00.000] 作词 : SZA\n[00:00.974] 作曲 : SZA\n[00:00.00]Telephones - Vacations\n[00:01.9]Ooh, ooh-oh\n[00:12.9]Baby: I'll touch that fire\n[03:10.1] Producer: Babyface")
    let cleaned = LyricsMatch.clean(raw,title:"Telephones",artist:"Vacations")
    precondition(cleaned.map(\.words) == ["Ooh, ooh-oh","Baby: I'll touch that fire"],"\(cleaned.map(\.words))")
    print("Lyrics source matching and cleanup verified")
    exit(0)
}

/// Prints what Automatic would show from the system Now Playing session, then exits.
private func nowPlayingProbe() -> Never {
    // Prints what Automatic would show from the system Now Playing session, then exits.
    guard SystemNowPlayingMonitor.isAvailable else {print("Now Playing helper is missing from the bundle");exit(1)}
    let monitor = SystemNowPlayingMonitor()
    monitor.onChange = {
        guard let state = monitor.latest else {return}
        let track = state.track()
        let art = monitor.artworkData(state.artworkID).flatMap {NSImage(data:$0)}.map {"\(Int($0.size.width))×\(Int($0.size.height)) artwork"} ?? "no artwork"
        print(track.title.isEmpty ? "Nothing is playing" :
              "\(track.source) [\(state.bundle)] · \(track.title) — \(track.artist) · \(Int(track.position))/\(Int(track.duration))s · \(track.playing ? "playing" : "paused") · \(art)")
        exit(0)
    }
    monitor.start()
    DispatchQueue.main.asyncAfter(deadline:.now()+5) {print("No response from the Now Playing helper");exit(2)}
    RunLoop.main.run()
    exit(2)
}

/// Launch tests that start the full app (with test hooks) instead of exiting early.
var isLaunchTest: Bool {
    ["--ui-test","--settings-preview","--lock-screen-test","--live-lock-test","--lock-input-test",
     "--lyrics-flow-test","--open-app-test","--notch-pages-test","--player-switch-test","--crossfade-test","--changelog-render","--saver-render","--saver-motion-test","--lyrics-coverage","--uninstall-plan-test","--cover-shapes","--uninstall-run-test","--settings-render","--site-render"].contains {CommandLine.arguments.contains($0)}
}
#endif


/// A week of Cupertino weather in Open-Meteo's format, for tests and previews.
func sampleWeekForecast() -> [String:Any] {
    let hours = (0..<24).map {String(format:"2026-12-09T%02d:00",$0)}
    let data = Data("""
    {"current":{"time":"2026-12-09T13:15","temperature_2m":53.4,"apparent_temperature":50.2,"relative_humidity_2m":71,
                "weather_code":2,"is_day":1,"wind_speed_10m":8.4},
     "current_units":{"temperature_2m":"°F"},
     "hourly":{"time":\(hours),
               "temperature_2m":[44,43,43,42,42,41,42,44,46,48,50,52,53,54,54,53,51,49,48,47,46,46,45,45],
               "weather_code":[1,1,1,2,2,3,3,2,2,2,2,2,2,3,3,61,61,63,61,3,3,2,1,1],
               "is_day":[0,0,0,0,0,0,0,1,1,1,1,1,1,1,1,1,1,0,0,0,0,0,0,0],
               "precipitation_probability":[0,0,0,0,0,5,5,5,5,5,5,5,5,10,25,55,70,65,40,20,10,5,0,0]},
     "daily":{"time":["2026-12-09","2026-12-10","2026-12-11","2026-12-12","2026-12-13","2026-12-14"],
              "temperature_2m_max":[56.1,61.0,63.4,58.2,55.0,60.3],"temperature_2m_min":[41.2,43.8,46.0,47.1,42.6,40.9],
              "uv_index_max":[2.1,3.0,3.4,1.2,1.8,2.9],"weather_code":[61,2,0,63,3,1],
              "sunrise":["2026-12-09T07:13","2026-12-10T07:14","2026-12-11T07:15","2026-12-12T07:15","2026-12-13T07:16","2026-12-14T07:17"],
              "sunset":["2026-12-09T16:52","2026-12-10T16:52","2026-12-11T16:52","2026-12-12T16:52","2026-12-13T16:53","2026-12-14T16:53"],
              "precipitation_probability_max":[70,10,0,80,20,5]}}
    """.utf8)
    return try! JSONSerialization.jsonObject(with:data) as! [String:Any]
}
