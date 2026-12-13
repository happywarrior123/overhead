import AppKit
import ApplicationServices

/// Apple Music through its AppleScript dictionary: the playing song (used when the system Now
/// Playing helper isn't working), shuffle and repeat, and playback commands.
enum AppleMusic {
    static let bundle = "com.apple.Music"
    /// Track source name for songs read directly from Music.
    static let source = "Music"

    static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier:bundle).isEmpty
    }

    struct Modes: Equatable {
        var shuffling: Bool
        /// "off", "one" or "all".
        var repeatMode: String
    }

    /// The playing song, read directly from Music. Call off the main thread, and only while Music
    /// is running (AppleScript would launch it otherwise).
    static func readTrack() throws -> Track {
        let script = """
        with timeout of 3 seconds
        tell application "Music"
            if player state is stopped then return {}
            set t to current track
            return {name of t, artist of t, album of t, player position, duration of t, player state is playing, shuffle enabled, (song repeat as text)}
        end tell
        end timeout
        """
        let r = try readScript(script)
        guard r.numberOfItems == 8 else {return Track()}
        func s(_ i: Int) -> String {r.atIndex(i)?.stringValue ?? ""}
        var track = Track(title:s(1),artist:s(2),album:s(3),source:source,
                          position:r.atIndex(4)?.doubleValue ?? 0,duration:r.atIndex(5)?.doubleValue ?? 0,
                          playing:r.atIndex(6)?.booleanValue ?? false)
        track.shuffling = r.atIndex(7)?.booleanValue
        apply(Modes(shuffling:track.shuffling ?? false,repeatMode:s(8)),to:&track)
        return track
    }

    /// Shuffle and repeat, for songs that come from the system Now Playing session. Call off the
    /// main thread while Music is running.
    static func readModes() -> Modes? {
        let script = "with timeout of 2 seconds\ntell application \"Music\" to return {shuffle enabled, (song repeat as text)}\nend timeout"
        guard let r = try? readScript(script),r.numberOfItems == 2 else {return nil}
        return Modes(shuffling:r.atIndex(1)?.booleanValue ?? false,repeatMode:r.atIndex(2)?.stringValue ?? "off")
    }

    static func apply(_ modes: Modes,to track: inout Track) {
        track.shuffling = modes.shuffling
        track.repeating = modes.repeatMode != "off"
        track.repeatsOne = modes.repeatMode == "one"
    }

    /// Music's repeat order when you click its repeat button: off, all, one, off.
    static func nextRepeat(after mode: String) -> String {
        switch mode {
        case "off": "all"
        case "all": "one"
        default: "off"
        }
    }

    static func setShuffle(_ on: Bool) throws {
        _ = try readScript("with timeout of 3 seconds\ntell application \"Music\" to set shuffle enabled to \(on)\nend timeout")
    }

    static func setRepeat(_ mode: String) throws {
        guard ["off","one","all"].contains(mode) else {return}
        _ = try readScript("with timeout of 3 seconds\ntell application \"Music\" to set song repeat to \(mode)\nend timeout")
    }

    /// Brings Music to the front with the playing song selected (Controls > Go to Current Song),
    /// so its Favorite star is one click away. Returns false if the menu item couldn't be pressed.
    @discardableResult static func revealCurrentSong() -> Bool {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier:bundle).first else {return false}
        app.activate()
        guard AXIsProcessTrusted() else {return false}
        let element = AXUIElementCreateApplication(app.processIdentifier)
        guard let menuBar = attribute(element,kAXMenuBarAttribute),
              let controls = child(of:menuBar,titled:"Controls"),
              let menu = (children(of:controls)).first,
              let item = child(of:menu,titled:"Go to Current Song") else {return false}
        return AXUIElementPerformAction(item,kAXPressAction as CFString) == .success
    }

    private static func attribute(_ element: AXUIElement,_ name: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,name as CFString,&value) == .success,let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else {return nil}
        return (value as! AXUIElement)
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,kAXChildrenAttribute as CFString,&value) == .success else {return []}
        return value as? [AXUIElement] ?? []
    }

    private static func child(of element: AXUIElement,titled title: String) -> AXUIElement? {
        children(of:element).first { child in
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(child,kAXTitleAttribute as CFString,&value)
            return value as? String == title
        }
    }
}
