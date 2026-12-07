import Foundation

enum AudioUtil {
    static let targetRate: Double = 16_000

    /// Перетворює шматок аудіо до 16 кГц (формат, який очікує Whisper).
    /// Для зниження частоти спершу згладжує ковзним середнім (простий фільтр від аліасингу).
    static func resample(_ input: [Float], from srcRate: Double, to dstRate: Double = targetRate) -> [Float] {
        guard !input.isEmpty else { return [] }
        if abs(srcRate - dstRate) < 1 { return input }

        let ratio = srcRate / dstRate
        var src = input
        if ratio >= 2 {
            let w = Int(ratio)
            var smoothed = [Float](repeating: 0, count: src.count)
            var acc: Float = 0
            for i in 0..<src.count {
                acc += src[i]
                if i >= w { acc -= src[i - w] }
                smoothed[i] = acc / Float(min(i + 1, w))
            }
            src = smoothed
        }

        let outCount = Int(Double(src.count) / ratio)
        var out = [Float](repeating: 0, count: outCount)
        for i in 0..<outCount {
            let pos = Double(i) * ratio
            let idx = Int(pos)
            let frac = Float(pos - Double(idx))
            let a = src[idx]
            let b = idx + 1 < src.count ? src[idx + 1] : a
            out[i] = a + (b - a) * frac
        }
        return out
    }

    static func rms(_ frame: ArraySlice<Float>) -> Float {
        guard !frame.isEmpty else { return 0 }
        var sum: Float = 0
        for s in frame { sum += s * s }
        return (sum / Float(frame.count)).squareRoot()
    }
}
