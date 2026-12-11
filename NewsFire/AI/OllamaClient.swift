//
//  OllamaClient.swift
//  NewsFire
//
//  Minimal client for a local (or LAN) Ollama server. Used by the digest as an
//  alternative to Apple Intelligence.
//

import Foundation

nonisolated enum OllamaError: LocalizedError {
    case invalidAddress
    case notRunning(String)
    case blockedByATS
    case timedOut
    case server(String)
    case emptyAnswer

    var errorDescription: String? {
        switch self {
            case .invalidAddress     : return "The Ollama address isn't valid. Use something like http://localhost:11434."
            case .notRunning(let host): return "Couldn't reach Ollama at \(host). Make sure Ollama is running."
            case .blockedByATS       : return "macOS blocks plain http to this address. Use localhost, an IP address, a .local name or https."
            case .timedOut           : return "Ollama took too long to answer."
            case .server(let message): return "Ollama reported: \(message)"
            case .emptyAnswer        : return "Ollama returned an empty answer."
        }
    }

    /// True if retrying the next batch would only fail the same way.
    var isConnectionProblem: Bool {
        switch self {
            case .invalidAddress, .notRunning, .blockedByATS, .timedOut : return true
            case .server, .emptyAnswer                                  : return false
        }
    }
}

nonisolated enum OllamaClient {
    static let defaultHost: String = "http://localhost:11434"

    // MARK: Address handling

    /// Accepts "localhost", "192.168.1.20:11434" or a full URL. A missing scheme means http,
    /// and a missing port on http means Ollama's default port 11434.
    static func baseURL(_ raw: String) -> URL? {
        var text: String = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        while text.hasSuffix("/") { text.removeLast() }

        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else { return nil }
        if components.port == nil, scheme == "http" { components.port = 11434 }
        return components.url
    }

    /// True if the server runs on this Mac, so nothing leaves it.
    static func isLocal(_ raw: String) -> Bool {
        guard let host = baseURL(raw)?.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1"
    }

    static func displayHost(_ raw: String) -> String {
        baseURL(raw)?.host ?? raw
    }

    // MARK: Requests

    private static let session: URLSession = {
        let configuration: URLSessionConfiguration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest  = 600     // the first request loads the model into memory
        configuration.timeoutIntervalForResource = 900
        configuration.waitsForConnectivity       = false
        return URLSession(configuration: configuration)
    }()

    /// Names of the installed models, without embedding-only models.
    @concurrent
    static func listModels(host: String) async throws -> [String] {
        guard let base = baseURL(host) else { throw OllamaError.invalidAddress }
        var request: URLRequest = URLRequest(url: base.appendingPathComponent("api/tags"))
        request.timeoutInterval = 5

        let data: Data = try await send(request, host: host)
        let tags: TagsResponse = try JSONDecoder().decode(TagsResponse.self, from: data)
        return tags.models.map(\.name)
            .filter { !$0.localizedCaseInsensitiveContains("embed") }
            .sorted()
    }

    /// One non-streaming chat request. Returns the answer without any <think> block.
    @concurrent
    static func chat(host: String, model: String, system: String, prompt: String) async throws -> String {
        guard let base = baseURL(host) else { throw OllamaError.invalidAddress }

        var request: URLRequest = URLRequest(url: base.appendingPathComponent("api/chat"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(ChatRequest(
            model    : model,
            messages : [.init(role: "system", content: system), .init(role: "user", content: prompt)],
            stream   : false,
            options  : .init(temperature: 0.3, num_ctx: 8192),
            keep_alive: "10m"
        ))

        let data: Data = try await send(request, host: host)
        let response: ChatResponse = try JSONDecoder().decode(ChatResponse.self, from: data)
        let text: String = (response.message?.content ?? "")
            .replacingOccurrences(of: "<think>[\\s\\S]*?</think>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else { throw OllamaError.emptyAnswer }
        return text
    }

    private static func send(_ request: URLRequest, host: String) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                let message = (try? JSONDecoder().decode(ErrorResponse.self, from: data))?.error ?? "HTTP \(http.statusCode)"
                throw OllamaError.server(message)
            }
            return data
        } catch let error as URLError {
            switch error.code {
                case .appTransportSecurityRequiresSecureConnection : throw OllamaError.blockedByATS
                case .timedOut                                     : throw OllamaError.timedOut
                case .cancelled                                    : throw CancellationError()
                default                                            : throw OllamaError.notRunning(displayHost(host))
            }
        }
    }

    // MARK: Wire format

    private nonisolated struct ChatRequest: Encodable {
        nonisolated struct Message: Encodable { let role: String; let content: String }
        nonisolated struct Options: Encodable { let temperature: Double; let num_ctx: Int }

        let model      : String
        let messages   : [Message]
        let stream     : Bool
        let options    : Options
        let keep_alive : String
    }

    private nonisolated struct ChatResponse: Decodable {
        nonisolated struct Message: Decodable { let content: String }
        let message: Message?
    }

    private nonisolated struct TagsResponse: Decodable {
        nonisolated struct Model: Decodable { let name: String }
        let models: [Model]
    }

    private nonisolated struct ErrorResponse: Decodable {
        let error: String
    }
}
