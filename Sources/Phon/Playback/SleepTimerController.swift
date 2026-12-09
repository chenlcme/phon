import Foundation
import Observation

@MainActor @Observable
final class SleepTimerController {
    enum Mode: Equatable {
        case off
        case minutes(Int)
        case endOfCurrentTrack
    }

    static let minuteOptions = [15, 30, 45, 60]

    private(set) var mode: Mode = .off
    private(set) var remainingSeconds: Int?
    private(set) var isFadingOut = false

    @ObservationIgnored var onStartFadeOut: ((Double) -> Void)?
    @ObservationIgnored var onTimerExpired: (() -> Void)?
    @ObservationIgnored var onResetFade: (() -> Void)?

    @ObservationIgnored private var deadline: ContinuousClock.Instant?
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var targetVideoId: String?

    func setMode(_ mode: Mode, currentVideoId: String?) {
        if case let .minutes(minutes) = mode, !Self.minuteOptions.contains(minutes) { return }
        let wasActive = self.mode != .off
        clear()
        if wasActive { onResetFade?() }
        self.mode = mode
        switch mode {
        case .off:
            break
        case .endOfCurrentTrack:
            targetVideoId = currentVideoId
        case .minutes(let minutes):
            let clock = ContinuousClock()
            let start = clock.now
            deadline = start.advanced(by: .seconds(minutes * 60))
            remainingSeconds = minutes * 60
            timerTask = Task { [weak self] in
                var nextTick = start.advanced(by: .seconds(1))
                while !Task.isCancelled {
                    do {
                        try await clock.sleep(until: nextTick)
                    } catch {
                        return
                    }
                    guard let self else { return }
                    self.tick()
                    let now = clock.now
                    nextTick = max(nextTick.advanced(by: .seconds(1)), now.advanced(by: .milliseconds(50)))
                }
            }
        }
    }

    func trackDidChange(to videoId: String) {
        guard mode == .endOfCurrentTrack else { return }
        guard let targetVideoId else {
            self.targetVideoId = videoId
            return
        }
        if videoId != targetVideoId { expire() }
    }

    private func tick() {
        guard let deadline else { return }
        let timeLeft = ContinuousClock().now.duration(to: deadline).components
        let seconds = timeLeft.seconds + (timeLeft.attoseconds > 0 ? 1 : 0)
        if seconds <= 0 {
            expire()
            return
        }
        remainingSeconds = Int(seconds)
        if seconds <= 15, !isFadingOut {
            isFadingOut = true
            onStartFadeOut?(Double(seconds))
        }
    }

    private func expire() {
        let wasFadingOut = isFadingOut
        onTimerExpired?()
        clear()
        if wasFadingOut { onResetFade?() }
    }

    private func clear() {
        timerTask?.cancel()
        timerTask = nil
        deadline = nil
        targetVideoId = nil
        mode = .off
        remainingSeconds = nil
        isFadingOut = false
    }
}
