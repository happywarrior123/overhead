import SwiftUI

struct SetupView: View {
    @ObservedObject var desk: Desk
    var body: some View {
        VStack(alignment:.leading,spacing:17) {
            Text("Set up Overhead").font(.title2.weight(.semibold))
            VStack(alignment:.leading,spacing:6) {
                Label("Music playback",systemImage:"music.note")
                Text("Play something in Apple Music, Spotify, a browser, or any other app. Overhead follows it automatically. The first time you use the heart, shuffle or repeat, macOS asks to let Overhead control that app.").foregroundStyle(.secondary)
                HStack {
                    if desk.source != "Automatic" {Button("Follow Any App"){desk.select("Automatic")}}
                    Button("Open Spotify"){desk.openSpotify()}
                }
            }
            Divider()
            VStack(alignment:.leading,spacing:6) {
                Label("Screen saver",systemImage:"display")
                Text("Install Overhead's screen saver, then pick Overhead in System Settings → Screen Saver. Show media to see the current song and lyrics.").foregroundStyle(.secondary)
                Toggle("Show media in screen saver",isOn:$desk.saverSharing)
                Button(ScreenSaverInstall.buttonTitle){
                    ScreenSaverInstall.installAndChoose()
                }
            }
            Divider()
            Text("Use the Overhead icon in the menu bar to reopen the player.").font(.callout).foregroundStyle(.secondary)
        }.padding(24).frame(width:420)
    }
}
