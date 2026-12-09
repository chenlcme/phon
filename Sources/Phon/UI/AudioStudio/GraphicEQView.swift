import PhonCore
import SwiftUI

@MainActor
struct GraphicEQView: View {
    let audio: AudioEngineStore

    var body: some View {
        VStack(alignment: .trailing, spacing: 7) {
            HStack(spacing: 1) {
                ForEach(StylePreset.frequencies.indices, id: \.self) { index in
                    band(index, frequency: StylePreset.frequencies[index], gain: audio.currentBands[index])
                }
            }
            Button { audio.resetCustomEQ() } label: {
                Text(verbatim: L10n.text(.resetFlat)).font(.caption2)
            }
            .buttonStyle(.borderless)
        }
        .padding(7)
        .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 6))
    }

    private func band(_ index: Int, frequency: Double, gain: Double) -> some View {
        let label = frequency >= 1000 ? "\(Int(frequency / 1000))k" : "\(Int(frequency))"
        let value = gain == 0 ? "0" : gain.formatted(.number.sign(strategy: .always())
            .precision(.fractionLength(1)))
        return VStack(spacing: 5) {
            Text(verbatim: value)
                .font(.system(size: 9, weight: .medium)).monospacedDigit()
                .foregroundStyle(gain == 0 ? .secondary : AudioStudioPalette.rose)
            GeometryReader { proxy in
                let height = max(1, proxy.size.height - 10)
                let middle = proxy.size.height / 2
                let clamped = min(12, max(-12, gain))
                let thumb = 5 + height * (12 - clamped) / 24
                ZStack {
                    Capsule().fill(.white.opacity(0.13)).frame(width: 3, height: height)
                    Capsule().fill(AudioStudioPalette.rose.opacity(0.60))
                        .frame(width: 3, height: abs(middle - thumb))
                        .position(x: proxy.size.width / 2, y: (middle + thumb) / 2)
                    Rectangle().fill(.white.opacity(0.30)).frame(width: 11, height: 1)
                    Circle().fill(.white.opacity(0.93))
                        .frame(width: 8, height: 8)
                        .shadow(color: AudioStudioPalette.rose.opacity(0.5), radius: 3)
                        .position(x: proxy.size.width / 2, y: thumb)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { point in
                    let db = 12 - Double((point.location.y - 5) / height) * 24
                    audio.setBand(index, gain: (db * 10).rounded() / 10)
                })
            }
            .frame(height: 58)
            Text(verbatim: label)
                .font(.system(size: 9, weight: .medium)).monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(Int(frequency)) Hz"))
        .accessibilityValue(Text(verbatim: AudioStudioPalette.decibels(gain)))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: audio.setBand(index, gain: gain + 0.5)
            case .decrement: audio.setBand(index, gain: gain - 0.5)
            @unknown default: break
            }
        }
    }
}
