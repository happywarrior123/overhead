import AppKit
import CoreAudio
import AudioToolbox
import Darwin

/// Takes over the volume and brightness keys while Overhead shows its own overlays, so the macOS
/// pop-ups stay hidden: the key press is consumed and Overhead changes the level itself. Its own
/// overlay then appears from the usual volume and brightness monitoring.
///
/// Needs Accessibility access. Without it, or for an output whose volume can't be set (HDMI and
/// some USB devices), the keys pass through to macOS unchanged.
enum MediaKeys {
    private static var tap: CFMachPort?
    /// True while Overhead's key handler is installed (it needs Accessibility access).
    static var isActive: Bool {tap.map {CGEvent.tapIsEnabled(tap:$0)} ?? false}
    private static var source: CFRunLoopSource?

    // NX_KEYTYPE values for system-defined media key events.
    private static let soundUp = 0, soundDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7

    /// The keys are handled on their own thread, so a busy or stalled main thread (drawing, a slow
    /// AppleScript reply) never delays them. If the whole app hangs, macOS switches the handler off
    /// after about a second and the keys go back to macOS; it's switched on again on recovery.
    private static var thread: Thread?

    static func start() {
        guard tap == nil else {return}
        let mask = CGEventMask(1 << 14) // NX_SYSDEFINED
        guard let port = CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,
                                           eventsOfInterest:mask,callback:{ _,type,event,_ in
            MediaKeys.handle(type,event)
        },userInfo:nil) else {return}
        tap = port
        let source = CFMachPortCreateRunLoopSource(nil,port,0)
        self.source = source
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(),source,.commonModes)
            CGEvent.tapEnable(tap:port,enable:true)
            CFRunLoopRun()
        }
        thread.name = "Overhead media keys"
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
    }

    /// macOS's "Play feedback when volume is changed" (Sound settings). Shift flips it for one
    /// press, as in macOS.
    private static func playsFeedback(shift: Bool) -> Bool {
        let on = UserDefaults(suiteName:UserDefaults.globalDomain)?.object(forKey:"com.apple.sound.beep.feedback") as? Int == 1
        return on != shift
    }

    private static let feedbackSound: NSSound? = {
        let url = URL(fileURLWithPath:"/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff")
        return NSSound(contentsOf:url,byReference:true)
    }()

    private static func handle(_ type: CGEventType,_ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap {CGEvent.tapEnable(tap:tap,enable:true)}
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue == 14,let ns = NSEvent(cgEvent:event),ns.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }
        let key = Int((ns.data1 & 0xFFFF0000) >> 16)
        let down = (ns.data1 & 0xFF00) >> 8 == 0x0A
        let flags = ns.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Option alone opens Sound or Displays settings: leave that to macOS.
        if flags.contains(.option) && !flags.contains(.shift) {return Unmanaged.passUnretained(event)}
        let fine = flags.contains(.option) && flags.contains(.shift)
        let defaults = UserDefaults.standard
        guard defaults.object(forKey:"replaceSystemHUD") as? Bool ?? true else {return Unmanaged.passUnretained(event)}

        switch key {
        case soundUp,soundDown,mute:
            guard defaults.object(forKey:"volumeOverlay") as? Bool ?? true,SystemVolume.canSet else {break}
            if down {
                if key == mute {SystemVolume.toggleMute()}
                else {SystemVolume.step(up:key == soundUp,fine:fine)}
            } else if key != mute,playsFeedback(shift:flags.contains(.shift) && !flags.contains(.option)) {
                DispatchQueue.main.async {feedbackSound?.stop();feedbackSound?.play()}
            }
            return nil
        case brightnessUp,brightnessDown:
            guard defaults.object(forKey:"brightnessOverlay") as? Bool ?? true,BuiltInBrightness.available else {break}
            BrightnessIntent.noteKey()
            if down {BuiltInBrightness.step(up:key == brightnessUp,fine:fine)}
            return nil
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }
}

/// The default output's volume, in the same 1/16 steps as the volume keys (1/64 with Option-Shift).
enum SystemVolume {
    private static let scope = kAudioObjectPropertyScopeOutput
    private static var device: AudioDeviceID {OutputState().id}

    static var canSet: Bool {
        let id = device
        guard id != 0 else {return false}
        var address = audioAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume,scope)
        var settable: DarwinBoolean = false
        return AudioObjectHasProperty(id,&address) &&
            AudioObjectIsPropertySettable(id,&address,&settable) == noErr && settable.boolValue
    }

    static func step(up: Bool,fine: Bool) {
        let state = OutputState()
        let steps: Float = fine ? 64 : 16
        let current = state.volume ?? 0
        var target = ((current * steps).rounded() + (up ? 1 : -1)) / steps
        target = min(1,max(0,target))
        if up && state.muted {
            // Like macOS: the first press while muted unmutes at the current level.
            setMute(false,on:state.id)
            if current > 0 {return}
        }
        set(target,on:state.id)
        if target == 0 {setMute(true,on:state.id)}
        else if state.muted {setMute(false,on:state.id)}
    }

    /// Sets the volume directly (dragging the slider); 0 mutes, anything above unmutes.
    static func set(level: Float) {
        let state = OutputState()
        guard state.id != 0 else {return}
        let value = min(1,max(0,level))
        set(value,on:state.id)
        if value <= 0.001 {
            if !state.muted {setMute(true,on:state.id)}
        } else if state.muted {
            setMute(false,on:state.id)
        }
    }

    static func toggleMute() {
        let state = OutputState()
        setMute(!state.muted,on:state.id)
    }

    private static func set(_ volume: Float,on id: AudioDeviceID) {
        var address = audioAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume,scope)
        var value = volume
        AudioObjectSetPropertyData(id,&address,0,nil,UInt32(MemoryLayout<Float32>.size),&value)
    }

    private static func setMute(_ muted: Bool,on id: AudioDeviceID) {
        var address = audioAddress(kAudioDevicePropertyMute,scope)
        guard AudioObjectHasProperty(id,&address) else {return}
        var value: UInt32 = muted ? 1 : 0
        AudioObjectSetPropertyData(id,&address,0,nil,UInt32(MemoryLayout<UInt32>.size),&value)
    }
}

/// The built-in display's brightness, stepped like the brightness keys and eased between levels
/// the way macOS does.
enum BuiltInBrightness {
    private typealias Get = @convention(c) (CGDirectDisplayID,UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID,Float) -> Int32
    private static let framework = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",RTLD_LAZY | RTLD_LOCAL)
    private static let getter: Get? = framework.flatMap {dlsym($0,"DisplayServicesGetBrightness")}.map {unsafeBitCast($0,to:Get.self)}
    private static let setter: Set? = framework.flatMap {dlsym($0,"DisplayServicesSetBrightness")}.map {unsafeBitCast($0,to:Set.self)}
    private static var ramp: DispatchSourceTimer?
    private static var goal: Float?
    private static let rampQueue = DispatchQueue(label:"overhead.brightness.ramp",qos:.userInteractive)

    private static var display: CGDirectDisplayID? {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating:0,count:16)
        guard CGGetActiveDisplayList(16,&ids,&count) == .success else {return nil}
        return ids.prefix(Int(count)).first {CGDisplayIsBuiltin($0) != 0}
    }

    static var available: Bool {
        guard setter != nil,let display,CGDisplayIsAsleep(display) == 0 else {return false}
        return read(display) != nil
    }

    private static func read(_ display: CGDirectDisplayID) -> Float? {
        var value: Float = 0
        guard let getter,getter(display,&value) == 0 else {return nil}
        return value
    }

    /// The built-in display's brightness now (0…1).
    static var current: Float? {display.flatMap(read)}

    /// Sets the brightness directly (dragging the slider), stopping any eased step in progress.
    static func set(_ value: Float) {
        rampQueue.async {
            ramp?.cancel()
            ramp = nil
            goal = nil
            guard let display,let setter else {return}
            _ = setter(display,min(1,max(0,value)))
        }
    }

    /// Steps from the level the last press was heading to, so quick presses add up, and eases
    /// there over 160 ms on a background queue.
    static func step(up: Bool,fine: Bool) {
        rampQueue.async {
            guard let display,let setter,let current = read(display) else {return}
            let steps: Float = fine ? 64 : 16
            let base = goal ?? current
            let target = min(1,max(0,((base * steps).rounded() + (up ? 1 : -1)) / steps))
            goal = target
            ramp?.cancel()
            let start = current
            let began = CACurrentMediaTime()
            let length = 0.16
            let timer = DispatchSource.makeTimerSource(queue:rampQueue)
            timer.schedule(deadline:.now(),repeating:.milliseconds(16),leeway:.milliseconds(2))
            timer.setEventHandler {
                let t = min(1,(CACurrentMediaTime() - began) / length)
                let eased = Float(1 - pow(1 - t,3))
                _ = setter(display,start + (target - start) * eased)
                if t >= 1 {
                    timer.cancel()
                    ramp = nil
                    goal = nil
                }
            }
            ramp = timer
            timer.resume()
        }
    }
}
