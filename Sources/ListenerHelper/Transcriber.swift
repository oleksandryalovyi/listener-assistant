import Foundation
import WhisperKit

/// Локальне розпізнавання мови через WhisperKit (CoreML, Apple Silicon).
/// Мова передається в кожен виклик, тож її можна міняти прямо під час розмови.
actor Transcriber {
    private var pipe: WhisperKit?
    private var loadedModel: String?

    /// Типові «галюцинації» Whisper на тиші/шумі.
    private let junkPhrases = [
        "дякую за перегляд", "субтитри", "редактор субтитрів", "продовження слідує",
        "thank you for watching", "thanks for watching", "subtitles by",
        "napisy", "dziękuję za uwagę", "спасибо за просмотр", "редактор субтитров",
    ]

    func load(model: String) async throws {
        if loadedModel == model, pipe != nil { return }
        pipe = nil
        let config = WhisperKitConfig(model: model, verbose: false, logLevel: .error, prewarm: true, load: true, download: true)
        pipe = try await WhisperKit(config)
        loadedModel = model
    }

    /// `language`: код ISO ("uk", "en", …) або "auto".
    func transcribe(_ samples: [Float], language: String) async throws -> String {
        guard let pipe else { return "" }
        var options = DecodingOptions()
        if language == "auto" {
            options.language = nil
            options.detectLanguage = true
        } else {
            options.language = language
            options.detectLanguage = false
        }
        options.usePrefillPrompt = true
        options.skipSpecialTokens = true
        options.withoutTimestamps = true
        options.temperature = 0

        let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
        let text = results.map(\.text).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return isJunk(text) ? "" : text
    }

    private func isJunk(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.isEmpty { return true }
        // Тільки службові позначки на кшталт "[Music]" або "(музика)"
        let stripped = lower.replacingOccurrences(of: #"[\[\(\*].*?[\]\)\*]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if stripped.isEmpty { return true }
        return lower.count < 80 && junkPhrases.contains { lower.contains($0) }
    }
}
