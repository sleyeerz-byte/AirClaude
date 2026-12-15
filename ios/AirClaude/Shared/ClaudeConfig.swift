import Foundation

struct ClaudeConfig: Codable {
    var gatewayHost: String = ""
    var gatewayPort: Int = 18790
    var videoFrameInterval: TimeInterval = 1.0
    var videoJPEGQuality: Double = 0.85
    var speechPauseThreshold: TimeInterval = 2.2
    var elevenLabsAPIKey: String = ""
    var elevenLabsVoiceId: String = "21m00Tcm4TlvDq8ikWAM" // Rachel (default)
    var channelToken: String = ""
    /// Glasses: keep the camera off and only take a photo when the question needs it
    var voiceOnlyMode: Bool = true
    /// Remember the last camera source between launches
    var lastFrameSource: String = FrameSourceType.iPhone.rawValue
    /// Activate with a glasses gesture instead of always listening for "Claude"
    var gestureActivation: Bool = false
    /// Which gesture: next / previous / playPause (GestureManager.Gesture raw value)
    var gestureTrigger: String = "next"
    /// Double nod with the AirPods starts listening (gesture mode)
    var nodActivation: Bool = false

    var baseURL: URL {
        URL(string: "http://\(gatewayHost):\(gatewayPort)")!
    }

    var wsURL: URL {
        var comps = URLComponents()
        comps.scheme = "ws"
        comps.host = gatewayHost
        comps.port = gatewayPort
        comps.path = "/ws"
        if !channelToken.isEmpty {
            comps.queryItems = [URLQueryItem(name: "token", value: channelToken)]
        }
        return comps.url!
    }

    var chatURL: URL { baseURL.appendingPathComponent("chat") }
    var healthURL: URL { baseURL.appendingPathComponent("health") }
    var toolsURL: URL { baseURL.appendingPathComponent("tools") }

    // MARK: - Persistence

    private static let storageKey = "ClaudeConfig"

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    static func load() -> ClaudeConfig {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let config = try? JSONDecoder().decode(ClaudeConfig.self, from: data) else {
            return ClaudeConfig()
        }
        return config
    }
}

// Tolerant decoding: settings saved by older versions (missing new keys) still load
extension ClaudeConfig {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gatewayHost = try c.decodeIfPresent(String.self, forKey: .gatewayHost) ?? gatewayHost
        gatewayPort = try c.decodeIfPresent(Int.self, forKey: .gatewayPort) ?? gatewayPort
        videoFrameInterval = try c.decodeIfPresent(TimeInterval.self, forKey: .videoFrameInterval) ?? videoFrameInterval
        videoJPEGQuality = try c.decodeIfPresent(Double.self, forKey: .videoJPEGQuality) ?? videoJPEGQuality
        speechPauseThreshold = try c.decodeIfPresent(TimeInterval.self, forKey: .speechPauseThreshold) ?? speechPauseThreshold
        if speechPauseThreshold < 1.6 { speechPauseThreshold = 2.2 }  // the old 1.5 s cut people off
        elevenLabsAPIKey = try c.decodeIfPresent(String.self, forKey: .elevenLabsAPIKey) ?? elevenLabsAPIKey
        elevenLabsVoiceId = try c.decodeIfPresent(String.self, forKey: .elevenLabsVoiceId) ?? elevenLabsVoiceId
        channelToken = try c.decodeIfPresent(String.self, forKey: .channelToken) ?? channelToken
        voiceOnlyMode = try c.decodeIfPresent(Bool.self, forKey: .voiceOnlyMode) ?? voiceOnlyMode
        lastFrameSource = try c.decodeIfPresent(String.self, forKey: .lastFrameSource) ?? lastFrameSource
        gestureActivation = try c.decodeIfPresent(Bool.self, forKey: .gestureActivation) ?? gestureActivation
        gestureTrigger = try c.decodeIfPresent(String.self, forKey: .gestureTrigger) ?? gestureTrigger
        nodActivation = try c.decodeIfPresent(Bool.self, forKey: .nodActivation) ?? nodActivation
    }
}
