import AppKit
import ApplicationServices

/// Spotify Liked Songs without connecting a Spotify account. Overhead reads the like button in the
/// Spotify app's own now-playing bar through Accessibility (the permission it already uses for the
/// volume and brightness keys), and presses it (or uses Spotify's shortcut for it) to like or
/// unlike, bringing Spotify forward for a moment when its window isn't on screen.
enum SpotifyLikeButton {
    static let bundle = "com.spotify.client"

    struct State: Equatable {
        var title: String
        var liked: Bool
    }

    private static let lock = NSLock()
    private static var bar: (pid: pid_t,element: AXUIElement)?

    /// The playing song's title and whether it's in Liked Songs, or nil when Spotify isn't running,
    /// its window isn't on screen, or Accessibility isn't allowed. Call off the main thread.
    static func read() -> State? {
        guard let bar = nowPlayingBar() else {return nil}
        return state(in:bar)
    }

    /// Adds the playing song to Liked Songs (pressing Spotify's button), or removes it (Spotify's own
    /// shortcut for that button, Option-Shift-B: pressing a liked song's button only opens a
    /// playlist menu). This happens in the background while Spotify's window is on screen. When it
    /// isn't (hidden, minimized, on another desktop or covered), Spotify doesn't build its page or
    /// take keys, so, as other notch players do, Spotify comes forward for a moment and the app
    /// that was in front goes back in front afterwards. Returns the state afterwards, or nil if
    /// Spotify couldn't be reached. Call off the main thread.
    static func set(_ liked: Bool,title: String) -> State? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier:bundle).first else {return nil}
        if !DispatchQueue.main.sync(execute:{app.isHidden}) {
            switch press(liked,title:title,app:app,wait:0.3,settle:0.8) {
            case .done(let state): return state
            case .otherSong: return nil
            case .unreachable,.ignored: break
            }
        }
        guard let url = app.bundleURL else {return nil}
        let (previous,hidden) = DispatchQueue.main.sync {(NSWorkspace.shared.frontmostApplication,app.isHidden)}
        // LaunchServices brings back a hidden, minimized or closed window and switches desktops;
        // activate() alone can be refused for an app like Overhead with no Dock icon.
        DispatchQueue.main.sync {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at:url,configuration:configuration)
        }
        defer {
            Thread.sleep(forTimeInterval:0.2)
            DispatchQueue.main.sync {
                if let previous,previous.bundleIdentifier != bundle {previous.activate()}
                if hidden {app.hide()}
            }
        }
        if case .done(let state) = press(liked,title:title,app:app,wait:3,settle:2) {return state}
        return nil
    }

    private enum Outcome {case unreachable,otherSong,ignored,done(State)}

    /// One try: finds Spotify's bar within `wait` seconds, presses, and waits up to `settle`
    /// seconds for Spotify to show the change.
    private static func press(_ liked: Bool,title: String,app: NSRunningApplication,wait: Double,settle: Double) -> Outcome {
        var found: (bar: AXUIElement,state: State)?
        let deadline = Date().addingTimeInterval(wait)
        repeat {
            if let bar = nowPlayingBar(),let state = state(in:bar) {found = (bar,state);break}
            Thread.sleep(forTimeInterval:0.1)
        } while Date() < deadline
        guard let (bar,current) = found else {return .unreachable}
        guard current.title == title else {return .otherSong}
        guard current.liked != liked else {return .done(current)}
        if liked {
            guard let button = likeButton(in:bar),
                  AXUIElementPerformAction(button,kAXPressAction as CFString) == .success else {return .ignored}
        } else {
            let source = CGEventSource(stateID:.privateState)
            for down in [true,false] {
                guard let key = CGEvent(keyboardEventSource:source,virtualKey:11,keyDown:down) else {return .ignored} // B
                key.flags = [.maskAlternate,.maskShift]
                key.postToPid(app.processIdentifier)
            }
        }
        // Spotify updates the button a moment later.
        let settled = Date().addingTimeInterval(settle)
        repeat {
            Thread.sleep(forTimeInterval:0.1)
            // Spotify may rebuild its page meanwhile (when it comes forward), so look the bar up again.
            if let next = nowPlayingBar().flatMap(state(in:)),next.title == title,next.liked == liked {return .done(next)}
        } while Date() < settled
        return .ignored
    }

    // MARK: - Spotify's window

    private static func nowPlayingBar() -> AXUIElement? {
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier:bundle).first else {return nil}
        let pid = app.processIdentifier
        lock.lock(); defer {lock.unlock()}
        if let bar,bar.pid == pid,label(bar.element) == "Now playing bar",songGroup(in:bar.element) != nil {return bar.element}
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root,1)
        // Spotify (Chromium) only builds its page's accessibility tree when asked to, and asking
        // once isn't enough if its window wasn't on screen then, so it's asked on every search.
        // Newer versions take only the second attribute.
        AXUIElementSetAttributeValue(root,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        AXUIElementSetAttributeValue(root,"AXEnhancedUserInterface" as CFString,kCFBooleanTrue)
        guard let found = search(root,depth:0,limit:40,{role($0) == "AXGroup" && label($0) == "Now playing bar"}) else {
            self.bar = nil
            return nil
        }
        self.bar = (pid,found)
        return found
    }

    private static func state(in bar: AXUIElement) -> State? {
        guard let button = likeButton(in:bar),let title = songTitle(in:bar) else {return nil}
        let name = label(button)
        return State(title:title,liked:name != "Add to Liked Songs" && (name == "Add to playlist" || checked(button)))
    }

    /// The bar's song group, "Now playing: <title> by <artist>": its first link is the title and
    /// its last button the like button.
    private static func songGroup(in bar: AXUIElement) -> AXUIElement? {
        search(bar,depth:0,limit:6) {role($0) == "AXGroup" && label($0).hasPrefix("Now playing:")}
    }

    private static func songTitle(in bar: AXUIElement) -> String? {
        guard let group = songGroup(in:bar),let link = search(group,depth:0,limit:4,{role($0) == "AXLink"}) else {return nil}
        let title = label(link)
        return title.isEmpty ? nil : title
    }

    private static func likeButton(in bar: AXUIElement) -> AXUIElement? {
        guard let group = songGroup(in:bar) else {return nil}
        return search(group,depth:0,limit:4) {
            role($0) == "AXButton" && ["Add to Liked Songs","Add to playlist"].contains(label($0))
        }
    }

    // MARK: - Accessibility helpers

    private static func attribute<T>(_ element: AXUIElement,_ name: String) -> T? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element,name as CFString,&value) == .success else {return nil}
        return value as? T
    }

    private static func role(_ element: AXUIElement) -> String { attribute(element,"AXRole") ?? "" }
    private static func label(_ element: AXUIElement) -> String {
        let description: String = attribute(element,"AXDescription") ?? ""
        return description.isEmpty ? attribute(element,"AXTitle") ?? "" : description
    }
    private static func checked(_ element: AXUIElement) -> Bool {
        (attribute(element,"AXValue") as NSNumber?)?.intValue == 1
    }

    private static func search(_ element: AXUIElement,depth: Int,limit: Int,_ match: (AXUIElement) -> Bool) -> AXUIElement? {
        if match(element) {return element}
        guard depth < limit else {return nil}
        for child in attribute(element,"AXChildren") as [AXUIElement]? ?? [] {
            if let found = search(child,depth:depth + 1,limit:limit,match) {return found}
        }
        return nil
    }
}
