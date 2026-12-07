import Foundation

enum Speaker: String {
    case me, them
    var label: String { self == .me ? "Я" : "Співрозмовник" }
}

struct Utterance: Identifiable {
    let id = UUID()
    let speaker: Speaker
    let text: String
    let date = Date()
}

/// Формує промпти для LLM. Не залежить від провайдера.
@MainActor
enum Coach {
    static func transcript(_ utterances: [Utterance]) -> String {
        utterances.map { "\($0.speaker.label): \($0.text)" }.joined(separator: "\n")
    }

    private static func baseSystem(_ s: AppSettings) -> String {
        var text = """
        Ти — тренер, який слухає живу розмову користувача («Я») зі співрозмовником («Співрозмовник»).
        Сценарій: \(s.scenario.prompt)
        Транскрипт автоматичний і може містити помилки розпізнавання — враховуй це.
        Поради й пояснення пиши мовою: \(s.hintLanguageName).
        """
        let ctx = s.extraContext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ctx.isEmpty { text += "\n\nКонтекст від користувача:\n\(ctx)" }
        return text
    }

    /// Мова, якою користувач відповідатиме співрозмовнику.
    private static func answerLanguage(_ s: AppSettings) -> String {
        s.conversationLanguage == "auto" ? "тією ж мовою, якою говорить співрозмовник" : Language.title(for: s.conversationLanguage)
    }

    static func hint(settings s: AppSettings, utterances: [Utterance]) -> (String, [ChatMessage]) {
        let system = baseSystem(s) + """


        Твоє завдання — підказка в реальному часі, яку користувач прочитає за 2 секунди, поки говорить.
        Формат відповіді — рівно два рядки, без вступів і без markdown:
        💡 <мета-підказка: що зараз важливо зробити або сказати, до 12 слів>
        🗣 <приклад відповіді від першої особи, 1–3 короткі природні речення, мовою: \(answerLanguage(s))>

        Якщо співрозмовник не чекає відповіді і підказка не потрібна — відповідай рівно одним символом «—».
        """
        let user = "Останні репліки:\n\(transcript(utterances))\n\nПідказка для мене зараз:"
        return (system, [ChatMessage(role: .user, content: user)])
    }

    /// Розбирає відповідь моделі на мета-підказку і приклад відповіді.
    /// Якщо модель не дотрималась формату — весь текст іде в `meta`.
    static func parseHint(_ text: String) -> (meta: String, example: String) {
        var meta: [String] = []
        var example: [String] = []
        var inExample = false
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("🗣") {
                inExample = true
                line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("💡") {
                inExample = false
                line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
            line = line.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FE0F}*: "))
            if line.isEmpty { continue }
            if inExample { example.append(line) } else { meta.append(line) }
        }
        return (meta.joined(separator: " "), example.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "«»\"„“")))
    }

    static func review(settings s: AppSettings, utterances: [Utterance]) -> (String, [ChatMessage]) {
        let system = baseSystem(s) + """


        Розмова завершена. Зроби розбір для користувача:
        1. Що вдалося (2–3 пункти).
        2. Де можна було краще — конкретні моменти з цитатами і кращими формулюваннями.
        3. Що потренувати наступного разу (1–3 пункти).
        Будь конкретним і стислим.
        """
        return (system, [ChatMessage(role: .user, content: "Повний транскрипт:\n\(transcript(utterances))")])
    }
}
