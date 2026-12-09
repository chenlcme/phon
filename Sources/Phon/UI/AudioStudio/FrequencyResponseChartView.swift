import PhonCore
import SwiftUI

@MainActor
struct FrequencyResponseChartView: View {
    let audio: AudioEngineStore
    let ambientColor: Color?

    private static let frequencies = BiquadMath.logarithmicFrequencies(count: 160)
    private static let labels: [(Double, String)] = [
        (64, "64"), (250, "250"), (1000, "1k"), (4000, "4k"), (16000, "16k"),
    ]

    var body: some View {
        let profile = audio.effectsEnabled ? audio.effectiveProfile : nil
        let stage2 = audio.effectsEnabled ? audio.currentBands : AudioConfiguration.flatBands
        let frequencies = Self.frequencies
        let bars = audio.effectsEnabled ? audio.telemetry.spectrum : []
        let layer1 = BiquadMath.combinedResponseDB(filters: profile?.filters ?? [],
                                                  frequencies: frequencies, sampleRate: audio.sampleRate)
        let stage2Filters = zip(StylePreset.frequencies, stage2).map {
            ParametricFilter(type: .peaking, frequency: $0.0, gain: $0.1, q: StylePreset.q)
        }
        let layer2 = BiquadMath.combinedResponseDB(filters: stage2Filters, frequencies: frequencies,
                                                  sampleRate: audio.sampleRate)
        let layer1Preamp = profile.map { min(24, max(-120, $0.preampDB)) } ?? 0
        let layer2Headroom = audio.effectsEnabled ? NativeDSPParameters.layer2HeadroomDB(for: stage2) : 0
        let preamp = layer1Preamp + layer2Headroom
        let output = zip(layer1, layer2).map { $0 + $1 + preamp }
        let plottedRange = max(12, max(abs(output.min() ?? 0), abs(output.max() ?? 0)) + 0.5)

        Canvas { context, size in
            let plot = CGRect(x: 32, y: 20, width: max(1, size.width - 42), height: size.height - 39)
            let x: (Double) -> CGFloat = { plot.minX + log10($0 / 20) / 3 * plot.width }
            let y: (Double) -> CGFloat = { plot.midY - max(-plottedRange, min(plottedRange, $0)) / plottedRange * plot.height / 2 }

            for (frequency, label) in Self.labels {
                let position = x(frequency)
                context.stroke(line(from: CGPoint(x: position, y: plot.minY),
                                    to: CGPoint(x: position, y: plot.maxY)), with: .color(.white.opacity(0.07)))
                context.draw(Text(verbatim: label).font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.45)), at: CGPoint(x: position, y: plot.maxY + 8))
            }
            for (db, label) in [(6.0, "+6"), (0.0, "0"), (-6.0, "−6")] {
                let position = y(db)
                context.stroke(line(from: CGPoint(x: plot.minX, y: position),
                                    to: CGPoint(x: plot.maxX, y: position)),
                               with: .color(.white.opacity(db == 0 ? 0.19 : 0.08)))
                context.draw(Text(verbatim: label).font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.48)), at: CGPoint(x: 25, y: position), anchor: .trailing)
            }
            if !bars.isEmpty {
                let column = plot.width / CGFloat(bars.count)
                for (index, level) in bars.enumerated() where level > 0 {
                    let height = plot.height * 0.80 * level
                    let bar = CGRect(x: plot.minX + column * CGFloat(index), y: plot.maxY - height,
                                     width: max(1, column - 2), height: height)
                    let color = ambientColor ?? AudioStudioPalette.violet
                    context.fill(Path(roundedRect: bar, cornerRadius: 1.5),
                                 with: .linearGradient(
                                    Gradient(colors: [color.opacity(0.43), color.opacity(0.09)]),
                                    startPoint: CGPoint(x: bar.midX, y: bar.minY),
                                    endPoint: CGPoint(x: bar.midX, y: bar.maxY)
                                 ))
                }
            }
            func curve(_ values: [Double]) -> Path {
                var path = Path()
                for (index, value) in values.enumerated() {
                    let point = CGPoint(x: x(frequencies[index]), y: y(value))
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                return path
            }
            let combined = curve(output)
            var fill = combined
            fill.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
            fill.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
            fill.closeSubpath()
            context.fill(fill, with: .linearGradient(
                Gradient(colors: [AudioStudioPalette.violet.opacity(0.15), .clear]),
                startPoint: CGPoint(x: plot.midX, y: plot.minY), endPoint: CGPoint(x: plot.midX, y: plot.maxY)
            ))
            let dash = StrokeStyle(lineWidth: 1.15, lineCap: .round, dash: [4, 4])
            if profile != nil {
                context.stroke(curve(layer1), with: .color(AudioStudioPalette.cyan.opacity(0.83)), style: dash)
            }
            if stage2.contains(where: { $0 != 0 }) {
                context.stroke(curve(layer2), with: .linearGradient(
                    Gradient(colors: [AudioStudioPalette.violet, AudioStudioPalette.rose]),
                    startPoint: CGPoint(x: plot.minX, y: plot.midY), endPoint: CGPoint(x: plot.maxX, y: plot.midY)
                ), style: dash)
            }
            var glow = context
            glow.addFilter(.blur(radius: 2.8))
            glow.stroke(combined, with: .color(.white.opacity(0.62)), lineWidth: 2.1)
            context.stroke(combined, with: .color(.white), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
        .overlay(alignment: .topLeading) {
            Text(verbatim: "dB")
                .font(.system(size: 8, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.45))
                .padding(.leading, 12).padding(.top, 8)
        }
        .overlay(alignment: .topTrailing) {
            let limiting = audio.telemetry.headroomClipped
            let label = limiting ? L10n.text(.limiterActive) : L10n.format(.preamp, AudioStudioPalette.decibels(preamp))
            Label { Text(verbatim: label) } icon: {
                Image(systemName: limiting ? "exclamationmark.shield" : "shield")
            }
            .font(.system(size: 9, weight: .medium)).monospacedDigit()
            .foregroundStyle(limiting ? AudioStudioPalette.rose : AudioStudioPalette.cyan.opacity(0.86))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background((limiting ? AudioStudioPalette.rose : AudioStudioPalette.cyan).opacity(0.10), in: Capsule())
            .padding(6)
        }
        .frame(height: 124)
        .background(Color.black.opacity(0.27), in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.07)) }
    }

    private func line(from start: CGPoint, to end: CGPoint) -> Path {
        Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
    }
}
