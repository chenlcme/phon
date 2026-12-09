import AppKit
import PhonCore
import SwiftUI
import UniformTypeIdentifiers

// Use the property wrapper on CLT toolchains that omit SwiftUIMacros.
private typealias ViewState<Value> = SwiftUI.State<Value>

enum AudioStudioPalette {
    static let cyan = Color(red: 56 / 255, green: 189 / 255, blue: 248 / 255)
    static let violet = Color(red: 167 / 255, green: 139 / 255, blue: 250 / 255)
    static let rose = Color(red: 1, green: 59 / 255, blue: 92 / 255)

    static func decibels(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false))) + " dB"
    }
}

@MainActor
struct AudioStudioPopoverView: View {
    let audio: AudioEngineStore
    let playback: PlaybackStateStore
    let sleepTimer: SleepTimerController

    @AppStorage(AudioEngineStore.ambientGlowKey) private var ambientGlowEnabled = true
    @AppStorage(AudioEngineStore.autoSwitchDeviceKey) private var autoSwitchDevice = true
    @ViewState private var showGraphicEQ = false

    private var ambientColor: Color? {
        guard ambientGlowEnabled, let (red, green, blue) = playback.ambientColorRGB else { return nil }
        return Color(red: red, green: green, blue: blue)
    }

    var body: some View {
        VStack(spacing: 9) {
            header
            FrequencyResponseChartView(audio: audio, ambientColor: ambientColor)
            if audio.engineStatus == .permissionRequired, audio.config.masterEnabled {
                permissionNotice
            } else if audio.engineStatus == .unavailable, audio.effectsEnabled, playback.isPlaying {
                Text(verbatim: L10n.text(.audioUnavailable))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            calibrationCard
            styleCard
            footer
        }
        .padding(13)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        .background(alignment: .top) {
            if let ambientColor {
                RadialGradient(colors: [ambientColor.opacity(0.22), .clear],
                               center: .top, startRadius: 6, endRadius: 220)
                    .frame(height: 235)
                    .allowsHitTesting(false)
            }
        }
        .background(Color(red: 22 / 255, green: 22 / 255, blue: 25 / 255).opacity(0.84))
        .background(PopoverMaterial())
        .preferredColorScheme(.dark)
        .controlSize(.small)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform").foregroundStyle(AudioStudioPalette.cyan).font(.system(size: 14, weight: .semibold))
            title(.audioStudio).font(.system(size: 15, weight: .semibold))
            Spacer()
            Button {
                audio.updateConfig { $0.bypassCompare.toggle() }
            } label: {
                title(.bypassCompare)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(audio.config.bypassCompare ? AudioStudioPalette.cyan : .white.opacity(0.73))
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(.white.opacity(audio.config.bypassCompare ? 0.12 : 0.06), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!audio.config.masterEnabled)
            .accessibilityAddTraits(audio.config.bypassCompare ? .isSelected : [])
            Toggle(isOn: configBinding(\.masterEnabled)) { title(.audioMaster) }
                .toggleStyle(.switch).labelsHidden()
                .help(L10n.text(.audioMaster))
        }
    }

    private var permissionNotice: some View {
        card {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "lock.shield")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 7) {
                    title(.audioPermissionRequired)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Button(action: openSystemAudioSettings) { title(.openSystemSettings) }
                            .tint(AudioStudioPalette.cyan)
                        Button { audio.retryAudioEngine() } label: { title(.audioRetry) }
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func openSystemAudioSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private var calibrationCard: some View {
        card {
            HStack(spacing: 6) {
                Image(systemName: "headphones").foregroundStyle(AudioStudioPalette.cyan)
                title(.headphoneCalibration).font(.system(size: 12, weight: .semibold))
                Spacer()
                Toggle(isOn: Binding(get: { audio.config.layer1Enabled }, set: { audio.setCalibrationEnabled($0) })) {
                    title(.headphoneCalibration)
                }
                .toggleStyle(.switch).labelsHidden()
            }
            Picker(selection: Binding(get: { audio.config.selectedHeadphoneID }, set: { audio.selectProfile($0) })) {
                title(.noProfile).tag(nil as String?)
                Section { profileOptions(audio.builtInProfiles) } header: { title(.builtIn) }
                if !audio.customProfiles.isEmpty {
                    Section { profileOptions(audio.customProfiles) } header: { title(.imported) }
                }
            } label: { title(.headphoneProfile) }
            .pickerStyle(.menu).labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 7) {
                if let profile = audio.selectedProfile {
                    Text(verbatim: profile.targetCurve)
                        .lineLimit(1)
                    Text(verbatim: L10n.format(.preamp, AudioStudioPalette.decibels(profile.preampDB)))
                        .monospacedDigit()
                        .foregroundStyle(AudioStudioPalette.cyan.opacity(0.86))
                }
                Spacer(minLength: 0)
                if let profile = audio.selectedProfile, !profile.isBuiltIn {
                    Button(role: .destructive) {
                        do {
                            try audio.deleteCustomProfile(id: profile.id)
                            audio.profileFeedback = .success(L10n.format(.deletedProfile, profile.displayName))
                        } catch {
                            audio.profileFeedback = .failure(L10n.text(.profileFileError))
                        }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(title(.deleteProfile))
                    .help(L10n.text(.deleteProfile))
                }
                Button(action: chooseFile) {
                    title(.importEQ).foregroundStyle(AudioStudioPalette.cyan)
                }
                .buttonStyle(.borderless)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            if let feedback = audio.profileFeedback {
                Label { Text(verbatim: feedback.message) } icon: {
                    Image(systemName: feedback.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                }
                .font(.caption2)
                .foregroundStyle(feedback.isError ? AudioStudioPalette.rose : AudioStudioPalette.cyan)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 5))
            }
        }
    }

    private var styleCard: some View {
        card {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3").foregroundStyle(AudioStudioPalette.violet)
                title(.styleEQ).font(.system(size: 12, weight: .semibold))
                Spacer()
            }
            smartCard
            HStack(spacing: 8) {
                title(.manualPreset).font(.caption).foregroundStyle(.secondary)
                Picker(selection: Binding<StylePresetID?>(
                    get: {
                        if case .preset(let id) = audio.config.layer2Mode { return id }
                        return nil
                    },
                    set: { selected in
                        if let selected { audio.selectMode(.preset(selected)) }
                        else { audio.selectMode(.smart) }
                    }
                )) {
                    Text(verbatim: manualPickerPlaceholder).tag(nil as StylePresetID?)
                    ForEach(StylePresetCategory.allCases, id: \.self) { category in
                        Section {
                            ForEach(category.presets, id: \.self) { preset in
                                title(preset.titleKey).tag(Optional(preset))
                            }
                        } header: {
                            title(category.titleKey)
                        }
                    }
                } label: { title(.manualPreset) }
                .pickerStyle(.menu).labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            DisclosureGroup(isExpanded: $showGraphicEQ) {
                GraphicEQView(audio: audio).padding(.top, 4)
            } label: {
                title(.customEQ).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(audio.config.layer2Mode == .custom ? AudioStudioPalette.rose : .white.opacity(0.78))
            }
            Divider().overlay(.white.opacity(0.08))
            HStack(spacing: 8) {
                title(.stereoWidth).font(.caption)
                Slider(value: configBinding(\.stereoWidth), in: AudioConfiguration.widthRange, step: 0.01) {
                    title(.stereoWidth)
                }
                .labelsHidden()
                .tint(AudioStudioPalette.violet)
                Text(verbatim: audio.config.stereoWidth.formatted(.number.precision(.fractionLength(2))) + "×")
                    .font(.caption2).monospacedDigit().frame(width: 37, alignment: .trailing)
                    .foregroundStyle(.secondary)
            }
            Toggle(isOn: configBinding(\.loudnessEnabled)) {
                title(.loudnessLeveling).font(.caption)
                if audio.config.loudnessEnabled, audio.effectsEnabled, playback.isPlaying {
                    Spacer()
                    Text(verbatim: AudioStudioPalette.decibels(audio.telemetry.loudnessDeltaDB))
                        .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
        }
    }

    private var smartCard: some View {
        let selected = audio.config.layer2Mode == .smart
        let active = selected && audio.effectsEnabled
        return VStack(alignment: .leading, spacing: 6) {
            Button { audio.selectMode(.smart) } label: {
                HStack(spacing: 7) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(active ? AudioStudioPalette.violet : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        title(.smartSound).font(.system(size: 12, weight: .semibold))
                        if active {
                            Text(verbatim: smartStatusText)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.74))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(active ? AudioStudioPalette.cyan : .white.opacity(0.38))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
        .padding(8)
        .background {
            RoundedRectangle(cornerRadius: 8).fill(
                LinearGradient(colors: [AudioStudioPalette.violet.opacity(active ? 0.19 : 0.04),
                                        AudioStudioPalette.cyan.opacity(active ? 0.10 : 0.02)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            )
        }
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(AudioStudioPalette.violet.opacity(active ? 0.28 : 0.10)) }
    }

    private var footer: some View {
        HStack(spacing: 5) {
            Image(systemName: audio.activeOutputDevice?.isHeadphoneOrExternal == true ? "headphones" : "speaker.wave.2")
                .foregroundStyle(AudioStudioPalette.cyan.opacity(0.82))
            Text(verbatim: audio.activeOutputDevice?.name ?? L10n.text(.outputUnknown))
                .lineLimit(1)
            if autoSwitchDevice, audio.activeOutputDevice != nil {
                title(.autoBadge)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(AudioStudioPalette.cyan)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(AudioStudioPalette.cyan.opacity(0.10), in: Capsule())
            }
            Spacer(minLength: 3)
            Menu {
                sleepOption(L10n.text(.sleepOff), mode: .off)
                ForEach(SleepTimerController.minuteOptions, id: \.self) { minutes in
                    sleepOption(L10n.format(.sleepMinutes, minutes), mode: .minutes(minutes))
                }
                sleepOption(L10n.text(.sleepEndOfTrack), mode: .endOfCurrentTrack)
            } label: {
                Label { Text(verbatim: sleepTitle).monospacedDigit() } icon: {
                    Image(systemName: sleepTimer.mode == .off ? "moon" : "moon.fill")
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(L10n.text(.sleepTimer))
        }
        .font(.caption2)
        .foregroundStyle(.white.opacity(0.69))
    }

    private func sleepOption(_ label: String, mode: SleepTimerController.Mode) -> some View {
        Button {
            sleepTimer.setMode(mode, currentVideoId: playback.videoId)
        } label: {
            if sleepTimer.mode == mode {
                Label { Text(verbatim: label) } icon: { Image(systemName: "checkmark") }
            } else {
                Text(verbatim: label)
            }
        }
    }

    private var sleepTitle: String {
        if let seconds = sleepTimer.remainingSeconds {
            return String(format: "%d:%02d", seconds / 60, seconds % 60)
        }
        return L10n.text(sleepTimer.mode == .endOfCurrentTrack ? .sleepEndOfTrack : .sleepTimer)
    }

    private var manualPickerPlaceholder: String {
        switch audio.config.layer2Mode {
        case .smart:
            if let preset = audio.smartGenreMatch?.preset {
                return L10n.format(.presetFollowSmartMatched, L10n.text(preset.titleKey))
            }
            return L10n.text(.presetFollowSmart)
        case .custom:
            return L10n.text(.customEQ)
        case .preset(let id):
            return L10n.text(id.titleKey)
        }
    }

    private var smartStatusText: String {
        if let match = audio.smartGenreMatch {
            let presetName = L10n.text(match.preset.titleKey)
            if match.genre.isEmpty || match.genre.caseInsensitiveCompare(presetName) == .orderedSame {
                return L10n.format(.smartGenreMatchedOnly, presetName)
            }
            return L10n.format(.smartGenreMatched, presetName, match.genre)
        }
        if audio.isResolvingGenre {
            return L10n.text(.smartGenreResolving)
        }
        if !playback.title.isEmpty {
            return L10n.text(.smartGenreAnalyzing)
        }
        return L10n.text(.smartGenreIdle)
    }

    private var vibeKey: L10n.Key {
        switch audio.telemetry.vibeKey {
        case "pop_vocal": .vibePopVocal
        case "electronic_bass": .vibeElectronicBass
        case "acoustic_jazz": .vibeAcousticJazz
        case "rock_dense": .vibeRockDense
        default: .vibeBalanced
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = L10n.text(.importEQ)
        panel.allowedContentTypes = [.plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    let profile = try await Task.detached(priority: .userInitiated) { try AudioEngineStore.readAutoEQ(from: url) }.value
                    try audio.addImportedProfile(profile)
                    audio.profileFeedback = .success(L10n.format(.importedProfile, profile.displayName))
                } catch {
                    let key: L10n.Key = switch error {
                    case AutoEQParseError.noValidFilters: .invalidEQ
                    case AudioEngineStore.ImportError.invalidText: .invalidEQEncoding
                    case AudioEngineStore.ImportError.fileTooLarge: .oversizedEQ
                    case AudioEngineStore.ImportError.tooManyFilters: .tooManyFilters
                    default: .profileFileError
                    }
                    audio.profileFeedback = .failure(L10n.text(key))
                }
            }
        }
    }

    private func profileOptions(_ profiles: [HeadphoneProfile]) -> some View {
        ForEach(profiles) { profile in
            Text(verbatim: profile.displayName).tag(Optional(profile.id))
        }
    }

    private func configBinding<Value>(_ keyPath: WritableKeyPath<AudioConfiguration, Value>) -> Binding<Value> {
        Binding(get: { audio.config[keyPath: keyPath] },
                set: { value in audio.updateConfig { $0[keyPath: keyPath] = value } })
    }

    private func title(_ key: L10n.Key) -> Text { Text(verbatim: L10n.text(key)) }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7, content: content)
            .padding(8)
            .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.08)) }
    }
}

private struct PopoverMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
