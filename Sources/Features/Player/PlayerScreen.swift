import SwiftUI

private let soraWaveHeights: [CGFloat] = [1, 2, 5, 3, 4, 6, 3, 2, 5, 3, 2, 4, 2, 1, 4, 2, 5, 3, 2, 4]

struct PlayerScreen: View {
    @ObservedObject var viewModel: SoraViewModel
    @Environment(\.soraPalette) private var palette
    @Environment(\.soraAccent) private var accent

    let isVisible: Bool
    let onBack: () -> Void
    let onOpenQueue: () -> Void
    let onOpenEq: () -> Void
    let onOpenLyrics: () -> Void
    let onOpenInfo: () -> Void
    let onOpenDiagnostics: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        let queueState = viewModel.queueState
        let playback = viewModel.playbackState
        let haptics = viewModel.prefs.hapticIntensity

        if let song = queueState.activeTrack {
            let durationMs = song.durationMs > 0 ? song.durationMs : (playback.durationMs > 0 ? playback.durationMs : 165_000)
            let progress = Float(min(1.0, max(0.0, Double(playback.positionMs) / Double(max(1, durationMs)))))

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let isLandscape = w > h && w >= 540
                let isCompactH = h < 700

                ZStack {
                    palette.background.ignoresSafeArea()

                    if isLandscape {
                        VStack(spacing: 8) {
                            playerHeader(haptics: haptics)
                            HStack(spacing: 24) {
                                let discSize = min(max(180, min(h * 0.74, w * 0.40)), 320)
                                SoraTurntableView(
                                    size: discSize,
                                    song: song,
                                    isPlaying: playback.isPlaying,
                                    isVisible: isVisible,
                                    onTapDisc: { SoraHaptics.perform(haptics, weight: 0.45) },
                                    onSwipeDown: {
                                        SoraHaptics.perform(haptics, weight: 0.65)
                                        onBack()
                                    },
                                    onSwipeLeft: {
                                        SoraHaptics.perform(haptics, weight: 0.65)
                                        onOpenQueue()
                                    },
                                    onScrubDeltaMs: { viewModel.seekByDeltaMs($0) },
                                    onScrubTick: { SoraHaptics.perform(haptics, weight: 0.25) }
                                )
                                .frame(maxWidth: .infinity)

                                VStack(spacing: 12) {
                                    trackInfoView(song: song, playback: playback, compact: true)
                                    secondaryControlsRow(song: song, queueState: queueState, playback: playback, haptics: haptics)
                                    bottomControlsSection(
                                        queueState: queueState,
                                        playback: playback,
                                        progress: progress,
                                        durationMs: durationMs,
                                        haptics: haptics
                                    )
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .frame(maxHeight: .infinity)
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, 10)
                    } else {
                        let turntableSize = min(max(196, min(w * 0.84, h * (isCompactH ? 0.36 : 0.40))), 336)

                        VStack(spacing: 0) {
                            playerHeader(haptics: haptics)

                            Spacer(minLength: 8)

                            VStack(spacing: isCompactH ? 12 : 18) {
                                SoraTurntableView(
                                    size: turntableSize,
                                    song: song,
                                    isPlaying: playback.isPlaying,
                                    isVisible: isVisible,
                                    onTapDisc: { SoraHaptics.perform(haptics, weight: 0.45) },
                                    onSwipeDown: {
                                        SoraHaptics.perform(haptics, weight: 0.65)
                                        onBack()
                                    },
                                    onSwipeLeft: {
                                        SoraHaptics.perform(haptics, weight: 0.65)
                                        onOpenQueue()
                                    },
                                    onScrubDeltaMs: { viewModel.seekByDeltaMs($0) },
                                    onScrubTick: { SoraHaptics.perform(haptics, weight: 0.25) }
                                )

                                trackInfoView(song: song, playback: playback, compact: isCompactH)

                                secondaryControlsRow(song: song, queueState: queueState, playback: playback, haptics: haptics)
                            }

                            Spacer(minLength: 10)

                            bottomControlsSection(
                                queueState: queueState,
                                playback: playback,
                                progress: progress,
                                durationMs: durationMs,
                                haptics: haptics
                            )
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, 10)
                    }
                }
            }
        }
    }

    // MARK: - Header

    private func playerHeader(haptics: HapticIntensity) -> some View {
        HStack {
            SoraNeuButton(size: 42, action: {
                SoraHaptics.perform(haptics, weight: 0.45)
                onBack()
            }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(palette.textPrimary)
            }

            Spacer()

            HStack(spacing: 10) {
                SoraNeuButton(size: 42, action: {
                    SoraHaptics.perform(haptics, weight: 0.45)
                    onOpenDiagnostics()
                }) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.accentBlue)
                }

                SoraNeuButton(size: 42, action: {
                    SoraHaptics.perform(haptics, weight: 0.45)
                    onOpenSettings()
                }) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                }
            }
        }
        .padding(.bottom, 4)
    }

    // MARK: - Track Info

    private func trackInfoView(song: TrackModel, playback: PlaybackUiState, compact: Bool) -> some View {
        let diag = playback.diagnostics
        let sr = (diag?.sourceSampleRate ?? 0) > 0 ? (diag?.sourceSampleRate ?? 0) : song.sampleRate
        let bd = (diag?.sourceBitDepth ?? 0) > 0 ? (diag?.sourceBitDepth ?? 0) : song.bitDepth
        let ext = song.format.isEmpty ? "AUDIO" : song.format.uppercased()
        let badgeText: String = {
            if sr > 0 {
                let khz = sr % 1000 == 0 ? "\(sr / 1000)" : String(format: "%.1f", Double(sr) / 1000.0)
                return "\(ext) · \(khz)KHZ / \(bd > 0 ? bd : 16)-BIT"
            }
            return (song.album.isEmpty ? "AUDIOPHILE EDITION" : song.album.uppercased())
        }()

        return VStack(spacing: 3) {
            Text(song.title)
                .font(.system(size: compact ? 19 : 23, weight: .bold))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .multilineTextAlignment(.center)
            Text(song.artist)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
            Text(badgeText)
                .font(.system(size: 10, weight: .heavy))
                .tracking(1.0)
                .foregroundStyle(playback.isBitPerfect ? palette.accentEmerald : palette.textMuted)
                .lineLimit(1)
                .padding(.top, 2)
        }
        .id(song.id)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
        .animation(.easeInOut(duration: 0.24), value: song.id)
        .padding(.horizontal, 8)
    }

    // MARK: - Secondary Controls (Heart, EQ, Queue, Lyrics, Info)

    private func secondaryControlsRow(
        song: TrackModel,
        queueState: QueueState,
        playback: PlaybackUiState,
        haptics: HapticIntensity
    ) -> some View {
        HStack(spacing: 14) {
            SoraNeuButton(size: 42, elevation: 4, isActive: song.isFavorite, action: {
                SoraHaptics.perform(haptics, weight: 0.55)
                viewModel.toggleFavorite(song)
            }) {
                Image(systemName: song.isFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(song.isFavorite ? accent : palette.textMuted)
            }

            SoraNeuButton(size: 42, elevation: 4, isEnabled: !playback.isBitPerfect, action: {
                SoraHaptics.perform(haptics, weight: 0.45)
                onOpenEq()
            }) {
                Image(systemName: "slider.vertical.3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(playback.isBitPerfect ? palette.textDisabled : palette.textMuted)
            }

            ZStack(alignment: .topTrailing) {
                SoraNeuButton(size: 42, elevation: 4, action: {
                    SoraHaptics.perform(haptics, weight: 0.45)
                    onOpenQueue()
                }) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.textMuted)
                }
                if queueState.userQueuedCount > 0 {
                    Text("\(queueState.userQueuedCount)")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 17, height: 17)
                        .background(Circle().fill(palette.accentViolet))
                        .offset(x: 4, y: -4)
                }
            }

            SoraNeuButton(size: 42, elevation: 4, action: {
                SoraHaptics.perform(haptics, weight: 0.45)
                onOpenLyrics()
            }) {
                Image(systemName: "text.alignleft")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.textMuted)
            }

            SoraNeuButton(size: 42, elevation: 4, action: {
                SoraHaptics.perform(haptics, weight: 0.45)
                onOpenInfo()
            }) {
                Image(systemName: "info.circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.textMuted)
            }
        }
    }

    // MARK: - Bottom Audio Mode, Volume, Waveform & Transport Controls

    private func bottomControlsSection(
        queueState: QueueState,
        playback: PlaybackUiState,
        progress: Float,
        durationMs: Int64,
        haptics: HapticIntensity
    ) -> some View {
        VStack(spacing: 10) {
            // BIT-PERFECT | DSP Routing Pill
            HStack(spacing: 0) {
                Button {
                    SoraHaptics.perform(haptics, weight: 0.4)
                    viewModel.setBitPerfectMode(true)
                } label: {
                    Text("BIT-PERFECT")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(playback.isBitPerfect ? palette.accentEmerald : palette.textMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            Group {
                                if playback.isBitPerfect {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .fill(palette.background)
                                        .shadow(color: palette.shadowDark.opacity(0.6), radius: 3, x: 2, y: 2)
                                        .shadow(color: palette.shadowLight.opacity(0.75), radius: 3, x: -2, y: -2)
                                }
                            }
                        )
                }
                .buttonStyle(.plain)

                Button {
                    SoraHaptics.perform(haptics, weight: 0.4)
                    viewModel.setBitPerfectMode(false)
                } label: {
                    Text("DSP")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(!playback.isBitPerfect ? palette.textPrimary : palette.textMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            Group {
                                if !playback.isBitPerfect {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .fill(palette.background)
                                        .shadow(color: palette.shadowDark.opacity(0.6), radius: 3, x: 2, y: 2)
                                        .shadow(color: palette.shadowLight.opacity(0.75), radius: 3, x: -2, y: -2)
                                }
                            }
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(4)
            .frame(width: 204)
            .neumorphicInset(cornerRadius: 22)

            // Tactile Volume Slider
            SoraVolumeBar(volume: playback.volume) { newVol in
                viewModel.setVolume(newVol)
            }

            // Animated Waveform Scrubber
            SoraWaveformScrubber(
                progress: progress,
                isPlaying: playback.isPlaying && isVisible,
                activeColor: accent,
                inactiveColor: palette.textMuted.opacity(0.42)
            ) { frac in
                SoraHaptics.perform(haptics, weight: 0.35)
                viewModel.seekToFraction(frac)
            }

            Text("\(formatTimeMs(playback.positionMs)) / \(formatTimeMs(durationMs))")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .tracking(1.4)
                .foregroundStyle(palette.textPrimary)
                .padding(.bottom, 4)

            // Transport Controls
            HStack {
                SoraNeuButton(size: 44, isActive: queueState.shuffleMode == .on, action: {
                    SoraHaptics.perform(haptics, weight: 0.4)
                    viewModel.toggleShuffle()
                }) {
                    Image(systemName: "shuffle")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(queueState.shuffleMode == .on ? palette.accentEmerald : palette.textSecondary)
                }

                Spacer()

                SoraNeuButton(size: 54, elevation: 5, action: {
                    SoraHaptics.perform(haptics, weight: 0.55)
                    viewModel.skipPrevious()
                }) {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                }

                Spacer()

                SoraNeuButton(size: 74, elevation: 8, action: {
                    SoraHaptics.perform(haptics, weight: 0.85)
                    viewModel.togglePlayPause()
                }) {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(palette.textPrimary)
                        .contentTransition(.symbolEffect(.replace))
                }

                Spacer()

                SoraNeuButton(size: 54, elevation: 5, action: {
                    SoraHaptics.perform(haptics, weight: 0.55)
                    viewModel.skipNext()
                }) {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                }

                Spacer()

                ZStack(alignment: .topTrailing) {
                    SoraNeuButton(size: 44, isActive: queueState.repeatMode != .off, action: {
                        SoraHaptics.perform(haptics, weight: 0.4)
                        viewModel.cycleRepeatMode()
                    }) {
                        Image(systemName: "repeat")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(queueState.repeatMode != .off ? palette.accentEmerald : palette.textSecondary)
                    }
                    if queueState.repeatMode == .one {
                        Text("1")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 16, height: 16)
                            .background(Circle().fill(palette.accentEmerald))
                            .offset(x: 3, y: -3)
                    }
                }
            }
            .padding(.horizontal, 4)
        }
    }
}

private struct SoraVolumeBar: View {
    @Environment(\.soraPalette) private var palette
    let volume: Float
    let onVolumeChange: (Float) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.wave.1.fill")
                .font(.system(size: 13))
                .foregroundStyle(palette.textMuted)

            GeometryReader { geo in
                let w = max(1, geo.size.width)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.clear)
                        .frame(height: 10)
                        .neumorphicInset(cornerRadius: 999)

                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: palette.isDark
                                    ? [Color(hex: 0x475569), Color(hex: 0x94A3B8)]
                                    : [Color(hex: 0xD1D5DB), Color(hex: 0x9CA3AF)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(8, w * CGFloat(max(0, min(1, volume)))), height: 10)
                }
                .frame(height: 22)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let frac = Float(max(0, min(1, value.location.x / w)))
                            onVolumeChange(frac)
                        }
                )
            }
            .frame(height: 22)

            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 13))
                .foregroundStyle(palette.textMuted)
        }
        .padding(.horizontal, 4)
    }
}

private struct SoraWaveformScrubber: View {
    let progress: Float
    let isPlaying: Bool
    let activeColor: Color
    let inactiveColor: Color
    let onSeekFraction: (Float) -> Void

    @State private var scrubbing = false
    @State private var scrubFraction: Float = 0

    var body: some View {
        let displayProgress = scrubbing ? scrubFraction : progress

        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying)) { timeline in
            let phase = isPlaying ? timeline.date.timeIntervalSinceReferenceDate * 5.2 : 0.0

            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let h = geo.size.height
                let count = soraWaveHeights.count
                let barW: CGFloat = 4
                let spacing = max(2, (w - CGFloat(count) * barW) / CGFloat(max(1, count - 1)))

                Canvas { ctx, size in
                    let centerY = size.height / 2
                    for i in 0..<count {
                        let baseH = soraWaveHeights[i] * 3.8
                        let bounce = isPlaying ? (1.0 + 0.35 * sin(phase + Double(i) * 0.6)) : 1.0
                        let barH = min(size.height, max(4, baseH * CGFloat(bounce)))
                        let x = CGFloat(i) * (barW + spacing)
                        let frac = Float((x + barW / 2) / size.width)
                        let rect = CGRect(x: x, y: centerY - barH / 2, width: barW, height: barH)
                        ctx.fill(
                            Path(roundedRect: rect, cornerRadius: barW / 2),
                            with: .color(frac <= displayProgress ? activeColor : inactiveColor)
                        )
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            scrubbing = true
                            scrubFraction = Float(max(0, min(1, value.location.x / w)))
                        }
                        .onEnded { value in
                            let finalFrac = Float(max(0, min(1, value.location.x / w)))
                            scrubbing = false
                            onSeekFraction(finalFrac)
                        }
                )
                .frame(height: h)
            }
        }
        .frame(height: 34)
        .padding(.horizontal, 12)
    }
}
