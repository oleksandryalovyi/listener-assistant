import Foundation

enum Speaker: String {
    case me, them
    /// Режим «тільки мікрофон»: усі, хто в кімнаті (лікар і пацієнт), без розділення.
    case room
    var label: String {
        switch self {
        case .me: "Я"
        case .them: "Співрозмовник"
        case .room: "Прийом"
        }
    }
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

    // MARK: - Прийом пацієнта

    private static func clinicalBase(_ s: AppSettings) -> String {
        var text = """
        Ти — асистент для сімейного лікаря під час прийому. Користувач — ліцензований лікар; \
        твої відповіді — допоміжні клінічні міркування для нього, остаточні рішення приймає лікар.
        Транскрипт записаний одним мікрофоном: у ньому змішані репліки лікаря і пацієнта без позначки, хто говорить, \
        і можливі помилки автоматичного розпізнавання (особливо в назвах препаратів і симптомів) — враховуй це.
        Спирайся на доказову медицину і чинні клінічні протоколи.
        Пиши мовою: \(s.hintLanguageName). Стисло, без вступів і загальних застережень.
        """
        let ctx = s.extraContext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ctx.isEmpty { text += "\n\nДодаткові дані про пацієнта від лікаря:\n\(ctx)" }
        return text
    }

    static func clinical(settings s: AppSettings, utterances: [Utterance]) -> (String, [ChatMessage]) {
        let system = clinicalBase(s) + """


        Дай клінічну підказку за таким форматом (пропускай розділ, якщо сказати нічого):
        ⚠️ Червоні прапорці — що треба виключити терміново (лише якщо є підстави).
        🩺 Ймовірні діагнози — 2–4 варіанти від найімовірнішого, кожен з коротким обґрунтуванням із розмови.
        🔬 Обстеження й аналізи — що призначити для підтвердження/виключення.
        💊 Лікування — групи препаратів і приклади діючих речовин зі стандартними дозами для дорослих; \
        познач, які протипоказання і взаємодії перевірити.
        ❓ Уточнити в пацієнта — 2–3 найважливіші запитання, яких бракує для діагнозу.
        Якщо інформації замало для діагнозу — так і скажи і зосередься на запитаннях.
        """
        let user = "Транскрипт прийому:\n\(transcript(utterances))\n\nКлінічна підказка:"
        return (system, [ChatMessage(role: .user, content: user)])
    }

    static func visitSummary(settings s: AppSettings, utterances: [Utterance]) -> (String, [ChatMessage]) {
        let system = clinicalBase(s) + """


        Прийом завершено. Склади стислий запис для медичної картки у форматі SOAP:
        S — скарги й анамнез (зі слів пацієнта);
        O — об'єктивні дані, якщо прозвучали (огляд, показники);
        A — оцінка: робочий діагноз і диференційні варіанти;
        P — план: обстеження, лікування, рекомендації, контроль.
        Не вигадуй даних, яких немає в розмові — позначай «не зазначено».
        """
        return (system, [ChatMessage(role: .user, content: "Транскрипт прийому:\n\(transcript(utterances))")])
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
