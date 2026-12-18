import AppKit
import ServiceManagement
import Security

/// Settings → General → Uninstall Overhead…: puts back what Overhead changed, moves everything it
/// added to the Trash (so it can be put back), and quits. With "Keep my settings" the settings,
/// saved data, Spotify sign-in and permissions stay, for a later reinstall.
/// The same steps, for when the app won't open, are in docs/uninstall.sh on the website.
enum Uninstaller {
    struct Plan {
        /// Moved to the Trash, in this order. The app itself is always last.
        var trash: [URL] = []
        /// Settings domains removed (CFPreferences), when settings aren't kept.
        var defaultsDomains: [String] = []
        /// Keychain items (generic passwords, by service) deleted, when settings aren't kept.
        var keychainServices: [String] = []
        /// Permissions reset with tccutil, when settings aren't kept.
        var resetPermissions = false
        /// Folders removed afterwards only if they're left empty.
        var emptyFolders: [URL] = []
    }

    static let keychainService = "local.finch.spotify"

    static func plan(keepSettings: Bool,bundle: Bundle = .main,id: String = Bundle.main.bundleIdentifier ?? "local.finch.desktop") -> Plan {
        let files = FileManager.default
        let home = files.homeDirectoryForCurrentUser
        let library = home.appendingPathComponent("Library",isDirectory:true)
        let support = library.appendingPathComponent("Application Support",isDirectory:true)
        var plan = Plan()
        func add(_ url: URL) {
            if files.fileExists(atPath:url.path) || (try? url.checkResourceIsReachable()) == true {plan.trash.append(url)}
        }
        // Shared with the test build, so only the installed app removes them: the installed screen
        // saver copy (only when it's Overhead's), the Chrome bridge (Enable Chrome Bridge.command),
        // the Application Support folders and the Spotify sign-in.
        let installed = id == "local.finch.desktop"
        if installed {
            let saver = library.appendingPathComponent("Screen Savers/Overhead.saver",isDirectory:true)
            if Bundle(url:saver)?.bundleIdentifier == "local.overhead.saver" {add(saver)}
            add(support.appendingPathComponent("Google/Chrome/NativeMessagingHosts/local.finch.bridge.json"))
        }
        if !keepSettings {
            if installed {
                add(support.appendingPathComponent("Overhead",isDirectory:true))
                // "Finch" was Overhead's first name: only its own folders inside, never the whole folder.
                let finch = support.appendingPathComponent("Finch",isDirectory:true)
                add(finch.appendingPathComponent("Browser",isDirectory:true))
                add(finch.appendingPathComponent("Sounds",isDirectory:true))
                plan.emptyFolders.append(finch)
                plan.keychainServices = [keychainService]
            }
            add(library.appendingPathComponent("Caches/\(id)",isDirectory:true))
            add(library.appendingPathComponent("HTTPStorages/\(id)",isDirectory:true))
            add(library.appendingPathComponent("HTTPStorages/\(id).binarycookies"))
            add(library.appendingPathComponent("Saved Application State/\(id).savedState",isDirectory:true))
            add(library.appendingPathComponent("WebKit/\(id)",isDirectory:true))
            plan.defaultsDomains = [id]
            let preferences = library.appendingPathComponent("Preferences",isDirectory:true)
            add(preferences.appendingPathComponent("\(id).plist"))
            plan.resetPermissions = true
        }
        // The app last: everything above is found from inside it.
        let app = bundle.bundleURL
        if app.pathExtension == "app",bundle.bundleIdentifier?.hasPrefix("local.finch.desktop") == true {add(app)}
        return plan
    }

    /// Asks first, then uninstalls and quits.
    @MainActor static func confirmAndRun(_ desk: Desk) {
        let alert = NSAlert()
        alert.messageText = "Uninstall Overhead?"
        alert.informativeText = "Overhead and its screen saver go to the Trash, and it stops opening at login. "
            + "The menu bar’s Now Playing and your sound settings go back to how they were.\n\n"
            + "Unless you keep them, Overhead’s settings, saved files, Spotify sign-in and macOS permissions are removed too."
        alert.alertStyle = .warning
        alert.addButton(withTitle:"Uninstall").hasDestructiveAction = true
        alert.addButton(withTitle:"Cancel")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Keep my settings, in case I reinstall"
        alert.suppressionButton?.state = .off
        guard alert.runModal() == .alertFirstButtonReturn else {return}
        run(plan(keepSettings:alert.suppressionButton?.state == .on),desk:desk)
    }

    @MainActor static func run(_ plan: Plan,desk: Desk) {
        // Put back what Overhead changed while running, while its own settings still say how.
        desk.restoreAudioOnQuit()
        SystemNowPlayingActivity.restore()
        try? SMAppService.mainApp.unregister()
        for service in plan.keychainServices {
            let query: [String:Any] = [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service]
            while SecItemDelete(query as CFDictionary) == errSecSuccess {}
        }
        for domain in plan.defaultsDomains {
            UserDefaults.standard.removePersistentDomain(forName:domain)
            CFPreferencesAppSynchronize(domain as CFString)
        }
        if plan.resetPermissions,let id = Bundle.main.bundleIdentifier {
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath:"/usr/bin/tccutil")
            reset.arguments = ["reset","All",id]
            reset.standardOutput = FileHandle.nullDevice
            reset.standardError = FileHandle.nullDevice
            if (try? reset.run()) != nil {reset.waitUntilExit()}
        }
        var left: [URL] = []
        for url in plan.trash where FileManager.default.fileExists(atPath:url.path) {
            do {try FileManager.default.trashItem(at:url,resultingItemURL:nil)} catch {left.append(url)}
        }
        for folder in plan.emptyFolders where (try? FileManager.default.contentsOfDirectory(atPath:folder.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at:folder)
        }
        if !left.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Almost done"
            alert.informativeText = "Overhead couldn’t move these to the Trash. Drag them there yourself:\n\n"
                + left.map {$0.path.replacingOccurrences(of:NSHomeDirectory(),with:"~")}.joined(separator:"\n")
            alert.addButton(withTitle:"Show in Finder")
            alert.runModal()
            NSWorkspace.shared.activateFileViewerSelecting(left)
        }
        // Quit right away, so nothing writes the settings back while the app closes.
        exit(0)
    }
}
