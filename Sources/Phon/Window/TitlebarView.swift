import AppKit
import Observation
import SwiftUI

@MainActor @Observable
final class TitlebarPresentation {
    enum Module {
        case audio
        case ai
    }

    var module: Module?
    var isAIDrawerOpen = false
    var isHoveringTrack = false

    func toggle(_ module: Module) {
        self.module = self.module == module ? nil : module
    }
}

@MainActor
struct TitlebarView: View {
    static let height: CGFloat = 32
    private let trackHorizontalInset: CGFloat = 160

    let playback: PlaybackStateStore
    let audio: AudioEngineStore
    let sleepTimer: SleepTimerController
    let presentation: TitlebarPresentation
    let onModuleRequested: (TitlebarPresentation.Module) -> Void
    let onAudioStudioVisibilityChanged: (Bool) -> Void

    @AppStorage("showTitlebarTrack") private var showTrack = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        WindowDragArea()
            .overlay {
                if showTrack, !playback.trackTitle.isEmpty {
                    HStack(spacing: 6) {
                        if playback.isPlaying {
                            Circle()
                                .fill(Color(red: 1, green: 59 / 255, blue: 92 / 255))
                                .frame(width: 5, height: 5)
                                .accessibilityHidden(true)
                        }
                        Text(verbatim: playback.trackTitle)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(presentation.isHoveringTrack ? 0.78 : 0.55))
                    }
                    .padding(.horizontal, trackHorizontalInset)
                    .allowsHitTesting(false)
                }
            }
            .onHover { presentation.isHoveringTrack = $0 }
            .overlay(alignment: .trailing) {
                HStack(spacing: 7) {
                    aiButton
                    audioButton
                }
                .padding(.trailing, 10)
            }
            .frame(height: Self.height)
            .background(Color(red: 3 / 255, green: 3 / 255, blue: 3 / 255))
            .overlay(alignment: .bottom) {
                Rectangle().fill(.white.opacity(0.06)).frame(height: 0.5).allowsHitTesting(false)
            }
    }

    private var aiButton: some View {
        Button { onModuleRequested(.ai) } label: {
            Image(systemName: "sparkle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(presentation.isAIDrawerOpen ? AIPlaylistPalette.violet : .white.opacity(0.72))
                .frame(width: 26, height: 22)
                .background(AIPlaylistPalette.violet.opacity(presentation.isAIDrawerOpen ? 0.17 : 0), in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: L10n.text(.aiAssistant)))
        .accessibilityAddTraits(presentation.isAIDrawerOpen ? .isSelected : [])
        .help("\(L10n.text(.aiAssistant)) (⌘K)")
    }

    private var audioButton: some View {
        let badge = audio.titlebarBadgeText
        let smart = audio.effectsEnabled && audio.config.layer2Mode == .smart
        let shouldPulse = smart && playback.isPlaying && !reduceMotion
        return Button { onModuleRequested(.audio) } label: {
            HStack(spacing: 5) {
                Image(systemName: "waveform").font(.system(size: 12, weight: .semibold))
                if !badge.isEmpty {
                    Text(verbatim: badge)
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1).frame(maxWidth: 102)
                }
                if audio.effectsEnabled, !badge.isEmpty {
                    statusDot(smart ? AudioStudioPalette.cyan : AudioStudioPalette.rose, pulsing: shouldPulse)
                }
            }
            .foregroundStyle(.white.opacity(0.75))
            .padding(.horizontal, 8)
            .frame(minWidth: 34, minHeight: 22)
            .background(.white.opacity(0.07), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: L10n.text(.audioStudio)))
        .accessibilityValue(Text(verbatim: badge))
        .help("\(L10n.text(.audioStudio)) (⌘E)")
        .popover(isPresented: showing(.audio), arrowEdge: .bottom) {
            AudioStudioPopoverView(audio: audio, playback: playback, sleepTimer: sleepTimer)
                .onAppear { onAudioStudioVisibilityChanged(true) }
                .onDisappear { onAudioStudioVisibilityChanged(false) }
        }
    }

    @ViewBuilder
    private func statusDot(_ color: Color, pulsing: Bool) -> some View {
        let dot = Circle().fill(color).frame(width: 5, height: 5)
            .shadow(color: color.opacity(0.6), radius: 3).accessibilityHidden(true)
        if pulsing {
            dot.phaseAnimator([1.0, 0.35]) { view, opacity in
                view.opacity(opacity)
            } animation: { _ in
                .easeInOut(duration: 1.1)
            }
        } else {
            dot
        }
    }

    private func showing(_ module: TitlebarPresentation.Module) -> Binding<Bool> {
        Binding(get: { presentation.module == module },
                set: { if !$0, presentation.module == module { presentation.module = nil } })
    }
}

@MainActor
private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}
