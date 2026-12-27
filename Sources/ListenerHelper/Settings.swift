import Foundation
import Security

enum ProviderKind: String, CaseIterable, Identifiable {
    case ollama, openAICompatible
    case anthropic, openai, openrouter, gemini, groq, deepseek, mistral
    var id: String { rawValue }

    static let local: [ProviderKind] = [.ollama, .openAICompatible]
    static let remote: [ProviderKind] = [.anthropic, .openai, .openrouter, .gemini, .groq, .deepseek, .mistral]

    var title: String {
        switch self {
        case .ollama: "Ollama"
        case .openAICompatible: "Свій OpenAI-сумісний сервер (LM Studio…)"
        case .anthropic: "Claude (Anthropic)"
        case .openai: "OpenAI"
        case .openrouter: "OpenRouter (сотні моделей)"
        case .gemini: "Google Gemini"
        case .groq: "Groq (дуже швидко)"
        case .deepseek: "DeepSeek"
        case .mistral: "Mistral"
        }
    }

    /// Адреса OpenAI-сумісного API. nil — для Ollama, Claude і свого сервера (там URL задається окремо).
    var presetBaseURL: String? {
        switch self {
        case .openai: "https://api.openai.com/v1"
        case .openrouter: "https://openrouter.ai/api/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .groq: "https://api.groq.com/openai/v1"
        case .deepseek: "https://api.deepseek.com/v1"
        case .mistral: "https://api.mistral.ai/v1"
        case .ollama, .openAICompatible, .anthropic: nil
        }
    }

    var keyPage: URL? {
        switch self {
        case .anthropic: URL(string: "https://platform.claude.com/settings/keys")
        case .openai: URL(string: "https://platform.openai.com/api-keys")
        case .openrouter: URL(string: "https://openrouter.ai/keys")
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        case .groq: URL(string: "https://console.groq.com/keys")
        case .deepseek: URL(string: "https://platform.deepseek.com/api_keys")
        case .mistral: URL(string: "https://console.mistral.ai/api-keys")
        case .ollama, .openAICompatible: nil
        }
    }

    var needsKey: Bool { ProviderKind.remote.contains(self) }

    var defaultModel: String {
        switch self {
        case .ollama: "gemma4:e2b"
        case .anthropic: "claude-opus-5-5"
        default: ""
        }
    }
}

enum Scenario: String, CaseIterable, Identifiable {
    case interview, sales, negotiation, language, free, medical
    var id: String { rawValue }
    var title: String {
        switch self {
        case .interview: "Співбесіда (я кандидат)"
        case .sales: "Продажі"
        case .negotiation: "Переговори"
        case .language: "Мовна практика"
        case .free: "Вільна розмова"
        case .medical: "Прийом пацієнта (для лікаря)"
        }
    }
    var prompt: String {
        switch self {
        case .interview:
            "Користувач проходить співбесіду як кандидат. Допомагай будувати відповідь за схемою «ситуація → що зробив → результат», нагадуй про конкретні приклади й цифри, підказуй уточнювальні запитання до інтерв'юера."
        case .sales:
            "Користувач веде продаж. Допомагай виявляти потреби, відпрацьовувати заперечення, не тиснути і вести до наступного кроку."
        case .negotiation:
            "Користувач веде переговори. Підказуй, як захищати свої інтереси, шукати взаємовигідні варіанти, не поступатися без обміну."
        case .language:
            "Користувач практикує іноземну мову. Виправляй його граматичні й лексичні помилки, пропонуй природніші формулювання і як підтримати розмову."
        case .free:
            "Звичайна розмова. Підказуй, як підтримати діалог, що уточнити і як краще сформулювати думку."
        case .medical:
            "Прийом пацієнта у сімейного лікаря."
        }
    }

    /// Лікар і пацієнт говорять в один мікрофон — системний звук не потрібен.
    var micOnly: Bool { self == .medical }
    /// Підказки лише за запитом (кнопка 💡 / ⌘↩), без автоматичних.
    var manualHintsOnly: Bool { self == .medical }
}

struct Language: Identifiable, Hashable {
    let code: String
    let title: String
    var id: String { code }

    static let all: [Language] = [
        .init(code: "auto", title: "Авто"),
        .init(code: "uk", title: "Українська"),
        .init(code: "en", title: "English"),
        .init(code: "pl", title: "Polski"),
        .init(code: "de", title: "Deutsch"),
        .init(code: "es", title: "Español"),
        .init(code: "fr", title: "Français"),
        .init(code: "ru", title: "Русский"),
    ]
    static func title(for code: String) -> String { all.first { $0.code == code }?.title ?? code }
}

/// Налаштування зберігаються в UserDefaults, ключі API — у Keychain.
@MainActor
final class AppSettings: ObservableObject {
    private let d = UserDefaults.standard

    // Розмова
    @Published var conversationLanguage: String { didSet { d.set(conversationLanguage, forKey: "conversationLanguage") } }
    /// "same" — мовою розмови, або код мови.
    @Published var hintLanguage: String { didSet { d.set(hintLanguage, forKey: "hintLanguage") } }
    @Published var scenario: Scenario { didSet { d.set(scenario.rawValue, forKey: "scenario") } }
    @Published var extraContext: String { didSet { d.set(extraContext, forKey: "extraContext") } }
    /// Моє CV / розповідь про себе — окремо від контексту дзвінка (вакансії тощо).
    @Published var cvContext: String { didSet { d.set(cvContext, forKey: "cvContext") } }
    @Published var autoHints: Bool { didSet { d.set(autoHints, forKey: "autoHints") } }
    /// Скільки секунд має бути тихо (в обох джерелах), перш ніж прийде автопідказка.
    @Published var hintDelay: Double { didSet { d.set(hintDelay, forKey: "hintDelay") } }

    // Розпізнавання
    @Published var whisperModel: String { didSet { d.set(whisperModel, forKey: "whisperModel") } }
    @Published var micThreshold: Double { didSet { d.set(micThreshold, forKey: "micThreshold") } }
    @Published var echoCancellation: Bool { didSet { d.set(echoCancellation, forKey: "echoCancellation") } }
    /// UID мікрофона; порожньо — системний за замовчуванням.
    @Published var micDeviceUID: String { didSet { d.set(micDeviceUID, forKey: "micDeviceUID") } }

    // LLM
    @Published var provider: ProviderKind { didSet { d.set(provider.rawValue, forKey: "provider") } }
    @Published var ollamaURL: String { didSet { d.set(ollamaURL, forKey: "ollamaURL") } }
    @Published var openAIURL: String { didSet { d.set(openAIURL, forKey: "openAIURL") } }
    @Published var anthropicEffort: String { didSet { d.set(anthropicEffort, forKey: "anthropicEffort") } }
    /// Модель і ключ зберігаються окремо для кожного провайдера.
    @Published private var models: [String: String] { didSet { d.set(models, forKey: "models") } }
    @Published private var keys: [String: String] = [:]

    // Приватність
    @Published var hideFromScreenShare: Bool { didSet { d.set(hideFromScreenShare, forKey: "hideFromScreenShare") } }

    static let whisperModels: [(id: String, title: String)] = [
        ("large-v3-v20240930_626MB", "large-v3 turbo (найкраще, ~600 МБ)"),
        ("small", "small (швидше, гірше для української)"),
        ("base", "base (дуже швидко, слабко)"),
    ]

    init() {
        conversationLanguage = d.string(forKey: "conversationLanguage") ?? "uk"
        hintLanguage = d.string(forKey: "hintLanguage") ?? "uk"
        scenario = Scenario(rawValue: d.string(forKey: "scenario") ?? "") ?? .interview
        extraContext = d.string(forKey: "extraContext") ?? ""
        cvContext = d.string(forKey: "cvContext") ?? ""
        autoHints = d.object(forKey: "autoHints") as? Bool ?? true
        hintDelay = d.object(forKey: "hintDelay") as? Double ?? 2.5

        whisperModel = d.string(forKey: "whisperModel") ?? "large-v3-v20240930_626MB"
        micThreshold = d.object(forKey: "micThreshold") as? Double ?? 0.01
        echoCancellation = d.object(forKey: "echoCancellation") as? Bool ?? false
        micDeviceUID = d.string(forKey: "micDeviceUID") ?? ""

        provider = ProviderKind(rawValue: d.string(forKey: "provider") ?? "") ?? .ollama
        ollamaURL = d.string(forKey: "ollamaURL") ?? "http://localhost:11434"
        openAIURL = d.string(forKey: "openAIURL") ?? "http://localhost:1234/v1"
        anthropicEffort = d.string(forKey: "anthropicEffort") ?? "low"
        var m = d.dictionary(forKey: "models") as? [String: String] ?? [:]
        // Перенесення налаштувань з першої версії
        if let v = d.string(forKey: "ollamaModel"), m["ollama"] == nil { m["ollama"] = v }
        if let v = d.string(forKey: "anthropicModel"), m["anthropic"] == nil { m["anthropic"] = v }
        if let v = d.string(forKey: "openAIModel"), m["openAICompatible"] == nil { m["openAICompatible"] = v }
        models = m
        var k: [String: String] = [:]
        for kind in ProviderKind.allCases {
            let legacy = kind == .anthropic ? "anthropicKey" : kind == .openAICompatible ? "openAIKey" : nil
            if let value = Keychain.get("key.\(kind.rawValue)") ?? legacy.flatMap(Keychain.get) {
                k[kind.rawValue] = value
            }
        }
        keys = k

        hideFromScreenShare = d.object(forKey: "hideFromScreenShare") as? Bool ?? true
    }

    func model(for kind: ProviderKind) -> String { models[kind.rawValue] ?? kind.defaultModel }
    func setModel(_ value: String, for kind: ProviderKind) { models[kind.rawValue] = value }
    func key(for kind: ProviderKind) -> String { keys[kind.rawValue] ?? "" }
    func setKey(_ value: String, for kind: ProviderKind) {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        keys[kind.rawValue] = v
        Keychain.set("key.\(kind.rawValue)", v)
    }
    func baseURL(for kind: ProviderKind) -> String { kind.presetBaseURL ?? openAIURL }

    func makeProvider(onUsage: (@Sendable (CacheUsage) -> Void)? = nil) -> LLMProvider {
        let kind = provider
        switch kind {
        case .ollama:
            return OllamaProvider(baseURL: ollamaURL, model: model(for: kind))
        case .anthropic:
            return AnthropicProvider(apiKey: key(for: kind), model: model(for: kind), effort: anthropicEffort, onUsage: onUsage)
        default:
            return OpenAICompatibleProvider(baseURL: baseURL(for: kind), apiKey: key(for: kind),
                                            model: model(for: kind), requiresKey: kind.needsKey)
        }
    }

    /// Список моделей, доступних у вибраного провайдера.
    func fetchModels() async throws -> [String] {
        let kind = provider
        switch kind {
        case .ollama:
            return await OllamaProvider.listModels(baseURL: ollamaURL)
        case .anthropic:
            return try await AnthropicProvider.listModels(apiKey: key(for: kind))
        default:
            return try await OpenAICompatibleProvider.listModels(baseURL: baseURL(for: kind), apiKey: key(for: kind))
        }
    }

    var hintLanguageName: String {
        if hintLanguage == "same" {
            return conversationLanguage == "auto" ? "тією ж мовою, якою йде розмова" : Language.title(for: conversationLanguage)
        }
        return Language.title(for: hintLanguage)
    }
}

enum Keychain {
    private static let service = "local.listenerhelper"

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ account: String, _ value: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}
