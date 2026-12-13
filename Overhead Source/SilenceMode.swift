import AppKit
import CoreAudio

final class SilenceMode {
    private struct Control: Codable {
        let selector: AudioObjectPropertySelector
        let element: AudioObjectPropertyElement
        let original: UInt32

        var address: AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector:selector,mScope:kAudioObjectPropertyScopeOutput,mElement:element)
        }
        var silent: UInt32 { selector == kAudioDevicePropertyMute ? 1 : 0 }

        func write(_ value: UInt32,to device: AudioDeviceID) -> Bool {
            var property = address
            var bits = value
            return AudioObjectSetPropertyData(device,&property,0,nil,4,&bits) == noErr
        }

        func read(from device: AudioDeviceID) -> UInt32? {
            SilenceMode.read(device,address,initial:UInt32(0))
        }
    }

    private static let journalKey = "silenceAudioRecovery"
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private var original: [String:[Control]]

    init() {
        let saved = UserDefaults.standard.data(forKey:Self.journalKey)
        original = saved.flatMap { try? JSONDecoder().decode([String:[Control]].self,from:$0) } ?? [:]
    }

    func apply() -> Bool {
        let routes = [kAudioHardwarePropertyDefaultOutputDevice,kAudioHardwarePropertyDefaultSystemOutputDevice]
        let devices = Set(routes.compactMap {
            Self.read(Self.system,audioAddress($0),initial:AudioDeviceID(0))
        }.filter { $0 != kAudioObjectUnknown })
        return !devices.isEmpty && devices.allSatisfy(silence)
    }

    @discardableResult
    func restore() -> Bool {
        guard !original.isEmpty else {return true}
        for output in outputs() {
            guard let uid = Self.uid(for:output.id),let saved = original[uid] else {continue}
            original[uid] = saved.filter { control in
                guard let current = control.read(from:output.id) else {return true}
                return current == control.silent && current != control.original && !control.write(control.original,to:output.id)
            }
            if original[uid]?.isEmpty == true {original.removeValue(forKey:uid)}
        }
        save()
        return original.isEmpty
    }

    private func silence(_ device: AudioDeviceID) -> Bool {
        guard let uid = Self.uid(for:device) else {return false}
        if original[uid] == nil {
            guard let controls = Self.controls(for:device) else {return false}
            original[uid] = controls
            save()
        }
        guard let controls = original[uid] else {return false}
        return controls.allSatisfy { control in
            control.read(from:device) == control.silent || control.write(control.silent,to:device)
        }
    }

    private func save() {
        let defaults = UserDefaults.standard
        if original.isEmpty {
            defaults.removeObject(forKey:Self.journalKey)
        } else {
            defaults.set(try? JSONEncoder().encode(original),forKey:Self.journalKey)
        }
        // Record the previous device state before changing the global audio settings.
        defaults.synchronize()
    }

    private static func controls(for device: AudioDeviceID) -> [Control]? {
        func control(_ selector: AudioObjectPropertySelector,_ element: AudioObjectPropertyElement) -> Control? {
            var property = audioAddress(selector,kAudioObjectPropertyScopeOutput)
            property.mElement = element
            var writable = DarwinBoolean(false)
            guard AudioObjectIsPropertySettable(device,&property,&writable) == noErr,writable.boolValue,
                  let current = read(device,property,initial:UInt32(0)) else {return nil}
            return Control(selector:selector,element:element,original:current)
        }
        for selector in [kAudioDevicePropertyMute,kAudioDevicePropertyVolumeScalar] {
            if let master = control(selector,kAudioObjectPropertyElementMain) {return [master]}
        }
        let channels = channelCount(for:device)
        guard channels > 0 else {return nil}
        let controls: [Control] = (1...channels).compactMap {
            control(kAudioDevicePropertyMute,$0) ?? control(kAudioDevicePropertyVolumeScalar,$0)
        }
        return controls.count == channels ? controls : nil
    }

    private static func channelCount(for device: AudioDeviceID) -> UInt32 {
        var property = audioAddress(kAudioDevicePropertyStreamConfiguration,kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device,&property,0,nil,&size) == noErr,
              size >= MemoryLayout<AudioBufferList>.size else {return 0}
        let storage = UnsafeMutableRawPointer.allocate(byteCount:Int(size),alignment:MemoryLayout<AudioBufferList>.alignment)
        defer {storage.deallocate()}
        guard AudioObjectGetPropertyData(device,&property,0,nil,&size,storage) == noErr else {return 0}
        let buffers = UnsafeMutableAudioBufferListPointer(storage.assumingMemoryBound(to:AudioBufferList.self))
        return buffers.reduce(0) { $0 + $1.mNumberChannels }
    }

    private static func uid(for device: AudioDeviceID) -> String? {
        let value = read(device,audioAddress(kAudioDevicePropertyDeviceUID),initial:nil as Unmanaged<CFString>?)
        return value.flatMap { $0 }?.takeRetainedValue() as String?
    }

    private static func read<T>(_ device: AudioDeviceID,_ key: AudioObjectPropertyAddress,initial: T) -> T? {
        var property = key
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to:&value) { pointer in
            AudioObjectGetPropertyData(device,&property,0,nil,&size,UnsafeMutableRawPointer(pointer))
        } == noErr ? value : nil
    }
}

final class LockChimes {
    private var observers: [NSObjectProtocol] = []
    private var sound: NSSound?
    private var locked: Bool?

    func start(isSilent: @escaping () -> Bool) {
        let center = DistributedNotificationCenter.default()
        for (event,isLocked) in [("com.apple.screenIsLocked",true),("com.apple.screenIsUnlocked",false)] {
            observers.append(center.addObserver(forName:Notification.Name(event),object:nil,queue:.main) { [weak self] _ in
                self?.receive(locked:isLocked,silent:isSilent())
            })
        }
    }

    private func receive(locked: Bool,silent: Bool) {
        guard self.locked != locked else {return}
        self.locked = locked
        stop()
        let defaults = UserDefaults.standard
        guard !silent,defaults.bool(forKey:locked ? "lockSound" : "unlockSound") else {return}
        play(locked:locked)
    }

    func play(locked: Bool) {
        stop()
        // Lock: the classic iPhone lock click. Unlock: the sound you chose, or the Mac's padlock
        // unlock sound (Glass if a future macOS drops it).
        let file = locked ? (Self.iPhoneLockSound ?? Self.systemSound("Tink")) :
            (Self.customUnlockSound ?? Self.padlockUnlockSound ?? Self.systemSound("Glass"))
        let volume = UserDefaults.standard.object(forKey:"lockSoundVolume") as? Double ?? 0.6
        guard volume > 0 else {return}
        sound = NSSound(contentsOf:file,byReference:true)
        sound?.volume = Float(min(volume,1))
        sound?.play()
    }

    func stop() {
        sound?.stop()
        sound = nil
    }

    private static var soundsFolder: URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Finch/Sounds")
    }

    /// The unlock sound you chose in Settings, kept as Overhead's own copy.
    static var customUnlockSound: URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at:soundsFolder,includingPropertiesForKeys:nil)) ?? []
        return files.first {$0.deletingPathExtension().lastPathComponent == "Unlock"}
    }

    /// Copies a sound file in as the unlock sound. Returns an error message if it can't be used.
    static func setUnlockSound(from source: URL) -> String? {
        guard let sound = NSSound(contentsOf:source,byReference:true),sound.duration > 0 else {
            return "That file isn't a sound Overhead can play."
        }
        guard sound.duration <= 10 else {return "Choose a sound under 10 seconds."}
        let files = FileManager.default
        clearUnlockSound()
        let target = soundsFolder.appendingPathComponent("Unlock").appendingPathExtension(source.pathExtension.lowercased())
        do {
            try files.createDirectory(at:soundsFolder,withIntermediateDirectories:true)
            try files.copyItem(at:source,to:target)
            return nil
        } catch {return error.localizedDescription}
    }

    static func clearUnlockSound() {
        if let current = customUnlockSound {try? FileManager.default.removeItem(at:current)}
    }

    /// The padlock unlock sound from the Mac's security panels (the old System Preferences lock).
    private static var padlockUnlockSound: URL? {
        let url = URL(fileURLWithPath:"/System/Library/Frameworks/SecurityInterface.framework/Versions/A/Resources/unlock.aif")
        return FileManager.default.fileExists(atPath:url.path) ? url : nil
    }

    private static func systemSound(_ name: String) -> URL {
        URL(fileURLWithPath:"/System/Library/Sounds/\(name).aiff")
    }

    /// The iPhone's lock click (iOS `lock.caf`). macOS doesn't include it, but Xcode's iOS
    /// Simulator runtimes do; Overhead keeps its own copy so it still works if the simulator is
    /// removed or not mounted. Nil (Tink plays instead) when neither is available.
    static let iPhoneLockSound: URL? = {
        let files = FileManager.default
        let cached = files.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("Finch/Sounds/iPhone Lock.caf")
        if files.fileExists(atPath:cached.path) {return cached}
        let suffix = "Contents/Resources/RuntimeRoot/System/Library/Audio/UISounds/lock.caf"
        var runtimeFolders = ["/Library/Developer/CoreSimulator/Profiles/Runtimes"]
        let cryptexes = "/private/var/run/com.apple.security.cryptexd/mnt"
        for mount in (try? files.contentsOfDirectory(atPath:cryptexes)) ?? [] where mount.hasPrefix("com.apple.iPhoneOS.SimulatorRuntime") {
            runtimeFolders.append("\(cryptexes)/\(mount)/Library/Developer/CoreSimulator/Profiles/Runtimes")
        }
        for folder in runtimeFolders {
            for runtime in (try? files.contentsOfDirectory(atPath:folder)) ?? [] where runtime.hasSuffix(".simruntime") {
                let source = URL(fileURLWithPath:"\(folder)/\(runtime)/\(suffix)")
                guard files.fileExists(atPath:source.path) else {continue}
                try? files.createDirectory(at:cached.deletingLastPathComponent(),withIntermediateDirectories:true)
                return (try? files.copyItem(at:source,to:cached)) != nil ? cached : source
            }
        }
        return nil
    }()

    deinit {
        for observer in observers {DistributedNotificationCenter.default().removeObserver(observer)}
    }
}
