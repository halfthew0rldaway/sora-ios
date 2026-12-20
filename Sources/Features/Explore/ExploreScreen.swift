import SwiftUI

struct ExploreScreen: View {
    @ObservedObject var viewModel: SoraViewModel
    @Environment(\.soraPalette) private var palette
    @Environment(\.soraAccent) private var accent

    let onOpenPlayer: () -> Void
    let onPickFolder: () -> Void
    let onImportFiles: () -> Void
    let onImportM3U: () -> Void

    @State private var isSearching = false
    @State private var searchQuery = ""
    @State private var focusedCardIndex = 0
    @State private var selectedGroupTitle: String? = nil
    @State private var selectedGroupTracks: [TrackModel] = []
    @State private var favoritesSubFilter = 0 // 0 = Favorites, 1 = Recent, 2 = Most Played

    @State private var contextMenuSong: TrackModel? = nil
    @State private var playlistPickerSong: TrackModel? = nil
    @State private var showCreatePlaylistAlert = false
    @State private var newPlaylistName = ""

    private var filteredSongs: [TrackModel] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return viewModel.library }
        return viewModel.library.filter {
            $0.title.lowercased().contains(q) ||
            $0.artist.lowercased().contains(q) ||
            $0.album.lowercased().contains(q)
        }
    }

    var body: some View {
        let songs = viewModel.library
        let activeTrackId = viewModel.queueState.activeTrack?.id
        let isPlaying = viewModel.playbackState.isPlaying
        let haptics = viewModel.prefs.hapticIntensity

        ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 0) {
                // Header
                headerBar(haptics: haptics)

                // Search Bar
                if isSearching {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.textMuted)
                        TextField("Search library...", text: $searchQuery)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .autocorrectionDisabled()
                        if !searchQuery.isEmpty {
                            Button {
                                searchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(palette.textMuted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .neumorphicInset(cornerRadius: 18)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // Library Tabs + Track Count
                if !songs.isEmpty && !isSearching {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(LibraryTab.allCases) { tab in
                                let active = tab == viewModel.selectedTab
                                Button {
                                    SoraHaptics.perform(haptics, weight: 0.35)
                                    withAnimation(.easeInOut(duration: 0.22)) {
                                        viewModel.selectedTab = tab
                                        selectedGroupTitle = nil
                                        selectedGroupTracks = []
                                    }
                                } label: {
                                    Text(tab.label)
                                        .font(.system(size: 12, weight: active ? .heavy : .semibold))
                                        .foregroundStyle(active ? accent : palette.textSecondary)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .modifier(TabPillStyle(active: active, background: palette.background))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, 6)
                    }

                    Text("\(songs.count) \(songs.count == 1 ? "TRACK" : "TRACKS")")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1.0)
                        .foregroundStyle(palette.textMuted)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 4)
                }

                // Main Content Area
                Group {
                    if !viewModel.hasInitialized {
                        VStack {
                            Spacer()
                            Text("Loading library…")
                                .font(.system(size: 14))
                                .foregroundStyle(palette.textMuted)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    } else if songs.isEmpty {
                        emptyLibraryView
                    } else if isSearching && !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        TrackListView(
                            tracks: filteredSongs,
                            activeTrackId: activeTrackId,
                            isPlaying: isPlaying,
                            hapticIntensity: haptics,
                            showFastScroll: false,
                            onPlay: { t in
                                SoraHaptics.perform(haptics, weight: 0.45)
                                viewModel.playSongFromContext(t, contextTracks: songs)
                            },
                            onLongPress: { t in
                                SoraHaptics.perform(haptics, weight: 0.65)
                                contextMenuSong = t
                            }
                        )
                    } else if let groupTitle = selectedGroupTitle {
                        groupDetailView(
                            title: groupTitle,
                            tracks: selectedGroupTracks,
                            activeTrackId: activeTrackId,
                            isPlaying: isPlaying,
                            haptics: haptics
                        )
                    } else {
                        tabContentView(songs: songs, activeTrackId: activeTrackId, isPlaying: isPlaying, haptics: haptics)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Floating Spinning Disc Button (Opens Player)
            if !songs.isEmpty && activeTrackId != nil {
                TimelineView(.animation(paused: !isPlaying)) { timeline in
                    let angle = isPlaying ? (timeline.date.timeIntervalSinceReferenceDate * 90).truncatingRemainder(dividingBy: 360) : 0
                    SoraNeuButton(size: 62, elevation: 8, action: {
                        SoraHaptics.perform(haptics, weight: 0.6)
                        onOpenPlayer()
                    }) {
                        Image(systemName: "opticaldisc.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .rotationEffect(.degrees(angle))
                    }
                }
                .padding(.trailing, 24)
                .padding(.bottom, 22)
            }

            // Long-Press Context Menu Overlay
            if let song = contextMenuSong {
                contextMenuOverlay(song: song, allSongs: songs, haptics: haptics)
                    .transition(.opacity)
                    .zIndex(30)
            }
        }
        .onChange(of: activeTrackId) { _, newId in
            if let id = newId, let idx = songs.firstIndex(where: { $0.id == id }) {
                focusedCardIndex = idx
            }
        }
        .alert("New Playlist", isPresented: $showCreatePlaylistAlert) {
            TextField("Playlist name", text: $newPlaylistName)
            Button("Create") {
                if !newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    viewModel.createPlaylist(name: newPlaylistName, initialTrack: playlistPickerSong)
                    newPlaylistName = ""
                    playlistPickerSong = nil
                }
            }
            Button("Cancel", role: .cancel) {
                newPlaylistName = ""
            }
        }
        .sheet(item: $playlistPickerSong) { song in
            playlistPickerSheet(for: song)
                .presentationDetents([.medium])
        }
    }

    // MARK: - Header

    private func headerBar(haptics: HapticIntensity) -> some View {
        HStack {
            HStack(spacing: 10) {
                Text("Explore")
                    .font(.system(size: 30, weight: .bold))
                    .tracking(-0.5)
                    .foregroundStyle(palette.textPrimary)

                if viewModel.isScanning {
                    HStack(spacing: 4) {
                        ProgressView()
                            .scaleEffect(0.7)
                            .tint(palette.accentBlue)
                        Text("Syncing…")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.accentBlue)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(palette.accentBlueSoft))
                }
            }

            Spacer()

            HStack(spacing: 8) {
                SoraNeuButton(size: 42, isActive: isSearching, action: {
                    SoraHaptics.perform(haptics, weight: 0.4)
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isSearching.toggle()
                        if !isSearching { searchQuery = "" }
                    }
                }) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isSearching ? accent : palette.textSecondary)
                }

                SoraNeuButton(size: 42, isEnabled: !viewModel.isScanning, action: {
                    SoraHaptics.perform(haptics, weight: 0.4)
                    viewModel.refreshLibrary()
                }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                }

                Menu {
                    Button {
                        onPickFolder()
                    } label: {
                        Label("Choose Music Folder", systemImage: "folder")
                    }
                    Button {
                        onImportFiles()
                    } label: {
                        Label("Import Audio Files", systemImage: "doc.badge.plus")
                    }
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: 42, height: 42)
                        .neumorphicRaised(cornerRadius: 21, elevation: 5)
                }

                Menu {
                    ForEach(SortOrder.allCases) { order in
                        Button {
                            viewModel.setSortOrder(order)
                        } label: {
                            if order == viewModel.prefs.sortOrder {
                                Label(order.label, systemImage: "checkmark")
                            } else {
                                Text(order.label)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: 42, height: 42)
                        .neumorphicRaised(cornerRadius: 21, elevation: 5)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    // MARK: - Tab Switcher Body

    @ViewBuilder
    private func tabContentView(
        songs: [TrackModel],
        activeTrackId: String?,
        isPlaying: Bool,
        haptics: HapticIntensity
    ) -> some View {
        switch viewModel.selectedTab {
        case .cards:
            FannedCardStackView(
                songs: songs,
                focusedIndex: $focusedCardIndex,
                activeTrackId: activeTrackId,
                isPlaying: isPlaying,
                hapticIntensity: haptics,
                onPlaySong: { song in
                    SoraHaptics.perform(haptics, weight: 0.55)
                    viewModel.playSongFromContext(song, contextTracks: songs)
                },
                onLongPress: { song in
                    SoraHaptics.perform(haptics, weight: 0.65)
                    contextMenuSong = song
                }
            )
        case .tracks:
            TrackListView(
                tracks: songs,
                activeTrackId: activeTrackId,
                isPlaying: isPlaying,
                hapticIntensity: haptics,
                showFastScroll: true,
                onPlay: { t in
                    SoraHaptics.perform(haptics, weight: 0.45)
                    viewModel.playSongFromContext(t, contextTracks: songs)
                },
                onLongPress: { t in
                    SoraHaptics.perform(haptics, weight: 0.65)
                    contextMenuSong = t
                }
            )
        case .favorites:
            favoritesTabView(songs: songs, activeTrackId: activeTrackId, isPlaying: isPlaying, haptics: haptics)
        case .albums:
            let groups = Dictionary(grouping: songs) { $0.album.isEmpty ? "Single / Unknown Album" : $0.album }
                .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            groupedLibraryView(groups: groups, systemImage: "opticaldisc", haptics: haptics)
        case .artists:
            let groups = Dictionary(grouping: songs) { $0.artist.isEmpty ? "Unknown Artist" : $0.artist }
                .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            groupedLibraryView(groups: groups, systemImage: "person.fill", haptics: haptics)
        case .folders:
            let groups = Dictionary(grouping: songs) { $0.folderName.isEmpty ? "Music" : $0.folderName }
                .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            groupedLibraryView(groups: groups, systemImage: "folder.fill", haptics: haptics)
        case .playlists:
            playlistsTabView(haptics: haptics)
        }
    }

    // MARK: - Favorites / Recent / Most Played

    private func favoritesTabView(
        songs: [TrackModel],
        activeTrackId: String?,
        isPlaying: Bool,
        haptics: HapticIntensity
    ) -> some View {
        let displayed: [TrackModel] = {
            switch favoritesSubFilter {
            case 0: return songs.filter { $0.isFavorite }
            case 1: return Array(songs.filter { $0.lastPlayedAtMs > 0 }.sorted { $0.lastPlayedAtMs > $1.lastPlayedAtMs }.prefix(40))
            default: return Array(songs.filter { $0.playCount > 0 }.sorted { $0.playCount > $1.playCount }.prefix(40))
            }
        }()

        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                ForEach(Array(["Favorites", "Recent", "Most Played"].enumerated()), id: \.offset) { idx, label in
                    let active = favoritesSubFilter == idx
                    Button {
                        SoraHaptics.perform(haptics, weight: 0.3)
                        favoritesSubFilter = idx
                    } label: {
                        Text(label)
                            .font(.system(size: 11, weight: active ? .heavy : .semibold))
                            .foregroundStyle(active ? accent : palette.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .modifier(TabPillStyle(active: active, background: palette.background, cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 4)

            if displayed.isEmpty {
                Spacer()
                Text(
                    favoritesSubFilter == 0
                        ? "Tap the heart on any track to save favorites"
                        : (favoritesSubFilter == 1 ? "Tracks you play will appear here" : "Your most played tracks will appear here")
                )
                .font(.system(size: 13))
                .foregroundStyle(palette.textMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                Spacer()
            } else {
                TrackListView(
                    tracks: displayed,
                    activeTrackId: activeTrackId,
                    isPlaying: isPlaying,
                    hapticIntensity: haptics,
                    showFastScroll: false,
                    onPlay: { t in
                        SoraHaptics.perform(haptics, weight: 0.45)
                        viewModel.playSongFromContext(t, contextTracks: displayed)
                    },
                    onLongPress: { t in
                        SoraHaptics.perform(haptics, weight: 0.65)
                        contextMenuSong = t
                    }
                )
            }
        }
    }

    // MARK: - Grouped Library & Editorial Detail Header

    private func groupedLibraryView(
        groups: [(key: String, value: [TrackModel])],
        systemImage: String,
        haptics: HapticIntensity
    ) -> some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(groups, id: \.key) { group in
                    let cover = group.value.first(where: { !$0.coverPath.isEmpty })?.coverPath ?? ""
                    Button {
                        SoraHaptics.perform(haptics, weight: 0.4)
                        withAnimation(.easeInOut(duration: 0.22)) {
                            selectedGroupTitle = group.key
                            selectedGroupTracks = group.value
                        }
                    } label: {
                        HStack(spacing: 14) {
                            if !cover.isEmpty {
                                SoraCoverArt(coverPath: cover, maxPixelSize: 160, placeholderIconSize: 18)
                                    .frame(width: 48, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            } else {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(palette.surfaceInset)
                                    Image(systemName: systemImage)
                                        .font(.system(size: 19))
                                        .foregroundStyle(palette.textSecondary)
                                }
                                .frame(width: 48, height: 48)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.key)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                                Text("\(group.value.count) \(group.value.count == 1 ? "track" : "tracks")")
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(palette.textMuted)
                        }
                        .padding(12)
                        .neumorphicRaised(cornerRadius: 22, elevation: 4)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 110)
        }
    }

    private func groupDetailView(
        title: String,
        tracks: [TrackModel],
        activeTrackId: String?,
        isPlaying: Bool,
        haptics: HapticIntensity
    ) -> some View {
        let cover = tracks.first(where: { !$0.coverPath.isEmpty })?.coverPath ?? ""
        let totalMs = tracks.reduce(Int64(0)) { $0 + max(0, $1.durationMs) }

        return VStack(spacing: 0) {
            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    SoraCoverArt(coverPath: cover, maxPixelSize: 200, placeholderIconSize: 24)
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                selectedGroupTitle = nil
                                selectedGroupTracks = []
                            }
                        } label: {
                            Text("← Back")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(accent)
                        }
                        .buttonStyle(.plain)

                        Text(title)
                            .font(.system(size: 17, weight: .heavy))
                            .foregroundStyle(palette.textTitle)
                            .lineLimit(1)

                        Text("\(tracks.count) \(tracks.count == 1 ? "track" : "tracks")\(totalMs > 0 ? " · \(formatRuntimeLabel(totalMs))" : "")")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textSecondary)
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    groupActionButton(icon: "play.fill", label: "Play All", isAccent: true) {
                        SoraHaptics.perform(haptics, weight: 0.5)
                        if let first = tracks.first {
                            viewModel.playSongFromContext(first, contextTracks: tracks)
                        }
                    }
                    groupActionButton(icon: "shuffle", label: "Shuffle", isAccent: false) {
                        SoraHaptics.perform(haptics, weight: 0.5)
                        viewModel.playShuffledContext(tracks)
                    }
                    groupActionButton(icon: "text.badge.plus", label: "Queue", isAccent: false) {
                        SoraHaptics.perform(haptics, weight: 0.45)
                        viewModel.queueAllTracks(tracks)
                    }
                }
            }
            .padding(14)
            .neumorphicRaised(cornerRadius: 24, elevation: 5)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)

            TrackListView(
                tracks: tracks,
                activeTrackId: activeTrackId,
                isPlaying: isPlaying,
                hapticIntensity: haptics,
                showFastScroll: false,
                onPlay: { t in
                    SoraHaptics.perform(haptics, weight: 0.45)
                    viewModel.playSongFromContext(t, contextTracks: tracks)
                },
                onLongPress: { t in
                    SoraHaptics.perform(haptics, weight: 0.65)
                    contextMenuSong = t
                }
            )
        }
    }

    private func groupActionButton(icon: String, label: String, isAccent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                Text(label)
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundStyle(isAccent ? accent : palette.textPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .neumorphicRaised(cornerRadius: 14, elevation: 3)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Playlists Tab (with M3U Import & Export)

    private func playlistsTabView(haptics: HapticIntensity) -> some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        SoraHaptics.perform(haptics, weight: 0.4)
                        newPlaylistName = ""
                        showCreatePlaylistAlert = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(.system(size: 14, weight: .bold))
                            Text("New Playlist")
                                .font(.system(size: 13, weight: .bold))
                        }
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .neumorphicRaised(cornerRadius: 20, elevation: 4)
                    }
                    .buttonStyle(.plain)

                    Button {
                        SoraHaptics.perform(haptics, weight: 0.4)
                        onImportM3U()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "square.and.arrow.down")
                                .font(.system(size: 14, weight: .bold))
                            Text("Import .m3u")
                                .font(.system(size: 13, weight: .bold))
                        }
                        .foregroundStyle(palette.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .neumorphicRaised(cornerRadius: 20, elevation: 4)
                    }
                    .buttonStyle(.plain)
                }

                ForEach(viewModel.playlists) { pl in
                    HStack(spacing: 14) {
                        SoraCoverArt(coverPath: viewModel.coverForPlaylist(pl), maxPixelSize: 160, placeholderIconSize: 18)
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(pl.name)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)
                            Text("\(pl.trackCount) tracks")
                                .font(.system(size: 12))
                                .foregroundStyle(palette.textSecondary)
                        }
                        Spacer()

                        Button {
                            SoraHaptics.perform(haptics, weight: 0.4)
                            viewModel.prepareM3UExport(for: pl)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(palette.textSecondary)
                                .padding(6)
                        }
                        .buttonStyle(.plain)

                        Button {
                            SoraHaptics.perform(haptics, weight: 0.45)
                            viewModel.deletePlaylist(playlistId: pl.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(palette.textMuted)
                                .padding(6)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .neumorphicRaised(cornerRadius: 22, elevation: 4)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        SoraHaptics.perform(haptics, weight: 0.45)
                        viewModel.playPlaylist(pl)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 110)
        }
    }

    // MARK: - Empty Library State

    private var emptyLibraryView: some View {
        VStack(spacing: 0) {
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(palette.background)
                    .frame(width: 92, height: 92)
                    .neumorphicRaised(cornerRadius: 28, elevation: 9)
                Image(systemName: "folder")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)
            }
            Text("Your library is empty")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(palette.textPrimary)
                .padding(.top, 22)
            Text("Pick a music folder, import FLAC/WAV/ALAC/MP3 files, or copy tracks into Files → On My iPhone → Sora.")
                .font(.system(size: 13))
                .foregroundStyle(palette.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .padding(.horizontal, 36)
                .padding(.top, 8)

            HStack(spacing: 12) {
                Button(action: onPickFolder) {
                    HStack(spacing: 8) {
                        Image(systemName: "folder")
                            .font(.system(size: 14, weight: .bold))
                        Text(viewModel.isScanning ? "Scanning…" : "Choose Folder")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 13)
                    .neumorphicRaised(cornerRadius: 999, elevation: 6)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isScanning)

                Button(action: onImportFiles) {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.badge.plus")
                            .font(.system(size: 14, weight: .bold))
                        Text("Import Files")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 13)
                    .neumorphicRaised(cornerRadius: 999, elevation: 6)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isScanning)
            }
            .padding(.top, 24)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Long-Press Context Menu & Playlist Picker

    private func contextMenuOverlay(song: TrackModel, allSongs: [TrackModel], haptics: HapticIntensity) -> some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.16)) { contextMenuSong = nil }
                }

            VStack(spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        Text(song.artist)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    SoraNeuButton(size: 38, action: {
                        withAnimation(.easeOut(duration: 0.16)) { contextMenuSong = nil }
                    }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(palette.textSecondary)
                    }
                }
                .padding(.bottom, 8)

                contextRow(icon: song.isFavorite ? "heart.fill" : "heart", label: song.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
                    viewModel.toggleFavorite(song)
                    contextMenuSong = nil
                }
                contextRow(icon: "play.fill", label: "Play Now") {
                    viewModel.playSongFromContext(song, contextTracks: allSongs)
                    contextMenuSong = nil
                }
                contextRow(icon: "text.insert", label: "Play Next") {
                    viewModel.playNext(song)
                    contextMenuSong = nil
                }
                contextRow(icon: "text.badge.plus", label: "Add to Queue") {
                    viewModel.addToQueue(song)
                    contextMenuSong = nil
                }
                contextRow(icon: "music.note.list", label: "Add to Playlist") {
                    playlistPickerSong = song
                    contextMenuSong = nil
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 34)
            .background(
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .fill(palette.surfaceSheet)
                    .ignoresSafeArea(edges: .bottom)
            )
        }
    }

    private func contextRow(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 22)
                Text(label)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .neumorphicRaised(cornerRadius: 20, elevation: 4)
        }
        .buttonStyle(.plain)
    }

    private func playlistPickerSheet(for song: TrackModel) -> some View {
        NavigationStack {
            ZStack {
                palette.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 10) {
                        HStack(spacing: 8) {
                            TextField("New playlist name…", text: $newPlaylistName)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                                .neumorphicInset(cornerRadius: 16)

                            Button {
                                let name = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !name.isEmpty {
                                    viewModel.createPlaylist(name: name, initialTrack: song)
                                    newPlaylistName = ""
                                    playlistPickerSong = nil
                                }
                            } label: {
                                Text("Add")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(accent)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 11)
                                    .neumorphicRaised(cornerRadius: 16, elevation: 3)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.bottom, 6)

                        if viewModel.playlists.isEmpty {
                            Text("No playlists yet. Type a name above to create one.")
                                .font(.system(size: 13))
                                .foregroundStyle(palette.textSecondary)
                                .padding(.top, 16)
                        } else {
                            ForEach(viewModel.playlists) { pl in
                                Button {
                                    viewModel.addTrackToPlaylist(playlistId: pl.id, track: song)
                                    playlistPickerSong = nil
                                } label: {
                                    HStack {
                                        Image(systemName: "music.note.list")
                                            .foregroundStyle(accent)
                                        Text(pl.name)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(palette.textPrimary)
                                        Spacer()
                                        Text("\(pl.trackCount)")
                                            .font(.system(size: 12))
                                            .foregroundStyle(palette.textMuted)
                                    }
                                    .padding(14)
                                    .neumorphicRaised(cornerRadius: 16, elevation: 3)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        newPlaylistName = ""
                        playlistPickerSong = nil
                    }
                }
            }
        }
    }
}

private struct TabPillStyle: ViewModifier {
    let active: Bool
    let background: Color
    var cornerRadius: CGFloat = 16

    func body(content: Content) -> some View {
        if active {
            content.neumorphicInset(cornerRadius: cornerRadius, background: background)
        } else {
            content.neumorphicRaised(cornerRadius: cornerRadius, elevation: 3, background: background)
        }
    }
}

// MARK: - 3D Fanned Card Stack (1:1 Finger Tracking + Inertia + Spinning Active Disc)

private struct FannedCardStackView: View {
    @Environment(\.soraPalette) private var palette
    @Environment(\.soraAccent) private var accent

    let songs: [TrackModel]
    @Binding var focusedIndex: Int
    let activeTrackId: String?
    let isPlaying: Bool
    let hapticIntensity: HapticIntensity
    let onPlaySong: (TrackModel) -> Void
    let onLongPress: (TrackModel) -> Void

    @State private var scrollPos: CGFloat = 0
    @State private var dragStartPos: CGFloat = 0
    @State private var isDragging: Bool = false
    @State private var lastHapticSlot: Int = 0

    var body: some View {
        let n = songs.count
        if n > 0 {
            GeometryReader { geo in
                let stepPt = min(92, max(66, geo.size.height / 8.2))
                let thumbSize = min(82, max(64, geo.size.width * 0.19))
                let centerSlot = Int(scrollPos.rounded())

                ZStack {
                    // Static center neumorphic pillow backdrop
                    RoundedRectangle(cornerRadius: 32, style: .continuous)
                        .fill(palette.background)
                        .frame(height: thumbSize + 24)
                        .neumorphicRaised(cornerRadius: 32, elevation: 8)
                        .zIndex(10)

                    // 9 visible fanned slots around centerSlot
                    ForEach(-4...4, id: \.self) { offset in
                        let slot = centerSlot + offset
                        let idx = ((slot % n) + n) % n
                        let song = songs[idx]
                        let isCenterSlot = (offset == 0)
                        let isActiveSong = song.id == activeTrackId
                        let dist = CGFloat(slot) - scrollPos
                        let absDist = abs(dist)
                        let sc = max(0.78, 1.02 - absDist * 0.06)
                        let opacity = max(0.0, min(1.0, 1.0 - absDist * 0.24))

                        HStack(spacing: 16) {
                            // Spinning circular vinyl disc on active song
                            TimelineView(.animation(paused: !(isActiveSong && isPlaying))) { timeline in
                                let angle = (isActiveSong && isPlaying)
                                    ? (timeline.date.timeIntervalSinceReferenceDate * 105).truncatingRemainder(dividingBy: 360)
                                    : 0
                                ZStack {
                                    Circle()
                                        .fill(
                                            LinearGradient(
                                                colors: isActiveSong
                                                    ? [accent, palette.accentEmerald]
                                                    : [Color(hex: 0xE5E7EB), Color(hex: 0x9CA3AF)],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                    SoraCoverArt(coverPath: song.coverPath, maxPixelSize: 200, placeholderIconSize: 24)
                                        .clipShape(Circle())
                                        .padding(isActiveSong ? 2.5 : 2)
                                        .rotationEffect(.degrees(angle))
                                    Circle()
                                        .fill(palette.background)
                                        .frame(width: 12, height: 12)
                                }
                                .frame(width: thumbSize, height: thumbSize)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title)
                                    .font(.system(size: 17, weight: .bold))
                                    .foregroundStyle(isActiveSong ? accent : (isCenterSlot ? palette.textTitle : palette.textSecondary))
                                    .lineLimit(1)
                                Text(song.artist)
                                    .font(.system(size: 13))
                                    .foregroundStyle(isCenterSlot ? palette.textSecondary : palette.textMuted)
                                    .lineLimit(1)
                                if isCenterSlot && !song.album.isEmpty {
                                    Text(song.album)
                                        .font(.system(size: 11))
                                        .foregroundStyle(palette.textMuted)
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 4)

                            if isCenterSlot {
                                let centerFade = max(0, min(1, 1.0 - absDist))
                                SoraNeuButton(size: 54, elevation: 5, action: {
                                    onPlaySong(song)
                                }) {
                                    if isActiveSong && isPlaying {
                                        LiveEqBars(color: accent, isPlaying: true)
                                    } else {
                                        Text("Play")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(palette.textPrimary)
                                    }
                                }
                                .opacity(centerFade)
                                .scaleEffect(0.85 + 0.15 * centerFade)
                            }
                        }
                        .padding(12)
                        .contentShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                        .onTapGesture {
                            if isCenterSlot {
                                onPlaySong(song)
                            } else {
                                focusedIndex = idx
                                withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
                                    scrollPos = CGFloat(slot)
                                }
                            }
                        }
                        .onLongPressGesture {
                            onLongPress(song)
                        }
                        .offset(
                            x: absDist * absDist * 5 + absDist * 14,
                            y: stepPt * dist
                        )
                        .rotationEffect(.degrees(Double(dist) * -4.6))
                        .scaleEffect(sc)
                        .opacity(opacity)
                        .zIndex(isCenterSlot ? 20 : Double(18 - abs(offset)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 16)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            if !isDragging {
                                isDragging = true
                                dragStartPos = scrollPos
                            }
                            let nextVal = dragStartPos - (value.translation.height / 84.0)
                            scrollPos = nextVal
                            let rounded = Int(nextVal.rounded())
                            if rounded != lastHapticSlot {
                                lastHapticSlot = rounded
                                SoraHaptics.perform(hapticIntensity, weight: 0.25)
                            }
                        }
                        .onEnded { value in
                            isDragging = false
                            let predictedDelta = -(value.predictedEndTranslation.height - value.translation.height) / 140.0
                            let clampedMomentum = max(-4.0, min(4.0, predictedDelta))
                            let targetSlot = Int((scrollPos + clampedMomentum).rounded())
                            let wrapped = ((targetSlot % n) + n) % n
                            focusedIndex = wrapped
                            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                                scrollPos = CGFloat(targetSlot)
                            }
                        }
                )
            }
            .onAppear {
                scrollPos = CGFloat(min(max(0, focusedIndex), n - 1))
                lastHapticSlot = Int(scrollPos)
            }
            .onChange(of: focusedIndex) { _, newIdx in
                guard !isDragging else { return }
                let curWrapped = ((Int(scrollPos.rounded()) % n) + n) % n
                if curWrapped != newIdx {
                    var delta = newIdx - curWrapped
                    if delta > n / 2 { delta -= n }
                    else if delta < -n / 2 { delta += n }
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.80)) {
                        scrollPos += CGFloat(delta)
                    }
                }
            }
        }
    }
}

// MARK: - Track List View + A-Z Fast-Scroll Rail

private struct TrackListView: View {
    @Environment(\.soraPalette) private var palette
    @Environment(\.soraAccent) private var accent

    let tracks: [TrackModel]
    let activeTrackId: String?
    let isPlaying: Bool
    let hapticIntensity: HapticIntensity
    let showFastScroll: Bool
    let onPlay: (TrackModel) -> Void
    let onLongPress: (TrackModel) -> Void

    @State private var activeScrubLetter: Character? = nil

    private var sections: [(letter: Character, trackId: String)] {
        guard showFastScroll, tracks.count > 14 else { return [] }
        var seen = Set<Character>()
        var result: [(Character, String)] = []
        for t in tracks {
            let first = t.title.trimmingCharacters(in: .whitespaces).first?.uppercased().first
            let key: Character = (first != nil && first! >= "A" && first! <= "Z") ? first! : "#"
            if seen.insert(key).inserted {
                result.append((key, t.id))
            }
        }
        return result
    }

    var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .trailing) {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(tracks) { song in
                            let isActive = song.id == activeTrackId
                            HStack(spacing: 14) {
                                if isActive {
                                    TimelineView(.animation(paused: !isPlaying)) { timeline in
                                        let angle = isPlaying
                                            ? (timeline.date.timeIntervalSinceReferenceDate * 105).truncatingRemainder(dividingBy: 360)
                                            : 0
                                        ZStack {
                                            Circle()
                                                .fill(
                                                    LinearGradient(
                                                        colors: [accent, palette.accentEmerald],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                            SoraCoverArt(coverPath: song.coverPath, maxPixelSize: 160, placeholderIconSize: 18)
                                                .clipShape(Circle())
                                                .padding(2)
                                                .rotationEffect(.degrees(angle))
                                            Circle()
                                                .fill(palette.background)
                                                .frame(width: 9, height: 9)
                                        }
                                        .frame(width: 50, height: 50)
                                    }
                                } else {
                                    SoraCoverArt(coverPath: song.coverPath, maxPixelSize: 160, placeholderIconSize: 18)
                                        .frame(width: 48, height: 48)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(song.title)
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(isActive ? accent : palette.textPrimary)
                                        .lineLimit(1)
                                    Text(song.artist)
                                        .font(.system(size: 12))
                                        .foregroundStyle(palette.textSecondary)
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 4)

                                if song.isFavorite {
                                    Image(systemName: "heart.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(accent.opacity(0.85))
                                }

                                if isActive && isPlaying {
                                    LiveEqBars(color: accent, isPlaying: true)
                                }

                                if !song.format.isEmpty {
                                    Text(song.format.uppercased())
                                        .font(.system(size: 9, weight: .heavy))
                                        .foregroundStyle(song.isHiRes ? palette.accentEmerald : palette.textMuted)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(song.isHiRes ? palette.accentEmeraldSoft : palette.surfaceInset)
                                        )
                                }
                            }
                            .padding(12)
                            .modifier(RowCardStyle(isActive: isActive, background: palette.background))
                            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .onTapGesture { onPlay(song) }
                            .onLongPressGesture { onLongPress(song) }
                            .id(song.id)
                        }
                    }
                    .padding(.leading, 20)
                    .padding(.trailing, sections.isEmpty ? 20 : 34)
                    .padding(.top, 8)
                    .padding(.bottom, 110)
                }

                // Editorial A-Z Fast-Scroll Rail
                if !sections.isEmpty {
                    GeometryReader { railGeo in
                        VStack(spacing: 0) {
                            ForEach(sections, id: \.letter) { entry in
                                let highlighted = activeScrubLetter == entry.letter
                                Text(String(entry.letter))
                                    .font(.system(size: highlighted ? 11 : 9, weight: highlighted ? .heavy : .bold))
                                    .foregroundStyle(highlighted ? accent : palette.textMuted)
                                    .frame(maxHeight: .infinity)
                            }
                        }
                        .frame(width: 22)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    let frac = max(0, min(0.999, value.location.y / max(1, railGeo.size.height)))
                                    let idx = min(sections.count - 1, Int(frac * CGFloat(sections.count)))
                                    let entry = sections[idx]
                                    if activeScrubLetter != entry.letter {
                                        activeScrubLetter = entry.letter
                                        SoraHaptics.perform(hapticIntensity, weight: 0.25)
                                        proxy.scrollTo(entry.trackId, anchor: .top)
                                    }
                                }
                                .onEnded { _ in
                                    activeScrubLetter = nil
                                }
                        )
                    }
                    .frame(width: 22)
                    .padding(.trailing, 5)
                    .padding(.top, 12)
                    .padding(.bottom, 96)

                    if let ch = activeScrubLetter {
                        Text(String(ch))
                            .font(.system(size: 24, weight: .heavy))
                            .foregroundStyle(accent)
                            .frame(width: 56, height: 56)
                            .neumorphicRaised(cornerRadius: 20, elevation: 8)
                            .padding(.trailing, 42)
                    }
                }
            }
        }
    }
}

private struct RowCardStyle: ViewModifier {
    let isActive: Bool
    let background: Color

    func body(content: Content) -> some View {
        if isActive {
            content.neumorphicInset(cornerRadius: 22, background: background)
        } else {
            content.neumorphicRaised(cornerRadius: 22, elevation: 4, background: background)
        }
    }
}
