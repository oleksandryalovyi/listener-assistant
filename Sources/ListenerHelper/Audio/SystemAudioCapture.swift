import Foundation
import ScreenCaptureKit
import CoreMedia

/// Захоплення системного звуку (голос співрозмовника з Zoom/Meet/Telegram…)
/// через ScreenCaptureKit. Потребує дозволу «Запис екрана й системного аудіо».
final class SystemAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "listener-helper.system-audio")

    var onSamples: (([Float]) -> Void)?
    var onError: ((Error) -> Void)?

    enum CaptureError: LocalizedError {
        case noDisplay
        var errorDescription: String? { "Не знайдено жодного дисплея для захоплення" }
    }

    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw CaptureError.noDisplay }

        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 16_000
        config.channelCount = 1
        // Відео нам не потрібне — мінімальний розмір і частота кадрів.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let s = SCStream(filter: filter, configuration: config, delegate: self)
        try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await s.startCapture()
        stream = s
    }

    func stop() async {
        try? await stream?.stopCapture()
        stream = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid,
              let asbd = sampleBuffer.formatDescription?.audioStreamBasicDescription else { return }

        var samples: [Float] = []
        try? sampleBuffer.withAudioBufferList { abl, _ in
            guard let first = abl.first, let data = first.mData else { return }
            let count = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let ptr = data.assumingMemoryBound(to: Float.self)
            let channels = Int(first.mNumberChannels)
            if channels > 1 {
                samples = stride(from: 0, to: count, by: channels).map { ptr[$0] }
            } else {
                samples = Array(UnsafeBufferPointer(start: ptr, count: count))
            }
        }
        guard !samples.isEmpty else { return }
        onSamples?(AudioUtil.resample(samples, from: asbd.mSampleRate))
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError?(error)
    }
}
