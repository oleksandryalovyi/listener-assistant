import SwiftUI

/// Індикатор рівня сигналу в децибелах (-60…0 дБ) з позначкою порогу виявлення мовлення.
struct LevelBar: View {
    let label: String
    let level: Float
    var threshold: Float?
    var labelWidth: CGFloat = 70

    static func position(_ v: Float) -> CGFloat {
        guard v > 0 else { return 0 }
        let db = 20 * log10(v)
        return CGFloat(min(max((db + 60) / 60, 0), 1))
    }

    private var isVoice: Bool { level > (threshold ?? 0.004) }

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .leading)
                .lineLimit(1)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    Capsule()
                        .fill(isVoice ? Color.green : Color.gray.opacity(0.6))
                        .frame(width: g.size.width * Self.position(level))
                    if let threshold {
                        Rectangle()
                            .fill(Color.red.opacity(0.8))
                            .frame(width: 2)
                            .offset(x: g.size.width * Self.position(threshold) - 1)
                    }
                }
            }
            .frame(height: 7)
        }
        .animation(.linear(duration: 0.1), value: level)
    }
}
