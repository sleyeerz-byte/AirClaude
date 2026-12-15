import Foundation

struct ChatRequest: Encodable {
    let text: String
    let images: [String] // base64 JPEG strings
    let conversation_id: String?
}

struct ChatResponse: Decodable {
    let text: String
    let tool_calls: [ToolCallResult]
    let conversation_id: String
}

struct ToolCallResult: Decodable {
    let name: String
    let result: AnyCodable
}

struct HealthResponse: Decodable {
    let status: String
    let uptime: Double?       // gateway mode
    let mode: String?         // channel mode
    let clients: Int?         // channel mode
    let tts: Bool?            // channel mode
}

// Wrapper for decoding arbitrary JSON values
struct AnyCodable: Decodable {
    let value: Any

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let dict = try? container.decode([String: AnyCodable].self) {
            value = dict.mapValues { $0.value }
        } else if let array = try? container.decode([AnyCodable].self) {
            value = array.map { $0.value }
        } else if let string = try? container.decode(String.self) {
            value = string
        } else if let int = try? container.decode(Int.self) {
            value = int
        } else if let double = try? container.decode(Double.self) {
            value = double
        } else if let bool = try? container.decode(Bool.self) {
            value = bool
        } else if container.decodeNil() {
            value = NSNull()
        } else {
            value = NSNull()
        }
    }
}

/// Tokens Claude spent on one answer (from the Mac's transcript)
struct TokenUsage: Equatable {
    let total: Int     // new input + output
    let output: Int
    let context: Int   // size of the conversation it read

    /// "1.2k" style
    static func short(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1_000_000)
            : n >= 10_000 ? "\(n / 1000)k"
            : n >= 1000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)"
    }
}

struct TranscriptMessage: Identifiable {
    let id = UUID()
    let role: Role
    let text: String
    let timestamp: Date
    let toolCalls: [ToolCallResult]
    var images: [URL] = []
    var tokens: TokenUsage? = nil
    var replyId: String? = nil   // the Mac's id, to add the token count when it comes later

    enum Role {
        case user
        case assistant
    }

    init(role: Role, text: String, toolCalls: [ToolCallResult] = []) {
        self.role = role
        self.text = text
        self.timestamp = Date()
        self.toolCalls = toolCalls
    }
}
