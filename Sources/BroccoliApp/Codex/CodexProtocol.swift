import Foundation

/// Only JSON values cross the process boundary; credentials never enter this model.
enum CodexJSON: Codable, Equatable, Sendable {
    case object([String: CodexJSON]), array([CodexJSON]), string(String), number(Double), bool(Bool), null

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let result = try? value.decode(Bool.self) { self = .bool(result) }
        else if let result = try? value.decode(Double.self) { self = .number(result) }
        else if let result = try? value.decode(String.self) { self = .string(result) }
        else if let result = try? value.decode([CodexJSON].self) { self = .array(result) }
        else { self = .object(try value.decode([String: CodexJSON].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .object(let result): try value.encode(result)
        case .array(let result): try value.encode(result)
        case .string(let result): try value.encode(result)
        case .number(let result): try value.encode(result)
        case .bool(let result): try value.encode(result)
        case .null: try value.encodeNil()
        }
    }

    subscript(_ key: String) -> CodexJSON { object[key] ?? .null }
    var object: [String: CodexJSON] { if case .object(let value) = self { value } else { [:] } }
    var array: [CodexJSON] { if case .array(let value) = self { value } else { [] } }
    var string: String? { if case .string(let value) = self { value } else { nil } }
    var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
    var number: Double? { if case .number(let value) = self { value } else { nil } }
    func encoded() throws -> Data { try JSONEncoder().encode(self) }
}

enum CodexAssistantError: LocalizedError, Equatable {
    case unavailable, signedOut, connectionMissing, unsupportedTools, unsupportedRequest
    case timedOut, disconnected, invalidResponse, oversizedResponse, requestFailed, unverifiedAnswer

    var errorDescription: String? {
        switch self {
        case .unavailable: "Codex is unavailable. Install or open the ChatGPT or Codex app, then try again."
        case .signedOut: "Sign in to Codex with your ChatGPT account, then try again."
        case .connectionMissing: "Your Interactive Brokers connection is unavailable. Check its connection in ChatGPT."
        case .unsupportedTools: "This Codex version could not expose the read-only quote tools."
        case .unsupportedRequest: "This prototype only supports reading market quotes. The requested operation was not run."
        case .timedOut: "Codex took too long to respond. Press Return to try again."
        case .disconnected: "The Codex connection closed. Press Return to reconnect."
        case .invalidResponse: "Codex returned an unreadable response. Press Return to try again."
        case .oversizedResponse: "The response was too large for this prototype. Try a narrower question."
        case .requestFailed: "Codex could not complete the request. Check your connection and account access, then retry."
        case .unverifiedAnswer: "No verified IBKR price snapshot was returned. Try asking for a stock quote."
        }
    }
}

struct CodexLineFramer: Sendable {
    static let maximumMessageBytes = 8 * 1_024 * 1_024
    private var buffer = Data()

    mutating func append(_ data: Data) throws -> [CodexJSON] {
        buffer.append(data)
        var messages: [CodexJSON] = []
        while let end = buffer.firstIndex(of: 10) {
            guard buffer.distance(from: buffer.startIndex, to: end) <= Self.maximumMessageBytes else {
                throw CodexAssistantError.oversizedResponse
            }
            let line = Data(buffer[..<end])
            buffer.removeSubrange(...end)
            if line.isEmpty { continue }
            guard let message = try? JSONDecoder().decode(CodexJSON.self, from: line),
                  !message.object.isEmpty else { throw CodexAssistantError.invalidResponse }
            messages.append(message)
        }
        guard buffer.count <= Self.maximumMessageBytes else { throw CodexAssistantError.oversizedResponse }
        return messages
    }
}

/// Host-enforced allowlist. The agent never receives a general connector-call tool.
enum CodexQuoteToolPolicy {
    static let connectorID = "asdk_app_69bc11db874881918718abaca20b68ce"
    static let tools = ["ibkr_search_contracts", "ibkr_get_price_snapshot"]

    static func remoteName(for name: String, arguments: CodexJSON) throws -> String {
        switch name {
        case "ibkr_search_contracts":
            guard Set(arguments.object.keys()).isSubset(of: ["query", "language"]),
                  let query = arguments["query"].string,
                  !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  query.count <= 128 else { throw CodexAssistantError.unsupportedRequest }
        case "ibkr_get_price_snapshot":
            guard Set(arguments.object.keys()).isSubset(of: ["contract_id", "exchange", "market_data_names"]),
                  let contract = arguments["contract_id"].number,
                  contract.isFinite, contract > 0, contract <= Double(Int64.max),
                  contract.rounded() == contract,
                  (arguments["exchange"].string?.count ?? 0) <= 32,
                  arguments["market_data_names"].array.count <= 8 else {
                throw CodexAssistantError.unsupportedRequest
            }
        default: throw CodexAssistantError.unsupportedRequest
        }
        return "interactive_brokers_ibkr." + name.dropFirst("ibkr_".count)
    }
}
