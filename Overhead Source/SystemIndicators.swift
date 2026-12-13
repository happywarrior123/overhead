import AppKit
import AudioToolbox
import CoreAudio
import CoreGraphics
import Darwin
import SwiftUI

struct NotchIndicator: Equatable {
    enum Kind {
        case general, brightness, volume, charger, output, accessory, listeningMode, focus

        var isSensory: Bool {self == .volume || self == .brightness}

        var focusPreference: String? {
            switch self {
            case .volume, .brightness: "focusAllowSensory"
            case .charger: "focusAllowBattery"
            case .accessory, .output, .listeningMode: "focusAllowAccessories"
            case .general, .focus: nil
            }
        }
    }
    var label: String
    let icon: String
    var level: Int? = nil
    var kind = Kind.general
    var compact = false
    var previousLevel: Int? = nil

    var description: String {
        guard let level else { return label }
        return "\(label) \(level)%"
    }

    static func percent(_ level: Float) -> Int {
        Int((min(1, max(0, level)) * 100).rounded())
    }
}

/// A percentage whose digits roll like separate wheels (hundreds, tens and ones), each turning
/// to its new digit. Leading zeros fade out so "7%" doesn't read as "007%".
/// Copies the 0.19.4 shared percentage setting into the per-level ones, once.
enum LevelPercentMigration {
    static func run(_ defaults: UserDefaults = .standard) {
        guard let shared = defaults.object(forKey:"levelPercent") as? Bool else {return}
        for key in ["brightnessPercent","volumePercent"] where defaults.object(forKey:key) == nil {
            defaults.set(shared,forKey:key)
        }
        defaults.removeObject(forKey:"levelPercent")
    }
}

struct RollingPercent: View {
    let value: Int
    var size: CGFloat = 10
    var weight: Font.Weight = .medium
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clamped: Int {min(100,max(0,value))}

    var body: some View {
        HStack(spacing:0) {
            wheel(clamped / 100,shown:clamped >= 100)
            wheel(clamped / 10 % 10,shown:clamped >= 10)
            wheel(clamped % 10,shown:true)
            Text("%").font(.system(size:size,weight:weight))
        }
        .fixedSize()
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("\(clamped) percent")
    }

    private func wheel(_ digit: Int,shown: Bool) -> some View {
        DigitWheel(digit:digit,size:size,weight:weight)
            .opacity(shown ? 1 : 0)
            .frame(width:shown ? nil : 0,alignment:.trailing)
            .clipped()
            .animation(reduceMotion ? nil : .spring(response:0.42,dampingFraction:0.82),value:digit)
            .animation(reduceMotion ? nil : .easeOut(duration:0.2),value:shown)
    }
}

/// One digit column: 0–9 stacked vertically, scrolled so `digit` sits in the window.
private struct DigitWheel: View {
    let digit: Int
    let size: CGFloat
    let weight: Font.Weight

    var body: some View {
        let line = size * 1.25
        // An invisible "0" sizes the window to one digit; the column scrolls inside it.
        Text("0").font(.system(size:size,weight:weight).monospacedDigit()).opacity(0)
            .frame(height:line)
            .overlay(alignment:.top) {
                VStack(spacing:0) {
                    ForEach(0..<10,id:\.self) { n in
                        Text("\(n)").font(.system(size:size,weight:weight).monospacedDigit()).frame(height:line)
                    }
                }
                .offset(y:-CGFloat(digit) * line)
            }
            .mask {
                // Soft top and bottom edges, like digits turning on a drum.
                LinearGradient(stops:[.init(color:.clear,location:0),.init(color:.black,location:0.2),
                                      .init(color:.black,location:0.8),.init(color:.clear,location:1)],
                               startPoint:.top,endPoint:.bottom)
            }
    }
}

/// How a pop-up splits across the closed notch: the icon and an optional name left of the camera,
/// and the text or level right of it.
struct NotchStatusSides {
    static let iconWidth: CGFloat = 16
    static let outerInset: CGFloat = 10, innerInset: CGFloat = 8
    var leading: String?
    var trailing: String?
    /// Width of the level bar and percentage, when the pop-up shows a level.
    var levelWidth: CGFloat?

    init(_ indicator: NotchIndicator,defaults: UserDefaults = .standard) {
        if indicator.level != nil {
            let percent = defaults.object(forKey:indicator.kind == .brightness ? "brightnessPercent" : "volumePercent") as? Bool ?? true
            if indicator.compact {
                levelWidth = percent ? 27 : 40
            } else {
                levelWidth = (percent ? 55 + 7 + 27 : 82)
                if defaults.string(forKey:"overlayLabel") == "Name" {leading = indicator.label}
            }
        } else if indicator.kind == .accessory,indicator.label.hasSuffix(" connected") {
            leading = String(indicator.label.dropLast(" connected".count))
            trailing = "Connected"
        } else if indicator.kind == .charger,indicator.label.contains(" · ") {
            var parts = indicator.label.components(separatedBy:" · ")
            leading = parts.removeFirst()
            trailing = parts.joined(separator:" · ")
        } else {
            trailing = indicator.label
        }
    }
}

struct IndicatorView: View {
    enum Part {case all, leading, trailing}
    let indicator: NotchIndicator
    var foreground: Color = .white
    var defaultShowName = false
    var accent: Color?
    /// Dragging or scrolling the bar: the new level (0…1), and whether the drag ended.
    var onScrub: ((Double,Bool) -> Void)? = nil
    /// In the closed notch the pop-up is split: icon left of the camera, the rest right of it.
    var part = Part.all
    @AppStorage("overlayLabel") private var label = "Automatic"
    @AppStorage("brightnessPercent") private var brightnessPercent = true
    @AppStorage("volumePercent") private var volumePercent = true
    @AppStorage("spatialAccessoryGlyph") private var spatialGlyph = false
    private var showsPercent: Bool {indicator.kind == .brightness ? brightnessPercent : volumePercent}

    var body: some View {
        switch part {
        case .all: whole
        case .leading: leadingSide
        case .trailing: trailingSide
        }
    }

    private var leadingSide: some View {
        let sides = NotchStatusSides(indicator)
        return HStack(spacing:6) {
            AccessoryGlyph(symbol:indicator.icon,spatial:spatialGlyph,size:11,fallback:foreground)
                .font(.system(size:11,weight:.semibold))
                .frame(width:NotchStatusSides.iconWidth)
            if let leading = sides.leading {Text(leading).lineLimit(1).truncationMode(.middle)}
        }
        .font(.system(size:10,weight:.medium))
        .foregroundStyle(foreground)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(indicator.description)
    }

    @ViewBuilder private var trailingSide: some View {
        if indicator.level != nil {
            levelOnly
        } else {
            Text(NotchStatusSides(indicator).trailing ?? indicator.label)
                .lineLimit(1)
                .font(.system(size:10,weight:.medium))
                .foregroundStyle(foreground.opacity(0.9))
                .accessibilityHidden(true)
        }
    }

    /// The bar and percentage, without the icon or name.
    @ViewBuilder private var levelOnly: some View {
        if let level = indicator.level {
            HStack(spacing:7) {
                if indicator.compact,showsPercent {
                    RollingPercent(value:level)
                } else {
                    bar(level)
                    if showsPercent {RollingPercent(value:level).frame(minWidth:27,alignment:.trailing)}
                }
            }
            .font(.system(size:10,weight:.medium))
            .foregroundStyle(foreground)
            .accessibilityHidden(true)
        }
    }

    private func bar(_ level: Int) -> some View {
        GeometryReader { proxy in
            ZStack(alignment:.leading) {
                Capsule().fill(foreground.opacity(0.2))
                Capsule().fill(accent ?? foreground.opacity(0.8)).frame(width:proxy.size.width * CGFloat(level)/100)
            }
        }
        .frame(width:indicator.compact ? 40 : (showsPercent ? 55 : 82),height:4)
        .animation(.spring(response:0.3,dampingFraction:0.9),value:level)
        .overlay {
            // A taller grab area than the thin bar.
            if let onScrub,indicator.kind.isSensory {
                MouseScrubArea(onChange:{onScrub($0,false)},onEnd:{onScrub($0,true)},
                               onScroll:{onScrub(min(1,max(0,Double(level)/100 + $0)),false);onScrub(min(1,max(0,Double(level)/100 + $0)),true)})
                    .frame(height:18)
            }
        }
    }

    private var whole: some View {
        HStack(spacing:7) {
            Image(systemName:indicator.icon).font(.system(size:10,weight:.semibold))
            if let level = indicator.level,indicator.compact,showsPercent {
                RollingPercent(value:level)
            } else if let level = indicator.level {
                if !indicator.compact,label == "Name" || (label == "Automatic" && defaultShowName) {Text(indicator.label)}
                GeometryReader { proxy in
                    ZStack(alignment:.leading) {
                        Capsule().fill(foreground.opacity(0.2))
                        Capsule().fill(accent ?? foreground.opacity(0.8)).frame(width:proxy.size.width * CGFloat(level)/100)
                    }
                }
                .frame(width:indicator.compact ? 40 : (showsPercent ? 55 : 82),height:4)
                .animation(.spring(response:0.3,dampingFraction:0.9),value:level)
                .overlay {
                    // A taller grab area than the thin bar.
                    if let onScrub,indicator.kind.isSensory {
                        MouseScrubArea(onChange:{onScrub($0,false)},onEnd:{onScrub($0,true)},
                                       onScroll:{onScrub(min(1,max(0,Double(level)/100 + $0)),false);onScrub(min(1,max(0,Double(level)/100 + $0)),true)})
                            .frame(height:18)
                    }
                }
                if showsPercent {RollingPercent(value:level).frame(minWidth:27,alignment:.trailing)}
            } else {
                Text(indicator.label).lineLimit(1)
            }
        }
        .font(.system(size:10,weight:.medium))
        .foregroundStyle(foreground)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(indicator.description)
    }
}

final class SystemIndicators {
    var emit: ((NotchIndicator) -> Void)?
    var outputChanged: ((OutputState) -> Void)?
    var audioChanged: (() -> Void)?
    var listeningModeChanged: ((HeadphoneListeningMode?) -> Void)?
    private var listeners: [(AudioDeviceID,AudioObjectPropertyAddress)] = []
    private let system = AudioDeviceID(kAudioObjectSystemObject)
    private var currentOutput: OutputState?
    private var listeningMode: HeadphoneListeningMode?
    private var pendingAudioRefresh = false
    private var refreshOutputDevices = false
    private var bluetoothOutputs = Set<AudioDeviceID>()
    private lazy var audioListener: AudioObjectPropertyListenerBlock = { [weak self] count,addresses in
        if UnsafeBufferPointer(start:addresses,count:Int(count)).contains(where:{
            $0.mSelector == kAudioHardwarePropertyDevices
        }) {
            self?.refreshOutputDevices = true
        }
        self?.scheduleAudioRefresh()
    }
    private let brightness = DisplayBrightness()

    func start() {
        guard listeners.isEmpty else { return }
        listen(system, audioAddress(kAudioHardwarePropertyDefaultOutputDevice))
        listen(system, audioAddress(kAudioHardwarePropertyDefaultSystemOutputDevice))
        listen(system, audioAddress(kAudioHardwarePropertyDevices))
        bluetoothOutputs = Set(outputs().map(\.id).filter(isBluetoothOutput))
        refreshAudio()
        brightness.emit = { [weak self] in self?.emit?($0) }
        brightness.start()
    }

    deinit {
        for (device,var address) in listeners {
            AudioObjectRemovePropertyListenerBlock(device,&address,.main,audioListener)
        }
    }

    private func listen(_ id: AudioDeviceID, _ property: AudioObjectPropertyAddress) {
        var address = property
        guard AudioObjectHasProperty(id,&address),
              AudioObjectAddPropertyListenerBlock(id,&address,.main,audioListener) == noErr else {return}
        listeners.append((id,address))
    }

    private func scheduleAudioRefresh() {
        guard !pendingAudioRefresh else {return}
        pendingAudioRefresh = true
        DispatchQueue.main.async { [weak self] in
            guard let self else {return}
            self.pendingAudioRefresh = false
            self.refreshAudio()
            if self.refreshOutputDevices {
                self.refreshOutputDevices = false
                self.refreshBluetoothOutputs()
            }
        }
    }

    private func refreshBluetoothOutputs() {
        let devices = outputs().filter {isBluetoothOutput($0.id)}
        let connected = devices.first {!bluetoothOutputs.contains($0.id)}
        bluetoothOutputs = Set(devices.map(\.id))
        if let connected {
            emit?(NotchIndicator(label:connected.name+" connected",icon:outputGlyph(for:connected.name),kind:.accessory))
        }
    }

    /// macOS doesn't announce listening mode changes, so while AirPods are the output the mode is
    /// read every second (Desk.tick) and a change shows the listening mode pop-up.
    func pollListeningMode() {
        guard let output = currentOutput,output.name.localizedCaseInsensitiveContains("airpods") else {return}
        let next = HeadphoneListeningMode.read(name:output.name)
        guard next != listeningMode else {return}
        listeningModeChanged?(next)
        if listeningMode != nil,let next {
            emit?(NotchIndicator(label:next.rawValue,icon:outputGlyph(for:output.name),kind:.listeningMode))
        }
        listeningMode = next
    }

    private func refreshAudio() {
        defer {audioChanged?()}
        let output = OutputState()
        let previous = currentOutput
        currentOutput = output
        let nextMode = HeadphoneListeningMode.read(name:output.name)
        if listeningMode != nextMode {
            listeningModeChanged?(nextMode)
            if previous?.id == output.id,let nextMode {
                emit?(NotchIndicator(label:nextMode.rawValue,icon:outputGlyph(for:output.name),kind:.listeningMode))
            }
            listeningMode = nextMode
        }
        if previous?.id != output.id {
            outputChanged?(output)
            for (device,var address) in listeners where device != system {
                AudioObjectRemovePropertyListenerBlock(device,&address,.main,audioListener)
            }
            listeners.removeAll { $0.0 != system }
            if output.id != 0 {
                for address in OutputState.observedProperties {listen(output.id,address)}
                if previous != nil, !output.name.isEmpty {
                    emit?(NotchIndicator(label:output.name,icon:outputGlyph(for:output.name),kind:.output))
                }
            }
            return
        }
        guard let previous else {return}
        let priorLevel = previous.muted ? 0 : previous.volume.map(NotchIndicator.percent)
        if output.muted && !previous.muted {
            emit?(NotchIndicator(label:"Muted",icon:volumeIcon(level:0,muted:true,output:output.name),kind:.volume,previousLevel:priorLevel))
        } else if !output.muted, let volume = output.volume {
            let level = NotchIndicator.percent(volume)
            guard previous.muted || previous.volume.map(NotchIndicator.percent) != level else {return}
            emit?(NotchIndicator(label:"Volume",icon:level == 0 && !output.name.localizedCaseInsensitiveContains("airpods") ? "speaker.fill" : volumeIcon(level:level,output:output.name),
                                 level:level,kind:.volume,previousLevel:priorLevel))
        }
    }
}

/// Tells brightness changes you make (brightness keys, or dragging the Control Center slider)
/// from the ones macOS makes itself: dimming after inactivity, brightening when you come back, and
/// ambient light adjustments.
enum BrightnessIntent {
    private static var lastKey = Date.distantPast
    private static var monitors: [Any] = []

    /// Told about anything that may change the brightness soon (a brightness key, or a mouse press
    /// that could start dragging a brightness slider), so sampling speeds up just for then.
    static var onActivity: (() -> Void)?

    /// Called when Overhead handles a brightness key itself (the event never reaches the monitors).
    static func noteKey() {lastKey = Date();onActivity?()}

    static func start() {
        guard monitors.isEmpty else {return}
        let watch: (NSEvent) -> Void = { event in
            // Brightness keys arrive as system-defined media key events (subtype 8, key 2 or 3).
            guard event.subtype.rawValue == 8 else {return}
            let key = (event.data1 & 0xFFFF0000) >> 16
            if key == 2 || key == 3 {lastKey = Date();onActivity?()}
        }
        // A click may start dragging Control Center's brightness slider.
        if let mouse = NSEvent.addGlobalMonitorForEvents(matching:.leftMouseDown,handler:{ _ in onActivity?() }) {monitors.append(mouse)}
        if let global = NSEvent.addGlobalMonitorForEvents(matching:.systemDefined,handler:watch) {monitors.append(global)}
        if let local = NSEvent.addLocalMonitorForEvents(matching:.systemDefined,handler:{watch($0);return $0}) {monitors.append(local)}
    }

    /// Call on the main thread when the brightness changes.
    static var isFromUser: Bool {
        // Key repeats keep this fresh while a key is held; macOS finishes its fade just after.
        if Date().timeIntervalSince(lastKey) < 1.0 {return true}
        // Dragging the Control Center slider (or a display utility's) holds the mouse button down.
        return NSEvent.pressedMouseButtons != 0
    }
}

final class DisplayBrightness {
    typealias Read = @convention(c) (CGDirectDisplayID,UnsafeMutablePointer<Float>) -> Int32
    var emit: ((NotchIndicator) -> Void)?
    private let queue = DispatchQueue(label:"overhead.brightness",qos:.utility)
    private var timer: DispatchSourceTimer?
    private let framework = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",RTLD_LAZY | RTLD_LOCAL)
    private var previousDisplay: CGDirectDisplayID = 0
    private var previousLevel: Int?

    func start() {
        guard let framework, let symbol = dlsym(framework,"DisplayServicesGetBrightness"), timer == nil else {return}
        BrightnessIntent.start()
        let read = unsafeBitCast(symbol,to:Read.self)
        let timer = DispatchSource.makeTimerSource(queue:queue)
        timer.setEventHandler { [weak self] in self?.sample(read) }
        self.timer = timer
        schedule(fast:false)
        timer.resume()
        BrightnessIntent.onActivity = { [weak self] in self?.queue.async {self?.boost()} }
    }

    /// Brightness has no public change notification, so it's sampled: every 40 ms for a moment
    /// after a brightness key, a click (which may drag a slider) or a change (so the pop-up follows
    /// smoothly), and once a second otherwise, which keeps idle wakeups low.
    private var fastUntil: TimeInterval = 0
    private var fast = false

    private func schedule(fast: Bool) {
        self.fast = fast
        timer?.schedule(deadline:.now(),repeating:fast ? .milliseconds(40) : .seconds(1),
                        leeway:fast ? .milliseconds(10) : .milliseconds(250))
    }

    private func boost() {
        fastUntil = ProcessInfo.processInfo.systemUptime + 1.5
        if !fast {schedule(fast:true)}
    }

    private func sample(_ read: Read) {
        if fast && ProcessInfo.processInfo.systemUptime > fastUntil {schedule(fast:false)}
        let primary = CGMainDisplayID()
        var display = primary
        if CGDisplayIsBuiltin(primary) == 0 {
            var active = [CGDirectDisplayID](repeating:0,count:16)
            var count: UInt32 = 0
            guard CGGetActiveDisplayList(UInt32(active.count),&active,&count) == .success,
                  let builtIn = active.prefix(Int(count)).first(where:{CGDisplayIsBuiltin($0) != 0}) else {previousLevel = nil;return}
            display = builtIn
        }
        guard CGDisplayIsAsleep(display) == 0 else {previousLevel = nil;return}
        var brightness: Float = 0
        guard read(display,&brightness) == 0, brightness.isFinite, (0...1).contains(brightness) else {return}
        let level = NotchIndicator.percent(brightness)
        defer {previousLevel = level;previousDisplay = display}
        guard display == previousDisplay, let previousLevel, previousLevel != level else {return}
        boost()
        DispatchQueue.main.async { [weak self] in
            guard BrightnessIntent.isFromUser else {return}
            self?.emit?(NotchIndicator(label:"Brightness",icon:"sun.max.fill",level:level,kind:.brightness,previousLevel:previousLevel))
        }
    }

    deinit {
        timer?.cancel()
        if let framework {dlclose(framework)}
    }
}
