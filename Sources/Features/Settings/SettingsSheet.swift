import SwiftUI

struct SettingsSheet: View {
    @ObservedObject var viewModel: SoraViewModel
    @Environment(\.soraPalette) private var palette
    @Environment(\.soraAccent) private var accent

    let onPickFolder: () -> Void
    let onImportFiles: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let haptics = viewModel.prefs.hapticIntensity
        let themeMode = viewModel.prefs.themeMode
        let sleepRemaining = viewModel.playbackState.sleepTimerRemainingMs

        GeometryReader { geo in
            let m = SoraLayoutMetrics(width: geo.size.width, height: geo.size.height)

            ZStack(alignment: .bottom) {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .onTapGesture(perform: onDismiss)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                // Header
                HStack {
                    Text("Settings")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                    SoraNeuButton(size: 38, action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(palette.textSecondary)
                    }
                }
                .padding(.bottom, 18)

                // Appearance
                sectionLabel("APPEARANCE")
                HStack(spacing: 10) {
                    ForEach(SoraThemeMode.allCases, id: \.self) { mode in
                        let selected = mode == themeMode
                        Button {
                            SoraHaptics.perform(haptics, weight: 0.4)
                            viewModel.setThemeMode(mode)
                        } label: {
                            Text(mode.label)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(selected ? accent : palette.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .modifier(SettingsChoiceStyle(selected: selected, background: palette.background))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 20)

                // Haptics
                sectionLabel("HAPTIC FEEDBACK INTENSITY")
                HStack(spacing: 10) {
                    ForEach(HapticIntensity.allCases, id: \.self) { level in
                        let selected = level == haptics
                        Button {
                            viewModel.setHapticIntensity(level)
                            SoraHaptics.perform(level, weight: 0.5)
                        } label: {
                            Text(level.label)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(selected ? accent : palette.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .modifier(SettingsChoiceStyle(selected: selected, background: palette.background))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 20)

                // Sleep Timer
                HStack {
                    sectionLabel("SLEEP TIMER")
                    Spacer()
                    if let rem = sleepRemaining {
                        Text(formatTimeMs(rem))
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(palette.accentEmerald)
                            .padding(.bottom, 10)
                    }
                }
                let timers: [(Int?, String)] = [(nil, "Off"), (15, "15m"), (30, "30m"), (45, "45m"), (60, "60m")]
                HStack(spacing: 8) {
                    ForEach(timers, id: \.1) { mins, label in
                        let active = (mins == nil && sleepRemaining == nil)
                        Button {
                            SoraHaptics.perform(haptics, weight: 0.4)
                            viewModel.setSleepTimer(minutes: mins)
                        } label: {
                            Text(label)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(active ? accent : palette.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .modifier(SettingsChoiceStyle(selected: active, background: palette.background, cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 20)

                // Music Sources
                HStack(spacing: 10) {
                    Button {
                        onDismiss()
                        onPickFolder()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "folder")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(accent)
                            Text("Music Folder")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(palette.textPrimary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .neumorphicRaised(cornerRadius: 18, elevation: 4)
                    }
                    .buttonStyle(.plain)

                    Button {
                        onDismiss()
                        onImportFiles()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.badge.plus")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(accent)
                            Text("Import Files")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(palette.textPrimary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .neumorphicRaised(cornerRadius: 18, elevation: 4)
                    }
                    .buttonStyle(.plain)
                }

                Text("Tip: You can also drop FLAC/ALAC/WAV/MP3 folders directly into the Files app → On My iPhone → Sora.")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textMuted)
                    .padding(.top, 10)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 22)
                    .padding(.bottom, max(24, geo.safeAreaInsets.bottom + 14))
                }
                .frame(maxWidth: m.sheetMaxWidth)
                .frame(maxHeight: geo.size.height * 0.86)
                .background(
                    RoundedRectangle(cornerRadius: 32, style: .continuous)
                        .fill(palette.surfaceSheet)
                        .ignoresSafeArea(edges: .bottom)
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .bold))
            .tracking(1.2)
            .foregroundStyle(palette.textSecondary)
            .padding(.bottom, 10)
    }
}

private struct SettingsChoiceStyle: ViewModifier {
    let selected: Bool
    let background: Color
    var cornerRadius: CGFloat = 16

    func body(content: Content) -> some View {
        if selected {
            content.neumorphicInset(cornerRadius: cornerRadius, background: background)
        } else {
            content.neumorphicRaised(cornerRadius: cornerRadius, elevation: 3, background: background)
        }
    }
}
