import Foundation

/// Скільки токенів запиту пішло з кешу, скільки записано в кеш, скільки оброблено заново.
struct CacheUsage: Sendable {
    let input: Int      // не закешовано
    let written: Int    // записано в кеш (дорожче на 25%)
    let read: Int       // прочитано з кешу (у ~10–20 разів дешевше)
    var total: Int { input + written + read }

    var note: String {
        if read > 0 { return "💾 з кешу \(read) із \(total) токенів" }
        if written > 0 { return "💾 у кеш записано \(written) токенів" }
        return "💾 кеш не задіяно (запит \(total) токенів)"
    }
}

/// Claude через Messages API (потокова відповідь, SSE).
struct AnthropicProvider: LLMProvider {
    let apiKey: String
    let model: String
    /// low | medium | high — менше = швидше. Для підказок наживо вистачає low.
    let effort: String
    /// Викликається на початку відповіді зі статистикою кешу.
    var onUsage: (@Sendable (CacheUsage) -> Void)?

    func stream(system: String, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        var body: [String: Any] = [
            "model": model,
            "max_tokens": 8000,
            "stream": true,
            // Кешуємо весь системний промпт (сценарій, CV, контекст, правила): він однаковий
            // між запитами, а змінюються лише репліки в messages. Мінімум для кешу на цих моделях — 512 токенів;
            // коротший префікс просто не кешується, без помилок. Час життя за замовчуванням — 5 хв, і кожне читання його продовжує.
            "system": [["type": "text", "text": system, "cache_control": ["type": "ephemeral"]]],
            "messages": messages.map { ["role": $0.role.rawValue, "content": $0.content] },
            "output_config": ["effort": effort],
        ]
        var headers = [
            "x-api-key": apiKey,
            "anthropic-version": "2026-10-21",
        ]
        // Якщо модель відмовить з міркувань безпеки, сервер сам перезапустить запит на резервній моделі.
        // Haiku цього не підтримує.
        if !model.contains("haiku") {
            body["fallbacks"] = "default"
            headers["anthropic-beta"] = "server-side-fallback-2026-07-01"
        }
        let key = apiKey
        let finalHeaders = headers
        let finalBody = body
        let onUsage = onUsage

        return HTTPStreaming.lines({
            if key.isEmpty { throw LLMError.missingKey }
            return try HTTPStreaming.jsonRequest(url: "https://api.anthropic.com/v1/messages", headers: finalHeaders, body: finalBody)
        }) { line in
            guard let data = HTTPStreaming.sseData(line), let obj = HTTPStreaming.json(data) else { return nil }
            switch obj["type"] as? String {
            case "message_start":
                if let usage = (obj["message"] as? [String: Any])?["usage"] as? [String: Any] {
                    onUsage?(CacheUsage(
                        input: usage["input_tokens"] as? Int ?? 0,
                        written: usage["cache_creation_input_tokens"] as? Int ?? 0,
                        read: usage["cache_read_input_tokens"] as? Int ?? 0))
                }
                return nil
            case "content_block_delta":
                let delta = obj["delta"] as? [String: Any]
                return delta?["type"] as? String == "text_delta" ? delta?["text"] as? String : nil
            case "message_delta":
                let stop = (obj["delta"] as? [String: Any])?["stop_reason"] as? String
                return stop == "refusal" ? "\n[модель відмовилась відповідати]" : nil
            case "error":
                let msg = (obj["error"] as? [String: Any])?["message"] as? String
                throw LLMError.api(msg ?? "Помилка Anthropic API")
            default:
                return nil
            }
        }
    }

    static func listModels(apiKey: String) async throws -> [String] {
        guard !apiKey.isEmpty else { throw LLMError.missingKey }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models?limit=100")!)
        req.timeoutInterval = 20
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw LLMError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (obj?["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
    }
}
