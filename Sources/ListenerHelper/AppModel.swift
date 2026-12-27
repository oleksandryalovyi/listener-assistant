import AppKit
import AVFoundation
import Foundation
import UniformTypeIdentifiers

struct Hint: Identifiable {
    let id = UUID()
    var text: String
    var isReview = false
    /// Клінічна підказка (сценарій «Прийом пацієнта») — показується цілим текстом.
    var isClinical = false
    let date = Date()
}

/// Елемент стрічки чату: репліка або підказка.
enum ChatItem: Identifiable {
    case utterance(Utterance)
    case hint(Hint)

    var id: UUID {
        switch self {
        case .utterance(let u): u.id
        case .hint(let h): h.id
        }
    }
    var date: Date {
        switch self {
        case .utterance(let u): u.date
        case .hint(let h): h.date
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    enum Mode { case idle, session, test }

    @Published var utterances: [Utterance] = []
    @Published var hints: [Hint] = []          // у хронологічному порядку
    @Published var status = "Готово до старту"
    @Published private(set) var mode: Mode = .idle
    @Published var isStarting = false
    @Published var isThinking = false
    @Published var micLevel: Float = 0
    @Published var systemLevel: Float = 0
    @Published var micDeviceName = ""
    @Published var systemAudioOK = false
    @Published var systemAudioError = ""
    /// Статистика кешу промпту з останнього запиту до Claude.
    @Published var cacheNote = ""

    // Результати перевірки звуку
    @Published var testMicPhrases = 0
    @Published var testSystemPhrases = 0
    @Published var testMicText = ""
    @Published var testSystemText = ""

    var isRunning: Bool { mode == .session }
    var isTesting: Bool { mode == .test }

    let settings: AppSettings
    private let transcriber = Transcriber()
    private var mic: MicCapture?
    private var system: SystemAudioCapture?
    private var micSegmenter: Segmenter?
    private var systemSegmenter: Segmenter?
    private var llmTask: Task<Void, Never>?
    private var levelTimer: Timer?
    private var hintTask: Task<Void, Never>?
    /// Коли востаннє було чути голос (мікрофон або системний звук).
    private var lastVoiceAt = Date.distantPast

    static let systemThreshold: Float = 0.004

    init(settings: AppSettings) {
        self.settings = settings
    }

    // MARK: - Старт / стоп

    func toggle() {
        if mode == .session {
            stop()
        } else {
            Task { await start(.session) }
        }
    }

    func toggleTest() {
        if mode == .test {
            stop()
        } else {
            Task { await start(.test) }
        }
    }

    func start(_ newMode: Mode) async {
        guard newMode != .idle, !isStarting else { return }
        if mode != .idle { stop() }
        isStarting = true
        defer { isStarting = false }

        if newMode == .test {
            testMicPhrases = 0
            testSystemPhrases = 0
            testMicText = ""
            testSystemText = ""
        }

        status = "Запит доступу до мікрофона…"
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            status = "Немає доступу до мікрофона (Системні налаштування → Приватність)"
            return
        }

        status = "Завантажую Whisper «\(settings.whisperModel)» (перший раз може бути довго)…"
        do {
            try await transcriber.load(model: settings.whisperModel)
        } catch {
            status = "Whisper: \(error.localizedDescription)"
            return
        }

        // Мікрофон = я
        let micOnly = newMode == .session && settings.scenario.micOnly
        let micSpeaker: Speaker = micOnly ? .room : .me
        let micSeg = Segmenter(threshold: Float(settings.micThreshold))
        let m = MicCapture(deviceUID: settings.micDeviceUID, voiceProcessing: settings.echoCancellation)
        m.onSamples = { [weak self] samples in
            for chunk in micSeg.feed(samples) {
                Task { @MainActor in self?.handle(chunk, from: micSpeaker) }
            }
        }
        m.onEvent = { [weak self, weak m] text in
            Task { @MainActor in
                self?.status = text
                self?.micDeviceName = m?.deviceName ?? ""
            }
        }
        do {
            try m.start()
        } catch {
            status = "Мікрофон: \(error.localizedDescription)"
            return
        }
        mic = m
        micSegmenter = micSeg
        micDeviceName = m.deviceName

        // Системний звук = співрозмовник (не потрібен у режимі «тільки мікрофон»)
        if !micOnly {
            let sysSeg = Segmenter(threshold: Self.systemThreshold)
            let s = SystemAudioCapture()
            s.onSamples = { [weak self] samples in
                for chunk in sysSeg.feed(samples) {
                    Task { @MainActor in self?.handle(chunk, from: .them) }
                }
            }
            s.onError = { [weak self] error in
                Task { @MainActor in
                    self?.systemAudioOK = false
                    self?.status = "Системний звук зупинився: \(error.localizedDescription)"
                }
            }
            do {
                try await s.start()
                system = s
                systemSegmenter = sysSeg
                systemAudioOK = true
                systemAudioError = ""
            } catch {
                systemAudioOK = false
                systemAudioError = error.localizedDescription
            }
        }

        mode = newMode
        if micOnly {
            status = "Слухаю тільки мікрофон (\(micDeviceName)). Підказка — кнопкою 💡 або ⌘↩"
        } else if !systemAudioOK {
            status = "Чую лише мікрофон. Дай дозвіл «Запис екрана й системного аудіо» і перезапусти програму."
        } else {
            status = newMode == .test ? "Перевірка: говори і ввімкни будь-яке відео" : "Слухаю… (мікрофон: \(micDeviceName))"
        }

        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickLevels() }
        }
    }

    private func tickLevels() {
        micSegmenter?.threshold = Float(settings.micThreshold)
        let micPeak = micSegmenter?.takePeak() ?? 0
        let systemPeak = systemSegmenter?.takePeak() ?? 0
        if micPeak > Float(settings.micThreshold) || systemPeak > Self.systemThreshold { lastVoiceAt = Date() }
        // плавне спадання, щоб індикатор не «блимав»
        micLevel = max(micPeak, micLevel * 0.6)
        systemLevel = max(systemPeak, systemLevel * 0.6)
    }

    func stop() {
        let wasSession = mode == .session
        levelTimer?.invalidate()
        levelTimer = nil
        hintTask?.cancel()
        mic?.stop()
        if wasSession {
            if let chunk = micSegmenter?.flush() { handle(chunk, from: .me) }
            if let chunk = systemSegmenter?.flush() { handle(chunk, from: .them) }
        }
        let s = system
        Task { await s?.stop() }
        mic = nil
        system = nil
        micSegmenter = nil
        systemSegmenter = nil
        mode = .idle
        micLevel = 0
        systemLevel = 0
        status = "Зупинено"
        if wasSession { saveTranscript() }
    }

    func clear() {
        hintTask?.cancel()
        llmTask?.cancel()
        utterances = []
        hints = []
    }

    // MARK: - Транскрипція

    private func handle(_ chunk: [Float], from speaker: Speaker) {
        let language = settings.conversationLanguage
        let isTest = mode == .test
        if isTest {
            if speaker == .them { testSystemPhrases += 1 } else { testMicPhrases += 1 }
        }
        Task {
            do {
                let text = try await transcriber.transcribe(chunk, language: language)
                if isTest {
                    let shown = text.isEmpty ? "(фразу почуто, але текст не розпізнано)" : text
                    if speaker == .them { testSystemText = shown } else { testMicText = shown }
                    return
                }
                guard !text.isEmpty else { return }
                utterances.append(Utterance(speaker: speaker, text: text))
                // Нова репліка робить попередню підказку, що ще чекає, неактуальною
                hintTask?.cancel()
                if speaker == .them && settings.autoHints && !settings.scenario.manualHintsOnly { scheduleHint() }
            } catch {
                status = "Розпізнавання: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - LLM

    /// Автопідказка: чекаємо, поки всі помовчать `hintDelay` секунд, щоб не перебивати,
    /// поки людина ще договорює. Якщо хтось заговорив — відлік починається заново.
    /// Якщо за цей час з'явилась нова репліка (твоя відповідь) — підказку скасовано.
    private func scheduleHint() {
        hintTask?.cancel()
        hintTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let remaining = self.settings.hintDelay - Date().timeIntervalSince(self.lastVoiceAt)
                if remaining <= 0 { break }
                try? await Task.sleep(nanoseconds: UInt64(min(remaining, 0.5) * 1_000_000_000))
            }
            guard let self, !Task.isCancelled, self.mode == .session else { return }
            self.requestHint()
        }
    }

    func requestHint() {
        guard !utterances.isEmpty else { return }
        hintTask?.cancel()
        if settings.scenario == .medical {
            // Для клінічної підказки важливий увесь прийом, а не лише останні репліки
            let (system, messages) = Coach.clinical(settings: settings, utterances: Array(utterances.suffix(300)))
            run(system: system, messages: messages, isReview: false, isClinical: true)
        } else {
            let (system, messages) = Coach.hint(settings: settings, utterances: Array(utterances.suffix(20)))
            run(system: system, messages: messages, isReview: false)
        }
    }

    func reviewCall() {
        guard !utterances.isEmpty else { return }
        let (system, messages) = settings.scenario == .medical
            ? Coach.visitSummary(settings: settings, utterances: utterances)
            : Coach.review(settings: settings, utterances: utterances)
        run(system: system, messages: messages, isReview: true)
    }

    var reviewTitle: String { settings.scenario == .medical ? "Підсумок прийому" : "Розбір дзвінка" }

    private func run(system: String, messages: [ChatMessage], isReview: Bool, isClinical: Bool = false) {
        llmTask?.cancel()
        let provider = settings.makeProvider(onUsage: { [weak self] usage in
            Task { @MainActor in self?.cacheNote = usage.note }
        })
        let hint = Hint(text: "", isReview: isReview, isClinical: isClinical)
        hints.append(hint)
        isThinking = true

        llmTask = Task {
            var text = ""
            do {
                for try await piece in provider.stream(system: system, messages: messages) {
                    text += piece
                    update(hint.id, text)
                }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed == "—" || trimmed == "-" {
                    hints.removeAll { $0.id == hint.id }   // моделі нічого сказати
                }
            } catch is CancellationError {
                if text.isEmpty { hints.removeAll { $0.id == hint.id } }
            } catch {
                if Task.isCancelled {
                    if text.isEmpty { hints.removeAll { $0.id == hint.id } }
                } else {
                    update(hint.id, "⚠️ \(error.localizedDescription)")
                }
            }
            if !Task.isCancelled { isThinking = false }
        }
    }

    private func update(_ id: UUID, _ text: String) {
        if let i = hints.firstIndex(where: { $0.id == id }) { hints[i].text = text }
    }

    /// Перевірка з'єднання з LLM з налаштувань.
    func testProvider() async -> String {
        var out = ""
        do {
            for try await piece in settings.makeProvider().stream(
                system: "Відповідай одним коротким реченням.",
                messages: [ChatMessage(role: .user, content: "Скажи «привіт» мовою: \(settings.hintLanguageName).")]
            ) { out += piece }
            return "✅ " + out.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return "⚠️ " + error.localizedDescription
        }
    }

    // MARK: - Стрічка і збереження

    /// Репліки й підказки разом, у порядку появи.
    var timeline: [ChatItem] {
        (utterances.map(ChatItem.utterance) + hints.map(ChatItem.hint)).sorted { $0.date < $1.date }
    }

    func markdown() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        let tf = DateFormatter()
        tf.dateFormat = "HH:mm:ss"
        var md = "# Розмова \(df.string(from: utterances.first?.date ?? Date()))\n\n"
        md += "Сценарій: \(settings.scenario.title) · мова: \(Language.title(for: settings.conversationLanguage))\n\n"
        for item in timeline {
            switch item {
            case .utterance(let u):
                md += "**\(tf.string(from: u.date)) \(u.speaker.label):** \(u.text)\n\n"
            case .hint(let h) where h.isReview:
                md += "---\n\n## \(reviewTitle)\n\n\(h.text)\n\n"
            case .hint(let h) where h.isClinical:
                md += "### 🩺 Клінічна підказка (\(tf.string(from: h.date)))\n\n\(h.text)\n\n"
            case .hint(let h):
                let p = Coach.parseHint(h.text)
                var lines: [String] = []
                if !p.keywords.isEmpty { lines.append("> 🔑 \(p.keywords)") }
                if !p.example.isEmpty { lines.append("> 🗣 \(p.example)") }
                md += lines.joined(separator: "  \n") + "\n\n"
            }
        }
        return md
    }

    private static var fileStamp: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HH-mm"
        return f.string(from: Date())
    }

    /// Діалог «Зберегти як…».
    func saveAs() {
        guard !utterances.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "Розмова \(Self.fileStamp).md"
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try markdown().write(to: url, atomically: true, encoding: .utf8)
            status = "Збережено: \(url.lastPathComponent)"
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            status = "Не вдалося зберегти: \(error.localizedDescription)"
        }
    }

    /// Автозбереження після «Стоп» (на випадок, якщо забудеш зберегти вручну).
    private func saveTranscript() {
        guard !utterances.isEmpty else { return }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ListenerHelper", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(Self.fileStamp).md")
        try? markdown().write(to: url, atomically: true, encoding: .utf8)
        status = "Зупинено. Автозбережено в ~/Documents/ListenerHelper/\(url.lastPathComponent)"
    }
}
