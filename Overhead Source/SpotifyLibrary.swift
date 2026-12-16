import AppKit
import Combine
import CryptoKit
import Network
import Security

struct SpotifyTrackURI: Equatable {
    let id: String
    var uri: String { "spotify:track:" + id }

    init?(_ value: String) {
        let prefix = "spotify:track:"
        let id = value.hasPrefix(prefix) ? String(value.dropFirst(prefix.count)) : value
        guard id.utf8.count == 22,id.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
        }) else {return nil}
        self.id = id
    }
}

private enum SpotifyError: LocalizedError {
    case clientID, setup, canceled, invalidResponse, http(Int)

    var errorDescription: String? {
        switch self {
        case .clientID: "Enter the Client ID from your Spotify developer app."
        case .setup: "Couldn’t open Spotify authorization. Check the redirect URI or try connecting again."
        case .canceled: "Spotify authorization was canceled or timed out."
        case .invalidResponse: "Spotify returned an incomplete response."
        case .http(401): "Spotify authorization expired. Connect your account again."
        case .http(403): "Spotify denied access. Check the developer app’s authorized users and Premium status."
        case .http(429): "Spotify is limiting requests. Try again in a minute."
        case .http(let status): "Spotify returned an error (HTTP \(status))."
        }
    }
}

// Its state is only read and changed on the main queue; background work (the Keychain) hops back
// to main before touching it, which is what @unchecked Sendable vouches for.
final class SpotifyLibrary: ObservableObject, @unchecked Sendable {
    static let redirect = "http://127.0.0.1:42841/spotify/callback"
    @Published private(set) var connected = false
    @Published private(set) var connecting = false
    @Published private(set) var saving = false
    @Published private(set) var status = ""
    @Published private(set) var liked: Bool?
    @Published private(set) var explicit: Bool?

    private var currentTrack: SpotifyTrackURI?
    private var checkedAt = Date.distantPast
    private var metadataTask: Task<Void,Never>?
    private var saveTask: Task<Void,Never>?
    private var loginTask: Task<Void,Never>?
    private var tokenTask: Task<String,Error>?
    private var callback: SpotifyLoopback?
    private var credentials = UUID()
    private var client = ""
    private var refresh: String?
    private var access: (token: String,expires: Date)?
    private var explicitCache = [String:Bool]()

    /// Keychain calls can wait on a macOS permission prompt, for example after the app is
    /// rebuilt with a new signature. They run here so the notch never freezes behind one.
    private static let keychainQueue = DispatchQueue(label:"overhead.spotify.keychain",qos:.utility)

    func load() {
        guard let id = UserDefaults.standard.string(forKey:"spotifyConnectedClient") else {return}
        let generation = credentials
        Self.keychainQueue.async {
            guard let token = Self.readRefresh(id) else {return}
            DispatchQueue.main.async {
                // Ignore the result if the user connected or disconnected in the meantime.
                guard self.credentials == generation,!self.connected,!self.connecting else {return}
                self.client = id
                self.refresh = token
                self.connected = true
                self.updateTrack(self.currentTrack?.uri ?? "",force:true)
            }
        }
    }

    func connect(_ clientID: String) {
        guard !connecting else {return}
        let clientID = clientID.trimmingCharacters(in:.whitespacesAndNewlines)
        guard clientID.utf8.count == 32,clientID.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else {status = SpotifyError.clientID.localizedDescription;return}
        disconnect()
        connecting = true
        status = "Finish connecting in your browser."
        do {
            let verifier = try Self.randomToken()
            let state = try Self.randomToken()
            let challenge = Self.base64URL(Data(SHA256.hash(data:Data(verifier.utf8))))
            let generation = credentials
            let callback = try SpotifyLoopback(state:state) { [weak self] result in
                guard let self,self.credentials == generation else {return}
                self.callback = nil
                self.loginTask = Task { @MainActor in
                    do {
                        let code = try result.get()
                        let token = try await Self.token([
                            "grant_type":"authorization_code","client_id":clientID,"code":code,
                            "redirect_uri":Self.redirect,"code_verifier":verifier
                        ])
                        try Task.checkCancellation()
                        guard self.credentials == generation,let refresh = token.refresh_token else {throw SpotifyError.invalidResponse}
                        self.client = clientID
                        self.refresh = refresh
                        self.access = (token.access_token,Date().addingTimeInterval(Double(token.expires_in)))
                        self.connected = true
                        self.status = ""
                        self.updateTrack(self.currentTrack?.uri ?? "",force:true)
                        Self.keychainQueue.async {
                            let stored = Self.storeRefresh(refresh,clientID)
                            DispatchQueue.main.async {
                                guard self.credentials == generation else {return}
                                if stored {UserDefaults.standard.set(clientID,forKey:"spotifyConnectedClient")}
                                else {self.status = "Spotify is connected for this session. Keychain could not save the sign-in."}
                            }
                        }
                    } catch {
                        if self.credentials == generation {self.status = error.localizedDescription}
                    }
                    if self.credentials == generation {self.connecting = false}
                }
            }
            self.callback = callback
            var authorize = URLComponents(string:"https://accounts.spotify.com/authorize")!
            authorize.queryItems = [
                URLQueryItem(name:"client_id",value:clientID),URLQueryItem(name:"response_type",value:"code"),
                URLQueryItem(name:"redirect_uri",value:Self.redirect),
                URLQueryItem(name:"scope",value:"user-library-read user-library-modify"),
                URLQueryItem(name:"code_challenge_method",value:"S256"),
                URLQueryItem(name:"code_challenge",value:challenge),URLQueryItem(name:"state",value:state)
            ]
            let url = authorize.url!
            callback.start {NSWorkspace.shared.open(url)}
        } catch {
            connecting = false
            status = error.localizedDescription
        }
    }

    func disconnect() {
        credentials = UUID()
        callback?.cancel()
        callback = nil
        tokenTask?.cancel()
        tokenTask = nil
        loginTask?.cancel()
        metadataTask?.cancel()
        saveTask?.cancel()
        let defaults = UserDefaults.standard
        if let previous = defaults.string(forKey:"spotifyConnectedClient") {
            Self.keychainQueue.async {Self.deleteRefresh(previous)}
        }
        defaults.removeObject(forKey:"spotifyConnectedClient")
        access = nil
        refresh = nil
        client = ""
        explicitCache.removeAll()
        explicit = nil
        liked = nil
        connecting = false
        connected = false
        saving = false
        status = ""
    }

    func updateTrack(_ id: String,force: Bool = false) {
        let track = SpotifyTrackURI(id)
        if track != currentTrack {
            metadataTask?.cancel()
            currentTrack = track
            explicit = track.flatMap {explicitCache[$0.id]}
            liked = nil
            checkedAt = .distantPast
        }
        guard connected,!saving,let track,force || Date().timeIntervalSince(checkedAt) >= 60 else {return}
        checkedAt = Date()
        metadataTask?.cancel()
        metadataTask = Task { @MainActor in
            do {
                let contains = try await self.api(path:"me/library/contains",items:[URLQueryItem(name:"uris",value:track.uri)])
                guard let saved = try JSONDecoder().decode([Bool].self,from:contains).first else {throw SpotifyError.invalidResponse}
                try Task.checkCancellation()
                guard self.currentTrack == track else {return}
                self.liked = saved
                // A successful check clears any earlier error, such as a brief rate limit.
                if !self.status.isEmpty {self.status = ""}
                if self.explicitCache[track.id] == nil {
                    let data = try await self.api(path:"tracks/"+track.id)
                    let details = try JSONDecoder().decode(TrackDetails.self,from:data)
                    try Task.checkCancellation()
                    if let explicit = details.explicit {
                        if self.explicitCache.count >= 512 {self.explicitCache.removeAll()}
                        self.explicitCache[track.id] = explicit
                        if self.currentTrack == track {self.explicit = explicit}
                    }
                }
            } catch {
                guard !Task.isCancelled,self.currentTrack == track else {return}
                self.status = error.localizedDescription
            }
        }
    }

    func toggleLike() {
        guard connected,!saving,let track = currentTrack,let liked else {return}
        let next = !liked
        metadataTask?.cancel()
        saving = true
        status = ""
        let generation = credentials
        saveTask = Task { @MainActor in
            defer {
                if self.credentials == generation {
                    self.saving = false
                    if self.currentTrack != track {self.updateTrack(self.currentTrack?.uri ?? "",force:true)}
                }
            }
            do {
                _ = try await self.api(path:"me/library",method:next ? "PUT" : "DELETE",
                                       items:[URLQueryItem(name:"uris",value:track.uri)])
                try Task.checkCancellation()
                if self.credentials == generation,self.currentTrack == track {self.liked = next}
            } catch {
                if !Task.isCancelled,self.credentials == generation {self.status = error.localizedDescription}
            }
        }
    }

    private struct TrackDetails: Decodable { let explicit: Bool? }
    private struct Token: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token: String?
    }

    @MainActor private func bearer() async throws -> String {
        if let access,access.expires.timeIntervalSinceNow > 60 {return access.token}
        if let tokenTask {return try await tokenTask.value}
        guard let refresh,!client.isEmpty else {throw SpotifyError.http(401)}
        let generation = credentials
        let task = Task { @MainActor in
            defer {if self.credentials == generation {self.tokenTask = nil}}
            let response = try await Self.token(["grant_type":"refresh_token","refresh_token":refresh,"client_id":self.client])
            try Task.checkCancellation()
            guard self.credentials == generation else {throw CancellationError()}
            if let next = response.refresh_token {
                self.refresh = next
                let client = self.client
                Self.keychainQueue.async {_ = Self.storeRefresh(next,client)}
            }
            self.access = (response.access_token,Date().addingTimeInterval(Double(response.expires_in)))
            return response.access_token
        }
        tokenTask = task
        return try await task.value
    }

    @MainActor private func api(path: String,method: String = "GET",items: [URLQueryItem] = []) async throws -> Data {
        var components = URLComponents(string:"https://api.spotify.com/v1/"+path)!
        components.queryItems = items.isEmpty ? nil : items
        var request = URLRequest(url:components.url!,timeoutInterval:15)
        request.httpMethod = method
        let token = try await bearer()
        try Task.checkCancellation()
        request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        do {return try await Self.request(request)}
        catch SpotifyError.http(401) {
            access = nil
            try Task.checkCancellation()
            request.setValue("Bearer "+(try await bearer()),forHTTPHeaderField:"Authorization")
            try Task.checkCancellation()
            return try await Self.request(request)
        }
    }

    private static func token(_ fields: [String:String]) async throws -> Token {
        var request = URLRequest(url:URL(string:"https://accounts.spotify.com/api/token")!,timeoutInterval:15)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn:"-._~")
        request.httpBody = Data(fields.sorted(by:{$0.key < $1.key}).map {
            $0.key+"="+($0.value.addingPercentEncoding(withAllowedCharacters:allowed) ?? "")
        }.joined(separator:"&").utf8)
        let token = try JSONDecoder().decode(Token.self,from:await Self.request(request))
        guard !token.access_token.isEmpty,token.expires_in > 0 else {throw SpotifyError.invalidResponse}
        return token
    }

    private static let session = URLSession(configuration:.ephemeral,delegate:SpotifyNoRedirect(),delegateQueue:nil)
    private static func request(_ request: URLRequest) async throws -> Data {
        let (data,response) = try await session.data(for:request)
        guard let response = response as? HTTPURLResponse else {throw SpotifyError.invalidResponse}
        guard (200..<300).contains(response.statusCode) else {throw SpotifyError.http(response.statusCode)}
        return data
    }

    private static func randomToken() throws -> String {
        var bytes = [UInt8](repeating:0,count:32)
        guard SecRandomCopyBytes(kSecRandomDefault,bytes.count,&bytes) == errSecSuccess else {throw SpotifyError.setup}
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ bytes: Data) -> String {
        bytes.base64EncodedString().replacingOccurrences(of:"+",with:"-")
            .replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    }

    private static func keychain(_ id: String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"local.finch.spotify",
         kSecAttrAccount as String:id]
    }
    private static func readRefresh(_ id: String) -> String? {
        var query = keychain(id)
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary,&item) == errSecSuccess,let data = item as? Data else {return nil}
        return String(data:data,encoding:.utf8)
    }
    private static func storeRefresh(_ token: String,_ id: String) -> Bool {
        let key = keychain(id), data = Data(token.utf8)
        let status = SecItemUpdate(key as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = key
            item[kSecValueData as String] = data
            return SecItemAdd(item as CFDictionary,nil) == errSecSuccess
        }
        return status == errSecSuccess
    }
    private static func deleteRefresh(_ id: String) {
        SecItemDelete(keychain(id) as CFDictionary)
    }
}

private final class SpotifyNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession,task: URLSessionTask,willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class SpotifyLoopback {
    private let listener: NWListener
    private let state: String
    private var completion: ((Result<String,Error>) -> Void)?
    private var timeout: DispatchWorkItem?

    init(state: String,completion: @escaping (Result<String,Error>) -> Void) throws {
        self.state = state
        self.completion = completion
        let parameters = NWParameters.tcp
        let port = NWEndpoint.Port(rawValue:42841)!
        parameters.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:port)
        listener = try NWListener(using:parameters)
    }

    func start(onReady: @escaping () -> Bool) {
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else {connection.cancel();return}
            connection.start(queue:.main)
            DispatchQueue.main.asyncAfter(deadline:.now()+5) { [weak connection] in connection?.cancel() }
            self.receive(connection)
        }
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                if !onReady() {self?.finish(.failure(SpotifyError.setup))}
            case .failed: self?.finish(.failure(SpotifyError.setup))
            default: break
            }
        }
        listener.start(queue:.main)
        let timeout = DispatchWorkItem { [weak self] in self?.finish(.failure(SpotifyError.canceled)) }
        self.timeout = timeout
        DispatchQueue.main.asyncAfter(deadline:.now()+180,execute:timeout)
    }

    func cancel() {
        completion = nil
        timeout?.cancel()
        listener.cancel()
    }

    private func finish(_ result: Result<String,Error>) {
        let reply = completion
        cancel()
        reply?(result)
    }

    private func receive(_ connection: NWConnection,headers: Data = Data()) {
        connection.receive(minimumIncompleteLength:1,maximumLength:8192) { [weak self] data,_,complete,error in
            guard let self,error == nil,let data else {connection.cancel();return}
            let request = headers + data
            guard request.count <= 8192 else {connection.cancel();return}
            if let end = request.range(of:Data("\r\n\r\n".utf8)) {
                self.respond(connection,request:Data(request[..<end.lowerBound]))
            } else if !complete {
                self.receive(connection,headers:request)
            } else {
                connection.cancel()
            }
        }
    }

    private func respond(_ connection: NWConnection,request: Data) {
        let lines = String(decoding:request,as:UTF8.self).components(separatedBy:"\r\n")
        let first = lines.first?.split(separator:" ") ?? []
        let host = lines.dropFirst().first { $0.lowercased().hasPrefix("host:") }?
            .dropFirst(5).trimmingCharacters(in:.whitespaces)
        var result: Result<String,Error>?
        if first.count == 3,first[0] == "GET",host == "127.0.0.1:42841",first[1].hasPrefix("/spotify/callback?"),
           let query = URLComponents(string:String(first[1]))?.queryItems,
           query.filter({$0.name == "state"}).count == 1,query.first(where:{$0.name == "state"})?.value == state {
            if let code = query.first(where:{$0.name == "code"})?.value,!code.isEmpty {
                result = .success(code)
            } else {
                result = .failure(SpotifyError.canceled)
            }
        }
        let status = result == nil ? "400 Bad Request" : "200 OK"
        let body = result == nil ? "Invalid Spotify callback." : "Return to Overhead to see the connection result."
        let reply = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        connection.send(content:Data(reply.utf8),completion:.contentProcessed {_ in connection.cancel()})
        if let result {finish(result)}
    }
}
