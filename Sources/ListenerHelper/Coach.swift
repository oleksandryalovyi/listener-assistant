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
        if !ctx.isEmpty { text += "\n\nКонтекст дзвінка:\n\(ctx)" }
        let cv = s.cvContext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cv.isEmpty {
            text += """


            CV / про користувача («Я»). У прикладах відповіді спирайся лише на ці факти \
            і не вигадуй досвіду, якого тут немає:
            \(cv)
            """
        }
        return text
    }

    /// Мова, якою користувач відповідатиме співрозмовнику.
    private static func answerLanguage(_ s: AppSettings) -> String {
        s.conversationLanguage == "auto" ? "тією ж мовою, якою говорить співрозмовник" : Language.title(for: s.conversationLanguage)
    }

    static func hint(settings s: AppSettings, utterances: [Utterance]) -> (String, [ChatMessage]) {
        let system = baseSystem(s) + """


        Твоє завдання — підказка в реальному часі. Користувач читає її одним поглядом, поки говорить, \
        тому вона має бути дуже короткою і простою.
        Формат відповіді — рівно два рядки, без вступів і без markdown:
        🔑 <3–4 ключові слова або короткі фрази через « · » — те, що наштовхне на відповідь; мовою: \(s.hintLanguageName)>
        🗣 <приклад відповіді від першої особи, розгортає ключові слова: 1–2 короткі речення, до 25 слів; мовою: \(answerLanguage(s))>

        Правила:
        - Пиши простими повсякденними словами, як у розмові. Без складних термінів, канцеляриту й зайвих англіцизмів.
        - Якщо мова розмови іноземна — використовуй просту лексику (рівень B1), короткі речення, без ідіом.
        - Ніяких порад на кшталт «спробуй…» чи «варто…»: тільки ключові слова і приклад відповіді.
        - Якщо співрозмовник не чекає відповіді і підказка не потрібна — відповідай рівно одним символом «—».
        """
        let user = "Останні репліки:\n\(transcript(utterances))\n\nПідказка для мене зараз:"
        return (system, [ChatMessage(role: .user, content: user)])
    }

    /// Розбирає відповідь моделі на ключові слова і приклад відповіді.
    /// Якщо модель не дотрималась формату (немає жодної позначки) — весь текст іде в `example`.
    static func parseHint(_ text: String) -> (keywords: String, example: String) {
        var keywords: [String] = []
        var example: [String] = []
        var inExample = false
        var sawMarker = false
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("🗣") {
                inExample = true
                sawMarker = true
                line = String(line.dropFirst())
            } else if line.hasPrefix("🔑") || line.hasPrefix("💡") {
                inExample = false
                sawMarker = true
                line = String(line.dropFirst())
            }
            line = line.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FE0F}*: ").union(.whitespaces))
            if line.isEmpty { continue }
            if inExample { example.append(line) } else { keywords.append(line) }
        }
        let quotes = CharacterSet(charactersIn: "«»\"„“")
        if !sawMarker {
            return ("", text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return (keywords.joined(separator: " "), example.joined(separator: " ").trimmingCharacters(in: quotes))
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
