import SwiftUI
import UIKit

/// Exact Sora 2.0 Neumorphic Color Palettes (Alabaster Light & Obsidian Studio Dark).
struct SoraPalette: Equatable {
    let isDark: Bool
    let background: Color
    let surfaceSheet: Color
    let surfaceInset: Color
    let shadowDark: Color
    let shadowDarkStrong: Color
    let shadowLight: Color

    let textPrimary: Color
    let textTitle: Color
    let textSecondary: Color
    let textMuted: Color
    let textDisabled: Color

    let accentBlue: Color
    let accentBlueSoft: Color
    let accentEmerald: Color
    let accentEmeraldSoft: Color
    let accentAmber: Color
    let accentAmberSoft: Color
    let accentViolet: Color
    let accentVioletSoft: Color
    let accentRed: Color

    let vinylBlack: Color
    let vinylBorder: Color
    let terminalBg: Color

    static let alabaster = SoraPalette(
        isDark: false,
        background: Color(hex: 0xF0F3F8),
        surfaceSheet: Color(hex: 0xEEF1F6),
        surfaceInset: Color(hex: 0xE5E9F0),
        shadowDark: Color(hex: 0xD3D8E3),
        shadowDarkStrong: Color(hex: 0xC3C6CD),
        shadowLight: Color.white,
        textPrimary: Color(hex: 0x1F2937),
        textTitle: Color(hex: 0x111827),
        textSecondary: Color(hex: 0x6B7280),
        textMuted: Color(hex: 0x9CA3AF),
        textDisabled: Color(hex: 0xD1D5DB),
        accentBlue: Color(hex: 0x2563EB),
        accentBlueSoft: Color(hex: 0xDBEAFE),
        accentEmerald: Color(hex: 0x059669),
        accentEmeraldSoft: Color(hex: 0xD1FAE5),
        accentAmber: Color(hex: 0xD97706),
        accentAmberSoft: Color(hex: 0xFEF3C7),
        accentViolet: Color(hex: 0x7C3AED),
        accentVioletSoft: Color(hex: 0xEDE9FE),
        accentRed: Color(hex: 0xEF4444),
        vinylBlack: Color(hex: 0x111111),
        vinylBorder: Color(hex: 0x1A1A1A),
        terminalBg: Color(hex: 0x111827)
    )

    static let obsidian = SoraPalette(
        isDark: true,
        background: Color(hex: 0x1A1D24),
        surfaceSheet: Color(hex: 0x1E222B),
        surfaceInset: Color(hex: 0x13161C),
        shadowDark: Color(hex: 0x0A0C10),
        shadowDarkStrong: Color(hex: 0x06070A),
        shadowLight: Color(hex: 0x292E3A),
        textPrimary: Color(hex: 0xE5E9F0),
        textTitle: Color(hex: 0xF3F6FA),
        textSecondary: Color(hex: 0x94A3B8),
        textMuted: Color(hex: 0x64748B),
        textDisabled: Color(hex: 0x3B4252),
        accentBlue: Color(hex: 0x60A5FA),
        accentBlueSoft: Color(hex: 0x1E2B42),
        accentEmerald: Color(hex: 0x34D399),
        accentEmeraldSoft: Color(hex: 0x132E27),
        accentAmber: Color(hex: 0xFBBF24),
        accentAmberSoft: Color(hex: 0x332712),
        accentViolet: Color(hex: 0xA78BFA),
        accentVioletSoft: Color(hex: 0x271F3F),
        accentRed: Color(hex: 0xF87171),
        vinylBlack: Color(hex: 0x0C0D10),
        vinylBorder: Color(hex: 0x232732),
        terminalBg: Color(hex: 0x0D1017)
    )
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

private struct SoraPaletteKey: EnvironmentKey {
    static let defaultValue: SoraPalette = .alabaster
}

private struct SoraAccentKey: EnvironmentKey {
    static let defaultValue: Color = SoraPalette.alabaster.accentBlue
}

extension EnvironmentValues {
    var soraPalette: SoraPalette {
        get { self[SoraPaletteKey.self] }
        set { self[SoraPaletteKey.self] = newValue }
    }

    var soraAccent: Color {
        get { self[SoraAccentKey.self] }
        set { self[SoraAccentKey.self] = newValue }
    }
}

// MARK: - Neumorphic View Modifiers

struct NeumorphicRaisedModifier: ViewModifier {
    @Environment(\.soraPalette) private var palette
    let cornerRadius: CGFloat
    let elevation: CGFloat
    let background: Color?

    func body(content: Content) -> some View {
        let bg = background ?? palette.background
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let darkOpacity = palette.isDark ? 0.85 : 0.72
        let lightOpacity = palette.isDark ? 0.55 : 0.92
        content
            .background(
                shape
                    .fill(bg)
                    .shadow(color: palette.shadowDark.opacity(darkOpacity), radius: elevation * 1.4, x: elevation, y: elevation)
                    .shadow(color: palette.shadowLight.opacity(lightOpacity), radius: elevation * 1.3, x: -elevation * 0.85, y: -elevation * 0.85)
            )
    }
}

struct NeumorphicInsetModifier: ViewModifier {
    @Environment(\.soraPalette) private var palette
    let cornerRadius: CGFloat
    let background: Color?

    func body(content: Content) -> some View {
        let bg = background ?? palette.surfaceInset
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(bg)
            .clipShape(shape)
            .overlay(
                shape
                    .stroke(palette.shadowDarkStrong.opacity(palette.isDark ? 0.75 : 0.45), lineWidth: 2.2)
                    .blur(radius: 1.4)
                    .offset(x: 1.5, y: 1.5)
                    .mask(shape)
            )
            .overlay(
                shape
                    .stroke(palette.shadowLight.opacity(palette.isDark ? 0.35 : 0.85), lineWidth: 1.8)
                    .blur(radius: 1.0)
                    .offset(x: -1.5, y: -1.5)
                    .mask(shape)
            )
    }
}

extension View {
    func neumorphicRaised(
        cornerRadius: CGFloat = 24,
        elevation: CGFloat = 6,
        background: Color? = nil
    ) -> some View {
        modifier(NeumorphicRaisedModifier(cornerRadius: cornerRadius, elevation: elevation, background: background))
    }

    func neumorphicInset(
        cornerRadius: CGFloat = 20,
        background: Color? = nil
    ) -> some View {
        modifier(NeumorphicInsetModifier(cornerRadius: cornerRadius, background: background))
    }
}

// MARK: - Haptics & Formatting Helpers

enum SoraHaptics {
    static func perform(_ intensity: HapticIntensity, weight: CGFloat = 0.6) {
        guard intensity != .off else { return }
        let style: UIImpactFeedbackGenerator.FeedbackStyle
        switch intensity {
        case .off: return
        case .light: style = .light
        case .strong: style = weight >= 0.75 ? .medium : .rigid
        }
        let gen = UIImpactFeedbackGenerator(style: style)
        gen.prepare()
        gen.impactOccurred(intensity: intensity == .light ? min(0.55, weight) : min(1.0, weight))
    }
}

func formatTimeMs(_ ms: Int64) -> String {
    let totalSec = max(0, Int(ms / 1000))
    let mins = totalSec / 60
    let secs = totalSec % 60
    return String(format: "%d:%02d", mins, secs)
}

func formatRuntimeLabel(_ totalMs: Int64) -> String {
    let totalMin = max(0, Int(totalMs / 60_000))
    let hrs = totalMin / 60
    let mins = totalMin % 60
    if hrs > 0 { return "\(hrs)h \(mins)m" }
    if totalMin > 0 { return "\(totalMin)m" }
    return "<1m"
}
