import SwiftUI
import Intents
import UniformTypeIdentifiers
import CoreImage
import CoreLocation
import Combine
import CoreAudio
import MediaPlayer

/// The screen saver's snapshot of what's playing, and keeping the Mac awake while music plays.
extension Desk {
    func makeSaverThumbnail(_ image: NSImage) -> Data? {
        guard image.size.width > 0,image.size.height > 0 else {return nil}
        for side in [224,160,112] {
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:side,pixelsHigh:side,bitsPerSample:8,
                                                 samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
                                                 bytesPerRow:0,bitsPerPixel:0),
                  let context = NSGraphicsContext(bitmapImageRep:bitmap) else {continue}
            let size = CGFloat(side)
            let scale = max(size/image.size.width,size/image.size.height)
            let width = image.size.width*scale,height = image.size.height*scale
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            image.draw(in:NSRect(x:(size-width)/2,y:(size-height)/2,width:width,height:height))
            NSGraphicsContext.restoreGraphicsState()
            for quality in [0.53,0.36,0.22] {
                if let data = bitmap.representation(using:.jpeg,properties:[.compressionFactor:quality]),data.count < 8000 {
                    return data
                }
            }
        }
        return nil
    }

    /// A cover sharp enough for a Retina screen: up to 1400 px on its longer side, at its own shape,
    /// JPEG under 900 KB.
    func makeSaverCover(_ image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect:nil,context:nil,hints:nil),cg.width > 0,cg.height > 0 else {return nil}
        let ratio = CoverShape.ratio(NSImage(cgImage:cg,size:.zero))
        let longest = CGFloat(min(1400,max(cg.width,cg.height)))
        let size = CGSize(width:max(1,(longest * min(1,ratio)).rounded()),height:max(1,(longest / max(1,ratio)).rounded()))
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(size.width),pixelsHigh:Int(size.height),bitsPerSample:8,
                                             samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
                                             bytesPerRow:0,bitsPerPixel:0),
              let context = NSGraphicsContext(bitmapImageRep:bitmap) else {return nil}
        let scale = max(size.width/CGFloat(cg.width),size.height/CGFloat(cg.height))
        let width = CGFloat(cg.width)*scale,height = CGFloat(cg.height)*scale
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        // Behind see-through pictures, such as title logos, as in the notch.
        context.cgContext.setFillColor(gray:0.16,alpha:1)
        context.cgContext.fill(CGRect(origin:.zero,size:size))
        context.cgContext.draw(cg,in:CGRect(x:(size.width-width)/2,y:(size.height-height)/2,width:width,height:height))
        NSGraphicsContext.restoreGraphicsState()
        for quality in [0.86,0.74,0.6,0.45] {
            if let data = bitmap.representation(using:.jpeg,properties:[.compressionFactor:quality]),data.count < 900_000 {
                return data
            }
        }
        return nil
    }

    func saverSnapshot(includeMedia: Bool,layout override: SaverLayout? = nil,artwork includeArtwork: Bool = true) -> [String:Any] {
        let defaults = UserDefaults.standard
        let layout = override ?? SaverLayout(rawValue:defaults.string(forKey:"saverLayout") ?? "") ?? .artworkAndLyrics
        let status = includeMedia && saverWidgets ?
            [power,weather,showFocusWidget ? "Focus on" : ""].filter{!$0.isEmpty}.joined(separator:" · ") : ""
        let cardPosition = defaults.double(forKey:"stageCardPosition")
        var data: [String:Any] = [
            "title":"","artist":"","line":"","status":String(status.prefix(240)),
            "layout":layout.rawValue,
            "glassCard":defaults.object(forKey:"stageGlassCard") as? Bool ?? true,
            "clearGlass":defaults.string(forKey:"stageGlassStyle") == "Clear",
            "cardPosition":cardPosition.isFinite ? max(-60,min(60,cardPosition)) : 0,
            "depth":defaults.bool(forKey:"stageDepth"),
            "motion":(defaults.object(forKey:"saverArtworkMotion") as? Bool ?? true) &&
                !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "blur":defaults.object(forKey:"backgroundBlur") as? Bool ?? true
        ]
        guard includeMedia,layout != .clock,!track.title.isEmpty else {return data}
        data["title"] = String(track.title.prefix(240))
        data["artist"] = String(track.artist.prefix(240))
        data["artworkID"] = saverCoverID
        if includeArtwork,let saverCover {data["artwork"] = saverCover}
        let position = playbackPosition
        let lyricTime = max(0,position+lyricOffset)
        if lyrics {
            data["line"] = String(lyric(at:lyricTime).prefix(190))
            let highlightWords = defaults.object(forKey:"syllableTiming") as? Bool ?? true
            let reading = readingLyrics(at:lyricTime)
            data["lyricContext"] = reading.map { item -> [String:Any] in
                let next = reading.first {$0.offset == item.offset + 1}?.line.at
                let words = lyricWords(item.line.words,start:item.line.at,next:next,timed:item.line.syllables)
                let line = item.line.words
                var row: [String:Any] = ["text":String(line.prefix(190)),"offset":item.offset,"at":item.line.at]
                if highlightWords, (0...1).contains(item.offset), !words.isEmpty, words.count <= 30, line.utf16.count <= 190 {
                    row["words"] = words.map {[$0.time,$0.text] as [Any]}
                }
                return row
            }
        }
        if track.duration.isFinite,track.duration > 0 {
            data["position"] = position
            data["lyricPosition"] = lyricTime
            data["duration"] = track.duration
            data["playing"] = track.playing
        }
        return data
    }

    func broadcastSaver() {
        // The cover goes out when it changes, when a screen saver that just started asks for it, and
        // every 5 seconds in case that request didn't get through; in between the saver keeps the
        // cover it has for the same artworkID.
        let now = ProcessInfo.processInfo.systemUptime
        let sendCover = saverCoverSent.id != saverCoverID || now - saverCoverSent.at >= 5
        if sendCover {saverCoverSent = (saverCoverID,now)}
        let data = saverSnapshot(includeMedia:saverSharing,artwork:sendCover)
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("local.finch.saver.track"),object:nil,userInfo:data,deliverImmediately:true)
    }

    /// A screen saver that starts without the cover asks for it.
    func listenForSaverCoverRequests() {
        saverCoverRequests = DistributedNotificationCenter.default().addObserver(
            forName:Notification.Name("local.finch.saver.needCover"),object:nil,queue:.main) { [weak self] _ in
            guard let self,self.saverSharing else {return}
            self.saverCoverSent = (-1,0)
            self.broadcastSaver()
        }
    }

    func syncAwake() {
        let now = ProcessInfo.processInfo.systemUptime
        let shouldHold = awakeWindow.shouldHold(playing:awake && track.playing,limit:awakeLimit,at:now)
        if shouldHold && activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options:.idleDisplaySleepDisabled,reason:"Overhead music display")
        } else if !shouldHold,let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }
}

/// macOS runs the copy of Overhead.saver in ~/Library/Screen Savers, which doesn't update with the app.
/// When that copy exists and differs from the one inside Overhead, it's replaced (never installed fresh,
/// so picking the screen saver stays your choice).
enum ScreenSaverInstall {
    /// macOS's screen saver helper (legacyScreenSaver) keeps the old copy loaded for as long as it
    /// runs, even after the file is replaced. While no screen saver is showing, quitting it is
    /// harmless: macOS starts it again, with the new copy, the next time it's needed.
    static func restartIdleHelper() {
        guard !running("ScreenSaverEngine") else {return}
        let kill = Process()
        kill.executableURL = URL(fileURLWithPath:"/usr/bin/pkill")
        kill.arguments = ["-x","-U",String(getuid()),"legacyScreenSaver"]
        try? kill.run()
        kill.waitUntilExit()
    }

    private static func running(_ name: String) -> Bool {
        let check = Process()
        check.executableURL = URL(fileURLWithPath:"/usr/bin/pgrep")
        check.arguments = ["-x","-U",String(getuid()),name]
        check.standardOutput = FileHandle.nullDevice
        guard (try? check.run()) != nil else {return true}
        check.waitUntilExit()
        return check.terminationStatus == 0
    }

    static var isInstalled: Bool {FileManager.default.fileExists(atPath:installed.path)}
    static var buttonTitle: String {isInstalled ? "Choose Screen Saver…" : "Install Screen Saver…"}

    /// Settings and Setup: copies the screen saver into ~/Library/Screen Savers if it isn't there yet,
    /// then opens System Settings to pick it.
    static func installAndChoose() {
        let files = FileManager.default
        if !isInstalled,let bundled = Bundle.main.url(forResource:"Overhead",withExtension:"saver") {
            try? files.createDirectory(at:installed.deletingLastPathComponent(),withIntermediateDirectories:true)
            try? files.copyItem(at:bundled,to:installed)
        }
        if let url = URL(string:"x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    static var installed: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Screen Savers/Overhead.saver")
    }

    @discardableResult
    static func refresh(bundled: URL? = Bundle.main.url(forResource:"Overhead",withExtension:"saver"),
                        installed: URL = installed) -> Bool {
        let files = FileManager.default
        guard let bundled,files.fileExists(atPath:installed.path) else {return false}
        let binary = "Contents/MacOS/OverheadSaver"
        if let new = files.contents(atPath:bundled.appendingPathComponent(binary).path),
           new == files.contents(atPath:installed.appendingPathComponent(binary).path) {return false}
        let staging = installed.deletingLastPathComponent().appendingPathComponent(".Overhead.saver.new")
        try? files.removeItem(at:staging)
        do {
            try files.copyItem(at:bundled,to:staging)
            _ = try files.replaceItemAt(installed,withItemAt:staging)
            if installed == Self.installed {restartIdleHelper()}
            return true
        } catch {
            try? files.removeItem(at:staging)
            return false
        }
    }
}
