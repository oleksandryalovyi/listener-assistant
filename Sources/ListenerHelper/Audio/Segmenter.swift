import Foundation

/// Простий енергетичний VAD: накопичує мовлення і віддає фразу цілком,
/// коли після неї настає пауза (або фраза стає задовгою).
final class Segmenter {
    var threshold: Float

    private let frame = 480                       // 30 мс при 16 кГц
    private let silenceEndFrames = 27             // ~0.8 с тиші завершує фразу
    private let minSpeechFrames = 10              // < 0.3 с мовлення ігноруємо
    private let maxSamples = 16_000 * 20          // фраза не довша за 20 с
    private let prerollSamples = 16_000 * 3 / 10  // 0.3 с до початку мовлення

    private var pending: [Float] = []
    private var preroll: [Float] = []
    private var current: [Float] = []
    private var inSpeech = false
    private var silenceFrames = 0
    private var speechFrames = 0

    /// Пік рівня сигналу з моменту останнього читання (для індикатора в UI).
    private var peak: Float = 0

    func takePeak() -> Float {
        defer { peak = 0 }
        return peak
    }

    init(threshold: Float) {
        self.threshold = threshold
    }

    /// Приймає 16 кГц семпли, повертає завершені фрази.
    func feed(_ samples: [Float]) -> [[Float]] {
        pending.append(contentsOf: samples)
        var finished: [[Float]] = []
        var offset = 0

        while pending.count - offset >= frame {
            let f = pending[offset..<(offset + frame)]
            offset += frame
            let level = AudioUtil.rms(f)
            peak = max(peak, level)
            let voiced = level > threshold

            if inSpeech {
                current.append(contentsOf: f)
                if voiced {
                    silenceFrames = 0
                    speechFrames += 1
                } else {
                    silenceFrames += 1
                }
                if silenceFrames >= silenceEndFrames || current.count >= maxSamples {
                    if speechFrames >= minSpeechFrames { finished.append(current) }
                    resetPhrase()
                }
            } else {
                preroll.append(contentsOf: f)
                if preroll.count > prerollSamples {
                    preroll.removeFirst(preroll.count - prerollSamples)
                }
                if voiced {
                    inSpeech = true
                    current = preroll
                    preroll = []
                    speechFrames = 1
                    silenceFrames = 0
                }
            }
        }
        pending.removeFirst(offset)
        return finished
    }

    /// Віддає незавершену фразу (наприклад, при зупинці).
    func flush() -> [Float]? {
        defer { resetPhrase() }
        return inSpeech && speechFrames >= minSpeechFrames ? current : nil
    }

    private func resetPhrase() {
        inSpeech = false
        current = []
        silenceFrames = 0
        speechFrames = 0
    }
}
