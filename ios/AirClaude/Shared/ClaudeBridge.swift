import Foundation
import AVFoundation
import Network

/// Bridges the iOS app to either:
/// - Channel mode (WebSocket → Claude Code session, uses ALL your MCP tools + skills)
/// - Gateway mode (REST → standalone gateway server, uses Claude API)
///
/// Channel mode is the default and preferred mode.
class ClaudeBridge: NSObject, ObservableObject, URLSessionWebSocketDelegate {
    @Published var isConnected: Bool = false
    @Published var mode: ConnectionMode = .channel
    /// Phone has some network path (Wi-Fi or mobile data)
    @Published var networkAvailable: Bool = true

    enum ConnectionMode: String {
        case channel  // WebSocket → Claude Code session
        case gateway  // REST → gateway server (fallback)
    }

    // Callbacks
    var onReply: ((String, String?, [URL], TokenUsage?, String?) -> Void)?    // (text, audioURL?, images, tokens, id)
    /// "Give me a second, I'll check your calendar": said while Claude keeps working
    var onInterim: ((String, String?) -> Void)?
    /// The token count of a reply, sent once Claude Code has written it down
    var onTokens: ((String, TokenUsage) -> Void)?
    var onSettings: (([String: Any]) -> Void)?   // settings changed on the Mac (dashboard)
    var onStatus: ((String) -> Void)?
    var onThinking: ((String) -> Void)?
    var onDisconnect: (() -> Void)?

    private var webSocket: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    private var config: ClaudeConfig
    private var conversationId: String?
    private var reconnectAttempts = 0
    private var isManualDisconnect = false
    /// True once the user pressed Connect; we then keep the link alive forever
    private var wantsConnection = false
    /// Bumped on every new socket so callbacks from old sockets are ignored
    private var generation = 0
    /// Reply ids already handled: the Mac resends unconfirmed replies after a reconnect
    private var seenReplies: [String] = []

    private static func tokens(_ value: Any?) -> TokenUsage? {
        guard let t = value as? [String: Any], let total = t["total"] as? Int else { return nil }
        return TokenUsage(total: total, output: t["output"] as? Int ?? 0, context: t["context"] as? Int ?? 0)
    }
    private var reconnectWork: DispatchWorkItem?
    private var pingTimer: Timer?
    private let pathMonitor = NWPathMonitor()
    private var lastInterfaces: [NWInterface.InterfaceType] = []

    init(config: ClaudeConfig) {
        self.config = config
        super.init()
        startNetworkMonitor()
    }

    // MARK: - Network monitoring (Wi-Fi / mobile data on-off)

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async { self?.handlePathUpdate(path) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "AirClaude.network"))
    }

    private func handlePathUpdate(_ path: NWPath) {
        let available = path.status == .satisfied
        let interfaces = [NWInterface.InterfaceType.wifi, .cellular, .wiredEthernet, .other]
            .filter { path.usesInterfaceType($0) }
        let changed = interfaces != lastInterfaces
        lastInterfaces = interfaces
        let cameBack = available && !networkAvailable
        networkAvailable = available
        print("[Bridge] Network: \(available ? "available" : "none") via \(interfaces)")

        guard wantsConnection, !isManualDisconnect else { return }
        if !available {
            // No network: stop retrying until it comes back (saves battery)
            reconnectWork?.cancel()
            isConnected = false
        } else if cameBack || changed {
            // Network came back or switched (Wi-Fi <-> mobile): reconnect right now
            reconnectAttempts = 0
            reconnectNow()
        }
    }

    private func reconnectNow() {
        reconnectWork?.cancel()
        openSocket()
    }

    func updateConfig(_ config: ClaudeConfig) {
        self.config = config
    }

    // MARK: - Channel Mode (WebSocket)

    func connectWebSocket() {
        isManualDisconnect = false
        wantsConnection = true
        reconnectAttempts = 0
        reconnectWork?.cancel()
        openSocket()
    }

    private func openSocket() {
        // Drop the previous socket so its callbacks can't trigger extra reconnects
        generation += 1
        let gen = generation
        pingTimer?.invalidate()
        webSocket?.cancel(with: .goingAway, reason: nil)
        urlSession?.invalidateAndCancel()

        let wsURL = config.wsURL
        print("[Bridge] Connecting WebSocket to \(wsURL)")

        let session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
        self.urlSession = session
        var request = URLRequest(url: wsURL)
        request.timeoutInterval = 10
        if !config.channelToken.isEmpty {
            request.setValue("Bearer \(config.channelToken)", forHTTPHeaderField: "Authorization")
        }
        let task = session.webSocketTask(with: request)
        self.webSocket = task
        task.resume()
        receiveMessage(gen)
    }

    func disconnect() {
        isManualDisconnect = true
        wantsConnection = false
        reconnectWork?.cancel()
        pingTimer?.invalidate()
        pingTimer = nil
        webSocket?.cancel(with: .goingAway, reason: nil)
        webSocket = nil
        isConnected = false
        onDisconnect?()
    }

    private func receiveMessage(_ gen: Int) {
        webSocket?.receive { [weak self] result in
            guard let self, gen == self.generation else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    self.handleWebSocketMessage(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        self.handleWebSocketMessage(text)
                    }
                @unknown default:
                    break
                }
                self.receiveMessage(gen) // Keep listening
            case .failure(let error):
                print("[Bridge] WebSocket receive error: \(error)")
                DispatchQueue.main.async {
                    guard gen == self.generation else { return }
                    self.isConnected = false
                    self.attemptReconnect()
                }
            }
        }
    }

    private func handleWebSocketMessage(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch type {
            case "status":
                let status = json["status"] as? String ?? ""
                print("[Bridge] Status: \(status)")
                if status == "connected" {
                    self.isConnected = true
                    self.reconnectAttempts = 0
                    self.startPingTimer()
                }
                self.onStatus?(status)

            case "reply":
                if let id = json["id"] as? String {
                    // Confirm it so the Mac stops resending it
                    self.webSocket?.send(.string("{\"type\":\"ack\",\"id\":\"\(id)\"}")) { _ in }
                    if self.seenReplies.contains(id) { return }
                    self.seenReplies.append(id)
                    if self.seenReplies.count > 100 { self.seenReplies.removeFirst(50) }
                }
                let replyText = json["text"] as? String ?? ""
                let audioUrl = json["audio_url"] as? String
                let fullAudioUrl: String?
                if let audioPath = audioUrl {
                    fullAudioUrl = "http://\(self.config.gatewayHost):\(self.config.gatewayPort)\(audioPath)"
                } else {
                    fullAudioUrl = nil
                }
                let base = "http://\(self.config.gatewayHost):\(self.config.gatewayPort)"
                let images = (json["images"] as? [String] ?? []).compactMap { URL(string: base + $0) }
                let tokens = Self.tokens(json["tokens"])
                print("[Bridge] Reply: \(replyText.prefix(80))... images: \(images.count)")
                self.onReply?(replyText, fullAudioUrl, images, tokens, json["id"] as? String)

            case "interim":
                let path = json["audio_url"] as? String
                self.onInterim?(json["text"] as? String ?? "",
                                path.map { "http://\(self.config.gatewayHost):\(self.config.gatewayPort)\($0)" })

            case "tokens":
                if let id = json["id"] as? String, let tokens = Self.tokens(json["tokens"]) {
                    self.onTokens?(id, tokens)
                }

            case "settings":
                self.onSettings?(json)

            case "thinking":
                let thinkText = json["text"] as? String ?? ""
                self.onThinking?(thinkText)

            default:
                break
            }
        }
    }

    // MARK: - Send Messages

    /// Send text + optional image via WebSocket (channel mode)
    func sendMessage(text: String, image: Data? = nil, source: String = "iphone", lang: AppLanguage? = nil, onError: ((Error) -> Void)? = nil) {
        guard mode == .channel else {
            // Fallback to REST
            Task { try? await chatREST(text: text, images: image.map { [$0] } ?? []) }
            return
        }

        var payload: [String: Any] = [
            "id": "ios-\(Date().timeIntervalSince1970)",
            "text": text,
            "source": source,
        ]
        if let lang { payload["lang"] = lang.rawValue }

        if let imageData = image {
            payload["image"] = imageData.base64EncodedString()
        }

        guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
              let jsonString = String(data: jsonData, encoding: .utf8) else { return }

        guard let socket = webSocket else {
            onError?(ClaudeBridgeError.invalidResponse)
            return
        }
        socket.send(.string(jsonString)) { error in
            if let error {
                print("[Bridge] WebSocket send error: \(error)")
                DispatchQueue.main.async { onError?(error) }
            }
        }

        print("[Bridge] Sent: \"\(text.prefix(60))\" source=\(source) image=\(image != nil)")
    }

    /// Upload image via HTTP multipart (for large images, avoids base64 bloat over WS)
    func uploadImage(text: String, image: Data, source: String = "iphone") async throws {
        let url = URL(string: "http://\(config.gatewayHost):\(config.gatewayPort)/upload")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        if !config.channelToken.isEmpty {
            request.setValue("Bearer \(config.channelToken)", forHTTPHeaderField: "Authorization")
        }

        let boundary = "AirClaude-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        let fields: [(String, String)] = [
            ("id", "ios-\(Date().timeIntervalSince1970)"),
            ("text", text),
            ("source", source),
        ]
        for (key, value) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"image\"; filename=\"frame.jpg\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(image)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        request.httpBody = body
        request.timeoutInterval = 30

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 204 else {
            throw ClaudeBridgeError.serverError(statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "Upload failed")
        }
        print("[Bridge] Uploaded \(source) image (\(image.count / 1024)KB)")
    }

    // MARK: - Gateway Mode (REST fallback)

    func chatREST(text: String, images: [Data] = []) async throws -> ChatResponse {
        let base64Images = images.map { $0.base64EncodedString() }
        let request = ChatRequest(text: text, images: base64Images, conversation_id: conversationId)

        var urlRequest = URLRequest(url: config.chatURL)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.timeoutInterval = 60
        urlRequest.httpBody = try JSONEncoder().encode(request)

        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw ClaudeBridgeError.serverError(statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, message: body)
        }

        let chatResponse = try JSONDecoder().decode(ChatResponse.self, from: data)
        conversationId = chatResponse.conversation_id
        return chatResponse
    }

    func checkHealth() async throws -> HealthResponse {
        let url = config.healthURL
        let (data, _) = try await URLSession.shared.data(from: url)
        return try JSONDecoder().decode(HealthResponse.self, from: data)
    }

    // MARK: - Reconnection

    /// Never gives up while there is network; pauses while there is none
    /// (handlePathUpdate reconnects instantly when the network comes back).
    private func attemptReconnect() {
        guard wantsConnection, !isManualDisconnect else { return }
        guard networkAvailable else {
            print("[Bridge] No network — waiting for it to come back")
            return
        }
        reconnectAttempts += 1
        // Tailscale needs a few seconds after data comes back: retry fast, then every 10 s
        let delays: [Double] = [1, 2, 3, 5, 5, 10]
        let delay = delays[min(reconnectAttempts - 1, delays.count - 1)]
        print("[Bridge] Reconnecting in \(delay)s (attempt \(reconnectAttempts))")
        reconnectWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.openSocket() }
        reconnectWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func startPingTimer() {
        pingTimer?.invalidate()
        let gen = generation
        pingTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            self?.webSocket?.sendPing { error in
                guard let error else { return }
                print("[Bridge] Ping failed: \(error)")
                DispatchQueue.main.async {
                    guard let self, gen == self.generation else { return }
                    self.isConnected = false
                    self.attemptReconnect()
                }
            }
        }
    }

    // MARK: - URLSessionWebSocketDelegate

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol proto: String?) {
        print("[Bridge] WebSocket opened")
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        print("[Bridge] WebSocket closed: \(closeCode)")
        DispatchQueue.main.async { [weak self] in
            guard let self, webSocketTask === self.webSocket else { return }
            self.isConnected = false
            self.attemptReconnect()
        }
    }

    func resetConversation() {
        conversationId = nil
    }
}

enum ClaudeBridgeError: LocalizedError {
    case invalidResponse
    case serverError(statusCode: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Invalid response from server"
        case .serverError(let code, let message):
            return "Server error (\(code)): \(message)"
        }
    }
}
