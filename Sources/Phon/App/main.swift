import AppKit

if let flagIndex = CommandLine.arguments.firstIndex(of: "--verify-resources") {
    let expected = CommandLine.arguments.dropFirst(flagIndex + 1).first
    if let failure = AppResources.verificationError(expectedBundlePath: expected) {
        FileHandle.standardError.write(Data("Resource verification failed: \(failure)\n".utf8))
        exit(EXIT_FAILURE)
    }
    print("Verified media-session.js, playback-prebuffer.js, bridge-core.js, audio-engine.js, playlist-api.js, headphone_profiles.json, AutoEq-LICENSE.txt, and en/zh-Hans resources in \(AppResources.bundle.bundleURL.path)")
    exit(EXIT_SUCCESS)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
