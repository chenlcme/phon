import PhonCore
import Observation
import SwiftUI

@MainActor @Observable
final class WebPageLoadState {
    enum Phase: Equatable {
        case loading(slowHintVisible: Bool)
        case loaded
        case failed(Failure)
    }

    struct Failure: Equatable {
        let message: String
        let technicalDetail: String?
        let isProcessTerminated: Bool
    }

    var phase: Phase = .loading(slowHintVisible: false)
}

struct WebPageOverlayView: View {
    let loadState: WebPageLoadState
    let proxySettings: ProxySettingsStore
    let reload: () -> Void
    let openNetworkSettings: () -> Void
    let useSystemProxyAndReload: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let canvas = Color(red: 3 / 255, green: 3 / 255, blue: 3 / 255)
    private let surface = Color(red: 14 / 255, green: 14 / 255, blue: 17 / 255)
    private let proxySurface = Color(red: 21 / 255, green: 21 / 255, blue: 26 / 255)
    private let accent = Color(red: 1, green: 59 / 255, blue: 92 / 255)

    private var usesCustomProxy: Bool { proxySettings.config.mode != .system }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            switch loadState.phase {
            case .loading(let slowHintVisible):
                loading(slowHintVisible: slowHintVisible)
            case .loaded:
                EmptyView()
            case .failed(let failure):
                failureCard(failure)
            }
        }
        .foregroundStyle(.white)
        .tint(accent)
        .preferredColorScheme(.dark)
        .onChange(of: loadState.phase) { _, phase in
            switch phase {
            case .loading(slowHintVisible: true):
                AccessibilityNotification.Announcement(L10n.text(.webLoadingSlow)).post()
            case .failed(let failure):
                AccessibilityNotification.Announcement(failure.message).post()
            default:
                break
            }
        }
    }

    private func loading(slowHintVisible: Bool) -> some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.regular)
                .accessibilityHidden(true)
            Text(verbatim: L10n.text(.webLoading))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if usesCustomProxy {
                Text(verbatim: proxyDescription(separator: " · "))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.65))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(proxySurface, in: Capsule())
                    .accessibilityLabel(Text(verbatim: L10n.text(.webCurrentProxy)))
                    .accessibilityValue(Text(verbatim: proxyDescription(separator: " ")))
            }
            if slowHintVisible {
                VStack(spacing: 12) {
                    Text(verbatim: L10n.text(.webLoadingSlow))
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.70))
                    recoveryActions(primary: .reload)
                        .controlSize(.small)
                }
                .padding(.top, 6)
                .transition(.opacity)
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: slowHintVisible)
    }

    private func failureCard(_ failure: WebPageLoadState.Failure) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: failure.isProcessTerminated ? "arrow.clockwise.circle" : "wifi.exclamationmark")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(accent)
                .frame(width: 40, height: 40)
                .background(accent.opacity(0.13), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: L10n.text(.webLoadFailed))
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: failure.message)
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.78))
            }

            if !failure.isProcessTerminated {
                proxyInfo
            }
            if let detail = failure.technicalDetail {
                Text(verbatim: detail)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.42))
                    .textSelection(.enabled)
            }

            recoveryActions(primary: .webRetry, alignment: .leading)
                .controlSize(.regular)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(maxWidth: 452, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.09), lineWidth: 1))
        .padding(24)
    }

    private var proxyInfo: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: L10n.text(.webCurrentProxy))
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.65))
            Text(verbatim: proxyDescription(separator: " "))
                .font(.callout.weight(.medium).monospacedDigit())
            Text(verbatim: L10n.text(usesCustomProxy ? .webCustomProxyHint : .webSystemProxyHint))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.70))
                .padding(.top, 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(proxySurface, in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .combine)
    }

    private func recoveryActions(primary: L10n.Key, alignment: HorizontalAlignment = .center) -> some View {
        VStack(alignment: alignment, spacing: 8) {
            HStack(spacing: 8) {
                Button(L10n.text(primary), action: reload)
                    .buttonStyle(.borderedProminent)
                Button(L10n.text(.webNetworkProxySettings), action: openNetworkSettings)
                    .buttonStyle(.bordered)
            }
            if usesCustomProxy {
                Button(L10n.text(.webUseSystemAndRetry), action: useSystemProxyAndReload)
                    .buttonStyle(.bordered)
            }
        }
    }

    private func proxyDescription(separator: String) -> String {
        let config = proxySettings.config
        switch config.mode {
        case .system: return L10n.text(.proxySystem)
        case .http: return L10n.text(.proxyHTTP) + separator + config.endpointDisplay
        case .socks5: return L10n.text(.proxySOCKS5) + separator + config.endpointDisplay
        }
    }
}
