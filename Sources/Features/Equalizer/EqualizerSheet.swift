import SwiftUI

struct EqualizerSheet: View {
    @ObservedObject var viewModel: SoraViewModel
    @Environment(\.soraPalette) private var palette
    @Environment(\.soraAccent) private var accent

    let onDismiss: () -> Void

    var body: some View {
        let gains10 = viewModel.prefs.eqGains10.count == 10 ? viewModel.prefs.eqGains10 : Array(repeating: Float(0), count: 10)
        let tenBand = viewModel.prefs.eqTenBandMode
        let preamp = viewModel.prefs.preampDb
        let width = viewModel.prefs.stereoWidth
        let isBitPerfect = viewModel.playbackState.isBitPerfect
        let haptics = viewModel.prefs.hapticIntensity

        GeometryReader { geo in
            let m = SoraLayoutMetrics(width: geo.size.width, height: geo.size.height)
            let sliderHeight = min(240, max(145, geo.size.height * 0.25))

            ZStack(alignment: .bottom) {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .onTapGesture(perform: onDismiss)

                ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    // Header
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tenBand ? "10-Band Audiophile EQ" : "5-Band EQ")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(palette.textPrimary)
                            if isBitPerfect {
                                Text("BYPASSED IN BIT-PERFECT")
                                    .font(.system(size: 10, weight: .heavy))
                                    .foregroundStyle(palette.accentAmber)
                            }
                        }
                        Spacer()
                        HStack(spacing: 8) {
                            Button {
                                SoraHaptics.perform(haptics, weight: 0.4)
                                viewModel.setEqTenBandMode(!tenBand)
                            } label: {
                                Text(tenBand ? "10-Band" : "5-Band")
                                    .font(.system(size: 11, weight: .heavy))
                                    .foregroundStyle(accent)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .neumorphicRaised(cornerRadius: 14, elevation: 3)
                            }
                            .buttonStyle(.plain)

                            SoraNeuButton(size: 38, action: onDismiss) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(palette.textSecondary)
                            }
                        }
                    }

                    // Vertical EQ Band Sliders
                    HStack(alignment: .bottom, spacing: tenBand ? 4 : 12) {
                        if tenBand {
                            ForEach(0..<10, id: \.self) { idx in
                                EqVerticalSliderView(
                                    label: EqPreset.bandLabels10[idx],
                                    gainDb: gains10[idx],
                                    narrow: true,
                                    accent: accent
                                ) { newVal in
                                    viewModel.setEqBand(idx, gainDb: newVal)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        } else {
                            ForEach(0..<5, id: \.self) { idx in
                                EqVerticalSliderView(
                                    label: EqPreset.bandLabels5[idx],
                                    gainDb: gains10[idx * 2],
                                    narrow: false,
                                    accent: accent
                                ) { newVal in
                                    viewModel.setEqPairedBand5(idx, gainDb: newVal)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .frame(height: sliderHeight)
                    .padding(.horizontal, 4)

                    // Preamp
                    VStack(spacing: 4) {
                        HStack {
                            Text("PREAMP")
                                .font(.system(size: 10, weight: .heavy))
                                .tracking(1.0)
                                .foregroundStyle(palette.textMuted)
                            Spacer()
                            Text(String(format: "%+.1f dB", preamp))
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(palette.textPrimary)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(preamp) },
                                set: { viewModel.setPreampDb(Float($0)) }
                            ),
                            in: -12...12
                        )
                        .tint(accent)
                    }

                    // Stereo Width
                    VStack(spacing: 4) {
                        HStack {
                            Text("STEREO WIDTH")
                                .font(.system(size: 10, weight: .heavy))
                                .tracking(1.0)
                                .foregroundStyle(palette.textMuted)
                            Spacer()
                            Text("\(Int((width * 100).rounded()))%")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(palette.textPrimary)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(width) },
                                set: { viewModel.setStereoWidth(Float($0)) }
                            ),
                            in: 0...2
                        )
                        .tint(palette.accentEmerald)
                    }

                    // Audiophile Presets
                    Text("AUDIOPHILE PRESETS")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(1.2)
                        .foregroundStyle(palette.textMuted)
                        .padding(.leading, 4)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(EqPreset.presets) { preset in
                                let isActive = zip(gains10, preset.gains10).allSatisfy { abs($0 - $1) < 0.25 }
                                Button {
                                    SoraHaptics.perform(haptics, weight: 0.55)
                                    viewModel.applyEqPreset(preset)
                                } label: {
                                    Text(preset.name)
                                        .font(.system(size: 12, weight: .heavy))
                                        .foregroundStyle(isActive ? accent : palette.textSecondary)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 10)
                                        .modifier(EqPresetPillModifier(active: isActive, background: palette.background))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    // Reset EQ
                    HStack {
                        Spacer()
                        Button {
                            SoraHaptics.perform(haptics, weight: 0.55)
                            viewModel.resetEq()
                        } label: {
                            Text("Reset EQ")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(palette.textPrimary)
                                .padding(.horizontal, 24)
                                .padding(.vertical, 11)
                                .neumorphicRaised(cornerRadius: 999, elevation: 4)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                    .padding(.top, 4)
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
}

private struct EqPresetPillModifier: ViewModifier {
    let active: Bool
    let background: Color

    func body(content: Content) -> some View {
        if active {
            content.neumorphicInset(cornerRadius: 16, background: background)
        } else {
            content.neumorphicRaised(cornerRadius: 16, elevation: 3, background: background)
        }
    }
}

private struct EqVerticalSliderView: View {
    @Environment(\.soraPalette) private var palette
    let label: String
    let gainDb: Float
    let narrow: Bool
    let accent: Color
    let onGainChange: (Float) -> Void

    var body: some View {
        let fraction = CGFloat(max(0.05, min(1.0, (gainDb + 12.0) / 24.0)))
        VStack(spacing: 5) {
            Text(String(format: "%+.0f", gainDb))
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(palette.textMuted)

            GeometryReader { geo in
                let h = max(1, geo.size.height)
                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(Color.clear)
                        .neumorphicInset(cornerRadius: 999, background: palette.background)

                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [accent.opacity(0.8), Color(hex: 0x9CA3AF)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: (narrow ? 18 : 24) * 0.62, height: h * fraction)
                        .padding(.bottom, 2)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let frac = Float(max(0, min(1, 1.0 - (value.location.y / h))))
                            onGainChange((frac - 0.5) * 24.0)
                        }
                )
            }
            .frame(width: narrow ? 18 : 24)

            Text(label)
                .font(.system(size: narrow ? 8 : 10, weight: .bold, design: .monospaced))
                .foregroundStyle(palette.textMuted)
        }
    }
}
