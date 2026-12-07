import Foundation

/// Будь-який сервер з OpenAI-сумісним API: LM Studio, llama.cpp server, vLLM,
/// OpenRouter, Groq, OpenAI тощо. `baseURL` — до `/v1` включно.
struct OpenAICompatibleProvider: LLMProvider {
    let baseURL: String
    let apiKey: String
    let model: String
    var requiresKey = false

    func stream(system: String, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        if requiresKey && apiKey.isEmpty {
            return AsyncThrowingStream { $0.finish(throwing: LLMError.missingKey) }
        }
        if model.isEmpty {
            return AsyncThrowingStream { $0.finish(throwing: LLMError.api("Не вибрано модель у налаштуваннях")) }
        }
        let url = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/chat/completions"
        let msgs: [[String: String]] = [["role": "system", "content": system]]
            + messages.map { ["role": $0.role.rawValue, "content": $0.content] }
        let body: [String: Any] = ["model": model, "messages": msgs, "stream": true]
        let headers: [String: String] = apiKey.isEmpty ? [:] : ["Authorization": "Bearer \(apiKey)"]

        return HTTPStreaming.lines({ try HTTPStreaming.jsonRequest(url: url, headers: headers, body: body) }) { line in
            guard let data = HTTPStreaming.sseData(line), data != "[DONE]",
                  let obj = HTTPStreaming.json(data) else { return nil }
            if let err = obj["error"] as? [String: Any] {
                throw LLMError.api(err["message"] as? String ?? "Помилка API")
            }
            let choice = (obj["choices"] as? [[String: Any]])?.first
            return (choice?["delta"] as? [String: Any])?["content"] as? String
        }
    }

    /// GET /models — є у всіх OpenAI-сумісних API.
    static func listModels(baseURL: String, apiKey: String) async throws -> [String] {
        let url = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/models"
        guard let u = URL(string: url) else { throw LLMError.badURL(url) }
        var req = URLRequest(url: u)
        req.timeoutInterval = 20
        if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw LLMError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let items = obj?["data"] as? [[String: Any]] ?? []
        // Gemini віддає id у вигляді "models/gemini-…"
        return items.compactMap { ($0["id"] as? String)?.replacingOccurrences(of: "models/", with: "") }.sorted()
    }
}
