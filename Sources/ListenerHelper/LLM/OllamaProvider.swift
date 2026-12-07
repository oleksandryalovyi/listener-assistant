import Foundation

/// Локальні моделі через Ollama (http://localhost:11434).
struct OllamaProvider: LLMProvider {
    let baseURL: String
    let model: String

    func stream(system: String, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        let url = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/chat"
        let msgs: [[String: String]] = [["role": "system", "content": system]]
            + messages.map { ["role": $0.role.rawValue, "content": $0.content] }
        let body: [String: Any] = [
            "model": model,
            "messages": msgs,
            "stream": true,
            "keep_alive": "30m",
            // Для «думаючих» моделей (gemma4, qwen3…) вимикаємо роздуми — інакше підказка приходить у рази повільніше.
            "think": false,
            "options": ["temperature": 0.4],
        ]
        return HTTPStreaming.lines({ try HTTPStreaming.jsonRequest(url: url, body: body) }) { line in
            guard let obj = HTTPStreaming.json(line) else { return nil }
            if let err = obj["error"] as? String { throw LLMError.api(err) }
            return (obj["message"] as? [String: Any])?["content"] as? String
        }
    }

    /// Список встановлених моделей (для вибору в налаштуваннях).
    static func listModels(baseURL: String) async -> [String] {
        let url = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/tags"
        guard let u = URL(string: url),
              let (data, _) = try? await URLSession.shared.data(from: u),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = obj["models"] as? [[String: Any]] else { return [] }
        return models.compactMap { $0["name"] as? String }.sorted()
    }
}
