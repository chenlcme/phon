import AppKit
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

@MainActor
final class AboutWindowController: NSWindowController {
    init() {
        let host = NSHostingController(rootView: AboutContentView())
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.title = L10n.text(.about)
        window.appearance = NSAppearance(named: .darkAqua)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(srgbRed: 22 / 255, green: 22 / 255, blue: 26 / 255, alpha: 1)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 420, height: 392))
        window.center()
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Storyboard initialization is unavailable") }

    func show() {
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }
}

@MainActor
private struct AboutContentView: View {
    @ViewState private var showingLicenses = false

    private var iconImage: NSImage {
        NSApp.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: iconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 84, height: 84)
                .shadow(color: .black.opacity(0.45), radius: 14, y: 6)

            VStack(spacing: 5) {
                Text(verbatim: AppIdentity.appName)
                    .font(.system(size: 22, weight: .semibold))
                Text(verbatim: L10n.format(.aboutVersion, AppIdentity.versionDisplay))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(.white.opacity(0.06), in: Capsule())
            }

            Text(verbatim: L10n.text(.aboutTagline))
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.84))
                .multilineTextAlignment(.center)

            HStack(spacing: 8) {
                linkButton(title: L10n.text(.aboutGitHub), symbol: "chevron.left.forwardslash.chevron.right") {
                    NSWorkspace.shared.open(AppIdentity.repositoryURL)
                }
                linkButton(title: L10n.text(.aboutReleases), symbol: "arrow.down.circle") {
                    NSWorkspace.shared.open(AppIdentity.releasesURL)
                }
            }

            if !AppIdentity.supportLinks.isEmpty {
                HStack(spacing: 8) {
                    ForEach(AppIdentity.supportLinks) { link in
                        Button {
                            NSWorkspace.shared.open(link.url)
                        } label: {
                            Label(L10n.text(link.titleKey), systemImage: "cup.and.saucer.fill")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .foregroundStyle(.white)
                                .background(
                                    LinearGradient(
                                        colors: [AudioStudioPalette.violet.opacity(0.42), AudioStudioPalette.cyan.opacity(0.32)],
                                        startPoint: .leading, endPoint: .trailing
                                    ),
                                    in: RoundedRectangle(cornerRadius: 7)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7)
                                        .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button {
                showingLicenses = true
            } label: {
                Text(verbatim: L10n.text(.aboutLicenses))
                    .font(.caption)
                    .foregroundStyle(AudioStudioPalette.cyan)
            }
            .buttonStyle(.plain)

            Divider()
                .opacity(0.45)

            Text(verbatim: L10n.text(.aboutDisclaimer))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 26)
        .padding(.top, 14)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.primary)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showingLicenses) {
            LicensesSheetView(dismiss: { showingLicenses = false })
        }
    }

    private func linkButton(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.10), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

@MainActor
private struct LicensesSheetView: View {
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(verbatim: L10n.text(.aboutLicensesTitle))
                    .font(.headline)
                Spacer()
                Button(L10n.text(.ok), action: dismiss)
                    .keyboardShortcut(.defaultAction)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: L10n.text(.aboutPrimaryLicenseHeading))
                            .font(.subheadline.weight(.semibold))
                        Text(verbatim: L10n.text(.aboutPrimaryLicenseBody))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: L10n.text(.aboutThirdPartyHeading))
                            .font(.subheadline.weight(.semibold))
                        Text(verbatim: AppResources.autoEQLicenseText ?? "MIT License — Copyright (c) 2018-2022 Jaakko Pasanen")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .padding(18)
        .frame(width: 440, height: 360)
        .background(Color(red: 22 / 255, green: 22 / 255, blue: 26 / 255))
        .foregroundStyle(.primary)
        .preferredColorScheme(.dark)
    }
}
