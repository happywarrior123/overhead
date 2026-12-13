import SwiftUI

struct SetupView: View {
    @ObservedObject var desk: Desk
    var body: some View {
        VStack(alignment:.leading,spacing:17) {
            Text("Set up Overhead").font(.title2.weight(.semibold))
            VStack(alignment:.leading,spacing:6) {
                Label("Music playback",systemImage:"music.note")
                Text("Play something in Apple Music, Spotify, a browser, or any other app. Overhead follows it automatically. Allow Overhead to control Spotify if macOS asks.").foregroundStyle(.secondary)
                HStack {
                    if desk.source != "Automatic" {Button("Follow Any App"){desk.select("Automatic")}}
                    Button("Open Spotify"){desk.openSpotify()}
                }
            }
            Divider()
            VStack(alignment:.leading,spacing:6) {
                Label("Screen saver",systemImage:"display")
                Text("Choose Overhead in System Settings. Enable media sharing to show the current track and lyrics.").foregroundStyle(.secondary)
                Toggle("Show media in screen saver",isOn:$desk.saverSharing)
                Button("Open Screen Saver settings"){
                    NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.Wallpaper-Settings.extension")!)
                }
            }
            Divider()
            Text("Use the Overhead icon in the menu bar to reopen the player.").font(.callout).foregroundStyle(.secondary)
        }.padding(24).frame(width:420)
    }
}
