//
//  CloudClients.swift
//  NewsFire
//
//  Clients for hosted models: Anthropic's Messages API and OpenAI-compatible
//  chat APIs (OpenAI, OpenRouter, LM Studio, llama.cpp server, …).
//  The user brings their own API key; it is read from the Keychain per request.
//

import Foundation

// MARK: - Errors

nonisolated enum CloudLLMError: LocalizedError {
    case missingKey(String)
    case invalidAddress
    case unreachable(String)
    case rejected(String)
    case rateLimited(String)
    case timedOut
    case blockedByATS
    case server(String)
    case emptyAnswer

    var errorDescription: String? {
        switch self {
            case .missingKey(let provider) : return "No API key for \(provider). Add one in Settings."
            case .invalidAddress           : return "The server address isn't valid. Use something like https://api.openai.com/v1."
            case .unreachable(let host)    : return "Couldn't reach \(host)."
            case .rejected(let message)    : return "The service rejected the request: \(message)"
            case .rateLimited(let message) : return "Rate limit or quota reached: \(message)"
            case .timedOut                 : return "The service took too long to answer."
            case .blockedByATS             : return "macOS blocks plain http to this address. Use https, localhost, an IP address or a .local name."
            case .server(let message)      : return message
            case .emptyAnswer              : return "The model returned an empty answer."
        }
    }

    /// True if the next batch would fail the same way, so the digest stops early.
    var isFatal: Bool {
        switch self {
            case .server, .emptyAnswer : return false
            default                    : return true
        }
    }
}

// MARK: - Shared HTTP

nonisolated enum CloudHTTP {
    private static let session: URLSession = {
        let configuration: URLSessionConfiguration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest  = 180
        configuration.timeoutIntervalForResource = 600
        configuration.waitsForConnectivity       = false
        return URLSession(configuration: configuration)
    }()

    @concurrent
    static func send(_ request: URLRequest, hostName: String) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                let message = errorMessage(in: data) ?? "HTTP \(http.statusCode)"
                switch http.statusCode {
                    case 401, 403 : throw CloudLLMError.rejected(message)
                    case 429      : throw CloudLLMError.rateLimited(message)
                    default       : throw CloudLLMError.server(message)
                }
            }
            return data
        } catch let error as URLError {
            switch error.code {
                case .appTransportSecurityRequiresSecureConnection : throw CloudLLMError.blockedByATS
                case .timedOut                                     : throw CloudLLMError.timedOut
                case .cancelled                                    : throw CancellationError()
                default                                            : throw CloudLLMError.unreachable(hostName)
            }
        }
    }

    /// Both APIs report errors as {"error": {"message": …}}; some servers use {"error": "…"}.
    static func errorMessage(in data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let nested = object["error"] as? [String: Any], let message = nested["message"] as? String { return message }
        if let message = object["error"] as? String { return message }
        return nil
    }
}

// MARK: - Anthropic

nonisolated enum AnthropicClient {
    static let name: String = "Anthropic"
    static let host: String = "api.anthropic.com"
    private static let base: URL = URL(string: "https://api.anthropic.com/v1")!
    private static let version: String = "2023-06-01"

    private static func request(_ path: String) throws -> URLRequest {
        guard let key = KeychainStore.read(.anthropic), !key.isEmpty else { throw CloudLLMError.missingKey(name) }
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.setValue(key,     forHTTPHeaderField: "x-api-key")
        request.setValue(version, forHTTPHeaderField: "anthropic-version")
        return request
    }

    /// Model IDs, newest first as the API returns them.
    @concurrent
    static func listModels() async throws -> [String] {
        var request: URLRequest = try request("models")
        request.url = URL(string: base.absoluteString + "/models?limit=100")
        request.timeoutInterval = 15
        let data: Data = try await CloudHTTP.send(request, hostName: host)
        return try JSONDecoder().decode(ModelList.self, from: data).data.map(\.id)
    }

    @concurrent
    static func message(model: String, system: String, prompt: String) async throws -> String {
        var request: URLRequest = try request("messages")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(Body(
            model      : model,
            max_tokens : 1500,
            system     : system,
            messages   : [.init(role: "user", content: prompt)]
        ))

        let data: Data = try await CloudHTTP.send(request, hostName: host)
        let text: String = try JSONDecoder().decode(Reply.self, from: data).content
            .filter { $0.type == "text" }
            .compactMap(\.text)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else { throw CloudLLMError.emptyAnswer }
        return text
    }

    private nonisolated struct Body: Encodable {
        nonisolated struct Message: Encodable { let role: String; let content: String }
        let model      : String
        let max_tokens : Int
        let system     : String
        let messages   : [Message]
    }

    private nonisolated struct Reply: Decodable {
        nonisolated struct Block: Decodable { let type: String; let text: String? }
        let content: [Block]
    }

    private nonisolated struct ModelList: Decodable {
        nonisolated struct Model: Decodable { let id: String }
        let data: [Model]
    }
}

// MARK: - OpenAI-compatible

nonisolated enum OpenAIClient {
    static let name: String = "OpenAI"
    static let defaultHost: String = "https://api.openai.com/v1"

    /// Accepts "https://api.openai.com/v1", "localhost:1234" or "openrouter.ai/api/v1".
    /// Without a scheme, local addresses get http and everything else https.
    static func baseURL(_ raw: String) -> URL? {
        var text: String = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            let lower: String = text.lowercased()
            let local: Bool = lower.hasPrefix("localhost") || lower.hasPrefix("127.0.0.1") || lower.hasPrefix("[::1]")
            text = (local ? "http://" : "https://") + text
        }
        while text.hasSuffix("/") { text.removeLast() }

        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else { return nil }

        // Most servers expect the /v1 prefix; add it if the address has no version segment.
        if !components.path.contains("/v1") { components.path += "/v1" }
        return components.url
    }

    static func normalized(_ raw: String) -> String {
        baseURL(raw)?.absoluteString ?? raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isLocal(_ raw: String) -> Bool {
        guard let host = baseURL(raw)?.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1"
    }

    static func displayHost(_ raw: String) -> String {
        baseURL(raw)?.host ?? raw
    }

    /// Local servers (LM Studio, llama.cpp) usually need no key; hosted ones do.
    private static func request(host: String, path: String) throws -> URLRequest {
        guard let base = baseURL(host) else { throw CloudLLMError.invalidAddress }
        var request: URLRequest = URLRequest(url: base.appendingPathComponent(path))
        if let key = KeychainStore.read(.openAI), !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        } else if !isLocal(host) {
            throw CloudLLMError.missingKey(name)
        }
        return request
    }

    @concurrent
    static func listModels(host: String) async throws -> [String] {
        var request: URLRequest = try request(host: host, path: "models")
        request.timeoutInterval = 15
        let data: Data = try await CloudHTTP.send(request, hostName: displayHost(host))
        let skip: [String] = ["embed", "whisper", "tts", "dall", "moderation", "image", "audio", "realtime", "transcribe"]
        return try JSONDecoder().decode(ModelList.self, from: data).data.map(\.id)
            .filter { id in !skip.contains { id.localizedCaseInsensitiveContains($0) } }
            .sorted()
    }

    /// No temperature or token limit is sent: newer OpenAI models reject non-default values.
    @concurrent
    static func chat(host: String, model: String, system: String, prompt: String) async throws -> String {
        var request: URLRequest = try request(host: host, path: "chat/completions")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Body(
            model    : model,
            messages : [.init(role: "system", content: system), .init(role: "user", content: prompt)]
        ))

        let data: Data = try await CloudHTTP.send(request, hostName: displayHost(host))
        let text: String = (try JSONDecoder().decode(Reply.self, from: data).choices.first?.message.content ?? "")
            .replacingOccurrences(of: "<think>[\\s\\S]*?</think>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else { throw CloudLLMError.emptyAnswer }
        return text
    }

    private nonisolated struct Body: Encodable {
        nonisolated struct Message: Encodable { let role: String; let content: String }
        let model    : String
        let messages : [Message]
    }

    private nonisolated struct Reply: Decodable {
        nonisolated struct Choice: Decodable {
            nonisolated struct Message: Decodable { let content: String? }
            let message: Message
        }
        let choices: [Choice]
    }

    private nonisolated struct ModelList: Decodable {
        nonisolated struct Model: Decodable { let id: String }
        let data: [Model]
    }
}
