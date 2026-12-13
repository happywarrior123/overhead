import AppKit
import SwiftUI

/// Overhead's releases on GitHub. Checking asks GitHub for the latest release (nothing about this
/// Mac is sent beyond the request itself) and compares its version with this one.
enum OverheadReleases {
    static let page = URL(string:"https://github.com/happywarrior123/overhead")!
    static let website = URL(string:"https://happywarrior123.github.io/overhead/")!
    static let latest = URL(string:"https://api.github.com/repos/happywarrior123/overhead/releases/latest")!

    /// True when `version` ("0.44.4" or "v0.44.4") is newer than `installed`, comparing numbers.
    static func isNewer(_ version: String,than installed: String) -> Bool {
        func parts(_ text: String) -> [Int] {
            text.trimmingCharacters(in:CharacterSet(charactersIn:"vV "))
                .split(separator:".").map {Int($0.prefix {$0.isNumber}) ?? 0}
        }
        let a = parts(version),b = parts(installed)
        for i in 0..<max(a.count,b.count) {
            let x = i < a.count ? a[i] : 0,y = i < b.count ? b[i] : 0
            if x != y {return x > y}
        }
        return false
    }
}

struct OverheadRelease: Decodable {
    let tag: String
    let page: String
    let notes: String?
    let draft: Bool
    let prerelease: Bool

    enum CodingKeys: String,CodingKey {
        case tag = "tag_name",page = "html_url",notes = "body",draft,prerelease
    }

    var version: String {tag.trimmingCharacters(in:CharacterSet(charactersIn:"vV"))}
    /// Only GitHub release pages of Overhead's own repository are opened.
    var pageURL: URL? {
        guard let url = URL(string:page),url.scheme == "https",url.host == "github.com",
              url.path.hasPrefix(OverheadReleases.page.path + "/releases") else {return nil}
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

    static var installed: String {Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"}

    func start() {
        guard timer == nil else {return}
        automaticCheck()
        let timer = Timer(timeInterval:15 * 60,repeats:true) { [weak self] _ in
            Task { @MainActor in self?.automaticCheck() }
        }
        RunLoop.main.add(timer,forMode:.common)
        self.timer = timer
    }

    /// Once a day at most, and only with Automatically Check for Updates on.
    private func automaticCheck() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey:"automaticUpdateChecks") else {return}
        let last = defaults.object(forKey:"lastUpdateCheck") as? Date ?? .distantPast
        if Date().timeIntervalSince(last) < 24 * 60 * 60 {return}
        check()
    }

    func clear() {
        task?.cancel()
        checking = false
        release = nil
        download = nil
        status = ""
    }

    func check() {
        clear()
        UserDefaults.standard.set(Date(),forKey:"lastUpdateCheck")
        checking = true
        task = Task { @MainActor in
            do {
                var request = URLRequest(url:OverheadReleases.latest,timeoutInterval:15)
                request.setValue("application/vnd.github+json",forHTTPHeaderField:"Accept")
                let (data,response) = try await URLSession.shared.data(for:request)
                guard let response = response as? HTTPURLResponse,(200..<300).contains(response.statusCode),
                      data.count <= 1_000_000 else {throw URLError(.badServerResponse)}
                let candidate = try JSONDecoder().decode(OverheadRelease.self,from:data)
                guard !candidate.draft,!candidate.prerelease,!candidate.version.isEmpty else {throw URLError(.cannotDecodeContentData)}
                try Task.checkCancellation()
                let newer = OverheadReleases.isNewer(candidate.version,than:Self.installed)
                release = candidate
                download = newer ? candidate.pageURL ?? OverheadReleases.page.appendingPathComponent("releases/latest") : nil
                status = newer ? "Overhead \(candidate.version) is available." : "Overhead \(Self.installed) is the latest version."
                checking = false
            } catch {
                guard !Task.isCancelled else {return}
                status = "Couldn’t reach GitHub. Check your internet connection and try again."
                checking = false
            }
        }
    }
}

struct UpdatePreferences: View {
    @ObservedObject var updates: OverheadUpdates
    @AppStorage("automaticUpdateChecks") private var automatic = false

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Toggle("Automatically Check for Updates",isOn:$automatic)
            Text("Checks Overhead’s releases on GitHub once a day.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(updates.checking ? "Checking…" : "Check for Updates"){updates.check()}
                    .disabled(updates.checking)
                if let download = updates.download {
                    Button("Download Update"){NSWorkspace.shared.open(download)}
                }
            }
            if !updates.status.isEmpty {Text(updates.status).font(.caption)}
        }
        .onChange(of:automatic) { _,enabled in if enabled {updates.check()} }
    }
}
