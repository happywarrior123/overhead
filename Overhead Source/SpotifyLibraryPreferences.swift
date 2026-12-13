import SwiftUI
import AppKit

struct SpotifyLibraryPreferences: View {
    @ObservedObject var spotify: SpotifyLibrary
    @AppStorage("spotifyDeveloperClient") private var clientID = ""

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            if spotify.connected {
                Label("Spotify Connected",systemImage:"checkmark.circle.fill")
                Button("Disconnect Spotify"){spotify.disconnect()}
            } else {
                TextField("Spotify Developer Client ID",text:$clientID)
                    .disabled(spotify.connecting)
                Text("Register this redirect URI in your Spotify developer app.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text(SpotifyLibrary.redirect).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(SpotifyLibrary.redirect,forType:.string)
                    }
                }
                HStack {
                    if spotify.connecting {Button("Cancel"){spotify.disconnect()}}
                    else {Button("Connect Spotify"){spotify.connect(clientID)}.disabled(clientID.isEmpty)}
                    Link("Spotify Developer Dashboard",destination:URL(string:"https://developer.spotify.com/dashboard")!)
                }
            }
            if !spotify.status.isEmpty {Text(spotify.status).font(.caption).foregroundStyle(.secondary)}
        }
    }
}
