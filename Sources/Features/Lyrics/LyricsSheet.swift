import SwiftUI

struct LyricsSheet: View {
    let track: TrackModel
    @ObservedObject var viewModel: SoraViewModel
    @Environment(\.soraPalette) private var palette
    @Environment(\.soraAccent) private var accent

    let onDismiss: () -> Void

    var body: some View {
        let lyricsData = viewModel.lyricsData
        let playback = viewModel.playbackState
        let haptics = viewModel.prefs.hapticIntensity

        // Compensate ~200ms for audio pipeline buffer latency
        let effectiveMs = max(0, playback.positionMs - 200)
        let activeIdx: Int = {
            guard !lyricsData.synced.isEmpty else { return -1 }
            return lyricsData.synced.lastIndex(where: { $0.timeMs <= effectiveMs }) ?? 0
        }()

        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(lyricsData.source.isEmpty ? "LYRICS SYNC" : "LYRICS SYNC · \(lyricsData.source)")
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .tracking(1.2)
                        .foregroundStyle(palette.textMuted)
                    Text(track.title)
                        .font(.system(size: 16, weight: .heavy))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                SoraNeuButton(size: 40, action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.textSecondary)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)

            Divider()
                .overlay(palette.shadowDark.opacity(0.5))

            // Lyrics Body
            Group {
                if viewModel.lyricsLoading {
                    VStack {
                        Spacer()
                        ProgressView().tint(accent)
                        Text("Loading lyrics…")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.textMuted)
                            .padding(.top, 8)
                        Spacer()
                    }
                } else if !lyricsData.synced.isEmpty {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 12) {
                                ForEach(Array(lyricsData.synced.enumerated()), id: \.offset) { idx, line in
                                    let isActive = idx == activeIdx
                                    Button {
                                        SoraHaptics.perform(haptics, weight: 0.4)
                                        viewModel.seekToMs(line.timeMs)
                                    } label: {
                                        Text(line.text)
                                            .font(.system(size: isActive ? 18 : 16, weight: isActive ? .heavy : .semibold))
                                            .foregroundStyle(isActive ? palette.textTitle : palette.textMuted)
                                            .lineSpacing(5)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 18)
                                            .padding(.vertical, 14)
                                            .modifier(LyricRowHighlight(isActive: isActive, background: palette.background))
                                            .scaleEffect(isActive ? 1.02 : 1.0)
                                            .animation(.easeOut(duration: 0.24), value: isActive)
                                    }
                                    .buttonStyle(.plain)
                                    .id(idx)
                                }
                            }
                            .padding(.horizontal, 22)
                            .padding(.vertical, 44)
                            .frame(maxWidth: 720)
                            .frame(maxWidth: .infinity)
                        }
                        .onChange(of: activeIdx) { _, newIdx in
                            if newIdx >= 0 {
                                withAnimation(.easeInOut(duration: 0.35)) {
                                    proxy.scrollTo(newIdx, anchor: .center)
                                }
                            }
                        }
                    }
                } else if let plain = lyricsData.plain, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ScrollView {
                        Text(plain)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(palette.textPrimary)
                            .lineSpacing(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 28)
                    }
                } else {
                    VStack {
                        Spacer()
                        Text("No lyrics available")
                            .font(.system(size: 14))
                            .foregroundStyle(palette.textMuted)
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Floating Mini-Player Bar
            HStack(spacing: 12) {
                SoraCoverArt(coverPath: track.coverPath, maxPixelSize: 128, placeholderIconSize: 16)
                    .frame(width: 40, height: 40)
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                HStack(spacing: 12) {
                    Button {
                        SoraHaptics.perform(haptics, weight: 0.45)
                        viewModel.skipPrevious()
                    } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(palette.textSecondary)
                    }
                    .buttonStyle(.plain)

                    SoraNeuButton(size: 40, elevation: 4, action: {
                        SoraHaptics.perform(haptics, weight: 0.6)
                        viewModel.togglePlayPause()
                    }) {
                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(palette.textPrimary)
                    }

                    Button {
                        SoraHaptics.perform(haptics, weight: 0.45)
                        viewModel.skipNext()
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(palette.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .neumorphicRaised(cornerRadius: 24, elevation: 6)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(palette.background.ignoresSafeArea())
    }
}

private struct LyricRowHighlight: ViewModifier {
    let isActive: Bool
    let background: Color

    func body(content: Content) -> some View {
        if isActive {
            content.neumorphicInset(cornerRadius: 20, background: background)
        } else {
            content
        }
    }
}
