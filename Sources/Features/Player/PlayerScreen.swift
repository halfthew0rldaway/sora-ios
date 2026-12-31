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
            let durationMs = playback.durationMs > 0 ? playback.durationMs : (song.durationMs > 0 ? song.durationMs : 0)
            let progress: Float = durationMs > 0
                ? Float(min(1.0, max(0.0, Double(playback.positionMs) / Double(durationMs))))
                : 0.0

            GeometryReader { geo in
                let m = SoraLayoutMetrics(width: geo.size.width, height: geo.size.height)

                if m.isLandscape {
                    VStack(spacing: 6) {
                        playerHeader(metrics: m, haptics: haptics)
                        HStack(spacing: m.isPad ? 36 : 20) {
                            let safeDisc = min(m.turntableSize, max(165, geo.size.height - 80))
                            SoraTurntableView(
                                size: safeDisc,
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

                            VStack(spacing: m.isPad ? 16 : 10) {
                                trackInfoView(song: song, playback: playback, metrics: m)
                                secondaryControlsRow(song: song, queueState: queueState, playback: playback, metrics: m, haptics: haptics)
                                bottomControlsSection(
                                    queueState: queueState,
                                    playback: playback,
                                    progress: progress,
                                    durationMs: durationMs,
                                    metrics: m,
                                    haptics: haptics
                                )
                            }
                            .frame(maxWidth: m.isPad ? 480 : .infinity)
                            .frame(maxWidth: .infinity)
                        }
                        .frame(maxHeight: .infinity)
                    }
                    .padding(.horizontal, m.horizontalPadding)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                    .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    // Exact vertical budget so transport controls NEVER overflow or get clipped under the Home Indicator
                    let headerH = m.headerButtonSize + 6
                    let trackInfoH: CGFloat = 66
                    let secondaryH = m.secondaryButtonSize
                    let bottomChromeH: CGFloat = 38 + 24 + m.waveformHeight + 20 + m.transportPlaySize + 36
                    let verticalPad: CGFloat = m.isCompactHeight ? 16 : 22
                    let fixedGaps: CGFloat = m.isCompactHeight ? 32 : 44
                    let availForDisc = geo.size.height - (headerH + trackInfoH + secondaryH + bottomChromeH + verticalPad + fixedGaps)
                    let safeTurntableSize = min(
                        m.turntableSize,
                        max(180, min(geo.size.width - m.horizontalPadding * 2, availForDisc))
                    )

                    VStack(spacing: 0) {
                        playerHeader(metrics: m, haptics: haptics)

                        Spacer(minLength: 4)

                        SoraTurntableView(
                            size: safeTurntableSize,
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

                        Spacer(minLength: m.isCompactHeight ? 8 : 12)

                        trackInfoView(song: song, playback: playback, metrics: m)

                        Spacer(minLength: m.isCompactHeight ? 8 : 12)

                        secondaryControlsRow(song: song, queueState: queueState, playback: playback, metrics: m, haptics: haptics)

                        Spacer(minLength: m.isCompactHeight ? 8 : 12)

                        bottomControlsSection(
                            queueState: queueState,
                            playback: playback,
                            progress: progress,
                            durationMs: durationMs,
                            metrics: m,
                            haptics: haptics
                        )
                    }
                    .padding(.horizontal, m.horizontalPadding)
                    .padding(.top, m.isCompactHeight ? 4 : 8)
                    .padding(.bottom, m.isCompactHeight ? 8 : 14)
                    .frame(maxWidth: m.isPad ? 580 : .infinity)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                }
            }
            .background(palette.background.ignoresSafeArea())
        }
    }

    // MARK: - Header

    private func playerHeader(metrics m: SoraLayoutMetrics, haptics: HapticIntensity) -> some View {
        let btnSize = m.headerButtonSize
        let iconSize = min(21, max(16, 17 * m.scale))
        return HStack {
            SoraNeuButton(size: btnSize, action: {
                SoraHaptics.perform(haptics, weight: 0.45)
                onBack()
            }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: iconSize + 1, weight: .bold))
                    .foregroundStyle(palette.textPrimary)
            }

            Spacer()

            HStack(spacing: max(8, 10 * m.scale)) {
                SoraNeuButton(size: btnSize, action: {
                    SoraHaptics.perform(haptics, weight: 0.45)
                    onOpenDiagnostics()
                }) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: iconSize, weight: .semibold))
                        .foregroundStyle(palette.accentBlue)
                }

                SoraNeuButton(size: btnSize, action: {
                    SoraHaptics.perform(haptics, weight: 0.45)
                    onOpenSettings()
                }) {
                    Image(systemName: "gearshape")
                        .font(.system(size: iconSize, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                }
            }
        }
        .padding(.bottom, 4)
    }

    // MARK: - Track Info

    private func trackInfoView(song: TrackModel, playback: PlaybackUiState, metrics m: SoraLayoutMetrics) -> some View {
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

        let artistAlbumText = song.album.isEmpty ? song.artist : "\(song.artist) · \(song.album)"

        return VStack(spacing: 4) {
            Text(song.title)
                .font(.system(size: m.playerTitleSize, weight: .bold))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.center)
            Text(artistAlbumText)
                .font(.system(size: m.playerArtistSize, weight: .medium))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
            Text(badgeText)
                .font(.system(size: min(12, max(9.5, 10.5 * m.scale)), weight: .heavy))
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
        metrics m: SoraLayoutMetrics,
        haptics: HapticIntensity
    ) -> some View {
        let btnSize = m.secondaryButtonSize
        let iconSize = min(20, max(15, 16.5 * m.scale))
        return HStack(spacing: min(22, max(10, 14 * m.scale))) {
            SoraNeuButton(size: btnSize, elevation: 4, isActive: song.isFavorite, action: {
                SoraHaptics.perform(haptics, weight: 0.55)
                viewModel.toggleFavorite(song)
            }) {
                Image(systemName: song.isFavorite ? "heart.fill" : "heart")
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(song.isFavorite ? accent : palette.textMuted)
            }

            SoraNeuButton(size: btnSize, elevation: 4, isEnabled: !playback.isBitPerfect, action: {
                SoraHaptics.perform(haptics, weight: 0.45)
                onOpenEq()
            }) {
                Image(systemName: "slider.vertical.3")
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(playback.isBitPerfect ? palette.textDisabled : palette.textMuted)
            }

            ZStack(alignment: .topTrailing) {
                SoraNeuButton(size: btnSize, elevation: 4, action: {
                    SoraHaptics.perform(haptics, weight: 0.45)
                    onOpenQueue()
                }) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: iconSize, weight: .semibold))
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

            SoraNeuButton(size: btnSize, elevation: 4, action: {
                SoraHaptics.perform(haptics, weight: 0.45)
                onOpenLyrics()
            }) {
                Image(systemName: "text.alignleft")
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(palette.textMuted)
            }

            SoraNeuButton(size: btnSize, elevation: 4, action: {
                SoraHaptics.perform(haptics, weight: 0.45)
                onOpenInfo()
            }) {
                Image(systemName: "info.circle")
                    .font(.system(size: iconSize, weight: .semibold))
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
        metrics m: SoraLayoutMetrics,
        haptics: HapticIntensity
    ) -> some View {
        let auxSize = m.transportAuxSize
        let skipSize = m.transportSkipSize
        let playSize = m.transportPlaySize
        return VStack(spacing: m.isCompactHeight ? 8 : max(10, 12 * m.scale)) {
            // BIT-PERFECT | DSP Routing Pill
            HStack(spacing: 0) {
                Button {
                    SoraHaptics.perform(haptics, weight: 0.4)
                    viewModel.setBitPerfectMode(true)
                } label: {
                    Text("BIT-PERFECT")
                        .font(.system(size: min(12, max(9.5, 10.5 * m.scale)), weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(playback.isBitPerfect ? palette.accentEmerald : palette.textMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, max(7, 8 * m.scale))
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
                        .font(.system(size: min(12, max(9.5, 10.5 * m.scale)), weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(!playback.isBitPerfect ? palette.textPrimary : palette.textMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, max(7, 8 * m.scale))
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
            .frame(width: m.routingPillWidth)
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
                inactiveColor: palette.textMuted.opacity(0.42),
                barHeightLimit: m.waveformHeight
            ) { frac in
                SoraHaptics.perform(haptics, weight: 0.35)
                viewModel.seekToFraction(frac)
            }

            Text("\(formatTimeMs(playback.positionMs)) / \(durationMs > 0 ? formatTimeMs(durationMs) : "--:--")")
                .font(.system(size: min(13, max(10.5, 11.5 * m.scale)), weight: .bold, design: .monospaced))
                .tracking(1.4)
                .foregroundStyle(palette.textPrimary)
                .padding(.bottom, 2)

            // Transport Controls
            HStack {
                SoraNeuButton(size: auxSize, isActive: queueState.shuffleMode == .on, action: {
                    SoraHaptics.perform(haptics, weight: 0.4)
                    viewModel.toggleShuffle()
                }) {
                    Image(systemName: "shuffle")
                        .font(.system(size: max(15, 16 * m.scale), weight: .semibold))
                        .foregroundStyle(queueState.shuffleMode == .on ? palette.accentEmerald : palette.textSecondary)
                }

                Spacer()

                SoraNeuButton(size: skipSize, elevation: 5, action: {
                    SoraHaptics.perform(haptics, weight: 0.55)
                    viewModel.skipPrevious()
                }) {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: max(18, 20 * m.scale), weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                }

                Spacer()

                SoraNeuButton(size: playSize, elevation: 8, action: {
                    SoraHaptics.perform(haptics, weight: 0.85)
                    viewModel.togglePlayPause()
                }) {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: max(25, 29 * m.scale), weight: .bold))
                        .foregroundStyle(palette.textPrimary)
                        .contentTransition(.symbolEffect(.replace))
                }

                Spacer()

                SoraNeuButton(size: skipSize, elevation: 5, action: {
                    SoraHaptics.perform(haptics, weight: 0.55)
                    viewModel.skipNext()
                }) {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: max(18, 20 * m.scale), weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                }

                Spacer()

                ZStack(alignment: .topTrailing) {
                    SoraNeuButton(size: auxSize, isActive: queueState.repeatMode != .off, action: {
                        SoraHaptics.perform(haptics, weight: 0.4)
                        viewModel.cycleRepeatMode()
                    }) {
                        Image(systemName: "repeat")
                            .font(.system(size: max(15, 16 * m.scale), weight: .semibold))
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
    var barHeightLimit: CGFloat = 34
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
                let barW: CGFloat = max(3.5, min(6.0, w / CGFloat(count * 3)))
                let spacing = max(2, (w - CGFloat(count) * barW) / CGFloat(max(1, count - 1)))
                let scaleY = h / 32.0

                Canvas { ctx, size in
                    let centerY = size.height / 2
                    for i in 0..<count {
                        let baseH = soraWaveHeights[i] * 3.8 * scaleY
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
        .frame(height: barHeightLimit)
        .padding(.horizontal, 10)
    }
}
