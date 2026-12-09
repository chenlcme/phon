// swift-tools-version: 6.0
import Foundation
import PackageDescription

let testSettings: [SwiftSetting] = {
    #if os(macOS) && compiler(>=6.4)
    // Swift 6.4's Swift Build backend does not discover the CLT testing
    // plugin directory automatically. Xcode toolchains already find it.
    let selector = Process()
    let output = Pipe()
    selector.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
    selector.arguments = ["--print-path"]
    selector.standardOutput = output
    selector.standardError = FileHandle.nullDevice
    guard (try? selector.run()) != nil else { return [] }
    selector.waitUntilExit()
    guard selector.terminationStatus == 0 else { return [] }
    let developerPath = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let pluginPath = developerPath + "/usr/lib/swift/host/plugins/testing"
    if FileManager.default.fileExists(atPath: pluginPath + "/libTestingMacros.dylib") {
        return [.unsafeFlags(["-plugin-path", pluginPath])]
    }
    #endif
    return []
}()

let package = Package(
    name: "Phon",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PhonCore", targets: ["PhonCore"]),
        .executable(name: "Phon", targets: ["Phon"]),
    ],
    targets: [
        .target(name: "PhonCore"),
        .executableTarget(
            name: "Phon",
            dependencies: ["PhonCore"],
            resources: [
                .copy("Resources/Scripts"),
                .copy("Resources/Audio"),
                .process("Resources/Localization"),
            ]
        ),
        .testTarget(
            name: "PhonTests",
            dependencies: ["PhonCore"],
            swiftSettings: testSettings
        ),
    ]
)
