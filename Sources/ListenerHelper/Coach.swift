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
        Відповідай ТІЛЬКИ мовою: \(s.hintLanguageName).
        """
        let ctx = s.extraContext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ctx.isEmpty { text += "\n\nКонтекст від користувача:\n\(ctx)" }
        return text
    }

    static func hint(settings s: AppSettings, utterances: [Utterance]) -> (String, [ChatMessage]) {
        let system = baseSystem(s) + """


        Твоє завдання — коротка підказка в реальному часі:
        - максимум 3 пункти, кожен до 20 слів, без вступів і пояснень;
        - якщо співрозмовник поставив запитання — тезами запропонуй, що відповісти;
        - якщо користувач помилився або міг сказати краще — коротко вкажи;
        - якщо підказка зараз не потрібна — відповідай рівно одним символом «—».
        """
        let user = "Останні репліки:\n\(transcript(utterances))\n\nПідказка для мене зараз:"
        return (system, [ChatMessage(role: .user, content: user)])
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
