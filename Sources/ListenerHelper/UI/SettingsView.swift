import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @State private var availableModels: [String] = []
    @State private var modelsError = ""
    @State private var loadingModels = false
    @State private var inputDevices: [AudioInputDevice] = []
    @State private var testResult = ""
    @State private var testing = false

    var body: some View {
        Form {
            soundCheck

            Section("Розмова") {
                Picker("Мова розмови", selection: $settings.conversationLanguage) {
                    ForEach(Language.all) { Text($0.title).tag($0.code) }
                }
                Picker("Мова підказок", selection: $settings.hintLanguage) {
                    Text("Як у розмові").tag("same")
                    ForEach(Language.all.filter { $0.code != "auto" }) { Text($0.title).tag($0.code) }
                }
                Picker("Сценарій", selection: $settings.scenario) {
                    ForEach(Scenario.allCases) { Text($0.title).tag($0) }
                }
                VStack(alignment: .leading) {
                    Text(settings.scenario.micOnly
                         ? "Дані про пацієнта (вік, хронічні хвороби, алергії)"
                         : "Контекст дзвінка (вакансія, мета, про що пам'ятати)")
                        .font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $settings.extraContext)
                        .font(.callout)
                        .frame(minHeight: 60, maxHeight: 120)
                }
                if !settings.scenario.micOnly {
                    VStack(alignment: .leading) {
                        Text("Моє CV / про мене (досвід, проєкти, сильні сторони)")
                            .font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $settings.cvContext)
                            .font(.callout)
                            .frame(minHeight: 80, maxHeight: 200)
                        HStack {
                            Text("Підказки спиратимуться на це: наприклад, нагадають твій реальний проєкт чи цифру.")
                                .font(.caption2).foregroundStyle(.secondary)
                            Spacer()
                            Text("\(settings.cvContext.count) симв.")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        if ProviderKind.remote.contains(settings.provider) && !settings.cvContext.isEmpty {
                            Label("CV надсилається хмарному провайдеру разом із кожним запитом. Прибери телефон, адресу й інші контакти.",
                                  systemImage: "lock.trianglebadge.exclamationmark")
                                .font(.caption2).foregroundStyle(.orange)
                        }
                    }
                }
                if settings.scenario.micOnly {
                    Text("Режим прийому: записується тільки мікрофон (лікар і пацієнт разом), підказки — лише кнопкою 💡 або ⌘↩. «Розбір» складає підсумок прийому у форматі SOAP. У контекст вище можна вписати вік, хронічні хвороби, алергії пацієнта.")
                        .font(.caption).foregroundStyle(.secondary)
                    if ProviderKind.remote.contains(settings.provider) {
                        Label("Обрано хмарну модель: транскрипт прийому піде на сервер провайдера. Для реальних пацієнтів — лише з їхньої згоди і з дотриманням законодавства про медичні дані; не називай ПІБ та інші ідентифікатори. Найбезпечніше — локальна модель.",
                              systemImage: "lock.trianglebadge.exclamationmark")
                            .font(.caption).foregroundStyle(.orange)
                    }
                } else {
                    Toggle("Автопідказки після реплік співрозмовника", isOn: $settings.autoHints)
                    if settings.autoHints {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(format: "Пауза перед підказкою: %.1f с", settings.hintDelay))
                                .font(.caption)
                            Slider(value: $settings.hintDelay, in: 1...6, step: 0.5)
                            Text("Підказка прийде, коли всі помовчать цей час. Якщо хтось знову заговорить — відлік почнеться заново.")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("Розпізнавання мови (Whisper, локально)") {
                Picker("Модель", selection: $settings.whisperModel) {
                    ForEach(AppSettings.whisperModels, id: \.id) { Text($0.title).tag($0.id) }
                }
                .disabled(model.isRunning)
                Toggle("Ехоподавлення мікрофона (якщо без навушників)", isOn: $settings.echoCancellation)
                    .disabled(model.isRunning)
            }

            Section("LLM") {
                Picker("Провайдер", selection: $settings.provider) {
                    Section("Локально") {
                        ForEach(ProviderKind.local) { Text($0.title).tag($0) }
                    }
                    Section("Хмара") {
                        ForEach(ProviderKind.remote) { Text($0.title).tag($0) }
                    }
                }
                switch settings.provider {
                case .ollama:
                    TextField("Адреса", text: $settings.ollamaURL)
                case .openAICompatible:
                    TextField("Base URL (до /v1)", text: $settings.openAIURL)
                    SecureField("API-ключ (якщо потрібен)", text: keyBinding)
                default:
                    HStack {
                        SecureField("API-ключ", text: keyBinding)
                        if let page = settings.provider.keyPage {
                            Link("Отримати", destination: page).font(.caption)
                        }
                    }
                }

                HStack {
                    TextField("Модель", text: modelBinding)
                    if !availableModels.isEmpty {
                        Menu("Вибрати") {
                            ForEach(menuModels, id: \.self) { name in
                                Button(name) { modelBinding.wrappedValue = name }
                            }
                        }
                        .fixedSize()
                    }
                    Button {
                        Task { await loadModels() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("Завантажити список моделей")
                    .disabled(loadingModels)
                }
                if !modelsError.isEmpty {
                    Text(modelsError).font(.caption).foregroundStyle(.red).lineLimit(3)
                } else if availableModels.count > menuModels.count {
                    Text("Моделей: \(availableModels.count). Почни вводити назву — меню відфільтрується.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                if settings.provider == .anthropic {
                    Picker("Effort", selection: $settings.anthropicEffort) {
                        Text("low — найшвидше").tag("low")
                        Text("medium").tag("medium")
                        Text("high").tag("high")
                    }
                }

                HStack {
                    Button(testing ? "Перевіряю…" : "Перевірити з'єднання") {
                        testing = true
                        testResult = ""
                        Task {
                            testResult = await model.testProvider()
                            testing = false
                        }
                    }
                    .disabled(testing)
                    Text(testResult).font(.caption).lineLimit(3).textSelection(.enabled)
                }
                Text("Для підказок наживо обирай швидкі моделі (mini / flash / haiku-класу): важлива затримка, а не глибина.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .task(id: settings.provider) {
                availableModels = []
                modelsError = ""
                testResult = ""
                if settings.provider == .ollama || !settings.key(for: settings.provider).isEmpty {
                    await loadModels()
                }
            }

            Section("Приватність") {
                Toggle("Ховати вікно під час демонстрації екрана", isOn: $settings.hideFromScreenShare)
                Text("Перевір у своїй програмі для дзвінків: деякі програми все одно можуть показувати вікно.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Вийти з програми") { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
    }

    private var keyBinding: Binding<String> {
        let kind = settings.provider
        return Binding(get: { settings.key(for: kind) }, set: { settings.setKey($0, for: kind) })
    }

    private var modelBinding: Binding<String> {
        let kind = settings.provider
        return Binding(get: { settings.model(for: kind) }, set: { settings.setModel($0, for: kind) })
    }

    /// Для довгих списків (OpenRouter) фільтруємо за введеним текстом.
    private var menuModels: [String] {
        let q = settings.model(for: settings.provider)
        if q.isEmpty || availableModels.contains(q) { return Array(availableModels.prefix(80)) }
        let filtered = availableModels.filter { $0.localizedCaseInsensitiveContains(q) }
        return Array((filtered.isEmpty ? availableModels : filtered).prefix(80))
    }

    private func loadModels() async {
        loadingModels = true
        defer { loadingModels = false }
        do {
            availableModels = try await settings.fetchModels()
            modelsError = availableModels.isEmpty ? "Список моделей порожній" : ""
        } catch {
            availableModels = []
            modelsError = error.localizedDescription
        }
    }

    // MARK: - Перевірка звуку

    private var selectedDevice: AudioInputDevice? {
        settings.micDeviceUID.isEmpty ? AudioDevices.defaultInput()
            : inputDevices.first { $0.uid == settings.micDeviceUID }
    }

    private var soundCheck: some View {
        Section("Мікрофон і перевірка звуку") {
            Picker("Мікрофон", selection: $settings.micDeviceUID) {
                Text("Системний (\(AudioDevices.defaultInput()?.name ?? "—"))").tag("")
                ForEach(inputDevices) { d in
                    Text(d.isBluetooth ? "\(d.name) (Bluetooth)" : d.name).tag(d.uid)
                }
            }
            .disabled(model.mode != .idle)
            .onAppear { inputDevices = AudioDevices.inputs() }

            if selectedDevice?.isBluetooth == true {
                Label("Мікрофон Bluetooth-навушників перемикає їх у режим гарнітури: звук погіршується, а навушники можуть перепідключитись. З навушниками краще вибрати вбудований мікрофон MacBook.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack {
                Button(model.isTesting ? "Зупинити перевірку" : "Почати перевірку") { model.toggleTest() }
                    .disabled(model.isRunning || model.isStarting)
                if model.isStarting { ProgressView().controlSize(.small) }
                Spacer()
                if model.isRunning { Text("Йде сесія — рівні наживо").font(.caption).foregroundStyle(.secondary) }
            }

            VStack(alignment: .leading, spacing: 6) {
                LevelBar(label: "Мікрофон", level: model.micLevel, threshold: Float(settings.micThreshold))
                testLine(phrases: model.testMicPhrases, text: model.testMicText,
                         hint: "Скажи кілька речень — смужка має переходити червону позначку й ставати зеленою.")
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "Поріг мікрофона (червона позначка): %.3f", settings.micThreshold))
                        .font(.caption2).foregroundStyle(.secondary)
                    Slider(value: $settings.micThreshold, in: 0.002...0.06)
                }

                Divider()

                LevelBar(label: "Системний звук", level: model.systemLevel, threshold: AppModel.systemThreshold)
                if model.isTesting && !model.systemAudioOK {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Немає доступу до системного звуку: \(model.systemAudioError)")
                            .font(.caption).foregroundStyle(.red).textSelection(.enabled)
                        Text("Системні налаштування → Приватність і безпека → Запис екрана й системного аудіо: вимкни і знову ввімкни ListenerHelper (або видали його кнопкою «−» і додай заново), потім перезапусти програму.")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Відкрити налаштування") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                        }
                        .controlSize(.small)
                    }
                } else {
                    testLine(phrases: model.testSystemPhrases, text: model.testSystemText,
                             hint: "Увімкни будь-яке відео з голосом — має з'явитися розпізнаний текст.")
                }
            }
            .opacity(model.mode == .idle ? 0.5 : 1)

            if model.isTesting, !model.micDeviceName.isEmpty {
                Text("Зараз слухаю: \(model.micDeviceName)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func testLine(phrases: Int, text: String, hint: String) -> some View {
        if model.isTesting {
            if phrases == 0 {
                Text(hint).font(.caption).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Фраз почуто: \(phrases)").font(.caption).foregroundStyle(.green)
                    if !text.isEmpty {
                        Text("«\(text)»").font(.caption).textSelection(.enabled)
                    }
                }
            }
        }
    }
}
