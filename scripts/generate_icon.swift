import AppKit
import CoreGraphics
import Foundation

private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

private func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 255) / 255,
        green: CGFloat((hex >> 8) & 255) / 255,
        blue: CGFloat(hex & 255) / 255,
        alpha: alpha
    )
}

private func gradient(_ stops: [(CGFloat, UInt32, CGFloat)]) -> CGGradient {
    let colors = stops.map { color($0.1, alpha: $0.2) } as CFArray
    let locations = stops.map(\.0)
    return CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations)!
}

private func drawRadialGlow(
    in context: CGContext,
    center: CGPoint,
    radius: CGFloat,
    stops: [(CGFloat, UInt32, CGFloat)]
) {
    context.drawRadialGradient(
        gradient(stops),
        startCenter: center, startRadius: 0,
        endCenter: center, endRadius: radius,
        options: [.drawsBeforeStartLocation]
    )
}

// Standard macOS superellipse squircle (824x824 centered inside 1024x1024).
private func squircle(center: CGPoint = CGPoint(x: 512, y: 512), radius: CGFloat = 412, exponent: Double = 5.0) -> CGPath {
    let path = CGMutablePath()
    let steps = 720
    let invExp = 2.0 / exponent
    for step in 0..<steps {
        let angle = Double(step) * 2.0 * .pi / Double(steps)
        let cosValue = cos(angle)
        let sinValue = sin(angle)
        let point = CGPoint(
            x: center.x + radius * CGFloat(copysign(pow(abs(cosValue), invExp), cosValue)),
            y: center.y + radius * CGFloat(copysign(pow(abs(sinValue), invExp), sinValue))
        )
        if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    path.closeSubpath()
    return path
}

// Phon Monogram (Obsidian Acoustics):
// Anodized obsidian glass squircle + platinum acoustic pillar + aurora sonic ring + cyan resonance core.
private func render(pixels: Int) throws -> Data {
    guard let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
        bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { throw CocoaError(.fileWriteUnknown) }

    context.interpolationQuality = .high
    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)

    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)

    let outline = squircle()

    // Soft outer macOS Dock drop shadow.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -16 * scale), blur: 36 * scale,
                      color: color(0x000000, alpha: 0.50))
    context.setFillColor(color(0x0B0B10))
    context.addPath(outline)
    context.fillPath()
    context.restoreGState()

    // Clipped interior surface.
    context.saveGState()
    context.addPath(outline)
    context.clip()

    context.drawLinearGradient(
        gradient([
            (0.00, 0x22222F, 1.0),
            (0.32, 0x13131B, 1.0),
            (0.76, 0x0A0A0F, 1.0),
            (1.00, 0x060609, 1.0),
        ]),
        start: CGPoint(x: 240, y: 924),
        end: CGPoint(x: 780, y: 100),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    drawRadialGlow(
        in: context, center: CGPoint(x: 330, y: 730), radius: 440,
        stops: [(0.0, 0xA78BFA, 0.20), (0.55, 0xA78BFA, 0.055), (1.0, 0xA78BFA, 0.0)]
    )
    drawRadialGlow(
        in: context, center: CGPoint(x: 700, y: 295), radius: 430,
        stops: [(0.0, 0x38BDF8, 0.18), (0.55, 0x38BDF8, 0.045), (1.0, 0x38BDF8, 0.0)]
    )
    drawRadialGlow(
        in: context, center: CGPoint(x: 512, y: 985), radius: 460,
        stops: [(0.0, 0xFFFFFF, 0.085), (0.55, 0xFFFFFF, 0.02), (1.0, 0xFFFFFF, 0.0)]
    )

    // Optically aligned geometric P proportions:
    // Stem top = 786, arc outer top = 574 + 174 + 38 = 786.
    let bowlCenter = CGPoint(x: 536, y: 574)
    let arcRadius: CGFloat = 174
    let arcWidth: CGFloat = 76

    for (ringRadius, alpha) in [(254.0, 0.06), (324.0, 0.032)] as [(CGFloat, CGFloat)] {
        context.setStrokeColor(color(0xFFFFFF, alpha: alpha))
        context.setLineWidth(3)
        context.strokeEllipse(in: CGRect(
            x: bowlCenter.x - ringRadius, y: bowlCenter.y - ringRadius,
            width: ringRadius * 2, height: ringRadius * 2
        ))
    }

    drawRadialGlow(
        in: context, center: bowlCenter, radius: 290,
        stops: [(0.0, 0xA78BFA, 0.22), (0.55, 0x38BDF8, 0.07), (1.0, 0x000000, 0.0)]
    )

    // 1. Open luminous sonic arc forming the bowl of "P".
    let arcPath = CGMutablePath()
    arcPath.addArc(center: bowlCenter, radius: arcRadius,
                   startAngle: .pi * 0.60, endAngle: -.pi * 0.60, clockwise: true)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 44 * scale,
                      color: color(0xA78BFA, alpha: 0.52))
    context.addPath(arcPath)
    context.setLineWidth(arcWidth)
    context.setLineCap(.round)
    context.setStrokeColor(color(0xA78BFA, alpha: 0.45))
    context.strokePath()
    context.restoreGState()

    context.saveGState()
    context.addPath(arcPath)
    context.setLineWidth(arcWidth)
    context.setLineCap(.round)
    context.replacePathWithStrokedPath()
    context.clip()
    context.drawLinearGradient(
        gradient([
            (0.00, 0x38BDF8, 1.0),
            (0.48, 0xA78BFA, 1.0),
            (1.00, 0xFF3B5C, 1.0),
        ]),
        start: CGPoint(x: 440, y: 786),
        end: CGPoint(x: 680, y: 362),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.drawLinearGradient(
        gradient([(0.0, 0xFFFFFF, 0.34), (0.36, 0xFFFFFF, 0.02), (1.0, 0x000000, 0.16)]),
        start: CGPoint(x: 536, y: 790),
        end: CGPoint(x: 536, y: 360),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.restoreGState()

    // 2. Sculpted brushed-silver vertical pillar of "P".
    let stemRect = CGRect(x: 312, y: 240, width: 84, height: 546)
    let stemPath = CGPath(roundedRect: stemRect, cornerWidth: 42, cornerHeight: 42, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 8 * scale, height: -14 * scale), blur: 32 * scale,
                      color: color(0x000000, alpha: 0.62))
    context.setFillColor(color(0xE8ECF4))
    context.addPath(stemPath)
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(stemPath)
    context.clip()
    context.drawLinearGradient(
        gradient([
            (0.00, 0xFFFFFF, 1.0),
            (0.48, 0xE6EAF3, 1.0),
            (1.00, 0xB4BDCE, 1.0),
        ]),
        start: CGPoint(x: 312, y: 786),
        end: CGPoint(x: 396, y: 240),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.restoreGState()

    context.saveGState()
    context.addPath(stemPath)
    context.setStrokeColor(color(0xFFFFFF, alpha: 0.55))
    context.setLineWidth(2.5)
    context.strokePath()
    context.restoreGState()

    // 3. Cyan acoustic resonance core centered inside the bowl.
    let dotRadius: CGFloat = 48
    let dotRect = CGRect(
        x: bowlCenter.x - dotRadius, y: bowlCenter.y - dotRadius,
        width: dotRadius * 2, height: dotRadius * 2
    )
    context.saveGState()
    context.setShadow(offset: .zero, blur: 38 * scale, color: color(0x38BDF8, alpha: 0.85))
    context.setFillColor(color(0x38BDF8))
    context.fillEllipse(in: dotRect)
    context.restoreGState()

    context.saveGState()
    context.addEllipse(in: dotRect)
    context.clip()
    context.drawRadialGradient(
        gradient([
            (0.00, 0xFFFFFF, 1.0),
            (0.32, 0xBAE6FD, 1.0),
            (0.75, 0x38BDF8, 1.0),
            (1.00, 0x0284C7, 1.0),
        ]),
        startCenter: CGPoint(x: bowlCenter.x - 15, y: bowlCenter.y + 17), startRadius: 0,
        endCenter: bowlCenter, endRadius: dotRadius * 1.15,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.restoreGState()

    context.restoreGState()

    // Crisp top-lit border rim around the squircle.
    context.saveGState()
    context.addPath(outline)
    context.setLineWidth(4.5)
    context.replacePathWithStrokedPath()
    context.clip()
    context.drawLinearGradient(
        gradient([
            (0.00, 0xFFFFFF, 0.28),
            (0.45, 0xFFFFFF, 0.10),
            (1.00, 0xFFFFFF, 0.045),
        ]),
        start: CGPoint(x: 512, y: 924),
        end: CGPoint(x: 512, y: 100),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.restoreGState()

    guard let image = context.makeImage(),
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw CocoaError(.fileWriteUnknown) }
    return png
}

private func generateIcon(at output: URL) throws {
    let files = FileManager.default
    let scratch = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let iconset = scratch.appendingPathComponent("AppIcon.iconset")
    try files.createDirectory(at: iconset, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: scratch) }
    try files.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)

    let sizes = [
        (16, ["icp4", "ic11"]), (32, ["icp5", "ic12"]), (128, ["ic07", "ic13"]),
        (256, ["ic08", "ic14"]), (512, ["ic09", "ic10"]),
    ]
    var representations = Data()
    for (size, types) in sizes {
        for (index, type) in types.enumerated() {
            let scale = index + 1
            let suffix = scale == 2 ? "@2x" : ""
            let file = iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
            let png = try render(pixels: size * scale)
            try png.write(to: file)
            appendChunk(type, contents: png, to: &representations)
        }
    }

    let iconutil = Process()
    iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    iconutil.arguments = ["-c", "icns", "-o", output.path, iconset.path]
    try iconutil.run()
    iconutil.waitUntilExit()
    if iconutil.terminationStatus != 0 {
        // Some managed sessions reject ICNS writes through the system encoder.
        // Package the same ten PNG representations in an ICNS container.
        var icon = Data()
        appendChunk("icns", contents: representations, to: &icon)
        try icon.write(to: output, options: .atomic)
        print("Wrote AppIcon.icns using the PNG representations.")
    }
}

private func appendChunk(_ type: String, contents: Data, to destination: inout Data) {
    destination.append(contentsOf: type.utf8)
    var length = UInt32(contents.count + 8).bigEndian
    withUnsafeBytes(of: &length) { destination.append(contentsOf: $0) }
    destination.append(contents)
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: swift scripts/generate_icon.swift OUTPUT.icns\n".utf8))
    exit(2)
}
do {
    try generateIcon(at: URL(fileURLWithPath: CommandLine.arguments[1]))
} catch {
    FileHandle.standardError.write(Data("Icon generation failed: \(error)\n".utf8))
    exit(1)
}
