import SwiftUI
import UIKit

/// Shared in-memory decoded artwork cache for silky 60fps list scrolling.
enum SoraImageCache {
    static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 250
        c.totalCostLimit = 64 * 1024 * 1024
        return c
    }()

    private static let lock = NSLock()
    private static var versions: [String: UInt64] = [:]

    static func version(for path: String) -> UInt64 {
        guard !path.isEmpty else { return 0 }
        lock.lock()
        let v = versions[path] ?? 0
        lock.unlock()
        return v
    }

    static func invalidate(path: String) {
        guard !path.isEmpty else { return }
        lock.lock()
        versions[path, default: 0] &+= 1
        lock.unlock()
        for size in [128, 160, 180, 200, 220, 240, 384, 512, 640] {
            cache.removeObject(forKey: "\(path)|\(size)" as NSString)
        }
    }

    static func image(forPath path: String, maxPixelSize: CGFloat) -> UIImage? {
        guard !path.isEmpty else { return nil }
        let key = "\(path)|\(Int(maxPixelSize))" as NSString
        return cache.object(forKey: key)
    }

    static func loadAsync(path: String, maxPixelSize: CGFloat) async -> UIImage? {
        guard !path.isEmpty else { return nil }
        let key = "\(path)|\(Int(maxPixelSize))" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
            guard FileManager.default.fileExists(atPath: path),
                  let raw = UIImage(contentsOfFile: path) else {
                return nil
            }
            let maxSide = max(raw.size.width, raw.size.height)
            guard maxSide > maxPixelSize else { return raw }
            let scale = maxPixelSize / maxSide
            let target = CGSize(width: raw.size.width * scale, height: raw.size.height * scale)
            let renderer = UIGraphicsImageRenderer(size: target)
            return renderer.image { _ in
                raw.draw(in: CGRect(origin: .zero, size: target))
            }
        }.value

        if let decoded {
            cache.setObject(decoded, forKey: key)
        }
        return decoded
    }
}

/// Async-decoded album artwork view with strict frame containment (center-crops non-square covers
/// without ever shifting parent layout) and zero wrong-track cover flashing.
struct SoraCoverArt: View {
    @Environment(\.soraPalette) private var palette
    let coverPath: String
    var maxPixelSize: CGFloat = 240
    var placeholderIconSize: CGFloat = 22

    @State private var loadedKey: String = ""
    @State private var loadedImage: UIImage? = nil

    var body: some View {
        let ver = SoraImageCache.version(for: coverPath)
        let requestKey = "\(coverPath)|\(Int(maxPixelSize))|\(ver)"
        let displayImage: UIImage? = {
            if coverPath.isEmpty { return nil }
            if loadedKey == requestKey, let img = loadedImage { return img }
            return SoraImageCache.image(forPath: coverPath, maxPixelSize: maxPixelSize)
        }()

        Group {
            if let img = displayImage {
                Color.clear
                    .overlay {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
            } else {
                ZStack {
                    LinearGradient(
                        colors: palette.isDark
                            ? [Color(hex: 0x262B36), Color(hex: 0x171A21)]
                            : [Color(hex: 0xE7ECF4), Color(hex: 0xD5DCE8)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "opticaldisc")
                        .font(.system(size: placeholderIconSize, weight: .semibold))
                        .foregroundStyle(palette.textMuted)
                }
            }
        }
        .task(id: requestKey) {
            if coverPath.isEmpty {
                loadedImage = nil
                loadedKey = requestKey
            } else if let cached = SoraImageCache.image(forPath: coverPath, maxPixelSize: maxPixelSize) {
                loadedImage = cached
                loadedKey = requestKey
            } else {
                let decoded = await SoraImageCache.loadAsync(path: coverPath, maxPixelSize: maxPixelSize)
                if !Task.isCancelled {
                    loadedImage = decoded
                    loadedKey = requestKey
                }
            }
        }
    }
}

/// Tactile Neumorphic Circular/Rounded Button transitioning cleanly between raised & inset on press.
struct SoraNeuButton<Content: View>: View {
    @Environment(\.soraPalette) private var palette
    let size: CGFloat
    var cornerRadius: CGFloat? = nil
    var elevation: CGFloat = 5
    var isActive: Bool = false
    var isEnabled: Bool = true
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        Button(action: action) {
            content()
                .frame(width: size, height: size)
        }
        .buttonStyle(
            SoraNeuButtonStyle(
                cornerRadius: cornerRadius ?? (size / 2),
                elevation: elevation,
                isActive: isActive,
                palette: palette
            )
        )
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1.0 : 0.6)
    }
}

private struct SoraNeuButtonStyle: ButtonStyle {
    let cornerRadius: CGFloat
    let elevation: CGFloat
    let isActive: Bool
    let palette: SoraPalette

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed || isActive
        configuration.label
            .modifier(
                GroupStyleModifier(
                    pressed: pressed,
                    cornerRadius: cornerRadius,
                    elevation: elevation,
                    background: palette.background
                )
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct GroupStyleModifier: ViewModifier {
    let pressed: Bool
    let cornerRadius: CGFloat
    let elevation: CGFloat
    let background: Color

    func body(content: Content) -> some View {
        if pressed {
            content.neumorphicInset(cornerRadius: cornerRadius, background: background)
        } else {
            content.neumorphicRaised(cornerRadius: cornerRadius, elevation: elevation, background: background)
        }
    }
}

/// Animated 3-bar equalizer indicator for actively playing tracks.
struct LiveEqBars: View {
    let color: Color
    let isPlaying: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(0..<3, id: \.self) { i in
                    let phase = t * (5.2 + Double(i) * 1.4) + Double(i) * 1.1
                    let frac = isPlaying ? (0.35 + 0.65 * (0.5 + 0.5 * sin(phase))) : 0.35
                    Capsule()
                        .fill(color)
                        .frame(width: 3, height: max(4, 16 * frac))
                }
            }
            .frame(height: 16, alignment: .bottom)
        }
    }
}
