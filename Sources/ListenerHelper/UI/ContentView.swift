import SwiftUI

struct ContentView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @State private var showSettings = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if showSettings {
                SettingsView(model: model, settings: settings)
            } else {
                session
            }
        }
        .frame(minWidth: 340, minHeight: 360)
    }

    // MARK: - Верхня панель

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    model.toggle()
                } label: {
                    Label(model.isRunning ? "Стоп" : "Старт",
                          systemImage: model.isRunning ? "stop.circle.fill" : "record.circle")
                }
                .tint(model.isRunning ? .red : .accentColor)
                .buttonStyle(.borderedProminent)
                .disabled(model.isStarting || model.isTesting)

                Picker("", selection: $settings.conversationLanguage) {
                    ForEach(Language.all) { Text($0.title).tag($0.code) }
                }
                .labelsHidden()
                .frame(width: 120)
                .help("Мова розмови (можна міняти під час дзвінка)")

                Spacer()

                Button {
                    model.requestHint()
                } label: {
                    Image(systemName: "lightbulb")
                }
                .help("Підкажи зараз")
                .keyboardShortcut(.return, modifiers: .command)

                Button {
                    showSettings.toggle()
                } label: {
                    Image(systemName: showSettings ? "xmark" : "gearshape")
                }
                .help("Налаштування")
            }
            if model.mode != .idle {
                LevelBar(label: "Я", level: model.micLevel, threshold: Float(settings.micThreshold), labelWidth: 60)
                LevelBar(label: "Співрозм.", level: model.systemLevel, threshold: AppModel.systemThreshold, labelWidth: 60)
            }
            Text(model.status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.horizontal, 12)
        .padding(.top, 28)   // під прозорим заголовком
        .padding(.bottom, 8)
    }

    // MARK: - Сесія: одна стрічка у вигляді чату

    private var session: some View {
        VStack(spacing: 0) {
            ChatTimeline(model: model)
            Divider()
            footer
        }
    }

    private var footer: some View {
        HStack {
            Button(model.reviewTitle) { model.reviewCall() }
                .disabled(model.utterances.isEmpty)
            if !model.cacheNote.isEmpty {
                Text(model.cacheNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help("Скільки токенів останнього запиту до Claude взято з кешу. Читання з кешу значно дешевше й швидше.")
            }
            Spacer()
            Button {
                model.saveAs()
            } label: {
                Label("Зберегти…", systemImage: "square.and.arrow.down")
            }
            .disabled(model.utterances.isEmpty)
            .help("Зберегти всю розмову з підказками в Markdown")
            Button("Очистити") { model.clear() }
                .disabled(model.utterances.isEmpty && model.hints.isEmpty)
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// Стрічка чату. Співрозмовник — зліва, я і підказки — справа.
///
/// Прокрутка: коли з'являється підказка, стрічка «пришпилює» її до верху видимої області,
/// і мої репліки додаються нижче, не зсуваючи підказку. Щойно заговорить співрозмовник —
/// стрічка знову їде вниз.
private struct ChatTimeline: View {
    @ObservedObject var model: AppModel
    @State private var pinnedHint: UUID?

    var body: some View {
        let items = model.timeline
        let latestHint = model.hints.last { !$0.isReview }?.id

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    if items.isEmpty {
                        Text("Тут буде розмова: співрозмовник — зліва, ти й підказки — справа.\n⌘↩ — попросити підказку вручну.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 40)
                    }
                    ForEach(items) { item in
                        row(item, latestHint: latestHint)
                            .id(item.id)
                    }
                    Color.clear.frame(height: 1).id(bottomID)
                }
                .padding(12)
            }
            .onChange(of: items.count) {
                follow(items.last, proxy: proxy)
            }
        }
    }

    private let bottomID = "chat-bottom"

    private func follow(_ last: ChatItem?, proxy: ScrollViewProxy) {
        guard let last else { pinnedHint = nil; return }
        // Пришпилена підказка зникла (модель відповіла «—») — відпускаємо
        if let pinned = pinnedHint, !model.hints.contains(where: { $0.id == pinned }) { pinnedHint = nil }

        switch last {
        case .hint(let h) where h.isReview:
            pinnedHint = nil
            withAnimation { proxy.scrollTo(h.id, anchor: .top) }
        case .hint(let h):
            pinnedHint = h.id
            withAnimation { proxy.scrollTo(h.id, anchor: .top) }
        case .utterance(let u) where u.speaker == .them:
            pinnedHint = nil
            withAnimation { proxy.scrollTo(bottomID, anchor: .bottom) }
        case .utterance(let u) where u.speaker == .room:
            // Прийом: співрозмовника як окремого джерела немає, тож підказку
            // тримаємо вгорі 45 с, далі стрічка знову йде за розмовою
            if let pinned = pinnedHint, let h = model.hints.first(where: { $0.id == pinned }),
               Date().timeIntervalSince(h.date) > 45 {
                pinnedHint = nil
            }
            if pinnedHint == nil {
                withAnimation { proxy.scrollTo(bottomID, anchor: .bottom) }
            }
        case .utterance:
            // Я говорю: якщо є підказка — не рухаємо її
            if pinnedHint == nil {
                withAnimation { proxy.scrollTo(bottomID, anchor: .bottom) }
            }
        }
    }

    @ViewBuilder
    private func row(_ item: ChatItem, latestHint: UUID?) -> some View {
        switch item {
        case .utterance(let u):
            Bubble(utterance: u)
        case .hint(let h) where h.isReview:
            InfoCard(title: model.reviewTitle, icon: "list.bullet.clipboard", text: h.text,
                     isThinking: model.isThinking && h.id == model.hints.last?.id)
        case .hint(let h) where h.isClinical:
            HStack {
                Spacer(minLength: 24)
                InfoCard(title: "Клінічна підказка", icon: "stethoscope", text: h.text,
                         isThinking: model.isThinking && h.id == model.hints.last?.id,
                         tint: h.id == latestHint ? .orange : .secondary)
            }
        case .hint(let h):
            HintBubble(hint: h, isLatest: h.id == latestHint,
                       isThinking: model.isThinking && h.id == model.hints.last?.id)
        }
    }
}

private struct Bubble: View {
    let utterance: Utterance
    private var isMe: Bool { utterance.speaker == .me }  // .them і .room — зліва

    var body: some View {
        HStack {
            if isMe { Spacer(minLength: 40) }
            Text(utterance.text)
                .textSelection(.enabled)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(isMe ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.15))
                )
                .foregroundStyle(isMe ? Color.white : Color.primary)
            if !isMe { Spacer(minLength: 40) }
        }
    }
}

/// Компактна підказка справа: ключові слова жирним, нижче — приклад відповіді.
private struct HintBubble: View {
    let hint: Hint
    let isLatest: Bool
    let isThinking: Bool

    var body: some View {
        let parsed = Coach.parseHint(hint.text)
        HStack {
            Spacer(minLength: 56)
            VStack(alignment: .leading, spacing: 3) {
                if hint.text.isEmpty {
                    Text(isThinking ? "…" : "").foregroundStyle(.secondary)
                }
                if !parsed.keywords.isEmpty {
                    Text(parsed.keywords)
                        .font((isLatest ? Font.callout : Font.caption).weight(.bold))
                        .foregroundStyle(.orange)
                }
                if !parsed.example.isEmpty {
                    Text(parsed.example)
                        .font(isLatest ? .callout : .caption)
                }
            }
            .textSelection(.enabled)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: 270, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.orange.opacity(isLatest ? 0.14 : 0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.orange.opacity(isLatest ? 0.55 : 0.2), lineWidth: 1)
            )
            .opacity(isLatest ? 1 : 0.65)
        }
    }
}

private struct InfoCard: View {
    let title: String
    let icon: String
    let text: String
    let isThinking: Bool
    var tint: Color = .secondary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.callout.bold())
                .foregroundStyle(tint == .secondary ? Color.primary : tint)
            Text(text.isEmpty && isThinking ? "Аналізую…" : text)
                .textSelection(.enabled)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(tint.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tint.opacity(tint == .secondary ? 0 : 0.5), lineWidth: 1))
    }
}
