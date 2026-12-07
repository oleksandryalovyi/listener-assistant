import AVFoundation
import CoreAudio

/// Захоплення мікрофона (твій голос) через AVAudioEngine.
/// Сам перезапускається, якщо macOS змінила аудіоконфігурацію
/// (наприклад, Bluetooth-навушники перемкнулись у режим гарнітури).
final class MicCapture {
    private var engine = AVAudioEngine()
    private let deviceUID: String
    private let voiceProcessing: Bool
    private var observer: NSObjectProtocol?
    private var lastRestart = Date.distantPast

    /// Викликається з аудіопотоку з 16 кГц моно семплами.
    var onSamples: (([Float]) -> Void)?
    /// Повідомлення для рядка статусу.
    var onEvent: ((String) -> Void)?
    private(set) var deviceName = ""

    enum MicError: LocalizedError {
        case cannotSelectDevice(OSStatus)
        var errorDescription: String? {
            switch self {
            case .cannotSelectDevice(let s): "Не вдалося вибрати мікрофон (код \(s))"
            }
        }
    }

    /// `deviceUID` — порожній рядок означає системний мікрофон за замовчуванням.
    init(deviceUID: String, voiceProcessing: Bool) {
        self.deviceUID = deviceUID
        self.voiceProcessing = voiceProcessing
    }

    func start() throws {
        try configureAndStart()
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, (note.object as? AVAudioEngine) === self.engine else { return }
            self.restart()
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private func restart() {
        // Захист від циклу перезапусків
        guard Date().timeIntervalSince(lastRestart) > 1 else { return }
        lastRestart = Date()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engine = AVAudioEngine()
        do {
            try configureAndStart()
            onEvent?("Аудіопристрої змінились — мікрофон перепідключено (\(deviceName))")
        } catch {
            onEvent?("Мікрофон відвалився: \(error.localizedDescription)")
        }
    }

    private func configureAndStart() throws {
        let input = engine.inputNode
        let device = deviceUID.isEmpty ? AudioDevices.defaultInput() : AudioDevices.device(uid: deviceUID)
        if !deviceUID.isEmpty, let device, let unit = input.audioUnit {
            var id = device.id
            let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global,
                                              0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
            if status != noErr { throw MicError.cannotSelectDevice(status) }
        }
        deviceName = device?.name ?? "системний мікрофон"

        if voiceProcessing {
            // Ехоподавлення: прибирає з мікрофона звук із динаміків (голос співрозмовника).
            try input.setVoiceProcessingEnabled(true)
            input.voiceProcessingOtherAudioDuckingConfiguration =
                .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let format = input.outputFormat(forBus: 0)
        let rate = format.sampleRate

        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            guard let channels = buffer.floatChannelData else { return }
            let n = Int(buffer.frameLength)
            let samples = Array(UnsafeBufferPointer(start: channels[0], count: n))
            self?.onSamples?(AudioUtil.resample(samples, from: rate))
        }
        engine.prepare()
        try engine.start()
    }
}
