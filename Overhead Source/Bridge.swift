import Foundation

enum BrowserBridge {
    static let root = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Finch/Browser")
    static func save(_ name:String,_ data:Data) throws {
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try data.write(to:root.appendingPathComponent(name),options:.atomic)
    }
    static func recent(_ name:String,seconds:Double) -> Data? {
        let file = root.appendingPathComponent(name)
        guard let date = (try? file.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate,
              Date().timeIntervalSince(date) < seconds else { return nil }
        return try? Data(contentsOf:file)
    }
    static func state() -> [String:Any]? {
        guard let d = recent("state",seconds:8) else {return nil}
        return (try? JSONSerialization.jsonObject(with:d)) as? [String:Any]
    }
    static func track() -> Track? {
        guard let s = state(), let title = s["title"] as? String else {return nil}
        return Track(title:title,artist:s["artist"] as? String ?? "",album:s["album"] as? String ?? "",source:"Browser",position:s["position"] as? Double ?? 0,duration:s["duration"] as? Double ?? 0,playing:s["playing"] as? Bool ?? false)
    }
    static func send(_ action:String,position:Double = 0) {
        guard let tab = state()?["tab"] as? Int else {return}
        let cmd:[String:Any] = ["action":action,"position":position,"tab":tab]
        if let d = try? JSONSerialization.data(withJSONObject:cmd) { try? save("command",d) }
    }
    static func read(_ n:Int) -> Data? {
        var buffer = Data()
        while buffer.count < n {
            let chunk = FileHandle.standardInput.readData(ofLength:n-buffer.count)
            guard !chunk.isEmpty else {return nil}; buffer.append(chunk)
        }
        return buffer
    }
    static func run() {
        while let header = read(4) {
            let length = header.withUnsafeBytes { Int(UInt32(littleEndian:$0.loadUnaligned(as:UInt32.self))) }
            guard length > 0,length <= 65536,let data = read(length) else {return}
            guard let obj = try? JSONSerialization.jsonObject(with:data) as? [String:Any], obj["tab"] is Int, obj["title"] is String else {continue}
            try? save("state",data)
            let url = root.appendingPathComponent("command")
            if let d = recent("command",seconds:5) {
                try? FileManager.default.removeItem(at:url)
                var count = UInt32(d.count).littleEndian
                FileHandle.standardOutput.write(Data(bytes:&count,count:4))
                FileHandle.standardOutput.write(d)
            }
        }
    }
}
