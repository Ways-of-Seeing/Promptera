import Foundation

/// The local LLM backends Promptera can talk to.
public enum LLMProviderKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case ollama
    case lmStudio
    case openAICompatible

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ollama: return "Ollama"
        case .lmStudio: return "LM Studio"
        case .openAICompatible: return L10n.t("OpenAI-compatível")
        }
    }

    /// Default endpoint each provider listens on out of the box.
    public var defaultBaseURL: URL {
        switch self {
        case .ollama: return URL(string: "http://127.0.0.1:11434")!
        case .lmStudio: return URL(string: "http://127.0.0.1:1234")!
        case .openAICompatible: return URL(string: "http://127.0.0.1:8000")!
        }
    }

    public var helpText: String {
        switch self {
        case .ollama:
            return L10n.t("Servidor Ollama local (porta 11434). Recomendado para o Gemma.")
        case .lmStudio:
            return L10n.t("LM Studio local via API compatível com OpenAI (porta 1234). Ative o servidor local no LM Studio.")
        case .openAICompatible:
            return L10n.t("Qualquer servidor local compatível com a API OpenAI (vLLM, llama.cpp server, etc.).")
        }
    }

    /// Only Ollama supports pulling/downloading models from inside the app.
    public var supportsModelPull: Bool { self == .ollama }
}

/// Abstraction over a local LLM backend so the harnesses do not depend on Ollama
/// directly. Both `OllamaClient` and `OpenAICompatibleClient` conform to this.
///
/// All members are `async` because the concrete clients are actors.
public protocol LLMProvider: Sendable {
    func isAvailable() async -> Bool
    func fetchAvailableModels() async throws -> [OllamaModelInfo]
    func streamGenerate(
        model: String,
        prompt: String,
        system: String?,
        temperature: Double,
        format: String?
    ) async -> AsyncThrowingStream<String, Error>
    func isModelInstalled(_ name: String) async -> Bool
    func warmUp(model: String) async
    func setBaseURL(_ url: URL) async
    func currentBaseURL() async -> URL
}

public extension LLMProvider {
    /// Convenience overload matching the common call shape (no structured output).
    func streamGenerate(
        model: String,
        prompt: String,
        system: String? = nil,
        temperature: Double = 0.7
    ) async -> AsyncThrowingStream<String, Error> {
        await streamGenerate(
            model: model,
            prompt: prompt,
            system: system,
            temperature: temperature,
            format: nil
        )
    }

    func generateComplete(
        model: String,
        prompt: String,
        system: String? = nil,
        temperature: Double = 0.7,
        format: String? = nil
    ) async throws -> String {
        var accumulated = ""
        for try await token in await streamGenerate(
            model: model,
            prompt: prompt,
            system: system,
            temperature: temperature,
            format: format
        ) {
            accumulated += token
        }
        return accumulated
    }
}

/// Errors surfaced by OpenAI-compatible backends.
public enum OpenAICompatibleError: LocalizedError {
    case invalidResponse
    case serverError(Int, String)
    case decodingError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return L10n.t("Resposta inválida do servidor compatível com OpenAI.")
        case .serverError(let code, let msg):
            return L10n.t("Erro no servidor [%d]: %@", code, msg)
        case .decodingError(let msg):
            return L10n.t("Erro ao processar resposta do servidor: %@", msg)
        }
    }
}
