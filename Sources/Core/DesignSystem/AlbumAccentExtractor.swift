import SwiftUI
import UIKit

/// Restrained, editorial dominant-pigment extractor for album artwork.
/// Downscales to 24x24 on a background task, finds the dominant non-neutral hue,
/// and clamps HSV saturation & value so backgrounds remain pure Alabaster/Obsidian
/// while active waveform bars, vinyl rings, LED, and hearts harmonize with the record.
enum AlbumAccentExtractor {
    private static let cache = NSCache<NSString, UIColor>()

    static func extractAccent(coverPath: String, isDark: Bool, fallback: Color) async -> Color {
        guard !coverPath.isEmpty else { return fallback }
        let cacheKey = "\(isDark ? "D" : "L")|\(coverPath)" as NSString
        if let hit = cache.object(forKey: cacheKey) {
            return Color(uiColor: hit)
        }

        let extracted: UIColor? = await Task.detached(priority: .utility) {
            guard FileManager.default.fileExists(atPath: coverPath),
                  let image = UIImage(contentsOfFile: coverPath),
                  let cgImage = image.cgImage else {
                return nil
            }
            return computeEditorialAccent(cgImage: cgImage, isDark: isDark)
        }.value

        if let color = extracted {
            cache.setObject(color, forKey: cacheKey)
            return Color(uiColor: color)
        }
        return fallback
    }

    private static func computeEditorialAccent(cgImage: CGImage, isDark: Bool) -> UIColor? {
        let size = 24
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let ctx = CGContext(
            data: &pixels,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        let bins = 24
        var weights = [Float](repeating: 0, count: bins)
        var sumH = [Float](repeating: 0, count: bins)
        var sumS = [Float](repeating: 0, count: bins)
        var sumV = [Float](repeating: 0, count: bins)
        var totalWeight: Float = 0

        for idx in stride(from: 0, to: pixels.count, by: 4) {
            let r = Float(pixels[idx]) / 255.0
            let g = Float(pixels[idx + 1]) / 255.0
            let b = Float(pixels[idx + 2]) / 255.0

            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let delta = maxC - minC
            let v = maxC
            let s = maxC > 0 ? (delta / maxC) : 0

            guard s >= 0.14 && v >= 0.14 && v <= 0.94 else { continue }

            var h: Float = 0
            if delta > 0 {
                if maxC == r {
                    h = 60.0 * (((g - b) / delta).truncatingRemainder(dividingBy: 6.0))
                } else if maxC == g {
                    h = 60.0 * (((b - r) / delta) + 2.0)
                } else {
                    h = 60.0 * (((r - g) / delta) + 4.0)
                }
                if h < 0 { h += 360.0 }
            }

            let bin = min(bins - 1, max(0, Int((h / 360.0) * Float(bins))))
            let w = 0.35 + 0.65 * s
            weights[bin] += w
            sumH[bin] += h * w
            sumS[bin] += s * w
            sumV[bin] += v * w
            totalWeight += w
        }

        guard totalWeight >= 2.0 else { return nil }

        var bestBin = 0
        var bestWeight: Float = 0
        for i in 0..<bins where weights[i] > bestWeight {
            bestWeight = weights[i]
            bestBin = i
        }
        guard bestWeight > 0 else { return nil }

        let avgH = max(0, min(360, sumH[bestBin] / bestWeight)) / 360.0
        let avgS = sumS[bestBin] / bestWeight
        let avgV = sumV[bestBin] / bestWeight

        let tunedS: CGFloat = isDark
            ? CGFloat(max(0.30, min(0.56, avgS)))
            : CGFloat(max(0.32, min(0.62, avgS)))
        let tunedV: CGFloat = isDark
            ? CGFloat(max(0.68, min(0.86, avgV)))
            : CGFloat(max(0.40, min(0.60, avgV)))

        return UIColor(hue: CGFloat(avgH), saturation: tunedS, brightness: tunedV, alpha: 1.0)
    }
}
