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

    // MARK: - Сесія

    private var session: some View {
        VSplitView {
            hintsView
                .frame(minHeight: 120)
            transcriptView
                .frame(minHeight: 120)
        }
    }

    private var hintsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if model.hints.isEmpty {
                    Text(model.isThinking ? "Думаю…" : "Тут з'являтимуться підказки.\n⌘↩ — попросити підказку вручну.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(Array(model.hints.enumerated()), id: \.element.id) { index, hint in
                    HintCard(hint: hint, isLatest: index == 0, isThinking: model.isThinking && index == 0)
                }
            }
            .padding(12)
        }
    }

    private var transcriptView: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Транскрипт").font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
                Button("Розбір дзвінка") { model.reviewCall() }
                    .disabled(model.utterances.isEmpty)
                Button("Очистити") { model.clear() }
                    .disabled(model.utterances.isEmpty && model.hints.isEmpty)
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(model.utterances) { u in
                            (Text(u.speaker.label + ": ").bold()
                                .foregroundColor(u.speaker == .me ? .accentColor : .orange)
                             + Text(u.text))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(u.id)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }
                .onChange(of: model.utterances.count) {
                    if let last = model.utterances.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
        }
    }
}

private struct HintCard: View {
    let hint: Hint
    let isLatest: Bool
    let isThinking: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if hint.isReview {
                Text("Розбір дзвінка").font(.caption.bold()).foregroundStyle(.secondary)
            }
            Text(hint.text.isEmpty && isThinking ? "…" : hint.text)
                .font(isLatest ? .body : .callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isLatest ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08))
        )
        .opacity(isLatest ? 1 : 0.7)
    }
}
