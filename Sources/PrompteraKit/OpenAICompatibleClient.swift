import Foundation

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Talks to any local server that exposes the OpenAI Chat Completions API
/// (`/v1/models` and `/v1/chat/completions`). Works with LM Studio, vLLM,
/// llama.cpp server and other OpenAI-compatible backends.
public actor OpenAICompatibleClient: LLMProvider {
    public private(set) var baseURL: URL
    private var apiKey: String?
    private let keyStore: (any ProviderKeyStore)?
    private let session: URLSession

    public init(baseURL: URL, apiKey: String? = nil) {
        self.init(baseURL: baseURL, apiKey: apiKey, keyStore: nil)
    }

    init(baseURL: URL, apiKey: String? = nil, keyStore: (any ProviderKeyStore)?) {
        self.keyStore = keyStore
        self.baseURL = baseURL
        self.apiKey = apiKey
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 300
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        self.session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    public func setBaseURL(_ url: URL) async {
        if url != baseURL { apiKey = nil }
        self.baseURL = url
    }

    public func currentBaseURL() async -> URL {
        baseURL
    }

    public static func supportsKey(_ url: URL) -> Bool {
        guard let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else { return false }
        return url.scheme?.lowercased() == "https" ||
            (url.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host.lowercased()))
    }

    func updateKey(_ value: String?, for endpoint: URL) async throws {
        guard let keyStore, baseURL == endpoint, Self.supportsKey(endpoint) else {
            throw ProviderKeyError.unsupportedEndpoint
        }
        let key = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let key, key.isEmpty || !key.utf8.allSatisfy({ (33...126).contains($0) }) {
            throw ProviderKeyError.invalidKey
        }
        try await keyStore.write(key, for: endpoint)
    }

    func makeRequest(path: String) async throws -> URLRequest {
        // Capture the destination before awaiting Keychain. A provider switch
        // cannot move an in-flight credential to another server.
        let endpoint = baseURL
        var request = URLRequest(url: endpoint.appendingPathComponent(path))
        let allowed = Self.supportsKey(endpoint)
        let stored = allowed ? try await keyStore?.read(for: endpoint) : nil
        if let key = stored ?? apiKey, !key.isEmpty {
            guard allowed else { throw ProviderKeyError.unsupportedEndpoint }
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    public func isAvailable() async -> Bool {
        do {
            var request = try await makeRequest(path: "v1/models")
            request.timeoutInterval = 2.0
            let (_, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse {
                return (200...299).contains(http.statusCode)
            }
            return false
        } catch {
            return false
        }
    }

    public func fetchAvailableModels() async throws -> [OllamaModelInfo] {
        let request = try await makeRequest(path: "v1/models")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw OpenAICompatibleError.invalidResponse
            }
            guard (200...299).contains(http.statusCode) else {
                throw OpenAICompatibleError.serverError(
                    http.statusCode,
                    HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
                )
            }

            struct ModelsResponse: Decodable {
                struct Entry: Decodable { let id: String }
                let data: [Entry]
            }

            let decoded = try JSONDecoder().decode(ModelsResponse.self, from: data)
            return decoded.data.map {
                OllamaModelInfo(name: $0.id, size: nil, modifiedAt: nil)
            }
        } catch let err as OpenAICompatibleError {
            throw err
        } catch {
            throw OpenAICompatibleError.decodingError(error.localizedDescription)
        }
    }

    public func isModelInstalled(_ name: String) async -> Bool {
        do {
            let models = try await fetchAvailableModels()
            return models.contains { $0.name == name }
        } catch {
            return false
        }
    }

    /// OpenAI-compatible servers load models on demand; nothing to pre-warm.
    public func warmUp(model: String) async {}

    public func streamGenerate(
        model: String,
        prompt: String,
        system: String?,
        temperature: Double,
        format: String?
    ) async -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var messages: [[String: String]] = []
                if let system, !system.isEmpty {
                    messages.append(["role": "system", "content": system])
                }
                messages.append(["role": "user", "content": prompt])

                var payload: [String: Any] = [
                    "model": model,
                    "messages": messages,
                    "stream": true,
                    "temperature": temperature
                ]
                if format == "json" {
                    payload["response_format"] = ["type": "json_object"]
                }

                do {
                    var request = try await makeRequest(path: "v1/chat/completions")
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.httpBody = try JSONSerialization.data(withJSONObject: payload)
                    let (bytes, response) = try await session.bytes(for: request)

                    guard let http = response as? HTTPURLResponse else {
                        continuation.finish(throwing: OpenAICompatibleError.invalidResponse)
                        return
                    }
                    guard (200...299).contains(http.statusCode) else {
                        continuation.finish(throwing: OpenAICompatibleError.serverError(http.statusCode, "Falha na chamada"))
                        return
                    }

                    let decoder = JSONDecoder()
                    struct Chunk: Decodable {
                        struct Choice: Decodable {
                            struct Delta: Decodable { let content: String? }
                            let delta: Delta
                        }
                        let choices: [Choice]
                    }

                    for try await line in bytes.lines {
                        guard !Task.isCancelled else { break }
                        guard line.hasPrefix("data:") else { continue }
                        let payloadString = line.dropFirst("data:".count)
                            .trimmingCharacters(in: .whitespaces)
                        if payloadString == "[DONE]" { break }
                        guard !payloadString.isEmpty,
                              let data = payloadString.data(using: .utf8) else { continue }
                        if let chunk = try? decoder.decode(Chunk.self, from: data),
                           let piece = chunk.choices.first?.delta.content,
                           !piece.isEmpty {
                            continuation.yield(piece)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }
}
