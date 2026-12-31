import SwiftUI

struct QueueSheet: View {
    @ObservedObject var viewModel: SoraViewModel
    @Environment(\.soraPalette) private var palette
    @Environment(\.soraAccent) private var accent

    let onDismiss: () -> Void

    @State private var showSaveDialog = false
    @State private var playlistName = ""

    var body: some View {
        let queueState = viewModel.queueState
        let haptics = viewModel.prefs.hapticIntensity
        let upcoming = queueState.upcomingItems
        let remainingMs = upcoming.reduce(Int64(0)) { $0 + max(0, $1.track.durationMs) }

        GeometryReader { geo in
            let m = SoraLayoutMetrics(width: geo.size.width, height: geo.size.height)

            ZStack(alignment: .bottom) {
                Color.black.opacity(0.36)
                    .ignoresSafeArea()
                    .onTapGesture(perform: onDismiss)

                VStack(alignment: .leading, spacing: 0) {
                // Header
                HStack {
                    Text("Queue")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(palette.textPrimary)

                    Spacer()

                    HStack(spacing: 8) {
                        if !queueState.queue.isEmpty {
                            SoraNeuButton(size: 38, action: {
                                SoraHaptics.perform(haptics, weight: 0.4)
                                playlistName = ""
                                showSaveDialog = true
                            }) {
                                Image(systemName: "text.badge.star")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(palette.textSecondary)
                            }
                        }

                        if queueState.userQueuedCount > 0 {
                            Button {
                                SoraHaptics.perform(haptics, weight: 0.5)
                                viewModel.clearUserQueue()
                            } label: {
                                Text("Clear Queued")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(palette.accentViolet)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(palette.accentVioletSoft))
                            }
                            .buttonStyle(.plain)
                        }

                        SoraNeuButton(size: 38, action: onDismiss) {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(palette.textSecondary)
                        }
                    }
                }
                .padding(.bottom, 14)

                // Now Playing
                if let active = queueState.activeItem {
                    Text("NOW PLAYING")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(1.2)
                        .foregroundStyle(palette.textMuted)
                        .padding(.leading, 4)
                        .padding(.bottom, 8)

                    HStack(spacing: 12) {
                        SoraCoverArt(coverPath: active.track.coverPath, maxPixelSize: 128, placeholderIconSize: 16)
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(active.track.title)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.textTitle)
                                .lineLimit(1)
                            Text(active.track.artist)
                                .font(.system(size: 12))
                                .foregroundStyle(palette.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .neumorphicInset(cornerRadius: 20)
                    .padding(.bottom, 14)
                }

                // Up Next Header + Remaining Runtime
                let runtimeSuffix = (!upcoming.isEmpty && remainingMs > 0) ? " · \(formatRuntimeLabel(remainingMs))" : ""
                Text("UP NEXT · \(upcoming.count) TRACKS\(runtimeSuffix)")
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(1.2)
                    .foregroundStyle(palette.textMuted)
                    .padding(.leading, 4)
                    .padding(.bottom, 8)

                // Swipe-to-Remove List
                List {
                    ForEach(Array(upcoming.enumerated()), id: \.element.instanceId) { idx, item in
                        let realIndex = queueState.currentIndex + 1 + idx
                        HStack(spacing: 10) {
                            VStack(spacing: 2) {
                                Button {
                                    SoraHaptics.perform(haptics, weight: 0.3)
                                    viewModel.moveQueueItem(from: realIndex, to: realIndex - 1)
                                } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(idx > 0 ? palette.textSecondary : palette.textDisabled)
                                        .frame(width: 22, height: 18)
                                }
                                .buttonStyle(.plain)
                                .disabled(idx == 0)

                                Button {
                                    SoraHaptics.perform(haptics, weight: 0.3)
                                    viewModel.moveQueueItem(from: realIndex, to: realIndex + 1)
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(idx < upcoming.count - 1 ? palette.textSecondary : palette.textDisabled)
                                        .frame(width: 22, height: 18)
                                }
                                .buttonStyle(.plain)
                                .disabled(idx >= upcoming.count - 1)
                            }

                            SoraCoverArt(coverPath: item.track.coverPath, maxPixelSize: 128, placeholderIconSize: 16)
                                .frame(width: 42, height: 42)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.track.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                                Text(item.track.artist)
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.textMuted)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)

                            if item.isUserQueued {
                                Text("Queued")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(palette.accentViolet)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(palette.accentVioletSoft))
                            }

                            Button {
                                SoraHaptics.perform(haptics, weight: 0.4)
                                viewModel.removeFromQueue(index: realIndex)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 14))
                                    .foregroundStyle(palette.textMuted)
                                    .padding(4)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                        .neumorphicRaised(cornerRadius: 20, elevation: 3, background: palette.background)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            SoraHaptics.perform(haptics, weight: 0.45)
                            viewModel.playQueueIndex(realIndex)
                        }
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2))
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                SoraHaptics.perform(haptics, weight: 0.5)
                                viewModel.removeFromQueue(index: realIndex)
                            } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, max(12, geo.safeAreaInsets.bottom))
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
        .alert("Save Queue as Playlist", isPresented: $showSaveDialog) {
            TextField("Playlist name", text: $playlistName)
            Button("Save") {
                if !playlistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    viewModel.saveCurrentQueueAsPlaylist(name: playlistName)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}
