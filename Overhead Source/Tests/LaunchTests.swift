import AppKit
import SwiftUI
import Combine
import QuartzCore

#if OVERHEAD_TESTS
/// Test runs that start inside the app at launch. Each returns true when it took over the launch
/// (the normal notch setup is skipped).
extension Delegate {
    func runLaunchTests() -> Bool {
        let defaults = UserDefaults.standard
    if let i = CommandLine.arguments.firstIndex(of:"--lock-screen-test"),CommandLine.arguments.indices.contains(i+1) {
        // Simulates a lock with a sample track, checks the card appears above the lock screen
        // layer and hides on unlock, and saves a snapshot of it.
        isRunningUITest = true
        m.track = Track(title:"Evening Session",artist:"Sample artist",album:"Sample album",source:"Spotify",
                        position:46,duration:149,playing:true)
        m.sampleLyricsForUITest()
        // Sample artwork with strong colors, to check the song-colored text and backdrop.
        m.artwork = NSImage(size:NSSize(width:600,height:600),flipped:false) { rect in
            NSGradient(colors:[NSColor(red:0.55,green:0.08,blue:0.1,alpha:1),NSColor(red:0.95,green:0.45,blue:0.2,alpha:1)])?
                .draw(in:rect,angle:60)
            NSColor(white:1,alpha:0.85).setFill()
            NSBezierPath(ovalIn:rect.insetBy(dx:190,dy:190)).fill()
            return true
        }
        let player = LockScreenPlayer(desk:m)
        lockPlayer = player
        guard LockScreenLayer.isAvailable else {print("Lock screen layer unavailable on this macOS");exit(40)}
        player.simulate(locked:true)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.6) {
            guard player.isShowing,let frame = player.frame else {exit(41)}
            let screen = NSScreen.screens[0].frame
            guard abs(frame.midX-screen.midX) <= 1,frame.minY >= screen.minY + screen.height*0.18,
                  frame.maxY < screen.maxY - screen.height*0.2 else {print("Card misplaced at \(frame)");exit(42)}
            // SkyLight's return values can't be trusted, so check the result: the card must draw
            // in front of an ordinary screen-saver-level window, as only the lock screen layer does.
            let probe = NSPanel(contentRect:NSRect(x:frame.midX-10,y:frame.midY-10,width:20,height:20),
                                styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            probe.level = .screenSaver
            probe.alphaValue = 0.01
            probe.orderFrontRegardless()
            // Give the window server a moment to put the probe on screen.
            RunLoop.main.run(until:Date().addingTimeInterval(0.4))
            let order = (CGWindowListCopyWindowInfo([.optionOnScreenOnly],kCGNullWindowID) as? [[String:Any]] ?? [])
                .compactMap {$0[kCGWindowNumber as String] as? Int}
            probe.orderOut(nil)
            guard let card = player.playerWindow?.windowNumber,let cardIndex = order.firstIndex(of:card),
                  let probeIndex = order.firstIndex(of:probe.windowNumber),cardIndex < probeIndex
            else {
                let card = player.playerWindow
                print("Card is not in the lock screen layer: card \(String(describing:card.flatMap {order.firstIndex(of:$0.windowNumber)})) probe \(String(describing:order.firstIndex(of:probe.windowNumber))) sharing \(card?.sharingType.rawValue ?? 9) visible \(card?.isVisible ?? false) onActiveSpace \(card?.isOnActiveSpace ?? false)")
                exit(46)
            }
            // Whole-screen previews of each layout over the desktop picture.
            let base = CommandLine.arguments[i+1].replacingOccurrences(of:".png",with:"")
            func save(_ image: NSImage?,_ name: String) {
                guard let tiff = image?.tiffRepresentation,let rep = NSBitmapImageRep(data:tiff) else {return}
                try? rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:"\(base).\(name).png"))
            }
            let savedLyrics = UserDefaults.standard.object(forKey:"lyrics")
            self.m.lyrics = false
            save(LockScreenPlayer.preview(desk:self.m,layout:.card,backdrop:false),"card")
            save(LockScreenPlayer.preview(desk:self.m,layout:.album,backdrop:false),"album")
            let savedFrost = UserDefaults.standard.object(forKey:LockScreenPrefs.frost)
            UserDefaults.standard.set(0,forKey:LockScreenPrefs.frost)
            save(LockScreenPlayer.preview(desk:self.m,layout:.album,backdrop:false),"album-light")
            UserDefaults.standard.set(savedFrost,forKey:LockScreenPrefs.frost)
            self.m.lyrics = true
            self.m.sampleLyricsForUITest()
            save(LockScreenPlayer.preview(desk:self.m,layout:.lyrics,backdrop:true),"lyrics")
            // Album Cover background: the cover over the whole screen, in the card and expanded layouts.
            let savedBackdrop = UserDefaults.standard.object(forKey:LockScreenPrefs.backdrop)
            UserDefaults.standard.set("Album Cover",forKey:LockScreenPrefs.backdrop)
            save(LockScreenPlayer.preview(desk:self.m,layout:.lyrics,backdrop:false),"cover-lyrics")
            self.m.lyrics = false
            save(LockScreenPlayer.preview(desk:self.m,layout:.card,backdrop:false),"cover-card")
            save(LockScreenPlayer.preview(desk:self.m,layout:.album,backdrop:false),"cover-album")
            // Each clock style, over the expanded player's frosted cover.
            UserDefaults.standard.set("Wallpaper",forKey:LockScreenPrefs.backdrop)
            let savedClock = UserDefaults.standard.object(forKey:LockScreenPrefs.clockStyle)
            for style in LockScreenClockStyle.allCases {
                UserDefaults.standard.set(style.rawValue,forKey:LockScreenPrefs.clockStyle)
                save(LockScreenPlayer.preview(desk:self.m,layout:.album,backdrop:false),"clock-\(style.rawValue.lowercased())")
                // And on the regular lock screen, drawn over the macOS clock (a still wallpaper).
                save(LockScreenPlayer.preview(desk:self.m,layout:.card,backdrop:false),"clock-card-\(style.rawValue.lowercased())")
            }
            // The widget row stays clear of the clock's base, even moved all the way up.
            let savedOffset = UserDefaults.standard.object(forKey:LockScreenPrefs.widgetsOffset)
            if let area = NSScreen.screens.first?.frame {
                for offset in [-80.0,0,80] {
                    UserDefaults.standard.set(offset,forKey:LockScreenPrefs.widgetsOffset)
                    let top = area.maxY - LockScreenGeometry.widgets(on:area).maxY
                    guard top >= LockScreenGeometry.clockBottom(height:area.height) + LockScreenGeometry.widgetsGap - 1 else {
                        print("Widgets at \(top) pt from the top run into the clock (offset \(offset))");exit(49)
                    }
                }
                print("The widget row stays below the clock's base at every Widget Position")
            }
            UserDefaults.standard.set(savedOffset,forKey:LockScreenPrefs.widgetsOffset)
            UserDefaults.standard.set(savedClock,forKey:LockScreenPrefs.clockStyle)
            // The old Live Album Cover choice becomes Album Cover with live covers on.
            UserDefaults.standard.set("Live Album Cover",forKey:LockScreenPrefs.backdrop)
            UserDefaults.standard.set(false,forKey:LockScreenPrefs.liveCovers)
            LockScreenPrefs.migrate()
            guard UserDefaults.standard.string(forKey:LockScreenPrefs.backdrop) == "Album Cover",LockScreenPrefs.liveCoverBackdrop else {
                print("Live Album Cover wasn't carried over to Album Cover with live covers");exit(48)
            }
            UserDefaults.standard.set(savedBackdrop,forKey:LockScreenPrefs.backdrop)
            UserDefaults.standard.set(savedLyrics,forKey:"lyrics")
            guard player.widgetsShowing else {print("Widgets did not show");exit(45)}
            player.simulate(locked:false)
            guard !player.isShowing else {exit(43)}
            // Once faded out, the hidden layers let their content go.
            DispatchQueue.main.asyncAfter(deadline:.now()+0.7) {
                guard player.hiddenContentReleased else {print("The lock screen kept its content after unlocking");exit(47)}
                print("After unlocking, the lock screen layers let go of their content")
                self.m.track = Track()
                player.simulate(locked:true)
                guard !player.isShowing else {print("Card showed with nothing playing");exit(44)}
                print("Verified the lock screen card appears above the lock screen at \(frame), hides on unlock, and stays hidden with nothing playing")
                NSApp.terminate(nil)
            }
        }
        return true
    }
    if CommandLine.arguments.contains("--crossfade-test") {
        // Album covers crossfade: the new cover fades in over the old one, which stays fully
        // shown underneath (red + blue always adds up to one, never a darker dip), and a song
        // change keeps the old cover until the new one arrives instead of flashing the placeholder.
        isRunningUITest = true
        let m = self.m
        func solid(_ color: NSColor) -> NSImage {
            NSImage(size:NSSize(width:60,height:60),flipped:false) {rect in color.setFill(); rect.fill(); return true}
        }
        let red = solid(.red),blue = solid(.blue)
        final class Holder: ObservableObject {@Published var image: NSImage?; @Published var line = "red"}
        let holder = Holder(); holder.image = red
        struct Probe: View {
            @ObservedObject var holder: Holder
            var body: some View {
                VStack(spacing:0) {
                    Cover(image:holder.image,cornerRadius:0).frame(width:60,height:60)
                    // A song line, with a colored block standing in for the words.
                    SongLine(holder.line) {Rectangle().fill($0 == "red" ? Color.red : Color.blue).frame(width:60,height:30)}
                }
                .frame(width:60,height:90).background(Color.black)
            }
        }
        let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:60,height:90),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.contentView = NSHostingView(rootView:Probe(holder:holder))
        panel.level = .statusBar; panel.ignoresMouseEvents = true
        if let screen = NSScreen.main {panel.setFrameOrigin(NSPoint(x:screen.frame.minX + 4,y:screen.frame.minY + 4))}
        panel.orderFrontRegardless()
        // The cover's middle (y 30 of 90) or the song line's (y 75).
        func sample(line: Bool = false) -> (red: CGFloat,blue: CGFloat) {
            guard let view = panel.contentView,let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else {return (-1,-1)}
            view.cacheDisplay(in:view.bounds,to:bitmap)
            let y = Int(CGFloat(bitmap.pixelsHigh) * (line ? 75 : 30) / 90)
            let color = bitmap.colorAt(x:bitmap.pixelsWide / 2,y:y)?.usingColorSpace(.sRGB)
            return (color?.redComponent ?? -1,color?.blueComponent ?? -1)
        }
        DispatchQueue.main.asyncAfter(deadline:.now() + 0.6) {
            holder.image = blue
            holder.line = "blue"
            let times = [0.08,0.2,0.32,0.44,0.56,0.9]
            var samples: [(red: CGFloat,blue: CGFloat)] = []
            var lines: [(red: CGFloat,blue: CGFloat)] = []
            for time in times {
                DispatchQueue.main.asyncAfter(deadline:.now() + time) {
                    samples.append(sample())
                    lines.append(sample(line:true))
                    guard samples.count == times.count else {return}
                    print("Cover change (red, blue): " + samples.map {String(format:"%.2f/%.2f",$0.red,$0.blue)}.joined(separator:" "))
                    let middle = samples.dropLast().contains {$0.red > 0.1 && $0.blue > 0.1}
                    let dips = samples.contains {$0.red + $0.blue < 0.85}
                    let blues = samples.map(\.blue)
                    let steady = zip(blues,blues.dropFirst()).allSatisfy {$0.1 >= $0.0 - 0.03}
                    guard middle,steady,!dips,(samples.last?.blue ?? 0) > 0.95 else {
                        print("Covers didn't crossfade smoothly (in between \(middle), steady \(steady), dipped \(dips))");exit(85)
                    }
                    print("Covers crossfade without dipping")
                    print("Song line change (red, blue): " + lines.map {String(format:"%.2f/%.2f",$0.red,$0.blue)}.joined(separator:" "))
                    let gradual = lines.dropLast().contains {($0.red > 0.05 && $0.red < 0.9) || ($0.blue > 0.05 && $0.blue < 0.9)}
                    guard gradual,(lines.last?.blue ?? 0) > 0.95,(lines.last?.red ?? 1) < 0.05 else {
                        print("The song line didn't change gradually");exit(88)
                    }
                    print("Song titles and artists fade from one to the next")
                    panel.orderOut(nil)
                    // A song change keeps the old cover until the new one arrives.
                    m.artwork = red
                    m.applyForTests(Track(title:"Crossfade one",artist:"A",source:"Spotify",position:0,duration:100,playing:true))
                    m.artwork = red
                    m.applyForTests(Track(title:"Crossfade two",artist:"A",source:"Spotify",position:0,duration:100,playing:true))
                    guard m.artwork === red else {print("The cover was cleared at the song change");exit(86)}
                    m.artwork = blue
                    guard m.artwork === blue else {exit(86)}
                    m.applyForTests(Track(title:"Crossfade three",artist:"A",source:"Spotify",position:0,duration:100,playing:true))
                    DispatchQueue.main.asyncAfter(deadline:.now() + 1.8) {
                        guard m.artwork == nil else {print("A song without a cover kept the old one");exit(87)}
                        print("Song changes keep the old cover until the new one, and clear it if none comes")
                        NSApp.terminate(nil)
                    }
                }
            }
        }
        return true
    }
    if CommandLine.arguments.contains("--player-switch-test") {
        // Automatic follows whichever app played last, at once, even when the switch arrives
        // while the previous app is still being read.
        isRunningUITest = true
        func session(_ bundle: String,_ title: String) -> SystemNowPlaying {
            var state = SystemNowPlaying()
            state.bundle = bundle; state.title = title; state.artist = "Artist"; state.duration = 200
            state.rate = 1; state.playing = true; state.timestamp = Date().timeIntervalSince1970
            return state
        }
        let saved = UserDefaults.standard.string(forKey:"source")
        let m = self.m
        m.select("Automatic")
        // As the app does at launch (these tests run before it).
        m.nowPlaying.onChange = {m.systemSessionChanged()}
        m.nowPlaying.receiveForTests(SystemNowPlaying())
        func after(_ delay: Double,_ step: @escaping () -> Void) {DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:step)}
        func expect(_ title: String,_ what: String,code: Int32) {
            guard m.track.title == title else {
                print("\(what): showing “\(m.track.title)”, expected “\(title)” (follows \(m.followsAnyApp), session \(m.nowPlaying.current?.title ?? "none"), pending \(m.pending), source \(m.source), listener \(m.nowPlaying.onChange != nil))");exit(code)
            }
            print(what)
        }
        after(1) {
            m.nowPlaying.receiveForTests(session("com.apple.podcasts","Episode in Podcasts"))
            after(0.6) {
                expect("Episode in Podcasts","Automatic shows Podcasts when it plays",code:81)
                // A read of Podcasts is still running when the browser takes over.
                m.pending = true
                m.nowPlaying.receiveForTests(session("com.google.Chrome","Song in Chrome"))
                var stale = Track(); stale.title = "Stale Podcasts read"; stale.playing = true
                m.pollFinished(mode:"Automatic",system:session("com.apple.podcasts","Episode in Podcasts"),next:stale,problem:"")
                guard m.track.title != "Stale Podcasts read" else {print("A stale read was shown after switching apps");exit(82)}
                after(0.6) {
                    expect("Song in Chrome","Switching apps mid-read shows the new app at once",code:83)
                    // A change within the same app mid-read is read again right after.
                    m.pending = true
                    m.nowPlaying.receiveForTests(session("com.google.Chrome","Next song in Chrome"))
                    var older = Track(); older.title = "Song in Chrome"; older.playing = true
                    m.pollFinished(mode:"Automatic",system:session("com.google.Chrome","Song in Chrome"),next:older,problem:"")
                    after(0.6) {
                        expect("Next song in Chrome","A change during a read is picked up right after it",code:84)
                        m.nowPlaying.stop()
                        UserDefaults.standard.set(saved,forKey:"source")
                        NSApp.terminate(nil)
                    }
                }
            }
        }
        return true
    }
    if CommandLine.arguments.contains("--open-app-test") {
        // Checks which app a click on the artwork would open, for each kind of player,
        // without opening anything.
        isRunningUITest = true
        let cases: [(Track,String?)] = [
            (Track(title:"Song",artist:"A",source:"Music",app:"com.apple.Music"),"Music"),
            (Track(title:"Song",artist:"A",source:"Spotify"),"Spotify"),
            (Track(title:"Song",artist:"A",source:"Browser"),"Google Chrome"),
            (Track(title:"Song",artist:"A",source:"Local file"),nil),
            (Track(),nil),
        ]
        var failures = 0
        for (track,expected) in cases {
            m.track = track
            let installed = expected.map {name in NSWorkspace.shared.urlForApplication(withBundleIdentifier:
                ["Music":"com.apple.Music","Spotify":"com.spotify.client","Google Chrome":"com.google.Chrome"][name]!) != nil} ?? true
            let name = track.title.isEmpty ? nil : m.playingAppName
            print("\(track.source.isEmpty ? "Nothing playing" : track.source): \(name ?? "nothing")\(installed ? "" : " (not installed)")")
            if installed && name != expected {failures += 1}
        }
        exit(failures == 0 ? 0 : 1)
    }
    if CommandLine.arguments.contains("--lyrics-flow-test") {
        // Plays back a song change the way players report it and checks the lyrics layout
        // holds throughout and the lyrics arrive once the length does.
        isRunningUITest = true
        let savedLyrics = UserDefaults.standard.object(forKey:"lyrics")
        m.lyrics = true
        func song(_ title: String,_ artist: String,_ album: String,_ duration: Double) -> Track {
            Track(title:title,artist:artist,album:album,source:"Spotify",position:20,duration:duration,playing:true)
        }
        let staying = ("STAYING ALIVE (feat. Drake & Lil Baby)","DJ Khaled","GOD DID")
        let middle = ("MIDDLE CHILD","J. Cole","Revenge of the Dreamers III: Director's Cut")
        var problems = [String]()
        func check(_ label: String,layout: Bool,lines: Bool? = nil) {
            let has = self.m.hasTimedLyrics
            print("\(label): layout \(self.m.showsLyricsLayout), timed lyrics \(has), \"\(self.m.lyric)\"")
            if self.m.showsLyricsLayout != layout {problems.append(label + " layout")}
            if let lines,lines != has {problems.append(label + " lyrics")}
        }
        func finish() {
            if let savedLyrics {UserDefaults.standard.set(savedLyrics,forKey:"lyrics")} else {UserDefaults.standard.removeObject(forKey:"lyrics")}
            print(problems.isEmpty ? "Lyrics flow verified" : "Problems: \(problems)")
            exit(problems.isEmpty ? 0 : 1)
        }
        m.applyForTests(song(staying.0,staying.1,staying.2,0))
        check("New title, no length yet",layout:true)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.2) {
            self.m.applyForTests(song(staying.0,staying.1,staying.2,178))
            DispatchQueue.main.asyncAfter(deadline:.now()+5) {
                check("Length arrived",layout:true,lines:true)
                self.m.applyForTests(Track())
                check("Between songs",layout:true)
                self.m.applyForTests(song(middle.0,middle.1,middle.2,178))
                check("Next title with the old length",layout:true)
                DispatchQueue.main.asyncAfter(deadline:.now()+1.5) {
                    self.m.applyForTests(song(middle.0,middle.1,middle.2,213.047))
                    DispatchQueue.main.asyncAfter(deadline:.now()+5) {
                        check("Real length arrived",layout:true,lines:true)
                        self.m.applyForTests(song(staying.0,staying.1,staying.2,178))
                        check("Back to the first song",layout:true,lines:true)
                        finish()
                    }
                }
            }
        }
        return true
    }
    if CommandLine.arguments.contains("--lock-input-test") {
        // Drags the lock screen scrubbers with synthesized mouse events, in the card and the
        // expanded card, and checks each drag seeks to where it was released.
        isRunningUITest = true
        m.track = Track(title:"Evening Session",artist:"Sample artist",album:"Sample album",source:"Spotify",
                        position:30,duration:200,playing:false)
        var seeks = [Double]()
        m.seekHandlerForTests = {seeks.append($0)}
        let player = LockScreenPlayer(desk:m)
        lockPlayer = player
        // Started like the app's, so it follows expanding and collapsing.
        player.start()
        player.simulate(locked:true)
        func scrubArea(in view: NSView?) -> NSView? {
            guard let view else {return nil}
            if view is MouseScrubArea.TrackingView {return view}
            for child in view.subviews { if let found = scrubArea(in:child) {return found} }
            return nil
        }
        func drag(_ label: String,then next: @escaping () -> Void) {
            guard let window = player.playerWindow,let area = scrubArea(in:window.contentView) else {
                func dump(_ v: NSView?,_ depth: Int) {
                    guard let v else {return}
                    print(String(repeating:"  ",count:depth) + String(describing:type(of:v)) + " \(v.frame)")
                    v.subviews.forEach {dump($0,depth+1)}
                }
                print("window:",player.playerWindow as Any,"visible:",player.isShowing,"layer:",LockScreenLayer.isAvailable,
                      "media:",self.m.mediaPlayer,"title:",self.m.track.title,"locked:",player.locked,"pref:",LockScreenPrefs.showsPlayer)
                dump(player.playerWindow?.contentView,0)
                print("\(label): no scrubber found");exit(51)
            }
            let rect = area.convert(area.bounds,to:nil)
            func event(_ type: NSEvent.EventType,_ fraction: CGFloat) -> NSEvent {
                NSEvent.mouseEvent(with:type,location:NSPoint(x:rect.minX + rect.width * fraction,y:rect.midY),
                                   modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                                   windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
            }
            let before = seeks.count
            NSApp.postEvent(event(.leftMouseDragged,0.5),atStart:false)
            NSApp.postEvent(event(.leftMouseUp,0.75),atStart:false)
            window.sendEvent(event(.leftMouseDown,0.2))
            guard seeks.count == before + 1,let seek = seeks.last,abs(seek - 150) < 2 else {
                print("\(label): drag gave \(seeks)");exit(52)
            }
            print("\(label): drag seeked to \(Int(seek))s of 200s")
            next()
        }
        /// A click at a point in the player window (window coordinates, bottom-up).
        func click(_ point: NSPoint) {
            guard let window = player.playerWindow else {exit(53)}
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                                   windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
            }
            window.sendEvent(event(.leftMouseDown))
            window.sendEvent(event(.leftMouseUp))
        }
        // Generous: under the full suite's load the card can take over a second to appear.
        DispatchQueue.main.asyncAfter(deadline:.now()+1.6) {
            drag("Card") {
                // Clicking the pill (on its title, not a button) expands the player over the screen.
                guard let window = player.playerWindow else {exit(53)}
                let pillLeft = (window.frame.width - LockScreenGeometry.pillWidth) / 2
                click(NSPoint(x:pillLeft + LockScreenGeometry.pillArtwork + 60,
                              y:LockScreenGeometry.pillBottomInset + 62))
                DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
                    guard player.isEnlarged,let screen = NSScreen.screens.first?.frame,
                          player.frame == screen else {print("Clicking the pill didn’t expand it (enlarged \(player.isEnlarged), frame \(String(describing:player.frame)))");exit(54)}
                    print("Clicking the pill expanded the player over the screen")
                    drag("Expanded card") {
                        // Clicking the background steps back to the pill.
                        click(NSPoint(x:60,y:screen.height * 0.5))
                        DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
                            guard !player.isEnlarged,let frame = player.frame,frame.height < screen.height * 0.6 else {
                                print("Clicking the background didn't collapse the player");exit(55)
                            }
                            print("Clicking the background collapsed it to the pill")
                            // Only music fills the screen: a video keeps the pill, even when clicked
                            // or already expanded, and the expanded player returns with the music.
                            let m = self.m,song = m.track
                            player.setEnlarged(true)
                            m.track = Track(title:"Playback | Movie night",artist:"",album:"",source:"Chrome",
                                            position:416,duration:1354,playing:true,app:"com.google.Chrome")
                            DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
                                guard !player.isEnlarged,let frame = player.frame,frame.height < screen.height * 0.6 else {
                                    print("A video kept the expanded player (enlarged \(player.isEnlarged))");exit(89)
                                }
                                click(NSPoint(x:pillLeft + LockScreenGeometry.pillArtwork + 60,y:LockScreenGeometry.pillBottomInset + 62))
                                DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
                                    guard !player.isEnlarged else {print("Clicking the pill expanded a video");exit(90)}
                                    print("A video stays on the pill")
                                    m.track = song
                                    DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
                                        guard player.isEnlarged,player.frame == screen else {
                                            print("Music didn't bring the expanded player back");exit(91)
                                        }
                                        print("Music brings the expanded player back")
                                        player.simulate(locked:false)
                                        NSApp.terminate(nil)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return true
    }
    if let i = CommandLine.arguments.firstIndex(of:"--notch-pages-test"),CommandLine.arguments.indices.contains(i+1) {
        // Renders the open notch on each page, and checks that dragging files to the notch opens
        // the shelf and that dragging away again closes it and goes back to the page before.
        isRunningUITest = true
        let out = CommandLine.arguments[i+1]
        m.track = Track(title:"Evening Session",artist:"Sample artist",album:"Sample album",source:"Spotify",
                        position:46,duration:149,playing:true)
        m.forecast = NotchWeather(query:"Cupertino",city:"Cupertino",data:sampleWeekForecast())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Overhead Shelf Preview")
        try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let names = ["Trip Itinerary.pdf","Album Notes.txt","Mix Final v3.wav","Cover Draft.png"]
        for name in names {
            let file = folder.appendingPathComponent(name)
            if name.hasSuffix(".png") {
                let image = NSImage(size:NSSize(width:64,height:64),flipped:false) { rect in
                    NSGradient(colors:[.systemPink,.systemOrange])?.draw(in:rect,angle:45);return true
                }
                if let tiff = image.tiffRepresentation,let png = NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:]) {
                    try? png.write(to:file)
                }
            } else {try? Data(name.utf8).write(to:file)}
        }
        let shelf = NotchShelf.shared
        shelf.clear()
        func snapshot(_ name: String) {
            guard let view = panel.contentView,let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else {exit(61)}
            view.cacheDisplay(in:view.bounds,to:bitmap)
            // Draw the camera housing (the real notch isn't in the window) so overlaps show.
            if let geometry = hostedGeometry,geometry.hasCamera,let context = NSGraphicsContext(bitmapImageRep:bitmap) {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = context
                let camera = geometry.cameraFrame.offsetBy(dx:-panel.frame.minX,dy:-panel.frame.minY)
                NSColor(calibratedRed:0.2,green:0.2,blue:0.2,alpha:1).setFill()
                NSBezierPath(roundedRect:camera,xRadius:8,yRadius:8).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            try? bitmap.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:"\(out)/notch-\(name).png"))
        }
        let forecast = m.forecast
        let defaults = UserDefaults.standard
        var steps: [(String,() -> Void)] = [
            ("player",{self.m.notchPage = .player}),
            ("weather",{self.m.notchPage = .weather}),
            ("weather-loading",{self.m.forecast = nil;self.m.weather = "Checking weather…"}),
            ("calendar",{self.m.forecast = forecast;self.m.notchPage = .calendar}),
            ("player-artwork",{
                // A colorful stand-in cover, to judge the artwork background's color.
                let cover = NSImage(size:NSSize(width:300,height:300),flipped:false) { rect in
                    NSGradient(colors:[.systemPink,.systemPurple,.systemOrange,.systemTeal])?.draw(in:rect,angle:35)
                    return true
                }
                defaults.set(true,forKey:"notchArtworkBackground")
                self.m.notchPage = .player
                self.m.artwork = cover
                // Settings → Lock Screen's live preview, drawn offscreen with the same cover.
                let host = NSHostingView(rootView:LockScreenSettingsPreview(desk:self.m).frame(width:420).padding(10))
                host.frame = NSRect(x:0,y:0,width:440,height:320)
                let window = NSWindow(contentRect:host.frame,styleMask:.borderless,backing:.buffered,defer:false)
                window.contentView = host
                DispatchQueue.main.asyncAfter(deadline:.now()+0.6) {
                    host.layoutSubtreeIfNeeded()
                    if let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds) {
                        host.cacheDisplay(in:host.bounds,to:rep)
                        try? rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:"\(out)/settings-lock-preview.png"))
                    }
                    _ = window
                }
            }),
            ("mirror",{CameraMirror.shared.standIn = true;self.m.notchPage = .player;self.m.mirrorOn = true}),
            ("shelf-empty",{defaults.set(false,forKey:"notchArtworkBackground");self.m.artwork = nil;self.m.mirrorOn = false;self.m.notchPage = .shelf}),
            ("shelf",{shelf.add(names.map {folder.appendingPathComponent($0)})}),
        ]
        let today = Calendar.current.startOfDay(for:.now)
        func at(_ days: Int,_ hour: Int,_ minute: Int = 0) -> Date {
            Calendar.current.date(byAdding:DateComponents(day:days,hour:hour,minute:minute),to:today)!
        }
        let soon = Date.now.addingTimeInterval(10 * 60)
        UpcomingEvents.shared.useSamples([
            UpcomingEvent(id:"1",title:"Design review",start:soon,end:soon.addingTimeInterval(1800),allDay:false,color:.blue,
                          location:"Zoom",joinURL:URL(string:"https://zoom.us/j/1")),
            UpcomingEvent(id:"2",title:"Dinner with Sam",start:Date.now.addingTimeInterval(3 * 3600),end:Date.now.addingTimeInterval(5 * 3600),
                          allDay:false,color:.orange,location:"Nopa",joinURL:nil),
            UpcomingEvent(id:"3",title:"Mom’s birthday",start:at(1,0),end:at(2,0),allDay:true,color:.pink,location:nil,joinURL:nil),
            UpcomingEvent(id:"4",title:"Dentist",start:at(1,9,30),end:at(1,10,30),allDay:false,color:.green,location:"Main St",joinURL:nil),
        ])
        // The same pages in the other themes (previews only).
        if CommandLine.arguments.contains("--all-themes") {
            for theme in ["Light","Liquid Glass"] {
                let slug = theme == "Light" ? "light" : "glass"
                steps += [("\(slug)-player",{defaults.set(theme,forKey:"theme");self.m.notchPage = .player}),
                          ("\(slug)-weather",{self.m.notchPage = .weather}),
                          ("\(slug)-shelf",{self.m.notchPage = .shelf})]
            }
            steps += [("dark-again",{defaults.set("Dark",forKey:"theme");self.m.notchPage = .player})]
        }
        // The closed notch while paused (flat dots), then the open pages.
        m.track.playing = false
        m.compactMediaVisible = true
        showingMedia = true
        draw()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {snapshot("closed-paused");self.m.track.playing = true;self.setPresentation(.pinned)}
        func run(_ index: Int) {
            guard index < steps.count else {return mirrorMotionTest()}
            steps[index].1()
            draw()
            DispatchQueue.main.asyncAfter(deadline:.now()+0.7) {
                if steps[index].0 == "weather",self.panel.frame.height < NotchGeometry.weatherDetailHeight {
                    print("The weather page didn't grow the notch: \(self.panel.frame)");exit(62)
                }
                snapshot(steps[index].0)
                run(index+1)
            }
        }
        // Opening the Mirror: the notch widens evenly on both sides the whole way (the player and
        // the preview move with it), saved as frames along the way.
        func mirrorMotionTest() {
            m.mirrorOn = false
            m.notchPage = .player
            setPresentation(.pinned)
            draw()
            DispatchQueue.main.asyncAfter(deadline:.now()+0.6) {
                self.isRunningUITest = false
                // What the Mirror button does.
                self.toggleMirror(true)
                var worst: CGFloat = 0
                let times = [0.05,0.12,0.2,0.3,0.7]
                for (n,time) in times.enumerated() {
                    DispatchQueue.main.asyncAfter(deadline:.now()+time) {
                        guard let view = self.panel.contentView,let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else {exit(73)}
                        view.cacheDisplay(in:view.bounds,to:bitmap)
                        try? bitmap.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:"\(out)/notch-mirror-motion-\(n).png"))
                        // The notch surface's left and right edges along a row just below the camera.
                        let row = Int(CGFloat(bitmap.pixelsHigh) * (40 / max(1,view.bounds.height)))
                        let opaque = (0..<bitmap.pixelsWide).filter {(bitmap.colorAt(x:$0,y:row)?.alphaComponent ?? 0) > 0.5}
                        guard let left = opaque.first,let right = opaque.last else {return}
                        let imbalance = abs(CGFloat(left) - CGFloat(bitmap.pixelsWide - 1 - right)) * view.bounds.width / CGFloat(bitmap.pixelsWide)
                        worst = max(worst,imbalance)
                        print("Mirror opening at \(Int(time * 1000)) ms: surface \(right - left) px wide, off-center by \(Int(imbalance)) pt; window \(self.panel.frame.size), expanded \(self.transition.expanded), resting \(self.restingOpen.size)")
                        if n == times.count - 1 {
                            self.m.mirrorOn = false
                            self.isRunningUITest = true
                            self.draw()
                            guard worst <= 3 else {print("The notch widened lopsided while the Mirror opened");exit(74)}
                            print("The Mirror opens with the notch widening evenly")
                            DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {compactMotionTest()}
                        }
                    }
                }
            }
        }
        /// The closed notch's artwork and waveform leave and arrive on a spring: the surface passes
        /// through in-between widths instead of snapping.
        func compactMotionTest() {
            setPresentation(.closed)
            m.hud = nil
            m.compactMediaVisible = true
            showingMedia = true
            draw()
            // What the layout sink does when the song's wings appear or leave.
            func change(media: Bool) {
                m.compactMediaVisible = media
                layOutCompact(media:media,wing:nil)
            }
            func surfaceWidth() -> CGFloat? {
                guard let view = panel.contentView,let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else {return nil}
                view.cacheDisplay(in:view.bounds,to:bitmap)
                let row = Int(CGFloat(bitmap.pixelsHigh) * (12 / max(1,view.bounds.height)))
                let opaque = (0..<bitmap.pixelsWide).filter {(bitmap.colorAt(x:$0,y:row)?.alphaComponent ?? 0) > 0.5}
                guard let left = opaque.first,let right = opaque.last else {return 0}
                return CGFloat(right - left + 1) * view.bounds.width / CGFloat(bitmap.pixelsWide)
            }
            guard let display else {exit(76)}
            let geometry = NotchGeometry(display)
            let wide = geometry.frame(expanded:false,showingMedia:true).width
            let narrow = geometry.frame(expanded:false,showingMedia:false).width
            func run(media: Bool,name: String,then next: @escaping () -> Void) {
                isRunningUITest = false
                let start = surfaceWidth() ?? -1
                change(media:media)
                var widths: [CGFloat] = []
                let times = [0.06,0.14,0.24,0.8]
                for (n,time) in times.enumerated() {
                    DispatchQueue.main.asyncAfter(deadline:.now()+time) {
                        widths.append(surfaceWidth() ?? -1)
                        guard n == times.count - 1 else {return}
                        self.isRunningUITest = true
                        let end = widths.last!
                        print("Closed notch \(name): surface \(Int(start)) → \(widths.map {Int($0)}) pt (notch \(Int(media ? narrow : wide)) → \(Int(media ? wide : narrow)) pt)")
                        let between = widths.dropLast().contains {$0 > min(start,end) + 4 && $0 < max(start,end) - 4}
                        guard between,abs(abs(end - start) - (wide - narrow)) <= 3 else {
                            print("The closed notch snapped instead of springing when the song \(name)");exit(77)
                        }
                        next()
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.5) {
                run(media:false,name:"left") {
                    run(media:true,name:"arrived") {
                        print("The closed notch springs as the song's artwork and waveform come and go")
                        self.transition.compactMedia = nil
                        self.setPresentation(.pinned)
                        self.draw()
                        DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {dragTest()}
                    }
                }
            }
        }
        func dragTest() {
            defaults.removeObject(forKey:"theme")
            // The open notch takes file drops: SwiftUI adds a drop view registered for any item
            // (public.item), which file URLs from Finder conform to.
            func accepts(_ view: NSView) -> Bool {
                let types = Set(view.registeredDraggedTypes.map(\.rawValue))
                return !types.isDisjoint(with:["public.file-url","public.item"]) || view.subviews.contains(where:accepts)
            }
            guard let content = panel.contentView,accepts(content) else {print("The open notch doesn't accept file drops");exit(71)}
            print("The open notch accepts file drops")
            precondition(shelf.items.count == names.count)
            setPresentation(.closed)
            m.notchPage = .weather
            guard let zone = shelfDragZone else {exit(63)}
            // A file drag: the drag pasteboard changes after the button goes down.
            let pasteboard = NSPasteboard(name:.drag)
            dragChangeCount = pasteboard.changeCount
            fileDrag = .undecided
            pasteboard.clearContents()
            pasteboard.writeObjects([folder.appendingPathComponent(names[0]) as NSURL])
            fileDragMoved(to:NSPoint(x:zone.midX,y:zone.minY - 60))
            guard presentation == .closed else {print("A drag far from the notch opened it");exit(64)}
            fileDragMoved(to:NSPoint(x:zone.midX,y:zone.minY + 4))
            guard presentation == .hover,m.notchPage == .shelf else {print("A file drag near the notch didn't open the shelf");exit(65)}
            print("Dragging files to the notch opened the shelf")
            fileDragMoved(to:NSPoint(x:zone.midX,y:zone.minY - 300))
            guard presentation == .closed,m.notchPage == .weather else {print("Dragging away didn't close the shelf");exit(66)}
            print("Dragging away again closed it and went back to the weather")
            pasteboard.clearContents()
            // A plain mouse drag (no new drag pasteboard) does nothing.
            dragChangeCount = pasteboard.changeCount
            fileDrag = .undecided
            fileDragMoved(to:NSPoint(x:zone.midX,y:zone.minY + 4))
            guard presentation == .closed else {print("A plain drag opened the notch");exit(67)}
            m.swipeNotchPage(forward:true)
            guard m.notchPage == .calendar else {exit(68)}
            m.swipeNotchPage(forward:true)
            guard m.notchPage == .shelf else {exit(68)}
            m.swipeNotchPage(forward:true)
            guard m.notchPage == .player else {exit(69)}
            m.swipeNotchPage(forward:false)
            guard m.notchPage == .shelf else {exit(70)}
            print("Swiping moves through Now Playing, Weather, Upcoming and Shelf")
            // The camera turns off when the notch closes.
            setPresentation(.pinned)
            m.mirrorOn = true
            setPresentation(.closed)
            guard !m.mirrorOn,CameraMirror.shared.status == .off else {print("Closing the notch left the camera on");exit(72)}
            print("Closing the notch turns the Mirror off")
            // Reopening: Now Playing, unless it was left on a Shelf that has files.
            func reopen(on page: NotchPage,files: Bool,expect: NotchPage,then next: @escaping () -> Void) {
                if files {shelf.add(names.map {folder.appendingPathComponent($0)})} else {shelf.clear()}
                self.setPresentation(.pinned)
                self.m.notchPage = page
                self.setPresentation(.closed)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
                    self.setPresentation(.pinned)
                    guard self.m.notchPage == expect else {
                        print("Reopened on \(self.m.notchPage) after leaving \(page) (shelf files: \(files)), expected \(expect)");exit(75)
                    }
                    next()
                }
            }
            reopen(on:.weather,files:true,expect:.player) {
                reopen(on:.shelf,files:false,expect:.player) {
                    reopen(on:.shelf,files:true,expect:.shelf) {
                        print("Reopening starts on Now Playing, or the Shelf when it was left there with files")
                        self.setPresentation(.closed)
                        shelf.clear()
                        try? FileManager.default.removeItem(at:folder)
                        NSApp.terminate(nil)
                    }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+1.0) {run(0)}
        return true
    }
    if let i = CommandLine.arguments.firstIndex(of:"--changelog-render"),CommandLine.arguments.indices.contains(i+1) {
        // Renders Settings → About's What's New box to a PNG, for a look at the layout.
        isRunningUITest = true
        let view = ChangelogView(showsAll:CommandLine.arguments.contains("--all"))
            .padding(19).frame(width:520,alignment:.leading)
            .background(Color(white:0.16),in:RoundedRectangle(cornerRadius:21))
            .environment(\.colorScheme,.dark).padding(20).background(Color(white:0.1))
        let png: Data? = MainActor.assumeIsolated {
            let renderer = ImageRenderer(content:view)
            renderer.scale = 2
            guard let tiff = renderer.nsImage?.tiffRepresentation else {return nil}
            return NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:])
        }
        guard let png else {exit(92)}
        do {try png.write(to:URL(fileURLWithPath:CommandLine.arguments[i+1]))} catch {exit(93)}
        let buttons = PlayerButtonsPreview(shortcut:.heart).padding(20).background(Color(white:0.3))
        let buttonsPNG: Data? = MainActor.assumeIsolated {
            let renderer = ImageRenderer(content:buttons)
            renderer.scale = 2
            guard let tiff = renderer.nsImage?.tiffRepresentation else {return nil}
            return NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:])
        }
        try? buttonsPNG?.write(to:URL(fileURLWithPath:CommandLine.arguments[i+1].replacingOccurrences(of:".png",with:"-buttons.png")))
        print("Changelog rendered: \(Changelog.entries.count) versions, latest \(Changelog.entries[0].version)")
        exit(0)
    }
    if let i = CommandLine.arguments.firstIndex(of:"--saver-render"),CommandLine.arguments.indices.contains(i+1) {
        // Renders the screen saver's three layouts at this Mac's screen size with a sample song,
        // a detailed sample cover and lyrics, to PNGs in the given folder.
        isRunningUITest = true
        let folder = URL(fileURLWithPath:CommandLine.arguments[i+1])
        let screen = NSScreen.screens.first?.frame.size ?? NSSize(width:1470,height:956)
        m.track = Track(title:"Evening Session",artist:"Sample artist",album:"Sample album",source:"Spotify",
                        position:41,duration:149,playing:true)
        m.lyrics = true
        m.sampleLyricsForUITest()
        m.artwork = NSImage(size:NSSize(width:600,height:600),flipped:false) { rect in
            NSGradient(colors:[NSColor(red:0.95,green:0.45,blue:0.25,alpha:1),NSColor(red:0.55,green:0.15,blue:0.55,alpha:1),
                               NSColor(red:0.10,green:0.20,blue:0.45,alpha:1)])?.draw(in:rect,angle:-60)
            NSColor(white:1,alpha:0.85).setFill()
            NSBezierPath(ovalIn:NSRect(x:330,y:330,width:170,height:170)).fill()
            NSColor(white:0,alpha:0.55).setFill()
            NSBezierPath(rect:NSRect(x:0,y:0,width:600,height:150)).fill()
            return true
        }
        guard let url = Bundle.main.url(forResource:"Overhead",withExtension:"saver"),
              let saver = OverheadCreateSaverPreview(url,NSRect(origin:.zero,size:screen)) else {exit(94)}
        let window = NSWindow(contentRect:NSRect(origin:.zero,size:screen),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = saver
        for layout in SaverLayout.allCases {
            OverheadUpdateSaverPreview(saver,m.saverSnapshot(includeMedia:true,layout:layout))
            guard let bitmap = OverheadSaverPreviewImage(saver) else {exit(95)}
            do {try bitmap.representation(using:.png,properties:[:])?.write(to:folder.appendingPathComponent("saver-\(layout.rawValue).png"))} catch {exit(96)}
        }
        // Artwork & Lyrics for a song without lyrics: the cover alone in the middle.
        m.lyrics = false
        OverheadUpdateSaverPreview(saver,m.saverSnapshot(includeMedia:true,layout:.artworkAndLyrics))
        if let bitmap = OverheadSaverPreviewImage(saver) {
            try? bitmap.representation(using:.png,properties:[:])?.write(to:folder.appendingPathComponent("saver-artworkOnly.png"))
        }
        print("Screen saver rendered at \(Int(screen.width))×\(Int(screen.height)) in \(SaverLayout.allCases.count) layouts")
        exit(0)
    }
    if CommandLine.arguments.contains("--uninstall-plan-test") {
        // Checks what Uninstall Overhead… would remove, without removing anything: the test app
        // last, nothing outside ~/Library and the app, shared files left to the installed app, and
        // settings, Keychain and permissions kept with "Keep my settings".
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library").standardizedFileURL.path + "/"
        let app = Bundle.main.bundleURL.standardizedFileURL
        let full = Uninstaller.plan(keepSettings:false), kept = Uninstaller.plan(keepSettings:true)
        func fail(_ text: String) -> Never {print(text);exit(51)}
        // What the installed app would do, worked out but never run here.
        let installed = Uninstaller.plan(keepSettings:false,id:"local.finch.desktop")
        guard installed.keychainServices == ["local.finch.spotify"],installed.defaultsDomains == ["local.finch.desktop"],
              installed.trash.allSatisfy({$0.standardizedFileURL == app || $0.standardizedFileURL.path.hasPrefix(library)}),
              !installed.trash.contains(where:{["Finch","Application Support","Preferences","Screen Savers"].contains($0.lastPathComponent)}) else {
            fail("The installed app's uninstall is wrong: \(installed)")
        }
        for plan in [full,kept] {
            guard plan.trash.last?.standardizedFileURL == app else {fail("The app isn't moved to the Trash last: \(plan.trash)")}
            for url in plan.trash.dropLast() where !url.standardizedFileURL.path.hasPrefix(library) {fail("Outside ~/Library: \(url.path)")}
            if plan.trash.contains(where:{$0.path.contains("Screen Savers") || $0.path.contains("Application Support")}) || !plan.keychainServices.isEmpty {
                fail("The test build would remove the installed app's files or Spotify sign-in")
            }
        }
        guard full.defaultsDomains == [Bundle.main.bundleIdentifier!],full.resetPermissions else {fail("Settings aren't removed: \(full)")}
        guard kept.defaultsDomains.isEmpty,!kept.resetPermissions,kept.trash == [Bundle.main.bundleURL] else {
            fail("Keep my settings still removes data: \(kept)")
        }
        print("Uninstall would remove only Overhead's own files, app last; Keep my settings moves only the app")
        exit(0)
    }
    if CommandLine.arguments.contains("--uninstall-run-test") {
        // Really uninstalls this copy of the test app and its settings. Run by hand on a throwaway
        // copy; not part of test.sh, since it leaves the copy in the Trash.
        UserDefaults.standard.set("here",forKey:"uninstallProbe")
        UserDefaults.standard.synchronize()
        DispatchQueue.main.asyncAfter(deadline:.now() + 1) {Uninstaller.run(Uninstaller.plan(keepSettings:false),desk:self.m)}
        return true
    }
    if let i = CommandLine.arguments.firstIndex(of:"--lyrics-coverage"),CommandLine.arguments.indices.contains(i+1) {
        // Looks up each song in a tab-separated file (title, artists, album, seconds) in every
        // lyrics source on its own and in the app's normal order, and prints which found lyrics.
        // A diagnostic for how often common songs go without lyrics; not part of test.sh (network).
        isRunningUITest = true
        guard let text = try? String(contentsOfFile:CommandLine.arguments[i+1],encoding:.utf8) else {exit(97)}
        let songs = text.split(separator:"\n").map {$0.split(separator:"\t",omittingEmptySubsequences:false).map(String.init)}
            .filter {$0.count >= 4}
        let sources: [LyricsSource] = LyricsSource.allSources
        Task { @MainActor in
            var found = 0,perSource = [LyricsSource:Int](),words = 0
            await withTaskGroup(of:(Int,String).self) { group in
                var next = 0
                func add() {
                    guard next < songs.count else {return}
                    let index = next, song = songs[index]
                    next += 1
                    group.addTask {
                        var marks: [String] = []
                        for source in sources {
                            let hit = await findTimedLyricsWithSource(title:song[0],artist:song[1],album:song[2],
                                                                      duration:Double(song[3]) ?? 0,sources:[source])
                            marks.append(hit == nil ? "  -  " : String(source.rawValue.prefix(5)))
                        }
                        let app = await findTimedLyricsRetrying(title:song[0],artist:song[1],album:song[2],
                                                                duration:Double(song[3]) ?? 0) {true}
                        let lines = app?.lines ?? []
                        let summary = (lines.isEmpty ? (app?.unreachable == true ? "UNREACHABLE" : "NONE")
                            : "found\(lines.contains{!$0.syllables.isEmpty} ? " (words)" : "")")
                            + ((app?.attempts ?? 1) > 1 ? " after \(app!.attempts) tries" : "")
                        return (index,"\(marks.joined(separator:" "))  →  \(summary)  \(song[0]) — \(song[1])")
                    }
                }
                for _ in 0..<4 {add()}
                var lines = [Int:String]()
                for await (index,line) in group {
                    lines[index] = line
                    add()
                }
                for index in lines.keys.sorted() {print(lines[index]!)}
            }
            for song in songs {
                if let hit = await LyricsTrace.$current.withValue(LyricsTrace(),operation:{
                    await findTimedLyricsWithSource(title:song[0],artist:song[1],album:song[2],duration:Double(song[3]) ?? 0)}) {
                    found += 1
                    perSource[hit.source,default:0] += 1
                    if hit.lines.contains(where:{!$0.syllables.isEmpty}) {words += 1}
                }
            }
            print("Found lyrics for \(found) of \(songs.count) songs (\(words) timed word by word): "
                  + perSource.map {"\($0.key.rawValue) \($0.value)"}.sorted().joined(separator:", "))
            exit(0)
        }
        return true
    }
    if CommandLine.arguments.contains("--saver-motion-test") {
        // The screen saver moves on its own: the color fields turn, the full-screen cover pans,
        // the lyrics glide to the next line, and it all stops with Animate Artwork off. Also
        // reports how much processor time it takes while running.
        isRunningUITest = true
        UserDefaults.standard.set(true,forKey:"saverArtworkMotion")
        m.track = Track(title:"Evening Session",artist:"Sample artist",album:"Sample album",source:"Spotify",
                        position:40.2,duration:149,playing:true)
        m.lyrics = true
        m.sampleLyricsForUITest()
        m.artwork = NSImage(size:NSSize(width:600,height:600),flipped:false) { rect in
            NSGradient(colors:[.orange,.purple,.blue])?.draw(in:rect,angle:-60)
            return true
        }
        let screen = NSRect(x:0,y:0,width:1470,height:956)
        guard let url = Bundle.main.url(forResource:"Overhead",withExtension:"saver"),
              let saver = OverheadCreateSaverPreview(url,screen),let root = saver.layer else {exit(94)}
        let window = NSWindow(contentRect:screen,styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = saver
        func snapshot(_ layout: SaverLayout,at position: Double) -> [String:Any] {
            var data = m.saverSnapshot(includeMedia:true,layout:layout)
            data["position"] = position
            data["lyricPosition"] = position
            return data
        }
        func layers(_ layer: CALayer) -> [CALayer] {[layer] + (layer.sublayers ?? []).flatMap(layers)}
        func angle(_ layer: CALayer) -> CGFloat {
            let t = (layer.presentation() ?? layer).transform
            return atan2(t.m12,t.m11)
        }
        func rows() -> [CATextLayer] {layers(root).compactMap {$0 as? CATextLayer}.filter {$0.isWrapped}}
        func activeLine() -> String? {
            (rows().first {$0.opacity == 1}?.string as? NSAttributedString)?.string
        }
        func cpuSeconds() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF,&usage)
            return Double(usage.ru_utime.tv_sec+usage.ru_stime.tv_sec)+Double(usage.ru_utime.tv_usec+usage.ru_stime.tv_usec)/1e6
        }
        OverheadUpdateSaverPreview(saver,snapshot(.artworkAndLyrics,at:40.2))
        let turning = layers(root).filter {$0.animation(forKey:"turn") != nil}
        guard turning.count == 2 else {print("Expected 2 turning color fields, found \(turning.count)");exit(1)}
        guard activeLine() == "The horizon fades behind us" else {print("Wrong first line: \(activeLine() ?? "none")");exit(2)}
        let start = turning.map(angle)
        let cpuStart = cpuSeconds(),clockStart = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.asyncAfter(deadline:.now()+1.2) {
            guard zip(turning.map(angle),start).allSatisfy({abs($0-$1) > 0.005}) else {
                print("The color fields didn't turn");exit(3)
            }
            let cpu = (cpuSeconds()-cpuStart)/(ProcessInfo.processInfo.systemUptime-clockStart)*100
            // The next line starts at 0:42.
            OverheadUpdateSaverPreview(saver,snapshot(.artworkAndLyrics,at:42.3))
            let gliding = rows().filter {$0.animation(forKey:"position") != nil || $0.animation(forKey:"position.y") != nil}
            guard gliding.count >= 3 else {print("Lyrics didn't glide: \(gliding.count) moving");exit(4)}
            DispatchQueue.main.asyncAfter(deadline:.now()+1.0) {
                guard activeLine() == "In the quiet between the lights" else {
                    print("Wrong line after the change: \(activeLine() ?? "none")");exit(5)
                }
                OverheadUpdateSaverPreview(saver,snapshot(.fullArtwork,at:43))
                func panPath() -> String? {
                    layers(root).compactMap {($0.animation(forKey:"pan") as? CAPropertyAnimation)?.keyPath}.first
                }
                guard panPath() == "position.y" else {print("The full-screen cover doesn't pan up and down");exit(6)}
                // A cover wider than the screen pans from side to side.
                self.m.artwork = NSImage(size:NSSize(width:960,height:540),flipped:false) { rect in
                    NSGradient(colors:[.orange,.purple,.blue])?.draw(in:rect,angle:-60)
                    return true
                }
                OverheadUpdateSaverPreview(saver,snapshot(.fullArtwork,at:43.2))
                guard panPath() == "position.x" else {print("A wide full-screen cover doesn't pan sideways: \(panPath() ?? "still")");exit(9)}
                UserDefaults.standard.set(false,forKey:"saverArtworkMotion")
                OverheadUpdateSaverPreview(saver,snapshot(.fullArtwork,at:43.5))
                guard !layers(root).contains(where:{$0.animation(forKey:"pan") != nil || $0.animation(forKey:"turn") != nil}) else {
                    print("Still moving with Animate Artwork off");exit(7)
                }
                UserDefaults.standard.removeObject(forKey:"saverArtworkMotion")
                guard cpu < 30 else {print("Uses too much processor time: \(Int(cpu))%");exit(8)}
                _ = window
                print("Screen saver moves: color fields turn, the cover pans, lyrics glide to the next line, still with motion off; \(Int(cpu.rounded()))% CPU")
                exit(0)
            }
        }
        return true
    }
    if let i = CommandLine.arguments.firstIndex(of:"--settings-render"),CommandLine.arguments.indices.contains(i+1) {
        // Renders Settings pages offscreen (tall, so a page fits without scrolling) to PNGs.
        isRunningUITest = true
        let folder = CommandLine.arguments[i+1]
        let pages: [SettingsView.Page] = [.general,.about,.media,.weather,.lockScreen]
        func render(_ index: Int) {
            guard index < pages.count else {exit(0)}
            SettingsView.lastPage = pages[index]
            let host = NSHostingView(rootView:SettingsView(desk:m,updates:updates))
            host.frame = NSRect(x:0,y:0,width:640,height:3000)
            let window = NSWindow(contentRect:host.frame,styleMask:.borderless,backing:.buffered,defer:false)
            window.contentView = host
            DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds) {
                    host.cacheDisplay(in:host.bounds,to:rep)
                    try? rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:"\(folder)/settings-\(pages[index].rawValue).png"))
                }
                _ = window
                render(index + 1)
            }
        }
        render(0)
        return true
    }
    if let i = CommandLine.arguments.firstIndex(of:"--site-render"),CommandLine.arguments.indices.contains(i+2) {
        // Website screenshots: the screen saver, the lock screen and the notch (closed and open) with a given cover.
        isRunningUITest = true
        let folder = URL(fileURLWithPath:CommandLine.arguments[i+1])
        guard let cover = NSImage(contentsOfFile:CommandLine.arguments[i+2]) else {exit(97)}
        UserDefaults.standard.set(false,forKey:"saverWidgets")
        m.track = Track(title:"Flower in a Hurricane",artist:"Justice, Tame Impala, SZA & King Gizzard & The Lizard Wizard",
                        album:"Flower in a Hurricane",source:"Spotify",position:47,duration:224,playing:true)
        m.lyrics = true
        m.lines = parseLyrics("[00:40]Like a flower in a hurricane")
        m.artwork = cover
        func png(_ view: NSView,_ name: String) {
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else {return}
            view.cacheDisplay(in:view.bounds,to:bitmap)
            try? bitmap.representation(using:.png,properties:[:])?.write(to:folder.appendingPathComponent(name))
        }
        let screen = NSSize(width:1470,height:956)
        guard let url = Bundle.main.url(forResource:"Overhead",withExtension:"saver"),
              let saver = OverheadCreateSaverPreview(url,NSRect(origin:.zero,size:screen)) else {exit(94)}
        let saverWindow = NSWindow(contentRect:NSRect(origin:.zero,size:screen),styleMask:[.borderless],backing:.buffered,defer:false)
        saverWindow.contentView = saver
        for layout in [SaverLayout.artworkAndLyrics,.fullArtwork] {
            OverheadUpdateSaverPreview(saver,m.saverSnapshot(includeMedia:true,layout:layout))
            try? OverheadSaverPreviewImage(saver)?.representation(using:.png,properties:[:])?
                .write(to:folder.appendingPathComponent("site-saver-\(layout.rawValue).png"))
        }
        // The expanded lock screen player with lyrics on, over the frosted cover, without the
        // widget row (it would show this Mac's own weather and battery).
        UserDefaults.standard.set(false,forKey:LockScreenPrefs.widgets)
        UserDefaults.standard.set("Wallpaper",forKey:LockScreenPrefs.backdrop)
        if let lock = LockScreenPlayer.preview(desk:m,layout:.lyrics,backdrop:false),
           let tiff = lock.tiffRepresentation,let rep = NSBitmapImageRep(data:tiff) {
            try? rep.representation(using:.png,properties:[:])?.write(to:folder.appendingPathComponent("site-lock.png"))
        }
        // The notch itself, as it is on screen: closed with the cover and waveform beside the
        // camera, then open on the player. (The camera isn't in the window; the notch is black there.)
        UserDefaults.standard.set("Dark",forKey:"theme")
        UserDefaults.standard.set(false,forKey:"notchArtworkBackground")
        m.notchPage = .player
        m.compactMediaVisible = true
        showingMedia = true
        draw()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
            if let view = self.panel.contentView {png(view,"site-notch-closed.png")}
            self.setPresentation(.pinned)
            self.draw()
            DispatchQueue.main.asyncAfter(deadline:.now()+0.9) {
                if let view = self.panel.contentView {png(view,"site-notch-open.png")}
                _ = saverWindow
                exit(0)
            }
        }
        return true
    }
    if let i = CommandLine.arguments.firstIndex(of:"--cover-shapes"),CommandLine.arguments.indices.contains(i+1) {
        // Draws the notch, the lock screen player and the screen saver with a square, a wide (16:9), a tall (2:3) and
        // a banner (3:1) cover, and measures each: the whole picture shows, at its own proportions.
        // The picture's opposite ends are magenta and cyan, so a cropped or stretched one is caught.
        isRunningUITest = true
        let folder = URL(fileURLWithPath:CommandLine.arguments[i+1])
        let shapes: [(name: String,size: NSSize)] = [("square",NSSize(width:600,height:600)),("wide",NSSize(width:960,height:540)),
                                                     ("tall",NSSize(width:480,height:720)),("banner",NSSize(width:1200,height:400))]
        func picture(_ size: NSSize) -> NSImage {
            NSImage(size:size,flipped:false) { rect in
                // The banner is see-through between its ends, like a title logo.
                if rect.width < rect.height * 2.5 {NSGradient(starting:.systemOrange,ending:.systemIndigo)?.draw(in:rect,angle:30)}
                let across = rect.width >= rect.height, band = max(rect.width,rect.height) * 0.16
                NSColor(srgbRed:1,green:0,blue:1,alpha:1).setFill()
                (across ? NSRect(x:0,y:0,width:band,height:rect.height) : NSRect(x:0,y:0,width:rect.width,height:band)).fill()
                NSColor(srgbRed:0,green:1,blue:1,alpha:1).setFill()
                (across ? NSRect(x:rect.width-band,y:0,width:band,height:rect.height) : NSRect(x:0,y:rect.height-band,width:rect.width,height:band)).fill()
                return true
            }
        }
        /// The proportions of the area between the two ends, or nil if either end is missing.
        func measure(_ image: CGImage) -> (ratio: Double,width: Int)? {
            let w = image.width,h = image.height
            var bytes = [UInt8](repeating:0,count:w*h*4)
            guard let context = CGContext(data:&bytes,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                          bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {return nil}
            context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
            var left = w,right = -1,top = h,bottom = -1,magenta = 0,cyan = 0
            for y in 0..<h { for x in 0..<w {
                let o = (y*w+x)*4, r = bytes[o],g = bytes[o+1],b = bytes[o+2]
                let isMagenta = r > 215 && g < 70 && b > 215, isCyan = r < 70 && g > 215 && b > 215
                guard isMagenta || isCyan else {continue}
                if isMagenta {magenta += 1} else {cyan += 1}
                left = min(left,x); right = max(right,x); top = min(top,y); bottom = max(bottom,y)
            } }
            guard magenta > 12,cyan > 12 else {return nil}
            return (Double(right-left+1)/Double(bottom-top+1),right-left+1)
        }
        var problems: [String] = []
        var squareAreas: [String:Double] = [:]
        // `slack` covers the rounded corners, which hide the ends' corners in the small views.
        func check(_ image: CGImage?,_ view: String,_ shape: (name: String,size: NSSize),slack: Double = 0.06) {
            guard let image else {problems.append("\(view)/\(shape.name) didn't draw");return}
            try? NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])?
                .write(to:folder.appendingPathComponent("cover-\(view)-\(shape.name).png"))
            let wanted = shape.size.width / shape.size.height
            guard let found = measure(image) else {problems.append("\(view)/\(shape.name) is cropped");return}
            print(String(format:"%@ %@: %.2f (picture %.2f), %d px wide",view,shape.name,found.ratio,wanted,found.width))
            if abs(found.ratio / wanted - 1) > slack {problems.append(String(format:"%@/%@ is %.2f, not %.2f",view,shape.name,found.ratio,wanted))}
            // As big to the eye as a square cover: never spilling out of its place, never tiny.
            let area = Double(found.width * found.width) / found.ratio
            if shape.name == "square" {squareAreas[view] = area}
            else if let square = squareAreas[view],!(0.4...1.2).contains(area / square) {
                problems.append(String(format:"%@/%@ covers %.2f of a square cover's area",view,shape.name,area / square))
            }
        }
        // The other checks share these settings, so they're put back at the end.
        let changed = [LockScreenPrefs.widgets,LockScreenPrefs.backdrop,"theme","notchArtworkBackground","lyrics"]
        let saved = changed.map {defaults.object(forKey:$0)}
        defaults.set(false,forKey:LockScreenPrefs.widgets)
        defaults.set("Dark",forKey:"theme")
        defaults.set(false,forKey:"notchArtworkBackground")
        m.track = Track(title:"The Great British Bake Off",artist:"Channel 4",album:"Series 12",source:"Spotify",position:47,duration:224,playing:false)
        m.lyrics = true
        m.sampleLyricsForUITest()
        m.notchPage = .player
        m.compactMediaVisible = true
        showingMedia = true
        func shot() -> CGImage? {
            guard let view = panel.contentView,let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else {return nil}
            view.cacheDisplay(in:view.bounds,to:bitmap)
            return bitmap.cgImage
        }
        func lock(_ layout: LockScreenPlayer.PreviewLayout) -> CGImage? {
            LockScreenPlayer.preview(desk:m,layout:layout,backdrop:false)?.cgImage(forProposedRect:nil,context:nil,hints:nil)
        }
        let screen = NSRect(x:0,y:0,width:1470,height:956)
        guard let saverURL = Bundle.main.url(forResource:"Overhead",withExtension:"saver"),
              let saver = OverheadCreateSaverPreview(saverURL,screen) else {exit(94)}
        let saverWindow = NSWindow(contentRect:screen,styleMask:[.borderless],backing:.buffered,defer:false)
        saverWindow.contentView = saver
        func saverShot(_ layout: SaverLayout,lyrics: Bool) -> CGImage? {
            var data = m.saverSnapshot(includeMedia:true,layout:layout)
            if !lyrics {data["lyricContext"] = nil}
            OverheadUpdateSaverPreview(saver,data)
            return OverheadSaverPreviewImage(saver)?.cgImage
        }
        let after = {(delay: Double,work: @escaping () -> Void) in DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)}
        func run(_ index: Int) {
            guard index < shapes.count else {
                for (key,value) in zip(changed,saved) {defaults.set(value,forKey:key)}
                guard problems.isEmpty else {print("Covers: " + problems.joined(separator:"; "));exit(52)}
                _ = saverWindow
                print("Square, wide, tall and banner covers show whole in the notch, on the lock screen and in the screen saver")
                exit(0)
            }
            let shape = shapes[index]
            m.artwork = picture(shape.size)
            defaults.set("Wallpaper",forKey:LockScreenPrefs.backdrop)
            check(lock(.card),"pill",shape,slack:0.12)
            check(lock(.album),"expanded",shape)
            check(lock(.lyrics),"lyrics",shape)
            // Album Cover fills the screen, except with a cover it would mostly crop away.
            defaults.set("Album Cover",forKey:LockScreenPrefs.backdrop)
            if shape.name == "tall" || shape.name == "banner" {check(lock(.album),"fullscreen",shape)}
            check(saverShot(.artworkAndLyrics,lyrics:true),"saver-lyrics",shape)
            check(saverShot(.artworkAndLyrics,lyrics:false),"saver-cover",shape)
            // Full-Screen Artwork follows the same rule as Album Cover. The wide one is only drawn.
            if shape.name == "tall" || shape.name == "banner" {check(saverShot(.fullArtwork,lyrics:true),"saver-full",shape)}
            else if let image = saverShot(.fullArtwork,lyrics:true) {
                try? NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])?
                    .write(to:folder.appendingPathComponent("cover-saver-full-\(shape.name).png"))
            }
            setPresentation(.closed)
            draw()
            after(1.0) {
                // A few points tall, so a pixel either way counts for more.
                check(shot(),"closed",shape,slack:0.2)
                self.setPresentation(.pinned)
                self.draw()
                after(0.9) {check(shot(),"open",shape,slack:0.16);run(index + 1)}
            }
        }
        run(0)
        return true
    }
    if CommandLine.arguments.contains("--settings-preview") {
        isRunningUITest = true
        status.isVisible = false
        showSettings()
        panel.orderOut(nil)
        return true
    }
    if let i = CommandLine.arguments.firstIndex(of:"--ui-test"),CommandLine.arguments.indices.contains(i+1) {
        isRunningUITest = true
        guard panel.sharingType == (defaults.bool(forKey:"hideFromCapture") ? .none : .readOnly) else {exit(25)}
        if CommandLine.arguments.contains("--sample-track") {
            m.track = Track(title:"Evening Session",artist:"Sample artist",album:"Sample album",source:"Spotify",
                            position:46,duration:149,playing:true)
            m.sampleLyricsForUITest()
        }
        setPresentation(.pinned)
        let geometry = display.map(NotchGeometry.init)
        guard let geometry, abs(panel.frame.maxY - geometry.top) < 1 else {exit(7)}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.5) {
            guard self.panel.isVisible,self.panel.frame.width >= 300,let v = self.panel.contentView,
                  let bitmap = v.bitmapImageRepForCachingDisplay(in:v.bounds) else {exit(2)}
            v.cacheDisplay(in:v.bounds,to:bitmap)
            do {try bitmap.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:CommandLine.arguments[i+1]))} catch {exit(3)}
            self.toggle()
            // Within a point: macOS 27 can report the notch on a half point; windows sit on whole points.
            let closed = geometry.frame(expanded:false,showingMedia:false)
            guard abs(self.panel.frame.minX-closed.minX) <= 1,abs(self.panel.frame.minY-closed.minY) <= 1,
                  abs(self.panel.frame.width-closed.width) <= 1,abs(self.panel.frame.height-closed.height) <= 1 else {print("Closed notch \(self.panel.frame), expected \(geometry.frame(expanded:false,showingMedia:false))");exit(4)}
            guard let trigger = self.activationRegion else {exit(17)}
            let approach = NSPoint(x:trigger.bounds.midX,y:trigger.bounds.midY)
            let belowZone = NSPoint(x:trigger.bounds.midX,y:trigger.bounds.minY - 1)
            let besideZone = NSPoint(x:trigger.bounds.maxX + 1,y:trigger.bounds.midY)
            self.updatePointer(at:belowZone,time:0,hoverEnabled:true)
            self.updatePointer(at:belowZone,time:0.08,hoverEnabled:true)
            self.updatePointer(at:besideZone,time:0.16,hoverEnabled:true)
            self.updatePointer(at:besideZone,time:0.24,hoverEnabled:true)
            guard self.presentation == .closed else {exit(17)}
            self.updatePointer(at:approach,time:0.3,hoverEnabled:true)
            self.updatePointer(at:approach,time:0.35,hoverEnabled:true)
            guard self.presentation == .hover, self.panel.frame.maxY == geometry.top else {exit(8)}
            self.activateNotch()
            let outside = NSPoint(x:geometry.screen.minX,y:geometry.screen.minY)
            self.updatePointer(at:outside,time:1,hoverEnabled:true)
            self.updatePointer(at:outside,time:2,hoverEnabled:true)
            guard self.presentation == .pinned else {exit(9)}
            self.setPresentation(.hover)
            self.updatePointer(at:outside,time:3,hoverEnabled:true)
            self.updatePointer(at:outside,time:3.16,hoverEnabled:true)
            guard self.presentation == .closed else {exit(10)}
            if geometry.hasCamera {
                let withinHousing = NSPoint(x:geometry.center,y:geometry.cameraFrame.midY)
                self.updatePointer(at:withinHousing,time:4,hoverEnabled:true)
                self.updatePointer(at:withinHousing,time:4.05,hoverEnabled:true)
                guard self.presentation == .hover else {exit(18)}
                self.setPresentation(.closed)
                let screenEdge = NSPoint(x:geometry.center,y:geometry.cameraFrame.maxY)
                self.updatePointer(at:screenEdge,time:5,hoverEnabled:true)
                self.updatePointer(at:screenEdge,time:5.05,hoverEnabled:true)
                guard self.presentation == .hover else {exit(19)}
                self.setPresentation(.closed)
            }
            self.showingMedia = self.m.compactMediaVisible
            self.draw()
            let closedPlayer = geometry.frame(expanded:false,showingMedia:self.showingMedia)
            guard self.panel.frame.isNear(closedPlayer) else {exit(20)}
            if CommandLine.arguments.contains("--side-volume-test") {
                self.m.showIndicator(NotchIndicator(label:"Volume",icon:"speaker.wave.2.fill",level:45,
                                                    kind:.volume,previousLevel:26))
                guard let volume = NSApp.windows.first(where:{$0.identifier == LevelHUDController.sideIdentifier}),
                      volume.isVisible,!volume.ignoresMouseEvents,!volume.canBecomeKey,!volume.canBecomeMain,
                      volume.sharingType == self.panel.sharingType,
                      NotchHUDAnchor(notch:closedPlayer,geometry:geometry).volumeFrame.map(volume.frame.isNear) == true,
                      self.panel.frame.isNear(closedPlayer),self.m.hud == nil
                else {exit(26)}
                if CommandLine.arguments.contains("--level-drag-test") {
                    self.runLevelDragTest(wing:volume)
                    return
                }
                // Opening the notch folds the wing away; levels then show inside the open notch.
                self.setPresentation(.pinned,animated:false)
                guard NotchHUDAnchor(notch:self.panel.frame,geometry:geometry).volumeFrame == nil,!volume.isVisible else {exit(27)}
                self.setPresentation(.closed,animated:false)
                print("Verified the volume wing joins the closed notch, folds away when it opens, and takes the mouse but never focus")
            }
            if self.showingMedia,let bitmap = v.bitmapImageRepForCachingDisplay(in:v.bounds) {
                v.cacheDisplay(in:v.bounds,to:bitmap)
                let output = URL(fileURLWithPath:CommandLine.arguments[i+1]).deletingPathExtension()
                try? bitmap.representation(using:.png,properties:[:])?.write(to:output.appendingPathExtension("closed.png"))
            }
            self.showingMedia = true
            self.showingStatus = true
            self.m.showIndicator(NotchIndicator(label:"Volume",icon:"speaker.wave.2.fill",level:45))
            self.draw()
            guard self.panel.frame.isNear(geometry.frame(expanded:false,showingMedia:true,showingStatus:true,statusWing:self.statusWing)),
                  self.panel.frame.height == geometry.cameraHeight + 6 else {exit(11)}
            self.m.showIndicator(NotchIndicator(label:"Brightness",icon:"sun.max.fill",level:63,kind:.brightness))
            // Brightness goes to the screen-edge slider or the notch wing, depending on Brightness Style.
            guard NSApp.windows.contains(where: {
                ["overhead.brightnessHUD",LevelHUDController.sideIdentifier.rawValue].contains($0.identifier?.rawValue ?? "")
                    && $0.isVisible && !$0.ignoresMouseEvents && !$0.canBecomeKey
            }) else {exit(13)}
            if CommandLine.arguments.contains("--sample-track") {
                DispatchQueue.main.asyncAfter(deadline:.now()+0.18) {self.verifyNotchMotion(geometry:geometry)}
                return
            }
            self.finishUITest(geometry:geometry)
        }
        return true
    }
        return false
    }

    /// Runs the real app with the live track, then simulates a lock, a widget/backdrop round trip
    /// and an unlock, to catch crashes that only real songs trigger.
    /// Drags the volume wing's bar and the screen edge slider with synthesized mouse events, and
    /// checks each sets the level under the pointer and keeps its pop-up up while held. Levels go
    /// to a test hook, so the Mac's volume and brightness don't change.
    func runLevelDragTest(wing: NSWindow) {
        var dragged = [(NotchIndicator.Kind,Double)]()
        LevelHUDController.levelHookForTests = {dragged.append(($0,$1))}
        func bar(in view: NSView?) -> NSRect? {
            guard let view else {return nil}
            if view is MouseScrubArea.TrackingView {return view.convert(view.bounds,to:nil)}
            return view.subviews.lazy.compactMap {bar(in:$0)}.first
        }
        func drag(_ window: NSWindow,from: NSPoint,to: NSPoint) {
            func event(_ type: NSEvent.EventType,_ point: NSPoint) -> NSEvent {
                NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                                   windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
            }
            // The slider follows the drag with AppKit's event loop, which reads these.
            NSApp.postEvent(event(.leftMouseDragged,NSPoint(x:(from.x+to.x)/2,y:(from.y+to.y)/2)),atStart:false)
            NSApp.postEvent(event(.leftMouseDragged,to),atStart:false)
            NSApp.postEvent(event(.leftMouseUp,to),atStart:false)
            window.sendEvent(event(.leftMouseDown,from))
        }
        func near(_ a: Double,_ b: Double) -> Bool {abs(a - b) < 0.03}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.6) {
            guard let track = bar(in:wing.contentView) else {print("No drag area in the wing");exit(60)}
            drag(wing,from:NSPoint(x:track.minX + track.width*0.3,y:track.midY),to:NSPoint(x:track.minX + track.width*0.8,y:track.midY))
            guard let first = dragged.first,let last = dragged.last,first.0 == .volume,near(first.1,0.3),near(last.1,0.8) else {
                print("Wing drag gave \(dragged)");exit(61)
            }
            print("Wing drag: \(dragged.map {Int(($0.1*100).rounded())})%")
            dragged.removeAll()
            self.m.brightnessHUD.show(NotchIndicator(label:"Brightness",icon:"sun.max.fill",level:20,kind:.brightness),duration:1,accent:nil)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.6) {
                guard let edge = NSApp.windows.first(where:{$0.identifier?.rawValue == "overhead.brightnessHUD"}),edge.isVisible,
                      !edge.ignoresMouseEvents,!edge.canBecomeKey,let slider = bar(in:edge.contentView) else {exit(62)}
                drag(edge,from:NSPoint(x:slider.midX,y:slider.minY + slider.height*0.25),
                     to:NSPoint(x:slider.midX,y:slider.minY + slider.height*0.75))
                guard let first = dragged.first,let last = dragged.last,first.0 == .brightness,near(first.1,0.25),near(last.1,0.75) else {
                    print("Edge drag gave \(dragged)");exit(63)
                }
                print("Edge drag: \(dragged.map {Int(($0.1*100).rounded())})%")
                // Scrolling up on it raises the level from where it is.
                dragged.removeAll()
                let screenPoint = edge.convertPoint(toScreen:NSPoint(x:slider.midX,y:slider.midY))
                let primaryHeight = NSScreen.screens[0].frame.height
                guard let cg = CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:30,wheel2:0,wheel3:0) else {exit(65)}
                cg.setIntegerValueField(.scrollWheelEventIsContinuous,value:1)
                cg.location = CGPoint(x:screenPoint.x,y:primaryHeight - screenPoint.y)
                func trackingView(in view: NSView?) -> NSView? {
                    guard let view else {return nil}
                    if view is MouseScrubArea.TrackingView {return view}
                    return view.subviews.lazy.compactMap {trackingView(in:$0)}.first
                }
                guard let scrollEvent = NSEvent(cgEvent:cg),let target = trackingView(in:edge.contentView) else {exit(65)}
                target.scrollWheel(with:scrollEvent)
                let expected = 0.75 + (scrollEvent.isDirectionInvertedFromDevice ? -0.1 : 0.1)
                guard let scrolled = dragged.last,scrolled.0 == .brightness,near(scrolled.1,expected) else {
                    print("Edge scroll gave \(dragged), expected \(expected)");exit(66)
                }
                print("Edge scroll: 75% → \(Int((scrolled.1*100).rounded()))%")
                // After letting go it hides on its own (the pointer isn't on it here).
                DispatchQueue.main.asyncAfter(deadline:.now()+2.2) {
                    guard !edge.isVisible else {print("Edge slider didn't hide after the drag");exit(64)}
                    // The level inside the closed notch (Volume Style: Notch).
                    UserDefaults.standard.set("Notch",forKey:"volumeStyle")
                    dragged.removeAll()
                    self.m.showIndicator(NotchIndicator(label:"Volume",icon:"speaker.wave.2.fill",level:40,kind:.volume,previousLevel:30))
                    self.showingStatus = true
                    self.draw()
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.6) {
                        guard self.m.hud?.kind == .volume,let notchBar = bar(in:self.panel.contentView) else {
                            print("No drag area in the notch level (hud: \(String(describing:self.m.hud)))");exit(67)
                        }
                        drag(self.panel,from:NSPoint(x:notchBar.minX + notchBar.width*0.2,y:notchBar.midY),
                             to:NSPoint(x:notchBar.minX + notchBar.width*0.9,y:notchBar.midY))
                        guard let first = dragged.first,let last = dragged.last,first.0 == .volume,near(first.1,0.2),near(last.1,0.9),
                              self.m.hud?.level == 90,self.presentation == .closed else {
                            print("Notch drag gave \(dragged), hud \(String(describing:self.m.hud?.level)), \(self.presentation)");exit(68)
                        }
                        print("Notch drag: \(dragged.map {Int(($0.1*100).rounded())})%, notch stayed closed")
                        // Hovering the notch while the level shows leaves it closed.
                        let notch = self.panel.frame
                        let inside = NSPoint(x:notch.midX,y:notch.maxY - 2)
                        self.updatePointer(at:inside,time:100,hoverEnabled:true)
                        self.updatePointer(at:inside,time:100.2,hoverEnabled:true)
                        guard self.presentation == .closed else {print("Hover opened the notch over the level");exit(69)}
                        LevelHUDController.levelHookForTests = nil
                        print("Verified dragging the notch wing, the in-notch level and the screen edge slider, and scrolling the edge slider")
                        exit(0)
                    }
                }
            }
        }
    }

    func startLiveLockTest(_ player: LockScreenPlayer) {
        DispatchQueue.main.asyncAfter(deadline:.now()+5) {
            FileHandle.standardError.write("Locking with: \(self.m.track.title) — \(self.m.track.artist)\n".data(using:.utf8)!)
            for row in self.m.lyricColumn(at:self.m.lyricPosition) {
                FileHandle.standardError.write("  [\(row.offset)] \(row.words.debugDescription) \(row.words.unicodeScalars.filter{!$0.isASCII}.map{String(format:"U+%04X",$0.value)})\n".data(using:.utf8)!)
            }
            player.simulate(locked:true)
            DispatchQueue.main.asyncAfter(deadline:.now()+15) {
                FileHandle.standardError.write("Showing player: \(player.isShowing), widgets: \(player.widgetsShowing)\n".data(using:.utf8)!)
                player.simulate(locked:false)
                player.simulate(locked:true)
                DispatchQueue.main.asyncAfter(deadline:.now()+2) {
                    player.simulate(locked:false)
                    FileHandle.standardError.write("Live lock test survived\n".data(using:.utf8)!)
                    exit(player.isShowing ? 1 : 0)
                }
            }
        }
    }
}
#endif

extension NSRect {
    /// Within a point on every edge: macOS 27 can report the notch on a half point, and windows sit on whole points.
    func isNear(_ other: NSRect) -> Bool {
        abs(minX-other.minX) <= 1 && abs(minY-other.minY) <= 1 && abs(maxX-other.maxX) <= 1 && abs(maxY-other.maxY) <= 1
    }
}
