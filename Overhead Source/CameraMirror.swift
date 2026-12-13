import AppKit
import SwiftUI
import AVFoundation
import CoreImage
import VideoToolbox

/// A small live view of the built-in camera inside the open notch, like a mirror. The camera runs
/// only while the mirror shows; closing the notch turns it off. Nothing is recorded or saved.
///
/// Frames are drawn as ordinary images rather than through a preview layer: the open notch draws
/// the player through a blur, which flattens it into one image, and a live preview layer can't be
/// flattened, so it never showed.
final class CameraMirror: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    static let shared = CameraMirror()
    /// The latest camera picture, every frame the camera makes (30 a second) while the Mirror shows.
    @Published private(set) var frame: CGImage?
    private let frames = DispatchQueue(label:"overhead.mirror.frames",qos:.userInteractive)
    private var framesSeen = 0
    /// A frame on its way to the screen; newer frames replace it rather than queueing behind it,
    /// so the Mirror never falls behind.
    private let pendingLock = NSLock()
    private var pending: CGImage?
    // Measured every two seconds into the diagnostics: frames shown and camera-to-screen delay.
    private var shownSince = CACurrentMediaTime()
    private var shown = 0
    private var delayTotal: Double = 0
    /// Settings → General → Center Stage: the camera follows you as you move (on cameras that can).
    static var centerStage: Bool { UserDefaults.standard.object(forKey:"mirrorCenterStage") as? Bool ?? true }
    enum Status: Equatable { case off, starting, live, denied, unavailable }
    @Published private(set) var status = Status.off {
        didSet {note("status \(status)")}
    }
    /// The last few steps, kept in Overhead's settings so a camera that won't show can be looked into.
    func record(_ text: String) {note(text)}
    private func note(_ text: String) {
        let line = "\(Date.now.formatted(date:.omitted,time:.standard)) \(text) (access \(AVCaptureDevice.authorizationStatus(for:.video).rawValue))"
        var lines = UserDefaults.standard.stringArray(forKey:"mirrorDiagnostics") ?? []
        lines.append(line)
        UserDefaults.standard.set(Array(lines.suffix(30)),forKey:"mirrorDiagnostics")
    }
    private var observers: [NSObjectProtocol] = []
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label:"overhead.mirror",qos:.userInitiated)
    private var configured = false
    private var wanted = false
    /// Tests and previews draw a stand-in instead of opening the camera.
    var standIn = false

    func start() {
        wanted = true
        if standIn {status = .live;return}
        switch AVCaptureDevice.authorizationStatus(for:.video) {
        case .authorized: run()
        case .notDetermined:
            status = .starting
            AVCaptureDevice.requestAccess(for:.video) { granted in
                DispatchQueue.main.async {
                    guard self.wanted else {return}
                    if granted {self.run()} else {self.status = .denied}
                }
            }
        default: status = .denied
        }
    }

    /// Turns Center Stage on or off for Overhead's camera, following the setting. Cooperative, so
    /// the Video Effects menu in the menu bar can still change it too (and that change becomes the
    /// setting, see `followMenuBarCenterStage`).
    static func applyCenterStage() {
        AVCaptureDevice.centerStageControlMode = .cooperative
        if AVCaptureDevice.isCenterStageEnabled != centerStage {AVCaptureDevice.isCenterStageEnabled = centerStage}
    }

    /// Center Stage switched in the menu bar's Video Effects becomes Overhead's setting, so the next
    /// Mirror keeps it instead of putting the old setting back.
    private var activeWatch: NSKeyValueObservation?
    private func followMenuBarCenterStage(_ device: AVCaptureDevice) {
        centerStageObserver.start { enabled in
            guard enabled != Self.centerStage else {return}
            UserDefaults.standard.set(enabled,forKey:"mirrorCenterStage")
            self.note("Center Stage turned \(enabled ? "on" : "off") in the menu bar")
        }
        activeDevice = device
        // Whether the camera is actually framing (Center Stage can be on but unavailable in a format).
        activeWatch = device.observe(\.isCenterStageActive,options:[.initial,.new]) { device,_ in
            let active = device.isCenterStageActive
            DispatchQueue.main.async {self.note("Center Stage framing \(active ? "active" : "inactive")")}
        }
    }
    private let centerStageObserver = CenterStageObserver()
    /// The camera and format picked for the Mirror, set again as the camera starts.
    private var chosen: (device: AVCaptureDevice,format: AVCaptureDevice.Format)?
    private var activeDevice: AVCaptureDevice?

    /// The camera's Center Stage format closest in shape to the Mirror (4:3), at 30 frames a second.
    /// Center Stage frames you within the whole picture, so a wide picture cut down to the Mirror's
    /// shape lost part of its framing; a matching shape shows all of it.
    private func useCenterStageFormat(_ device: AVCaptureDevice) -> CMVideoDimensions? {
        let formats = device.formats.filter { format in
            format.isCenterStageSupported && format.videoSupportedFrameRateRanges.contains {$0.maxFrameRate >= 30}
        }
        let dims = {(f: AVCaptureDevice.Format) in CMVideoFormatDescriptionGetDimensions(f.formatDescription)}
        let mirror = NotchGeometry.mirrorSize.width / NotchGeometry.mirrorSize.height
        let mismatch = {(f: AVCaptureDevice.Format) -> Double in
            let d = dims(f); return abs(Double(d.width) / Double(max(1,d.height)) - mirror)
        }
        let candidates = formats.filter {dims($0).width >= 1280}
        guard let format = (candidates.isEmpty ? formats : candidates).min(by:{
                  abs(mismatch($0) - mismatch($1)) > 0.05 ? mismatch($0) < mismatch($1) : dims($0).width < dims($1).width
              }),
              (try? device.lockForConfiguration()) != nil else {return nil}
        device.activeFormat = format
        device.unlockForConfiguration()
        chosen = (device,format)
        return dims(format)
    }

    /// Frame size for the Mirror: 480 wide, in the camera format's shape.
    static func frameSize(for format: CMVideoDimensions?) -> (width: Int,height: Int) {
        guard let format,format.width > 0 else {return (480,270)}
        return (480,Int((480 * Double(format.height) / Double(format.width) / 2).rounded()) * 2)
    }

    func stop() {
        wanted = false
        status = .off
        frame = nil
        queue.async { if self.session.isRunning {self.session.stopRunning()} }
    }

    private func run() {
        status = .starting
        queue.async {
            // Before the camera is set up, so it starts out framing.
            Self.applyCenterStage()
            if !self.configured {
                // The Mac's own camera first (not an iPhone used as a Continuity Camera).
                let device = AVCaptureDevice.DiscoverySession(deviceTypes:[.builtInWideAngleCamera],mediaType:.video,position:.unspecified)
                    .devices.first ?? AVCaptureDevice.default(for:.video)
                self.session.beginConfiguration()
                self.session.sessionPreset = .medium
                guard let device,let input = try? AVCaptureDeviceInput(device:device),self.session.canAddInput(input) else {
                    self.session.commitConfiguration()
                    DispatchQueue.main.async {self.status = .unavailable}
                    return
                }
                self.session.addInput(input)
                let format = self.useCenterStageFormat(device)
                let size = Self.frameSize(for:format)
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                // Small frames, scaled by the camera hardware: enough for the 184-point mirror on a
                // Retina screen (full 1080p frames took about half a CPU core to draw).
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
                                        kCVPixelBufferWidthKey as String:size.width,kCVPixelBufferHeightKey as String:size.height]
                output.setSampleBufferDelegate(self,queue:self.frames)
                if self.session.canAddOutput(output) {self.session.addOutput(output)}
                self.session.commitConfiguration()
                self.configured = true
                DispatchQueue.main.async {
                    self.note("camera \(device.localizedName), Center Stage format \(format.map {"\($0.width)x\($0.height)"} ?? "none")")
                    self.followMenuBarCenterStage(device)
                    let center = NotificationCenter.default
                    self.observers = [
                        center.addObserver(forName:AVCaptureSession.runtimeErrorNotification,object:self.session,queue:.main) { note in
                            self.note("error \((note.userInfo?[AVCaptureSessionErrorKey] as? Error)?.localizedDescription ?? "?")")
                        },
                        center.addObserver(forName:AVCaptureSession.wasInterruptedNotification,object:self.session,queue:.main) { _ in
                            self.note("interrupted")
                        },
                    ]
                }
            }
            self.framesSeen = 0
            // Starting the camera applies the session's preset, which picked a 16:9 format over
            // the 4:3 one; holding the camera's lock with the format set until it has started
            // keeps it (Apple's documented way on macOS).
            let locked = self.chosen.map { chosen -> Bool in
                guard (try? chosen.device.lockForConfiguration()) != nil else {return false}
                chosen.device.activeFormat = chosen.format
                return true
            } ?? false
            self.session.startRunning()
            if locked {self.chosen?.device.unlockForConfiguration()}
            let running = self.session.isRunning
            DispatchQueue.main.async {
                self.note("startRunning → running \(running)")
                if self.wanted {self.status = .live}
                else {self.queue.async {self.session.stopRunning()}}
            }
        }
    }
}

extension CameraMirror {
    func captureOutput(_ output: AVCaptureOutput,didOutput sampleBuffer: CMSampleBuffer,from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {return}
        // Straight from the camera's buffer (no Core Image pass), on this queue.
        var made: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer,options:nil,imageOut:&made)
        guard let picture = made else {return}
        let captured = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        framesSeen += 1
        let first = framesSeen == 1
        pendingLock.lock()
        let waiting = pending != nil
        pending = picture
        pendingLock.unlock()
        // One hop to the main thread at a time; it always takes the newest frame.
        guard !waiting else {return}
        DispatchQueue.main.async {
            self.pendingLock.lock()
            let next = self.pending
            self.pending = nil
            self.pendingLock.unlock()
            guard self.wanted,let next else {return}
            self.frame = next
            self.measure(captured:captured)
            if first {self.record("first frame \(next.width)x\(next.height)")}
        }
    }

    private func measure(captured: CMTime) {
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        if captured.isValid {delayTotal += (now - captured).seconds}
        shown += 1
        let elapsed = CACurrentMediaTime() - shownSince
        guard elapsed >= 2 else {return}
        record("\(Int((Double(shown) / elapsed).rounded())) frames a second, camera to screen \(Int(delayTotal / Double(max(1,shown)) * 1000)) ms, Center Stage \(AVCaptureDevice.isCenterStageEnabled ? "on" : "off")\(activeDevice?.isCenterStageActive == true ? ", framing" : "")")
        shownSince = CACurrentMediaTime()
        shown = 0
        delayTotal = 0
    }
}

/// The mirror page of the open notch.
struct CameraMirrorPanel: View {
    @ObservedObject var mirror = CameraMirror.shared
    let foreground: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius:16,style:.continuous).fill(foreground.opacity(0.07))
            switch mirror.status {
            case .live:
                if mirror.standIn {
                    LinearGradient(colors:[Color(red:0.35,green:0.32,blue:0.42),Color(red:0.18,green:0.2,blue:0.26)],startPoint:.top,endPoint:.bottom)
                        .overlay(Image(systemName:"person.fill").font(.system(size:46)).foregroundStyle(.white.opacity(0.35)).offset(y:12))
                } else if let frame = mirror.frame {
                    // Flipped left to right, like a mirror.
                    Image(decorative:frame,scale:1)
                        .resizable().interpolation(.medium).scaledToFill()
                        .scaleEffect(x:-1,y:1)
                        .frame(width:NotchGeometry.mirrorSize.width,height:NotchGeometry.mirrorSize.height)
                        .clipped()
                        .transition(.opacity)
                        .onAppear {mirror.record("showing the camera picture")}
                } else {
                    waiting
                }
            case .off,.starting:
                waiting
            case .denied:
                VStack(spacing:6) {
                    Text("Camera access is off").font(.system(size:11,weight:.semibold))
                    Button("Open Privacy Settings…") {
                        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                    }
                    .buttonStyle(.link).font(.system(size:10.5))
                }
                .foregroundStyle(foreground)
            case .unavailable:
                Label("No camera found",systemImage:"video.slash").font(.system(size:11,weight:.medium)).foregroundStyle(foreground.opacity(0.7))
            }
        }
        .frame(width:NotchGeometry.mirrorSize.width,height:NotchGeometry.mirrorSize.height)
        .clipShape(RoundedRectangle(cornerRadius:18,style:.continuous))
        .animation(.easeInOut(duration:0.35),value:mirror.status)
        .animation(.easeInOut(duration:0.35),value:mirror.frame == nil)
        .accessibilityLabel("Mirror")
    }

    /// A quiet placeholder while the camera wakes (about half a second); the picture fades in over it.
    private var waiting: some View {
        Image(systemName:"web.camera").font(.system(size:22,weight:.medium))
            .foregroundStyle(foreground.opacity(0.22))
    }
}

/// macOS shows its own Now Playing live activity in the menu bar (System Settings → Menu Bar →
/// Live Activities → Now Playing). It repeats what the notch shows, so Overhead turns it off while
/// it runs and puts the setting back on quit.
enum SystemNowPlayingActivity {
    private static let domain = "com.apple.liveactivitiesd" as CFString
    private static let key = "AppAuthorizationRecords" as CFString
    private static let client = "com.apple.MediaRemoteUIService"
    /// Overhead's copy of the setting from before it changed it: "on", "off" or "unset".
    static let savedKey = "savedNowPlayingActivity"

    static var enabled: Bool { UserDefaults.standard.object(forKey:"hideSystemNowPlaying") as? Bool ?? true }
    /// Only the installed app changes the system setting; test builds never do.
    private static var allowed: Bool { Bundle.main.bundleIdentifier == "local.finch.desktop" }

    /// Shown (true), hidden (false), or never changed (nil, which macOS treats as shown).
    static var current: Bool? {
        (CFPreferencesCopyAppValue(key,domain) as? [String:Any])?[client] as? Bool
    }

    private static func set(_ value: Bool?) {
        var records = (CFPreferencesCopyAppValue(key,domain) as? [String:Any]) ?? [:]
        records[client] = value
        CFPreferencesSetAppValue(key,records.isEmpty ? nil : records as CFDictionary,domain)
        CFPreferencesAppSynchronize(domain)
    }

    /// Follows the setting: hides the activity, or puts the user's own choice back.
    static func apply() { enabled ? hide() : restore() }

    static func hide() {
        guard allowed else {return}
        let defaults = UserDefaults.standard
        // Remembered once, so a crash before quitting doesn't lose the user's own choice.
        if defaults.string(forKey:savedKey) == nil {
            defaults.set(current.map {$0 ? "on" : "off"} ?? "unset",forKey:savedKey)
        }
        if current != false {set(false)}
    }

    static func restore() {
        guard allowed else {return}
        let defaults = UserDefaults.standard
        guard let saved = defaults.string(forKey:savedKey) else {return}
        set(saved == "unset" ? nil : saved == "on")
        defaults.removeObject(forKey:savedKey)
    }
}

/// Watches the class-wide Center Stage switch (`AVCaptureDevice.isCenterStageEnabled`), which the
/// menu bar's Video Effects can flip at any time in cooperative mode.
final class CenterStageObserver: NSObject {
    private var handler: ((Bool) -> Void)?
    private var watching = false

    func start(_ handler: @escaping (Bool) -> Void) {
        self.handler = handler
        guard !watching else {return}
        watching = true
        (AVCaptureDevice.self as AnyObject).addObserver(self,forKeyPath:"centerStageEnabled",options:[.new],context:nil)
    }

    override func observeValue(forKeyPath keyPath: String?,of object: Any?,change: [NSKeyValueChangeKey:Any]?,context: UnsafeMutableRawPointer?) {
        let enabled = AVCaptureDevice.isCenterStageEnabled
        DispatchQueue.main.async {self.handler?(enabled)}
    }
}
