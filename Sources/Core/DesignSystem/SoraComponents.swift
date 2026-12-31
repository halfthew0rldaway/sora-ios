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

    static func image(forPath path: String, maxPixelSize: CGFloat) -> UIImage? {
        guard !path.isEmpty else { return nil }
        let key = "\(path)|\(Int(maxPixelSize))" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        return nil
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

/// Async-decoded album artwork view with intentional Sora vinyl fallback (never flashes raw gray blocks).
struct SoraCoverArt: View {
    @Environment(\.soraPalette) private var palette
    let coverPath: String
    var maxPixelSize: CGFloat = 240
    var placeholderIconSize: CGFloat = 22

    @State private var loadedImage: UIImage? = nil

    var body: some View {
        Group {
            if let img = loadedImage ?? SoraImageCache.image(forPath: coverPath, maxPixelSize: maxPixelSize) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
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
        .task(id: coverPath) {
            if coverPath.isEmpty {
                loadedImage = nil
            } else {
                loadedImage = await SoraImageCache.loadAsync(path: coverPath, maxPixelSize: maxPixelSize)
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
