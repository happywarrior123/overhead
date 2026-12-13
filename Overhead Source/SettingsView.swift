import AppKit
import UniformTypeIdentifiers
import SwiftUI
import Intents
import ServiceManagement

struct SettingsView: View {
    @ObservedObject var desk: Desk
    let updates: OverheadUpdates
    /// Reopening Settings returns to the page it was on (the window is rebuilt each time).
    static var lastPage: Page = .general
    @State private var selection: Page = SettingsView.lastPage
    @State private var search = ""
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var confirmReset = false
    @AppStorage("edgeBrightnessHUD") private var edgeBrightnessHUD = true
    @AppStorage("brightnessStyle") private var brightnessStyle = ""
    @AppStorage("volumeStyle") private var volumeStyle = "Beside Notch"
    @AppStorage("chargerStyle") private var chargerStyle = "Detailed"
    @AppStorage("lockSound") private var lockSound = false
    @AppStorage("extraLyricsSources") private var extraLyricsSources = true
    @AppStorage("edgeGlass") private var edgeGlass = 0.7
    @AppStorage("weatherLocationMode") private var weatherLocationMode = "Automatic"
    @AppStorage("notchHalo") private var notchHalo = true
    @AppStorage("notchArtworkBackground") private var notchArtworkBackground = false
    @AppStorage("unlockSound") private var unlockSound = false
    @AppStorage("lockSoundVolume") private var lockSoundVolume = 0.6
    @AppStorage("hoverNotch") private var hoverNotch = true
    @AppStorage("theme") private var theme = "Dark"
    @AppStorage("leftPlayerButton") private var shortcut = PlayerShortcut.shuffle
    @AppStorage("syllableTiming") private var syllableTiming = true
    @AppStorage("saverWidgets") private var saverWidgets = true
    @AppStorage("saverLayout") private var saverLayout = SaverLayout.artworkAndLyrics
    @AppStorage("saverArtworkMotion") private var saverArtworkMotion = true
    @AppStorage("glassTint") private var glassTint = 0.37
    @AppStorage("overlayDuration") private var overlayDuration = 2.0
    @AppStorage("brightnessOverlay") private var brightnessOverlay = true
    @AppStorage("volumeOverlay") private var volumeOverlay = true
    @AppStorage("chargerOverlay") private var chargerOverlay = true
    @AppStorage("outputOverlay") private var outputOverlay = true
    @AppStorage("accessoryOverlay") private var accessoryOverlay = true
    @AppStorage("listeningModeOverlay") private var listeningModeOverlay = true
    @AppStorage("accessoryOverlayDuration") private var accessoryOverlayDuration = 2.0
    @AppStorage("deviceGlyph") private var deviceGlyph = true
    @AppStorage("spatialAccessoryGlyph") private var spatialAccessoryGlyph = false
    @AppStorage("focusOverlay") private var focusOverlay = false
    @AppStorage("focusAllowSensory") private var focusAllowSensory = true
    @AppStorage("focusAllowBattery") private var focusAllowBattery = true
    @AppStorage("focusAllowAccessories") private var focusAllowAccessories = true
    @AppStorage("focusWidget") private var focusWidget = true
    @AppStorage("notchWeather") private var notchWeather = true
    @AppStorage("overlayLabel") private var overlayLabel = "Automatic"
    @AppStorage("brightnessPercent") private var brightnessPercent = true
    @AppStorage("volumePercent") private var volumePercent = true
    @AppStorage("replaceSystemHUD") private var replaceSystemHUD = true
    @AppStorage("chargerOverlayDuration") private var chargerOverlayDuration = 2.0
    @AppStorage("stageGlassCard") private var stageGlassCard = true
    @AppStorage("stageGlassStyle") private var stageGlassStyle = "Frosted"
    @AppStorage("stageWidgets") private var stageWidgets = true
    @AppStorage("heartSongColor") private var heartSongColor = false
    @AppStorage("explicitTrackTag") private var explicitTrackTag = true
    @AppStorage("explicitSongColor") private var explicitSongColor = false
    @AppStorage("animatedArtwork") private var animatedArtwork = true
    @AppStorage("sensorySongColor") private var sensorySongColor = false
    @AppStorage("stageCardPosition") private var stageCardPosition = 0.0
    @AppStorage("stageDepth") private var stageDepth = false
    @AppStorage(LockScreenPlayer.preferenceKey) private var lockScreenPlayer = true
    @AppStorage(LockScreenPrefs.widgets) private var lockScreenWidgets = true
    @AppStorage(LockScreenPrefs.layout) private var lockScreenLayout = "Card"
    @AppStorage(LockScreenPrefs.backdrop) private var lockScreenBackdrop = "Wallpaper"
    @AppStorage(LockScreenPrefs.frost) private var lockScreenFrost = LockScreenPrefs.defaultFrost
    @AppStorage(LockScreenPrefs.widgetsOffset) private var lockScreenWidgetsOffset = 0.0
    @AppStorage(LockScreenPrefs.liveCovers) private var lockScreenLiveCovers = true
    @AppStorage(LockScreenPrefs.clockStyle) private var lockScreenClockStyle = LockScreenClockStyle.system.rawValue
    @AppStorage("weatherDetailed") private var weatherDetailed = true
    @AppStorage("weatherUnit") private var weatherUnit = "Automatic"
    @AppStorage("notchShelf") private var notchShelf = true
    @AppStorage("shelfOpensOnDrag") private var shelfOpensOnDrag = true
    @ObservedObject private var shelf = NotchShelf.shared
    @ObservedObject private var upcoming = UpcomingEvents.shared
    @AppStorage("notchMirror") private var notchMirror = true
    @AppStorage("mirrorCenterStage") private var mirrorCenterStage = true
    @AppStorage("defaultPlayer") private var defaultPlayer = "Other"
    @AppStorage("notchCalendar") private var notchCalendar = true
    @AppStorage("calendarDays") private var calendarDays = 3
    @AppStorage("hideSystemNowPlaying") private var hideSystemNowPlaying = true
    @AppStorage("backgroundBlur") private var backgroundBlur = true
    @AppStorage("accessoryStyle") private var accessoryStyle = "Detailed"

    /// Apps for the Audio Source picker: the ones playing, plus the saved choice if it isn't.
    private var eqSourceBundles: [String] {
        var bundles = desk.eqSources.keys.sorted {desk.eqSources[$0]! < desk.eqSources[$1]!}
        let choice = desk.eqSourceChoice
        if choice != EQSource.automatic,choice != EQSource.local,!bundles.contains(choice) {bundles.append(choice)}
        return bundles
    }

    enum Page: String, CaseIterable, Identifiable {
        case general = "General", media = "Media", lockScreen = "Lock Screen"
        case sensory = "Sensory", battery = "Battery", focus = "Focus", weather = "Weather", calendar = "Calendar", shelf = "Shelf"
        case accessories = "Accessories", about = "About"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .general: "gearshape"
            case .media: "play.fill"
            case .sensory: "speaker.wave.2.fill"
            case .battery: "bolt.fill"
            case .focus: "moon.fill"
            case .weather: "cloud.fill"
            case .calendar: "calendar"
            case .shelf: "tray.fill"
            case .lockScreen: "lock.fill"
            case .accessories: "airpods"
            case .about: "info.circle"
            }
        }
        var sectionTitle: String? {
            switch self {
            case .media: "Music"
            case .sensory: "Notch"
            default: nil
            }
        }
    }

    var body: some View {
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:10) {
                HStack(spacing:6) {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search",text:$search).textFieldStyle(.plain)
                        .onSubmit {
                            if let match = Page.allCases.first(where:matchesSearch) { selection = match }
                        }
                }
                .padding(.horizontal,11).frame(height:30)
                .background(Color.primary.opacity(0.09),in:Capsule())
                ScrollView {
                    VStack(alignment:.leading,spacing:6) {
                        ForEach(Page.allCases.filter(matchesSearch)) { page in
                            if let title = page.sectionTitle, search.isEmpty {
                                Text(title).font(.system(size:11,weight:.semibold))
                                    .foregroundStyle(.tertiary).padding(.top,14).padding(.leading,10)
                            }
                            sidebarRow(page)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }.padding(16).padding(.top,12).frame(width:178)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:13) {
                    Label(selection.rawValue,systemImage:selection.icon)
                        .font(.system(size:22,weight:.bold)).padding(.bottom,13)
                        .onChange(of:selection) {SettingsView.lastPage = selection}
                    content
                    if !desk.message.isEmpty {
                        group {
                            Text(desk.message).font(.caption)
                            Button("Dismiss"){desk.message = ""}
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                    .padding(20).padding(.top,10)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
        .frame(minWidth:570,minHeight:570)
        .toggleStyle(.switch)
        .tint(.blue)
        .background((theme == "Light" ? Color(white:0.93) : Color(white:0.35)).opacity(0.91))
        .background(.regularMaterial)
        .preferredColorScheme(theme == "Light" ? .light : .dark)
        .alert("Reset Overhead settings?",isPresented:$confirmReset) {
            Button("Cancel",role:.cancel) {}
            Button("Reset Settings",role:.destructive) {desk.resetSettings();updates.clear()}
        } message: {
            Text("This restores the default preferences and turns off Silence Mode. Your files, EQ presets, and Launch at Login choice are kept.")
        }
    }

    private func matchesSearch(_ page: Page) -> Bool {
        let keywords: String
        switch page {
        case .general: keywords = "Mirror Camera Center Stage Head Tracking Live Activity Now Playing Menu Bar Notch Size Lyrics in Notch Blur Around Open Notch Artwork Background Compatibility Accessibility Now Playing Reset Settings Hide from Screen Capture Live Waveform Lock Sound Unlock Sound"
        case .sensory: keywords = "Silence Mode Volume Brightness Audio"
        case .lockScreen: keywords = "Lock Screen Player Frost Blur Frosted Widgets Battery Headphones Weather Background Artwork Lyrics Clock Style Serif Glass Live Album Covers Lock Sound Unlock Sound Keep Awake Screen Saver"
        case .battery: keywords = "Charging Power"
        case .weather: keywords = "Location Forecast Detailed View Temperature Celsius Fahrenheit Hourly Week"
        case .shelf: keywords = "Files Drop Drag AirDrop Tray"
        case .calendar: keywords = "Events Upcoming Google iCloud Meetings Join Internet Accounts"
        case .accessories: keywords = "AirPods Bluetooth"
        case .media: keywords = "Default Player Spotify Apple Music Other Source Automatic Browser Equalizer"
        case .about: keywords = "Version Updates GitHub Website Changelog What's New"
        default: keywords = ""
        }
        return search.isEmpty || (page.rawValue+" "+keywords).localizedCaseInsensitiveContains(search)
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment:.leading,spacing:12,content:content)
            .frame(maxWidth:.infinity,alignment:.leading).padding(19)
            .background(Color.primary.opacity(0.065),in:RoundedRectangle(cornerRadius:21))
            .overlay(RoundedRectangle(cornerRadius:21).strokeBorder(.primary.opacity(0.10),lineWidth:0.5))
    }

    private func sidebarRow(_ page: Page) -> some View {
        let selected = selection == page
        return Button {selection = page} label: {
            HStack(spacing:8) {
                Image(systemName:page.icon).font(.system(size:14,weight:.medium))
                    .frame(width:30,height:30)
                    .background(Color.primary.opacity(0.12),in:RoundedRectangle(cornerRadius:9))
                    .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(.primary.opacity(0.13)))
                Text(page.rawValue).font(.system(size:14,weight:.semibold))
                Spacer(minLength:0)
            }
            .padding(6)
            .background(selected ? Color.primary.opacity(0.14) : Color.clear,in:RoundedRectangle(cornerRadius:14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var spotifyAccount: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Not needed: the heart already works through the Spotify app. Connecting a Spotify developer app lets Overhead like songs without bringing Spotify forward when its window is hidden.")
                .font(.caption).foregroundStyle(.secondary)
            SpotifyLibraryPreferences(spotify:desk.spotify)
        }
    }

    private var aboutLinks: some View {
        HStack(spacing:16) {
            Link("Website",destination:OverheadReleases.website)
            Link("GitHub",destination:OverheadReleases.page)
        }.font(.callout)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size:11,weight:.semibold)).foregroundStyle(.secondary)
            .padding(.leading,19).padding(.top,8)
    }

    private func settingToggle(_ label: String,isOn: Binding<Bool>) -> some View {
        Toggle(isOn:isOn) {
            Text(label).fontWeight(.semibold).frame(maxWidth:.infinity,alignment:.leading)
        }
    }

    private var loginBinding: Binding<Bool> {
        Binding(get:{ loginStatus == .enabled || loginStatus == .requiresApproval },set:{ enabled in
            do {
                if enabled {try SMAppService.mainApp.register()}
                else {try SMAppService.mainApp.unregister()}
            } catch {desk.message = error.localizedDescription}
            loginStatus = SMAppService.mainApp.status
        })
    }

    @ViewBuilder private var content: some View {
        switch selection {
        case .general:
            VStack(spacing:8) {
                Image(systemName:"person.crop.circle.fill").font(.system(size:67,weight:.light))
                    .foregroundStyle(.secondary)
                Text(NSFullUserName()).font(.system(size:19,weight:.bold))
            }.frame(maxWidth:.infinity).padding(.vertical,17)
            group {
                settingToggle("Launch at Login",isOn:loginBinding)
                if loginStatus == .requiresApproval {
                    Button("Open Login Items"){SMAppService.openSystemSettingsLoginItems()}
                }
            }.onAppear {loginStatus = SMAppService.mainApp.status}
            heading("Display")
            group {
                HStack {
                    Label("Display",systemImage:"display").fontWeight(.semibold)
                    Spacer()
                    Picker("Display",selection:$desk.notchDisplay) {
                        Text("Automatic").tag(0)
                        Text("All Displays").tag(-1)
                        ForEach(NSScreen.screens,id:\.overheadDisplayID) { screen in
                            Text(screen.localizedName).tag(screen.overheadDisplayID)
                        }
                        if desk.notchDisplay > 0 && !NSScreen.screens.contains(where:{$0.overheadDisplayID == desk.notchDisplay}) {
                            Text("Disconnected display").tag(desk.notchDisplay)
                        }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            heading("Notch Extras")
            group {
                settingToggle("Mirror Button",isOn:$notchMirror)
                settingToggle("Center Stage in the Mirror",isOn:$mirrorCenterStage)
                    .onChange(of:mirrorCenterStage) {CameraMirror.applyCenterStage()}
                Text("Mirror: a button right of the camera in the open notch shows a small live view of yourself. The camera turns off when you press it again or the notch closes; nothing is recorded.")
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
                settingToggle("Hide the Menu Bar’s Now Playing Activity",isOn:$hideSystemNowPlaying)
                    .onChange(of:hideSystemNowPlaying) {SystemNowPlayingActivity.apply()}
                Text("While Overhead is open, turns off System Settings → Menu Bar → Live Activities → Now Playing, since the notch already shows it. Your own setting comes back when Overhead quits.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            heading("Visibility")
            group {
                settingToggle("Hide in Fullscreen",isOn:$desk.hideInFullscreen)
                Divider()
                settingToggle("Hide from Screen Capture",isOn:$desk.hideFromCapture)
                if desk.hideFromCapture {
                    Text("Hides overlays in capture tools that honor macOS window sharing settings.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                Slider(value:$desk.notchScale,in:0.85...1.3,step:0.05) {
                    Text("Notch Size")
                } minimumValueLabel: {
                    Image(systemName:"rectangle.compress.vertical").font(.caption)
                } maximumValueLabel: {
                    Image(systemName:"rectangle.expand.vertical").font(.caption)
                }
                Text("How big the open notch is: \(Int((desk.notchScale * 100).rounded()))%. Everything in it scales together.")
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
                settingToggle("Lyrics in Notch",isOn:$desk.notchLyrics)
                Text("Shows the current line under the controls when synchronized lyrics are on.")
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
                settingToggle("Blur Around Open Notch",isOn:$notchHalo)
                Divider()
                settingToggle("Artwork Background",isOn:$notchArtworkBackground)
                Text(theme == "Light" ? "Not available with the Light appearance." : "Fills the open notch with a blurred, darkened version of the album art.")
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
                settingToggle("Round Bottom Corners",isOn:$desk.rounded).onChange(of:desk.rounded) { _,value in
                    UserDefaults.standard.set(value,forKey:"rounded")
                    desk.corners.update(value)
                }
                Divider()
                settingToggle("Menu Bar Icon",isOn:$desk.menuBarIcon)
            }
            heading("Glass")
            group {
                Picker("Appearance",selection:$theme) {
                    ForEach(PlayerAppearance.allCases,id:\.rawValue) {Text($0.rawValue)}
                }
                if theme == "Liquid Glass" {
                    Slider(value:$glassTint,in:0...0.85) {
                        Text("Glass Tint")
                    }
                }
            }
            heading("Behavior")
            group {
                settingToggle("Haptic Touch",isOn:$desk.haptic).onChange(of:desk.haptic){ _,value in
                    UserDefaults.standard.set(value,forKey:"haptic")
                }
                Divider()
                settingToggle("Expand on Hover",isOn:$hoverNotch)
                Divider()
                settingToggle("Background Blur",isOn:$backgroundBlur)
                Divider()
                settingToggle("Live Waveform",isOn:Binding(get:{desk.waveformActive || desk.waveformStarting},
                                                           set:desk.setLiveWaveform))
                Text(desk.waveformStarting ? "Starting the waveform…" :
                        "Uses system audio to drive the notch meter when music is playing.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            heading("Sounds")
            sounds
            heading("Compatibility")
            group {CompatibilityList(desk:desk)}
            group {
                Button("Setup and permissions…"){desk.onSetup?()}
                Button("Copy diagnostics"){
                    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
                    let report = ["Overhead "+version,ProcessInfo.processInfo.operatingSystemVersionString,
                                  memoryStatus(),String(format:"CPU · %.1f%%",desk.cpuPercent),"EQ · "+desk.eqTarget,
                                  desk.power,"Source · "+desk.track.source,"Outputs · "+outputs().map(\.name).joined(separator:", ")] + CompatibilityCheck.current(desk).map {"\($0.id) · \($0.detail)"}
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(report.joined(separator:"\n"),forType:.string)
                    desk.message = "Diagnostics copied"
                }
                Button("Reset Settings…"){confirmReset = true}
                Button("Quit Overhead"){NSApp.terminate(nil)}
            }
        case .media:
            group { settingToggle("Media Player",isOn:$desk.mediaPlayer) }
            group {
                Text("Source").font(.headline)
                HStack(spacing:12) {
                    source("Automatic",icon:"rectangle.3.group",action:{desk.select("Automatic")})
                    source("Spotify",icon:"music.note",action:{desk.select("Spotify")})
                    source("Browser",icon:"globe",action:{desk.select("Browser")})
                    source("Local file",icon:"waveform",action:desk.openAudio)
                }
                Picker("Default Player",selection:$defaultPlayer) {
                    Text("Spotify").tag("Spotify")
                    Text("Apple Music").tag("Apple Music")
                    Text("Other").tag("Other")
                }
                .pickerStyle(.segmented)
                Text("With nothing playing, the play button starts this app. Other resumes whichever app played last.")
                    .font(.caption).foregroundStyle(.secondary)
                Text(SystemNowPlayingMonitor.isAvailable
                     ? "Automatic follows whatever is playing on your Mac: Apple Music, Spotify, SoundCloud or YouTube in a browser, Podcasts, and other apps. Shuffle, repeat and the heart work with Spotify and Apple Music."
                     : "Automatic follows active playback from Spotify or the browser bridge.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            group {
                HStack {
                    Text("Equalizer").font(.system(size:17,weight:.semibold))
                    Spacer()
                    Toggle("Equalizer",isOn:$desk.eqEnabled).labelsHidden().toggleStyle(.switch).controlSize(.large)
                }
                Divider().opacity(0.6)
                EqualizerWave(desk:desk).padding(.top,4)
                HStack {
                    Text("Audio Source").foregroundStyle(.secondary)
                    Spacer()
                    // A pop-up picker: on macOS 27 toggles inside a Menu never run their action.
                    Picker("Audio Source",selection:Binding(get:{desk.eqSourceChoice},set:{desk.chooseEQSource($0)})) {
                        Text(desk.eqSourceChoice == EQSource.automatic && desk.eqTarget != EQSource.local
                             ? "Automatic · \(desk.eqTarget)" : "Automatic").tag(EQSource.automatic)
                        Text("Local files").tag(EQSource.local)
                        ForEach(eqSourceBundles,id:\.self) { bundle in
                            Text(desk.eqSources[bundle] ?? EQSource.name(for:bundle)).tag(bundle)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button {desk.eqSources = EQSource.playingApps()} label: {Image(systemName:"arrow.clockwise")}
                        .help("Refresh playing apps")
                    Button("Reset"){desk.resetEQ()}
                }.disabled(!desk.eqEnabled)
                HStack {
                    Text("Preset").foregroundStyle(.secondary)
                    Spacer()
                    Picker("Preset",selection:Binding(get:{desk.currentEQPreset?.name ?? "Custom"},
                                                      set:{ name in EQPreset.all.first {$0.name == name}.map(desk.applyEQPreset) })) {
                        ForEach(EQPreset.all) {Text($0.name).tag($0.name)}
                        if desk.currentEQPreset == nil {Text("Custom").tag("Custom")}
                    }
                    .labelsHidden()
                    .fixedSize()
                }.disabled(!desk.eqEnabled)
            }.onAppear {desk.eqSources = EQSource.playingApps()}
            Text("Shape how your music sounds: tune the lows, mids, and presence for each app. Automatic follows whichever app is playing and keeps each app's curve. Presets start you off; moving a band makes it Custom."
                 + (desk.waveformActive ? "" : " Turn on Live Waveform in General for waves that follow the music."))
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth:.infinity)
            group {
                Picker("Left player button",selection:$shortcut) {
                    ForEach(PlayerShortcut.allCases.filter {$0 != .previous}) {item in
                        Label(item.rawValue,systemImage:item.icon).tag(item)
                    }
                }
                PlayerButtonsPreview(shortcut:shortcut)
                .accessibilityLabel("Player preview. Left button: "+shortcut.rawValue)
                if shortcut == .heart {
                    Text("Heart adds or removes the song in Spotify Liked Songs or Apple Music Favorites, through the apps themselves. No account to connect.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                settingToggle("Collapse on Pause",isOn:$desk.collapseOnPause)
                if desk.collapseOnPause {
                    Picker("Hide After",selection:$desk.pauseDelay) {
                        Text("Instant").tag(0)
                        Text("3 seconds").tag(3)
                        Text("10 seconds").tag(10)
                    }
                    Text("Hides the artwork and playback animation from the compact notch.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Synchronized lyrics",isOn:$desk.lyrics)
                if desk.lyrics {
                    Toggle("More lyrics sources",isOn:$extraLyricsSources)
                    Text(extraLyricsSources
                         ? "Overhead also asks NetEase Cloud Music for word-by-word timing, and NetEase and Kugou when LRCLIB has no timed lyrics, sending the title, artist and length."
                         : "Lyrics come from LRCLIB only.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Import timed lyrics…"){desk.importLyrics()}
                }
                Toggle("Repeat local file",isOn:Binding(get:{desk.repeatOne},set:{_ in desk.repeatFile()}))
            }
            heading("Appearance")
            group {
                settingToggle("Explicit Tag",isOn:$explicitTrackTag)
                if explicitTrackTag {settingToggle("Explicit Color Match",isOn:$explicitSongColor)}
                settingToggle("Animated Artwork",isOn:$animatedArtwork)
                settingToggle("Heart Match Song Color",isOn:$heartSongColor)
            }
            heading("Spotify Account (Optional)")
            group {spotifyAccount}
        case .sensory:
            group {
                settingToggle("Silence Mode",isOn:Binding(get:{desk.silenceEnabled},set:desk.setSilence))
                Text("Mutes system alerts and media. Turning it off restores the previous audio settings.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            group {
                settingToggle("Brightness",isOn:$brightnessOverlay)
                settingToggle("Volume",isOn:$volumeOverlay)
                if brightnessOverlay {
                    Picker("Brightness Style",selection:Binding(
                        get:{brightnessStyle.isEmpty ? (edgeBrightnessHUD ? "Screen Edge" : "Notch") : brightnessStyle},
                        set:{brightnessStyle = $0}
                    )) {
                        Text("Beside Notch").tag("Beside Notch")
                        levelStyles
                    }
                    settingToggle("Show Brightness Percentage",isOn:$brightnessPercent)
                }
                if volumeOverlay {
                    Picker("Volume Style",selection:$volumeStyle) {
                        Text("Beside Notch").tag("Beside Notch")
                        levelStyles
                    }
                    settingToggle("Show Volume Percentage",isOn:$volumePercent)
                }
                if brightnessOverlay || volumeOverlay {
                    Text("A percentage rolls to each new level, digit by digit. Off shows just the slider. Drag a slider with the mouse while it's on screen to change the level; it stays while the pointer is on it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                let brightnessOnEdge = brightnessOverlay && (brightnessStyle.isEmpty ? edgeBrightnessHUD : brightnessStyle == "Screen Edge")
                let volumeOnEdge = volumeOverlay && volumeStyle == "Screen Edge"
                if brightnessOnEdge || volumeOnEdge {
                    Slider(value:Binding(get:{edgeGlass},set:{edgeGlass = $0;desk.previewEdgeSlider(volume:volumeOnEdge)}),
                           in:0...1) {
                        Text("Liquid Glass")
                    } minimumValueLabel: {
                        Text("Frosted").font(.caption)
                    } maximumValueLabel: {
                        Text("Clear").font(.caption)
                    }
                    Text(LiquidGlass.isAvailable
                         ? "How much the screen edge slider is Liquid Glass: frosted and dark, or clear glass that shows what's behind it. \(Int((edgeGlass * 100).rounded()))%."
                         : "Liquid Glass needs macOS 26 or later; the slider stays frosted.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if brightnessOverlay || volumeOverlay {
                    settingToggle("Hide macOS Volume and Brightness Pop-ups",isOn:$replaceSystemHUD)
                    Text("Overhead handles the volume and brightness keys itself so only its overlay appears. Needs Accessibility access; takes effect after Overhead restarts if access was just granted.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                settingToggle("Match Song Color",isOn:$sensorySongColor)
                Picker("Label Style",selection:$overlayLabel) {
                    Text("Automatic").tag("Automatic")
                    Text("Icon").tag("Icon")
                    Text("Name").tag("Name")
                }
                Slider(value:$overlayDuration,in:1...6,step:0.5) {Text("Overlay Duration")}
                Text(overlayDuration.formatted()+" sec").font(.caption).foregroundStyle(.secondary)
                Menu("Audio output") {
                    ForEach(outputs()) { output in
                        Button(output.name) {
                            if !route(output.id) {desk.message = "Could not switch the audio output."}
                        }
                    }
                }
            }
        case .battery:
            group {
                Label(desk.power,systemImage:"battery.75percent")
                settingToggle("Charger Connect",isOn:$chargerOverlay)
                if chargerOverlay {
                    Picker("Charging Style",selection:$chargerStyle) {
                        Text("Detailed").tag("Detailed")
                        Text("Compact").tag("Compact")
                    }
                    Slider(value:$chargerOverlayDuration,in:1...8,step:0.5) {Text("Overlay Duration")}
                    Text(chargerOverlayDuration.formatted()+" sec").font(.caption).foregroundStyle(.secondary)
                }
            }
        case .focus:
            group {
                Label("Focus · "+desk.focus,systemImage:"moon")
                settingToggle("Focus Overlay",isOn:$focusOverlay)
                settingToggle("Focus Widget",isOn:$focusWidget)
                Button("Check Focus permission"){
                    INFocusStatusCenter.default.requestAuthorization { _ in DispatchQueue.main.async {desk.tick()} }
                }
            }
            heading("While Focus Is On")
            group {
                settingToggle("Show Battery Overlays",isOn:$focusAllowBattery)
                settingToggle("Show Accessory Overlays",isOn:$focusAllowAccessories)
                settingToggle("Show Volume and Brightness Overlays",isOn:$focusAllowSensory)
            }
        case .weather:
            group {
                if desk.forecast != nil {
                    NotchWeatherView(forecast:desk.forecast,status:desk.weather,openSettings:{})
                    Divider()
                }
                settingToggle("Weather in the Notch",isOn:$notchWeather)
                settingToggle("Hourly and Weekly Forecast",isOn:$weatherDetailed)
                Picker("Temperature",selection:$weatherUnit) {
                    Text("Automatic").tag("Automatic")
                    Text("°F").tag("Fahrenheit")
                    Text("°C").tag("Celsius")
                }
                .onChange(of:weatherUnit) {desk.updateWeather()}
            }
            heading("Location")
            group {
                Picker("Location",selection:Binding(get:{weatherLocationMode},set:{ mode in
                    if mode == "Automatic" {desk.requestWeatherLocation()} else {desk.fetchWeather()}
                    weatherLocationMode = mode
                })) {
                    Text("Automatic").tag("Automatic")
                    Text("City").tag("City")
                }
                .pickerStyle(.segmented)
                if weatherLocationMode == "Automatic" {
                    HStack {
                        Text(desk.locatingWeather ? "Finding your location…"
                             : desk.weatherLocationSource.isEmpty ? "Finds your location automatically." : desk.weatherLocationSource)
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if !desk.weatherLocation.authorized {
                            Button("Use Precise Location") {desk.usePreciseWeatherLocation()}
                                .disabled(desk.locatingWeather)
                        }
                        Button("Refresh Location") {desk.requestWeatherLocation()}
                            .disabled(desk.locatingWeather)
                    }
                    Text("Estimates your location from your internet connection (ipapi.co) without asking for any permission, and refreshes every 30 minutes so it follows you. Use Precise Location asks macOS for Location Services instead. If neither works, the city below is used. Open-Meteo receives coordinates rounded to about 1 km.")
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("Fallback city",text:$desk.city)
                        .onSubmit {UserDefaults.standard.set(desk.city.trimmingCharacters(in:.whitespacesAndNewlines),forKey:"city")}
                } else {
                    TextField("Weather city",text:$desk.city).onSubmit {desk.fetchWeather()}
                    Button("Use City"){desk.fetchWeather()}
                }
                if !desk.weather.isEmpty {Text(desk.weather+" · Open-Meteo").font(.caption)}
                if notchWeather {
                    Text("Swipe horizontally over the open notch to switch between music, weather, events and the shelf.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        case .calendar:
            group {
                settingToggle("Upcoming Events in the Notch",isOn:$notchCalendar)
                    .onChange(of:notchCalendar) {upcoming.refresh()}
                Picker("Show",selection:$calendarDays) {
                    Text("Today").tag(1)
                    Text("Next 3 Days").tag(3)
                    Text("Next Week").tag(7)
                }
                .onChange(of:calendarDays) {upcoming.refresh()}
                HStack {
                    Text(upcoming.access == .granted ? "Overhead can read your calendars." :
                         upcoming.access == .denied ? "Calendar access is off." : "Overhead needs access to your calendars.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if upcoming.access != .granted {
                        Button(upcoming.access == .denied ? "Open Privacy Settings…" : "Allow Calendar Access") {upcoming.requestAccess()}
                    }
                }
            }
            heading("Accounts")
            group {
                Text("Overhead shows the calendars in the Calendar app: iCloud, plus any Google, Exchange or other accounts added to your Mac. To connect Google Calendar, add your Google account in Internet Accounts and turn on Calendars.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Add Google Account…") {
                        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!)
                    }
                    Button("Open Calendar") {NSWorkspace.shared.open(URL(fileURLWithPath:"/System/Applications/Calendar.app"))}
                }
                if !upcoming.calendars.isEmpty {
                    Divider()
                    ForEach(Array(Dictionary(grouping:upcoming.calendars,by:\.account).keys.sorted()),id:\.self) { account in
                        Text(account).font(.system(size:11,weight:.semibold)).foregroundStyle(.secondary)
                        ForEach(upcoming.calendars.filter {$0.account == account}) { item in
                            Toggle(isOn:Binding(get:{!upcoming.hidden.contains(item.id)},set:{ on in
                                if on {upcoming.hidden.remove(item.id)} else {upcoming.hidden.insert(item.id)}
                            })) {
                                HStack(spacing:6) {
                                    Circle().fill(item.color).frame(width:8,height:8)
                                    Text(item.title)
                                }
                            }
                        }
                    }
                }
            }
        case .shelf:
            group {
                settingToggle("Shelf in the Notch",isOn:$notchShelf)
                settingToggle("Open the Shelf When Dragging Files to the Notch",isOn:$shelfOpensOnDrag)
                    .disabled(!notchShelf)
                Text("Drag files or folders onto the notch to keep them on the shelf, then drag them out again into any app or folder. Double-click to open; right-click for Show in Finder, Copy, AirDrop and Remove. The shelf only remembers where files are: nothing is copied, and a file moved or deleted elsewhere leaves the shelf.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text(shelf.items.isEmpty ? "The shelf is empty." : "\(shelf.items.count) \(shelf.items.count == 1 ? "item" : "items") on the shelf.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear Shelf") {shelf.clear()}.disabled(shelf.items.isEmpty)
                }
            }
        case .lockScreen:
            heading("Lock Screen Player")
            group {
                LockScreenSettingsPreview(desk:desk)
                settingToggle("Show Player on Lock Screen",isOn:$lockScreenPlayer)
                    .disabled(!LockScreenLayer.isAvailable)
                Picker("Player Size",selection:$lockScreenLayout) {
                    Text("Compact").tag("Card")
                    Text("Expanded").tag("Album")
                }
                .disabled(!lockScreenPlayer || !LockScreenLayer.isAvailable)
                Picker("Background",selection:$lockScreenBackdrop) {
                    Text("Wallpaper").tag("Wallpaper")
                    Text("Song Colors").tag("Artwork")
                    Text("Album Cover").tag("Album Cover")
                }
                .disabled(!lockScreenPlayer || !LockScreenLayer.isAvailable)
                if lockScreenBackdrop == "Album Cover" {
                    settingToggle("Live Album Covers",isOn:$lockScreenLiveCovers)
                        .disabled(!lockScreenPlayer || !LockScreenLayer.isAvailable)
                }
                Picker("Clock",selection:$lockScreenClockStyle) {
                    ForEach(LockScreenClockStyle.allCases) {Text($0.title).tag($0.rawValue)}
                }
                .disabled(!LockScreenLayer.isAvailable)
                if lockScreenClockStyle != LockScreenClockStyle.system.rawValue,!LockScreenWallpaper.canCoverClock {
                    Text("Your wallpaper moves, so the regular lock screen keeps the macOS clock; this style shows when the player is expanded.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Slider(value:$lockScreenFrost,in:0...1) {
                    Text("Artwork Background Blur")
                } minimumValueLabel: {
                    Image(systemName:"photo").accessibilityLabel("None")
                } maximumValueLabel: {
                    Image(systemName:"drop.fill").accessibilityLabel("Fully frosted")
                }
                .disabled(!lockScreenPlayer || !LockScreenLayer.isAvailable)
                .accessibilityValue("\(Int(lockScreenFrost * 100)) percent")
                settingToggle("Battery, Headphones and Weather",isOn:$lockScreenWidgets)
                    .disabled(!LockScreenLayer.isAvailable)
                Slider(value:$lockScreenWidgetsOffset,in:-80...80) {
                    Text("Widget Position")
                } minimumValueLabel: {
                    Image(systemName:"arrow.up").accessibilityLabel("Higher")
                } maximumValueLabel: {
                    Image(systemName:"arrow.down").accessibilityLabel("Lower")
                }
                .disabled(!lockScreenWidgets || !LockScreenLayer.isAvailable)
                Text(LockScreenLayer.isAvailable
                     ? "While your Mac is locked and something is playing, a slim player tinted with the song’s colors sits under the clock. Click it to expand: the artwork large with a small glass card of controls under it, over a blurred cover (the slider sets the blur). The lyrics button on the card shows synced lyrics beside the artwork; click the background to step back. Background → Album Cover fills the screen with the cover when expanded, and plays Apple Music’s animated cover when the album has one (looked up by artist and album, whichever app is playing) unless Live Album Covers is off. Clock picks the lock screen clock's look: macOS keeps the system clock, and any other style is drawn by Overhead in its place (with a still wallpaper; moving wallpapers keep the macOS clock until the player is expanded). Touch ID and typing your password still work. Anyone near your Mac can see the song and control playback. Widget Position moves the battery, headphones and weather row up or down."
                     : "This version of macOS doesn’t allow Overhead to draw on the lock screen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            heading("Sounds")
            sounds
            heading("Listening Display and Screen Saver")
            group {
                settingToggle("Glass Card",isOn:$stageGlassCard)
                if stageGlassCard {
                    Picker("Glass Style",selection:$stageGlassStyle) {
                        Text("Clear").tag("Clear")
                        Text("Frosted").tag("Frosted")
                    }.pickerStyle(.segmented)
                    Slider(value:$stageCardPosition,in:-60...60,step:3) {Text("Card Position")}
                        .help("Move the card lower or higher in the Listening Display and screen saver.")
                }
                settingToggle("Widgets",isOn:$stageWidgets)
                settingToggle("Depth Effect",isOn:$stageDepth)
                Button("Open Listening Display"){desk.onStage?()}
            }
            heading("Playback")
            group {
                settingToggle("macOS Media Controls for Local Files",isOn:$desk.systemPlayback)
                Text("Spotify uses its own macOS playback controls. Overhead publishes local-file controls through Now Playing.")
                    .font(.caption).foregroundStyle(.secondary)
                settingToggle("Keep display awake during playback",isOn:$desk.awake)
                if desk.awake {
                    Picker("Time Limit",selection:$desk.awakeLimit) {
                        Text("While Playing").tag(0)
                        ForEach([15,30,60],id:\.self) {Text("\($0) minutes").tag($0)}
                    }
                }
                Toggle("Syllable timing",isOn:$syllableTiming)
                Slider(value:$desk.lyricOffset,in:-2...2,step:0.05) {Text("Lyric Sync")}
                HStack {
                    Text("\(Int((desk.lyricOffset * 1000).rounded())) ms").monospacedDigit()
                    Spacer()
                    Button("Reset Sync"){desk.lyricOffset = 0}
                }.font(.caption)
            }
            heading("Screen Saver")
            group {
                settingToggle("Show Media in Screen Saver",isOn:$desk.saverSharing)
                Picker("Layout",selection:$saverLayout) {
                    ForEach(SaverLayout.allCases) {Text($0.title).tag($0)}
                }
                if saverLayout != .clock {settingToggle("Animate Artwork",isOn:$saverArtworkMotion)}
                if desk.saverSharing {settingToggle("Status Widgets",isOn:$saverWidgets)}
                HStack {
                    Button("Preview Screen Saver"){desk.onSaverPreview?(saverLayout)}
                    Button(ScreenSaverInstall.buttonTitle){
                        ScreenSaverInstall.installAndChoose()
                    }
                }
                Button("Open macOS Lock Screen Settings…"){
                    if let url = URL(string:"x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        case .accessories:
            group {
                settingToggle("Accessory Connect",isOn:$accessoryOverlay)
                settingToggle("Output Change",isOn:$outputOverlay)
                settingToggle("Listening Mode Overlay",isOn:$listeningModeOverlay)
                if listeningModeOverlay {
                    Text(desk.listeningMode.map { "Current mode  "+$0.rawValue } ??
                         "Mode alerts appear when the connected AirPods expose their listening mode to macOS audio apps.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                settingToggle("Device Glyph in Media Player",isOn:$deviceGlyph)
                if deviceGlyph {
                    settingToggle("3D AirPods Glyph",isOn:$spatialAccessoryGlyph)
                    if spatialAccessoryGlyph {
                        HStack(spacing:18) {
                            AccessoryGlyph(symbol:"airpods",spatial:true,size:27)
                            AccessoryGlyph(symbol:"airpods.pro",spatial:true,size:27)
                            AccessoryGlyph(symbol:"airpods.max",spatial:true,size:27)
                        }.accessibilityLabel("AirPods, AirPods Pro, and AirPods Max glyph previews")
                    }
                }
                if accessoryOverlay {
                    Picker("Accessory Style",selection:$accessoryStyle) {
                        Text("Detailed").tag("Detailed")
                        Text("Compact").tag("Compact")
                    }
                    Slider(value:$accessoryOverlayDuration,in:1...8,step:0.5) {Text("Connection Overlay Duration")}
                    Text(accessoryOverlayDuration.formatted()+" sec").font(.caption).foregroundStyle(.secondary)
                }
                if HeadphoneListeningMode.needsAsking {
                    Button("Show AirPods Listening Mode") {
                        UserDefaults.standard.set(true,forKey:HeadphoneListeningMode.askKey)
                        desk.checkAccessories()
                        desk.indicators.pollListeningMode()
                    }
                    Text("Shows noise cancellation, transparency and adaptive changes. macOS asks for Bluetooth access.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Refresh AirPods and Bluetooth"){desk.checkAccessories()}
                if !desk.accessories.isEmpty {Text(desk.accessories).font(.caption)}
            }.onAppear {desk.refreshAccessoryStatus()}
        case .about:
            group {
                let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
                LabeledContent("Overhead",value:"Version "+version)
                aboutLinks
            }
            heading("What's New")
            group {ChangelogView()}
            heading("Updates")
            group {UpdatePreferences(updates:updates)}
        }
    }

    @State private var customUnlockName = LockChimes.customUnlockSound.map {_ in "Your sound"}

    private func chooseUnlockSound() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.message = "Choose a short sound to play when your Mac unlocks."
        guard panel.runModal() == .OK,let url = panel.url else {return}
        if let problem = LockChimes.setUnlockSound(from:url) {
            desk.message = problem
        } else {
            customUnlockName = url.lastPathComponent
            desk.previewLockChime(false)
        }
    }

    private var sounds: some View {
        group {
            settingToggle("Lock Sound",isOn:$lockSound)
            settingToggle("Unlock Sound",isOn:$unlockSound)
            HStack {
                Text("Unlock plays")
                Text(customUnlockName ?? "Mac padlock").foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Choose Unlock Sound…",action:chooseUnlockSound)
                if customUnlockName != nil {
                    Button("Use Padlock") {LockChimes.clearUnlockSound();customUnlockName = nil}
                }
            }
            .disabled(!unlockSound)
            Text("The classic iPhone and iPad unlock sound was removed in iOS 10 and isn't on this Mac. Until you choose its file (unlock.caf), unlock plays the Mac's padlock unlock sound.")
                .font(.caption).foregroundStyle(.secondary)
            if lockSound || unlockSound {
                Slider(value:$lockSoundVolume,in:0...1) {Text("Sound Volume")}
            }
            HStack {
                Button("Preview Lock"){desk.previewLockChime(true)}
                Button("Preview Unlock"){desk.previewLockChime(false)}
            }.disabled(desk.silenceEnabled || lockSoundVolume <= 0)
        }
    }

    @ViewBuilder private var levelStyles: some View {
        Text("Notch").tag("Notch")
        Text("Compact Notch").tag("Compact")
        Text("Screen Edge").tag("Screen Edge")
    }

    private func source(_ name: String,icon: String,action: @escaping () -> Void) -> some View {
        Button(action:action) {
            VStack(spacing:8) {
                Text(name).font(.system(size:11,weight:.medium))
                Image(systemName:icon).font(.system(size:20,weight:.semibold)).frame(height:26)
                Circle().fill(desk.source == name ? Color.primary : .clear).frame(width:3,height:3)
            }.frame(maxWidth:.infinity).padding(.vertical,9)
                .background(Color.primary.opacity(desk.source == name ? 0.14 : 0.06),in:RoundedRectangle(cornerRadius:10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}


/// Settings → Lock Screen: how the lock screen will look with the current settings and song,
/// redrawn as they change, so each setting can be checked without locking the Mac.
struct LockScreenSettingsPreview: View {
    @ObservedObject var desk: Desk
    @AppStorage(LockScreenPlayer.preferenceKey) private var player = true
    @AppStorage(LockScreenPrefs.widgets) private var widgets = true
    @AppStorage(LockScreenPrefs.layout) private var layout = "Card"
    @AppStorage(LockScreenPrefs.backdrop) private var backdrop = "Wallpaper"
    @AppStorage(LockScreenPrefs.frost) private var frost = LockScreenPrefs.defaultFrost
    @AppStorage(LockScreenPrefs.widgetsOffset) private var offset = 0.0
    @AppStorage(LockScreenPrefs.clockStyle) private var clockStyle = LockScreenClockStyle.system.rawValue
    @AppStorage(LockScreenPrefs.liveCovers) private var liveCovers = true
    @State private var image: NSImage?

    private var key: String {
        "\(player) \(widgets) \(layout) \(backdrop) \((frost * 20).rounded()) \(offset.rounded()) \(clockStyle) \(liveCovers) \(desk.track.title) \(desk.track.artist) \(desk.artwork.map {ObjectIdentifier($0).hashValue} ?? 0)"
    }

    var body: some View {
        VStack(spacing:4) {
            ZStack {
                RoundedRectangle(cornerRadius:8).fill(Color.black.opacity(0.85))
                if let image {
                    Image(nsImage:image).resizable().interpolation(.high).scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius:8))
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .aspectRatio(NSScreen.screens.first.map {$0.frame.width / $0.frame.height} ?? 1.6,contentMode:.fit)
            .frame(maxWidth:.infinity)
            Text(desk.mediaPlayer && !desk.track.title.isEmpty ? "Preview with the song playing now" : "Play a song to see the player in the preview")
                .font(.caption).foregroundStyle(.secondary)
        }
        .task(id:key) {
            // Waits for the slider to settle before redrawing the full-screen preview.
            try? await Task.sleep(for:.milliseconds(120))
            guard !Task.isCancelled else {return}
            let preview: LockScreenPlayer.PreviewLayout = layout == "Album" ? .album : .card
            image = LockScreenPlayer.preview(desk:desk,layout:preview,backdrop:backdrop == "Artwork")
        }
    }
}

/// Settings → Music: the notch player's bottom row as it looks now, with the chosen left button,
/// then previous, play and next in the middle.
struct PlayerButtonsPreview: View {
    let shortcut: PlayerShortcut

    var body: some View {
        HStack(spacing:0) {
            Image(systemName:shortcut.icon).font(.system(size:14,weight:.semibold))
                .foregroundStyle(.white.opacity(0.76)).opacity(shortcut.hasSideIcon ? 1 : 0)
                .frame(width:51,alignment:.leading)
            Spacer(minLength:4)
            Image(systemName:"backward.fill").font(.system(size:18,weight:.semibold)).frame(width:35)
            Spacer(minLength:5)
            Image(systemName:"pause.fill").font(.system(size:25,weight:.semibold)).frame(width:35)
            Spacer(minLength:5)
            Image(systemName:"forward.fill").font(.system(size:18,weight:.semibold)).frame(width:35)
            Spacer(minLength:4)
            Color.clear.frame(width:51,height:1)
        }
        .foregroundStyle(.white)
        .frame(width:300,height:36)
        .padding(.horizontal,22).padding(.vertical,10)
        .background(.black,in:RoundedRectangle(cornerRadius:14))
        .frame(maxWidth:.infinity)
    }
}
