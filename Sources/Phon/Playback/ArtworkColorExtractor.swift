import AppKit
import CoreGraphics
import Foundation

actor ArtworkColorExtractor {
    typealias RGB = (Double, Double, Double)

    private final class CachedColor {
        let rgb: RGB
        init(_ rgb: RGB) { self.rgb = rgb }
    }

    private let cache: NSCache<NSString, CachedColor> = {
        let cache = NSCache<NSString, CachedColor>()
        cache.countLimit = 128
        return cache
    }()

    func color(for url: URL) async -> RGB? {
        guard url.scheme == "https" else { return nil }
        let key = url.absoluteString as NSString
        if let cached = cache.object(forKey: key) { return cached.rgb }

        do {
            let request = URLRequest(url: url, timeoutInterval: 15)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode), data.count <= 8 * 1024 * 1024
            else { return nil }

            let color = await Task.detached(priority: .utility) {
                Self.extract(from: data)
            }.value
            if let color { cache.setObject(CachedColor(color), forKey: key) }
            return color
        } catch {
            return nil
        }
    }

    private struct Sample {
        var red = 0.0
        var green = 0.0
        var blue = 0.0
        var weight = 0.0

        mutating func add(_ rgb: RGB, weight: Double) {
            red += rgb.0 * weight
            green += rgb.1 * weight
            blue += rgb.2 * weight
            self.weight += weight
        }
    }

    private static func extract(from data: Data) -> RGB? {
        let size = 16
        let bytesPerRow = size * 4
        guard let image = NSBitmapImageRep(data: data)?.cgImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                          | CGBitmapInfo.byteOrder32Big.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
        else { return nil }

        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        var hues = Array(repeating: Sample(), count: 12)
        var neutral = Sample()

        for offset in stride(from: 0, to: size * bytesPerRow, by: 4) {
            let alpha = Double(pixels[offset + 3])
            guard alpha >= 192 else { continue }
            let r = Double(pixels[offset]) / alpha
            let g = Double(pixels[offset + 1]) / alpha
            let b = Double(pixels[offset + 2]) / alpha
            let high = max(r, g, b)
            let low = min(r, g, b)
            guard high > 0.10, low < 0.91 else { continue }

            let chroma = high - low
            neutral.add((r, g, b), weight: 1)
            guard chroma > 0.09 else { continue }

            let hue: Double
            if high == r {
                hue = (g - b) / chroma
            } else if high == g {
                hue = 2 + (b - r) / chroma
            } else {
                hue = 4 + (r - g) / chroma
            }
            let bucket = Int(((hue + 6) * 2).rounded()) % hues.count
            hues[bucket].add((r, g, b), weight: chroma)
        }

        let dominant = hues.max { $0.weight < $1.weight } ?? neutral
        let sample = dominant.weight >= neutral.weight * 0.04 ? dominant : neutral
        guard sample.weight > 0 else { return nil }

        let r = sample.red / sample.weight
        let g = sample.green / sample.weight
        let b = sample.blue / sample.weight
        let lightness = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let base = min(0.70, max(0.24, lightness))
        return (base + (r - base) * 0.38, base + (g - base) * 0.38, base + (b - base) * 0.38)
    }
}
