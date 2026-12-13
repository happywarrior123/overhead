import AppKit
import MediaPlayer
import Darwin

func accessoryReport() -> String {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath:"/usr/sbin/system_profiler")
    process.arguments = ["SPBluetoothDataType","-json","-timeout","5"]
    process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
    do {try process.run()} catch {return error.localizedDescription}
    let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
    guard let json = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
          let controllers = json["SPBluetoothDataType"] as? [[String:Any]] else {return "Bluetooth status unavailable"}
    var items = [String]()
    for controller in controllers {
        for device in controller["device_connected"] as? [[String:[String:Any]]] ?? [] {
            for (name,fields) in device {
                let batteries = fields.keys.sorted().compactMap { key -> String? in
                    guard key.contains("batteryLevel"),let value = fields[key] as? String else {return nil}
                    let label = key.replacingOccurrences(of:"device_batteryLevel",with:"").replacingOccurrences(of:"_",with:" ")
                    return label.isEmpty ? value : label + " " + value
                }
                items.append(([name]+batteries).joined(separator:" · "))
            }
        }
    }
    return items.isEmpty ? "No connected Bluetooth devices reported" : items.joined(separator:"\n")
}
func memoryStatus() -> String {
    var info = mach_task_basic_info(), count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size/MemoryLayout<natural_t>.size)
    let status = withUnsafeMutablePointer(to:&info) { ptr in ptr.withMemoryRebound(to:integer_t.self,capacity:Int(count)){
        task_info(mach_task_self_,task_flavor_t(MACH_TASK_BASIC_INFO),$0,&count)
    }}
    return status == KERN_SUCCESS ? "\(info.resident_size/1048576) MB resident" : "Memory unavailable"
}
final class SystemPlayer {
    var active = false
    var targets = [(MPRemoteCommand,Any)]()
    func publish(_ t:Track,control:@escaping(String)->Void,seek:@escaping(Double)->Void) {
        let center = MPNowPlayingInfoCenter.default()
        if t.source != "Local file" {
            if active {center.playbackState = .stopped;center.nowPlayingInfo = nil;for (c,target) in targets {c.removeTarget(target)};targets = []; active = false}
            return
        }
        if !active {
            active = true;let cmd = MPRemoteCommandCenter.shared()
            for (c,action) in [(cmd.playCommand,"play"),(cmd.pauseCommand,"pause"),(cmd.togglePlayPauseCommand,"toggle")] {
                let target = c.addTarget{_ in DispatchQueue.main.async{control(action)};return .success}
                targets.append((c,target))
            }
            let c = cmd.changePlaybackPositionCommand
            targets.append((c,c.addTarget{event in
                guard let e = event as? MPChangePlaybackPositionCommandEvent else {return .commandFailed}
                DispatchQueue.main.async{seek(e.positionTime)};return .success
            }))
        }
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle:t.title,
            MPMediaItemPropertyMediaType:MPMediaType.music.rawValue,
            MPMediaItemPropertyPlaybackDuration:t.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime:t.position,
            MPNowPlayingInfoPropertyPlaybackRate:t.playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate:1.0
        ]
        center.playbackState = t.playing ? .playing : .paused
    }
}

func cpuSeconds() -> Double {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
    return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
        + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
}
