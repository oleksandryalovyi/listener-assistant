import Foundation

struct ChatMessage: Sendable {
    enum Role: String, Sendable { case user, assistant }
    let role: Role
    let content: String
}

/// Єдиний інтерфейс для будь-якого LLM. Щоб додати нового провайдера —
/// реалізуй цей протокол і додай варіант у `ProviderKind` (Settings.swift).
protocol LLMProvider: Sendable {
    func stream(system: String, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error>
}

enum LLMError: LocalizedError {
    case badURL(String)
    case http(Int, String)
    case api(String)
    case missingKey

    var errorDescription: String? {
        switch self {
        case .badURL(let u): "Некоректна адреса: \(u)"
        case .http(let code, let body): "HTTP \(code): \(body.prefix(300))"
        case .api(let msg): msg
        case .missingKey: "Не вказано API-ключ у налаштуваннях"
        }
    }
}

enum HTTPStreaming {
    static func jsonRequest(url: String, headers: [String: String] = [:], body: [String: Any]) throws -> URLRequest {
        guard let u = URL(string: url) else { throw LLMError.badURL(url) }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    /// Виконує запит і віддає текстові шматки, які `parse` витягує з кожного рядка відповіді
    /// (NDJSON для Ollama або SSE для OpenAI/Anthropic).
    static func lines(
        _ makeRequest: @escaping @Sendable () throws -> URLRequest,
        parse: @escaping @Sendable (String) throws -> String?
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await URLSession.shared.bytes(for: try makeRequest())
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        var body = ""
                        for try await line in bytes.lines {
                            body += line
                            if body.count > 2000 { break }
                        }
                        throw LLMError.http(http.statusCode, body)
                    }
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        if let piece = try parse(line), !piece.isEmpty {
                            continuation.yield(piece)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func json(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// Повертає вміст SSE-рядка `data: ...` або nil.
    static func sseData(_ line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        return line.dropFirst(5).trimmingCharacters(in: .whitespaces)
    }
}
