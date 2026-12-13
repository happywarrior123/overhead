import AppKit
import SwiftUI

struct OverheadRelease: Decodable {
    let version: String
    let build: Int
    let download: String
    let notes: String?

    func downloadURL(relativeTo feed: URL) -> URL? {
        guard let url = URL(string:download,relativeTo:feed)?.absoluteURL,
              url.user == nil,url.password == nil else {return nil}
        if url.scheme == "https",url.host != nil {return url}
        guard feed.isFileURL,url.isFileURL,
              url.deletingLastPathComponent().standardizedFileURL == feed.deletingLastPathComponent().standardizedFileURL
        else {return nil}
        return url
    }
}

final class OverheadUpdates: ObservableObject {
    @Published private(set) var release: OverheadRelease?
    @Published private(set) var download: URL?
    @Published private(set) var status = ""
    @Published private(set) var checking = false
    private var task: Task<Void,Never>?
    private var timer: Timer?

    func start() {
        guard timer == nil else {return}
        automaticCheck()
        let timer = Timer(timeInterval:15 * 60,repeats:true) { [weak self] _ in
            Task { @MainActor in self?.automaticCheck() }
        }
        RunLoop.main.add(timer,forMode:.common)
        self.timer = timer
    }

    private func automaticCheck() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey:"automaticUpdateChecks"),
              let feed = defaults.string(forKey:"releaseFeed"),!feed.isEmpty else {return}
        let last = defaults.object(forKey:"lastUpdateCheck") as? Date ?? .distantPast
        if defaults.string(forKey:"lastUpdateFeed") == feed,Date().timeIntervalSince(last) < 24 * 60 * 60 {return}
        check(feed)
    }

    func clear() {
        task?.cancel()
        checking = false
        release = nil
        download = nil
        status = ""
    }

    func check(_ text: String) {
        clear()
        let text = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let feed = URL(string:text),feed.user == nil,feed.password == nil,
              (feed.scheme == "https" && feed.host != nil) || feed.isFileURL else {
            status = "Enter an HTTPS release feed or choose a local release file."
            return
        }
        UserDefaults.standard.set(Date(),forKey:"lastUpdateCheck")
        UserDefaults.standard.set(feed.absoluteString,forKey:"lastUpdateFeed")
        checking = true
        task = Task { @MainActor in
            do {
                let maxBytes = 32 * 1024
                let data: Data
                if feed.isFileURL {
                    let handle = try FileHandle(forReadingFrom:feed)
                    defer {try? handle.close()}
                    data = try handle.read(upToCount:maxBytes + 1) ?? Data()
                } else {
                    let request = URLRequest(url:feed,timeoutInterval:15)
                    let (bytes,response) = try await URLSession.shared.bytes(for:request)
                    guard let response = response as? HTTPURLResponse,(200..<300).contains(response.statusCode),
                          response.url?.scheme == "https" else {throw URLError(.badServerResponse)}
                    var collected = Data()
                    for try await byte in bytes {
                        guard collected.count < maxBytes else {throw URLError(.dataLengthExceedsMaximum)}
                        collected.append(byte)
                    }
                    data = collected
                }
                guard data.count <= maxBytes else {throw URLError(.dataLengthExceedsMaximum)}
                let candidate = try JSONDecoder().decode(OverheadRelease.self,from:data)
                guard candidate.build > 0,!candidate.version.isEmpty,
                      let link = candidate.downloadURL(relativeTo:feed) else {throw URLError(.cannotDecodeContentData)}
                try Task.checkCancellation()
                let installed = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
                release = candidate
                download = candidate.build > installed ? link : nil
                status = candidate.build > installed ? "Overhead \(candidate.version) is available." :
                    "This Mac has the latest build in this release feed."
                checking = false
            } catch {
                guard !Task.isCancelled else {return}
                status = "Couldn’t check the release feed. Verify the address or choose another file."
                checking = false
            }
        }
    }
}

struct UpdatePreferences: View {
    @ObservedObject var updates: OverheadUpdates
    @AppStorage("releaseFeed") private var feed = ""
    @AppStorage("automaticUpdateChecks") private var automatic = false

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Toggle("Automatically Check for Updates",isOn:$automatic)
            TextField("Release feed URL",text:$feed).onSubmit {updates.check(feed)}
            HStack {
                Button("Choose Release File…") {
                    let panel = NSOpenPanel()
                    if panel.runModal() == .OK,let url = panel.url {feed = url.absoluteString}
                }
                Button(updates.checking ? "Checking…" : "Check for Updates"){updates.check(feed)}
                    .disabled(updates.checking)
            }
            if !updates.status.isEmpty {Text(updates.status).font(.caption)}
            if let notes = updates.release?.notes,!notes.isEmpty {Text(notes).font(.caption)}
            if let download = updates.download {
                Button(download.isFileURL ? "Show Update in Finder" : "Download Update") {
                    if download.isFileURL {NSWorkspace.shared.activateFileViewerSelecting([download])}
                    else {NSWorkspace.shared.open(download)}
                }
            }
        }
        .onChange(of:feed) { _,_ in updates.clear() }
        .onChange(of:automatic) { _,enabled in if enabled,!feed.isEmpty {updates.check(feed)} }
    }
}
