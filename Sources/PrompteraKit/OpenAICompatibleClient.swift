import Foundation

/// Talks to any local server that exposes the OpenAI Chat Completions API
/// (`/v1/models` and `/v1/chat/completions`). Works with LM Studio, vLLM,
/// llama.cpp server and other OpenAI-compatible backends.
public actor OpenAICompatibleClient: LLMProvider {
    public private(set) var baseURL: URL
    private let apiKey: String?
    private let session: URLSession

    public init(baseURL: URL, apiKey: String? = nil) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: config)
    }

    public func setBaseURL(_ url: URL) async {
        self.baseURL = url
    }

    public func currentBaseURL() async -> URL {
        baseURL
    }

    private var authHeaders: [String: String] {
        guard let apiKey, !apiKey.isEmpty else { return [:] }
        return ["Authorization": "Bearer \(apiKey)"]
    }

    private func makeRequest(path: String) -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        for (field, value) in authHeaders {
            request.setValue(value, forHTTPHeaderField: field)
        }
        return request
    }

    public func isAvailable() async -> Bool {
        var request = makeRequest(path: "v1/models")
        request.httpMethod = "GET"
        request.timeoutInterval = 2.0
        do {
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
        var request = makeRequest(path: "v1/models")
        request.httpMethod = "GET"

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw OpenAICompatibleError.invalidResponse
            }
            guard (200...299).contains(http.statusCode) else {
                throw OpenAICompatibleError.serverError(
                    http.statusCode,
                    String(data: data, encoding: .utf8) ?? ""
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
                var request = makeRequest(path: "v1/chat/completions")
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")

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
