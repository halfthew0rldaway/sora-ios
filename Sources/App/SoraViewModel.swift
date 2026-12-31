import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Exportable M3U file document for SwiftUI `.fileExporter`.
struct M3UPlaylistDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.m3uPlaylist, .plainText] }

    var content: String

    init(content: String = "#EXTM3U\n") {
        self.content = content
    }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents,
           let str = String(data: data, encoding: .utf8) {
            content = str
        } else {
            content = ""
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(content.utf8))
    }
}

@MainActor
final class SoraViewModel: ObservableObject {

    private let engine = SoraAudioEngine()
    private var rawTracks: [TrackModel] = []
    private var activeScopedFolderURL: URL? = nil
    private var hasActiveSecurityScope: Bool = false
    private var undoQueueSnapshot: QueueState? = nil
    private var queuePersistTask: Task<Void, Never>? = nil
    private var lyricsTask: Task<Void, Never>? = nil
    private var toastDismissTask: Task<Void, Never>? = nil
    private var lastLoadedLyricsTrackId: String? = nil

    @Published private(set) var library: [TrackModel] = []
    @Published private(set) var queueState: QueueState = QueueState()
    @Published private(set) var playbackState: PlaybackUiState = PlaybackUiState()
    @Published private(set) var prefs: UserPreferences = UserPreferences()
    @Published private(set) var isScanning: Bool = false
    @Published private(set) var hasInitialized: Bool = false
    @Published var selectedTab: LibraryTab = .cards
    @Published private(set) var playlists: [PlaylistModel] = []
    @Published private(set) var lyricsData: LyricsData = LyricsData()
    @Published private(set) var lyricsLoading: Bool = false
    @Published var activeToast: SoraToastEvent? = nil

    // M3U Export sheet state
    @Published var exportingM3U: Bool = false
    @Published var exportM3UDocument: M3UPlaylistDocument = M3UPlaylistDocument()
    @Published var exportM3UFilename: String = "playlist.m3u"

    init() {
        wireEngineCallbacks()
        Task { await bootstrap() }
    }

    deinit {
        if hasActiveSecurityScope {
            activeScopedFolderURL?.stopAccessingSecurityScopedResource()
        }
    }

    // MARK: - Bootstrap & Engine Callbacks

    private func wireEngineCallbacks() {
        engine.onStateChanged = { [weak self] state in
            self?.playbackState = state
        }
        engine.onTrackFinished = { [weak self] in
            self?.handleNaturalTrackCompletion()
        }
        engine.onRemoteNext = { [weak self] in self?.skipNext() }
        engine.onRemotePrev = { [weak self] in self?.skipPrevious() }
        engine.onRemoteTogglePlayPause = { [weak self] in self?.togglePlayPause() }
        engine.onRemoteSeek = { [weak self] ms in self?.seekToMs(ms) }
        engine.onRouteNotice = { [weak self] msg in self?.showToast(msg) }
    }

    private func bootstrap() async {
        let loadedPrefs = await SoraStore.shared.loadPreferences()
        let loadedTracks = await SoraStore.shared.loadTracks()
        let savedQueue = await SoraStore.shared.loadQueue()
        let loadedPlaylists = await SoraStore.shared.loadPlaylists()

        prefs = loadedPrefs
        rawTracks = loadedTracks
        playlists = loadedPlaylists
        recomputeSortedLibrary()

        // Re-open persisted iOS Files folder security-scoped bookmark
        if let bookmark = loadedPrefs.folderBookmark {
            restoreFolderBookmark(bookmark)
        }

        // Apply saved DSP & mode settings into native engine
        engine.setBitPerfect(loadedPrefs.isBitPerfect)
        engine.applyAllEqBands(loadedPrefs.eqGains10)
        engine.setPreampDb(loadedPrefs.preampDb)
        engine.setStereoWidth(loadedPrefs.stereoWidth)
        engine.setVolume(loadedPrefs.volume)

        // Restore exact saved queue (including manually queued songs!)
        let trackById = Dictionary(uniqueKeysWithValues: loadedTracks.map { ($0.id, $0) })
        let restored: QueueState
        if let saved = savedQueue, !saved.items.isEmpty, !loadedTracks.isEmpty {
            let hydrated: [QueueItem] = saved.items.compactMap { item in
                guard let latest = trackById[item.track.id] else { return nil }
                return QueueItem(
                    instanceId: item.instanceId,
                    track: latest,
                    isUserQueued: item.isUserQueued,
                    origIndex: item.origIndex
                )
            }
            if !hydrated.isEmpty {
                restored = QueueState(
                    originalQueue: library,
                    queue: hydrated,
                    currentIndex: min(max(0, saved.currentIndex), hydrated.count - 1),
                    shuffleMode: loadedPrefs.shuffleMode,
                    repeatMode: loadedPrefs.repeatMode
                )
            } else {
                restored = QueueManager.setQueue(
                    state: QueueState(shuffleMode: loadedPrefs.shuffleMode, repeatMode: loadedPrefs.repeatMode),
                    tracks: library,
                    startIndex: loadedPrefs.activeIndex
                )
            }
        } else {
            restored = QueueManager.setQueue(
                state: QueueState(shuffleMode: loadedPrefs.shuffleMode, repeatMode: loadedPrefs.repeatMode),
                tracks: library,
                startIndex: loadedPrefs.activeIndex
            )
        }

        queueState = restored
        if let active = restored.activeTrack {
            engine.loadAndPlay(track: active, startPositionMs: loadedPrefs.lastPositionMs, autoPlay: false)
        }
        hasInitialized = true

        // Auto-scan if library is empty; otherwise run one-time v2.0.5 binary metadata upgrade
        // (or targeted self-healing) so every track gets crisp embedded artwork & real tags.
        let needsSchemaUpgrade = loadedPrefs.metadataSchemaVersion < UserPreferences.currentMetadataSchemaVersion
        if rawTracks.isEmpty {
            await scanAvailableDirectories(silent: true)
            if prefs.metadataSchemaVersion < UserPreferences.currentMetadataSchemaVersion {
                prefs.metadataSchemaVersion = UserPreferences.currentMetadataSchemaVersion
                savePrefsAsync()
            }
        } else if needsSchemaUpgrade || rawTracks.contains(where: { LibraryScanner.needsEnrichment($0) }) {
            Task { await healLibraryMetadataInBackground(forceAll: needsSchemaUpgrade) }
        }
    }

    private func healLibraryMetadataInBackground(forceAll: Bool = false) async {
        guard !isScanning else { return }
        let snapshot = rawTracks
        let healed = await LibraryScanner.healMissingMetadata(tracks: snapshot, forceAll: forceAll)
        if forceAll && prefs.metadataSchemaVersion < UserPreferences.currentMetadataSchemaVersion {
            prefs.metadataSchemaVersion = UserPreferences.currentMetadataSchemaVersion
            savePrefsAsync()
        }
        guard healed != rawTracks else { return }

        rawTracks = healed
        recomputeSortedLibrary()
        await SoraStore.shared.saveTracks(healed)

        let byId = Dictionary(uniqueKeysWithValues: healed.map { ($0.id, $0) })
        queueState = QueueManager.patchMetadata(state: queueState, updatesById: byId)
        persistQueueDebounced(queueState)
        if let active = queueState.activeTrack {
            engine.refreshTrackMetadata(active)
        }
    }

    private func restoreFolderBookmark(_ data: Data) {
        var stale = false
        if let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
            let accessed = url.startAccessingSecurityScopedResource()
            activeScopedFolderURL = url
            hasActiveSecurityScope = accessed
            engine.setSecurityScopedRoot(url)
            if stale, let refreshed = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                prefs.folderBookmark = refreshed
                savePrefsAsync()
            }
        }
    }

    // MARK: - Folder & File Importing / Scanning

    func onFolderPicked(_ url: URL) {
        if hasActiveSecurityScope {
            activeScopedFolderURL?.stopAccessingSecurityScopedResource()
        }
        let accessed = url.startAccessingSecurityScopedResource()
        activeScopedFolderURL = url
        hasActiveSecurityScope = accessed
        engine.setSecurityScopedRoot(url)

        if let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            prefs.folderBookmark = bookmark
            savePrefsAsync()
        }
        showToast("Scanning \"\(url.lastPathComponent)\"…")
        Task { await scanAvailableDirectories(silent: false) }
    }

    func onAudioFilesImported(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task {
            isScanning = true
            let result = await Task.detached(priority: .userInitiated) {
                LibraryScanner.importAudioFiles(urls)
            }.value
            isScanning = false
            if result.imported.isEmpty {
                if result.skippedArchives > 0 {
                    showToast("Tap .zip archives in the Files app to unzip first, then choose the folder")
                } else if result.skippedNonAudio > 0 {
                    showToast("No supported audio files selected")
                } else {
                    showToast("Could not import selected audio files")
                }
            } else {
                await scanAvailableDirectories(silent: false)
            }
        }
    }

    /// Handles "Open in Sora" from the iOS Files app, AirDrop, or Share Sheet.
    func handleIncomingAudioURL(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == "m3u" || ext == "m3u8" {
            importPlaylistFromM3U(url)
            return
        }
        guard LibraryScanner.isSupportedAudioFile(url: url) else { return }
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                LibraryScanner.importAudioFiles([url])
            }.value
            await scanAvailableDirectories(silent: true)
            if let dest = result.imported.first,
               let match = library.first(where: { $0.filePath == dest.standardizedFileURL.path }) {
                playSongFromContext(match, contextTracks: library)
            }
        }
    }

    func refreshLibrary() {
        Task { await scanAvailableDirectories(silent: false) }
    }

    private func scanAvailableDirectories(silent: Bool) async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        var roots: [URL] = [SoraStore.localMusicDirectory()]
        if let external = activeScopedFolderURL {
            roots.append(external)
        }

        let existing = rawTracks
        let scanned = await LibraryScanner.scanDirectories(roots: roots, existingTracks: existing)

        if !scanned.isEmpty {
            rawTracks = scanned
            recomputeSortedLibrary()
            await SoraStore.shared.saveTracks(scanned)

            let sorted = library
            let activePath = queueState.activeTrack?.filePath
            let targetIdx = activePath.flatMap { path in
                sorted.firstIndex(where: { $0.filePath == path })
            } ?? 0

            let existingIds = Set(queueState.originalQueue.map(\.id))
            let newIds = Set(sorted.map(\.id))

            if queueState.queue.isEmpty || existingIds != newIds {
                let updated = QueueManager.setQueue(
                    state: queueState,
                    tracks: sorted,
                    startIndex: targetIdx,
                    preserveUserQueued: true
                )
                queueState = updated
                persistQueueDebounced(updated)
                if !playbackState.isPlaying, let active = updated.activeTrack {
                    engine.loadAndPlay(track: active, startPositionMs: 0, autoPlay: false)
                } else if let active = updated.activeTrack {
                    engine.refreshTrackMetadata(active)
                }
            } else {
                let byId = Dictionary(uniqueKeysWithValues: sorted.map { ($0.id, $0) })
                queueState = QueueManager.patchMetadata(state: queueState, updatesById: byId)
                if let active = queueState.activeTrack {
                    engine.refreshTrackMetadata(active)
                }
            }

            if !silent {
                showToast("Synced \(scanned.count) \(scanned.count == 1 ? "track" : "tracks")")
            }
        } else if !silent {
            showToast("No audio files found — pick a folder or drop files into Files → Sora")
        }
    }

    // MARK: - Playback & Queue Controls

    func playSongFromContext(_ song: TrackModel, contextTracks: [TrackModel]? = nil) {
        if queueState.activeTrack?.id == song.id {
            togglePlayPause()
            return
        }
        let ctx = contextTracks ?? library
        let nextQ = QueueManager.playSongFromContext(state: queueState, song: song, contextTracks: ctx)
        queueState = nextQ
        persistQueueDebounced(nextQ)
        if let active = nextQ.activeTrack {
            engine.loadAndPlay(track: active, startPositionMs: 0, autoPlay: true)
            recordTrackPlay(active)
            maybeLoadLyrics(active)
        }
    }

    func playShuffledContext(_ tracks: [TrackModel]) {
        guard !tracks.isEmpty else { return }
        var shuffled = tracks
        shuffled.shuffle()
        let nextQ = QueueManager.playSongFromContext(state: queueState, song: shuffled[0], contextTracks: shuffled)
        queueState = nextQ
        persistQueueDebounced(nextQ)
        if let active = nextQ.activeTrack {
            engine.loadAndPlay(track: active, startPositionMs: 0, autoPlay: true)
            recordTrackPlay(active)
            maybeLoadLyrics(active)
        }
    }

    func queueAllTracks(_ tracks: [TrackModel]) {
        guard !tracks.isEmpty else { return }
        var q = queueState
        for t in tracks {
            q = QueueManager.addToQueue(state: q, song: t)
        }
        queueState = q
        persistQueueDebounced(q)
        showToast("Queued \(tracks.count) tracks")
    }

    func playQueueIndex(_ index: Int) {
        guard queueState.queue.indices.contains(index) else { return }
        let nextQ = QueueManager.setCurrentIndex(state: queueState, index: index)
        queueState = nextQ
        persistQueueDebounced(nextQ)
        if let active = nextQ.activeTrack {
            engine.loadAndPlay(track: active, startPositionMs: 0, autoPlay: true)
            recordTrackPlay(active)
            maybeLoadLyrics(active)
        }
    }

    func togglePlayPause() {
        guard queueState.activeTrack != nil else { return }
        if playbackState.isPlaying {
            engine.pause()
            prefs.lastPositionMs = engine.currentPositionMs()
            savePrefsAsync()
        } else {
            engine.play()
        }
    }

    func skipNext() {
        guard !queueState.queue.isEmpty else { return }
        let nextQ = QueueManager.next(state: queueState)
        if nextQ.currentIndex == queueState.currentIndex && nextQ.queue == queueState.queue {
            engine.pause()
            return
        }
        queueState = nextQ
        persistQueueDebounced(nextQ)
        if let active = nextQ.activeTrack {
            engine.loadAndPlay(track: active, startPositionMs: 0, autoPlay: true)
            recordTrackPlay(active)
            maybeLoadLyrics(active)
        }
    }

    func skipPrevious() {
        guard !queueState.queue.isEmpty else { return }
        if engine.currentPositionMs() >= 3000 {
            engine.seek(toMs: 0)
            return
        }
        let prevQ = QueueManager.prev(state: queueState)
        playQueueIndex(prevQ.currentIndex)
    }

    private func handleNaturalTrackCompletion() {
        guard !queueState.queue.isEmpty else { return }
        if queueState.repeatMode == .one, let active = queueState.activeTrack {
            engine.loadAndPlay(track: active, startPositionMs: 0, autoPlay: true)
            recordTrackPlay(active)
            return
        }
        skipNext()
    }

    func seekToFraction(_ fraction: Float) {
        let dur = max(queueState.activeTrack?.durationMs ?? 0, playbackState.durationMs)
        guard dur > 0 else { return }
        let target = Int64(Double(max(0, min(1, fraction))) * Double(dur))
        engine.seek(toMs: target)
    }

    func seekToMs(_ ms: Int64) {
        engine.seek(toMs: ms)
    }

    func seekByDeltaMs(_ deltaMs: Int64) {
        let dur = max(queueState.activeTrack?.durationMs ?? 0, playbackState.durationMs)
        guard dur > 0 else { return }
        let cur = engine.currentPositionMs()
        let target = max(0, min(dur, cur + deltaMs))
        engine.seek(toMs: target)
    }

    func playNext(_ song: TrackModel) {
        let nextQ = QueueManager.playNext(state: queueState, song: song)
        queueState = nextQ
        persistQueueDebounced(nextQ)
        showToast("Playing next: \(song.title)")
    }

    func addToQueue(_ song: TrackModel) {
        let nextQ = QueueManager.addToQueue(state: queueState, song: song)
        queueState = nextQ
        persistQueueDebounced(nextQ)
        showToast("Added to queue: \(song.title)")
    }

    func removeFromQueue(index: Int) {
        guard queueState.queue.indices.contains(index) else { return }
        let removedTitle = queueState.queue[index].track.title
        undoQueueSnapshot = queueState
        let removingActive = index == queueState.currentIndex
        let wasPlaying = playbackState.isPlaying
        let nextQ = QueueManager.removeItem(state: queueState, index: index)
        queueState = nextQ
        persistQueueDebounced(nextQ)
        if removingActive, let nextActive = nextQ.activeTrack {
            engine.loadAndPlay(track: nextActive, startPositionMs: 0, autoPlay: wasPlaying)
        } else if nextQ.queue.isEmpty {
            engine.pause()
        }
        showToast("Removed \"\(removedTitle)\"", canUndoQueue: true)
    }

    func clearUserQueue() {
        undoQueueSnapshot = queueState
        let nextQ = QueueManager.clearUserQueue(state: queueState)
        queueState = nextQ
        persistQueueDebounced(nextQ)
        showToast("Cleared queued songs", canUndoQueue: true)
    }

    func undoLastQueueAction() {
        guard let snap = undoQueueSnapshot else { return }
        undoQueueSnapshot = nil
        queueState = snap
        persistQueueDebounced(snap)
        showToast("Queue restored")
    }

    func moveQueueItem(from: Int, to: Int) {
        let nextQ = QueueManager.moveItem(state: queueState, from: from, to: to)
        queueState = nextQ
        persistQueueDebounced(nextQ)
    }

    func toggleShuffle() {
        let nextQ = QueueManager.toggleShuffle(state: queueState)
        queueState = nextQ
        prefs.shuffleMode = nextQ.shuffleMode
        persistQueueDebounced(nextQ)
        savePrefsAsync()
    }

    func cycleRepeatMode() {
        let nextMode = queueState.repeatMode.next()
        queueState = QueueManager.setRepeat(state: queueState, mode: nextMode)
        prefs.repeatMode = nextMode
        savePrefsAsync()
    }

    // MARK: - Favorites & Play History

    func toggleFavorite(_ track: TrackModel) {
        guard let idx = rawTracks.firstIndex(where: { $0.id == track.id }) else { return }
        rawTracks[idx].isFavorite.toggle()
        let updated = rawTracks[idx]
        recomputeSortedLibrary()
        queueState = QueueManager.patchMetadata(state: queueState, updatesById: [updated.id: updated])
        let snapshot = rawTracks
        Task { await SoraStore.shared.saveTracks(snapshot) }
        showToast(updated.isFavorite ? "Added to Favorites" : "Removed from Favorites")
    }

    private func recordTrackPlay(_ track: TrackModel) {
        guard let idx = rawTracks.firstIndex(where: { $0.id == track.id }) else { return }
        rawTracks[idx].playCount += 1
        rawTracks[idx].lastPlayedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        let updated = rawTracks[idx]
        recomputeSortedLibrary()
        queueState = QueueManager.patchMetadata(state: queueState, updatesById: [updated.id: updated])
        let snapshot = rawTracks
        Task { await SoraStore.shared.saveTracks(snapshot) }
    }

    // MARK: - Audio Mode, DSP, Theme & Settings

    func setBitPerfectMode(_ enabled: Bool) {
        prefs.isBitPerfect = enabled
        engine.setBitPerfect(enabled)
        savePrefsAsync()
        showToast(enabled ? "Bit-Perfect CoreAudio Active" : "DSP Engine Active")
    }

    func setEqBand(_ band: Int, gainDb: Float) {
        guard band >= 0 && band < 10 else { return }
        let clamped = max(-12, min(12, gainDb))
        if prefs.eqGains10.count < 10 {
            prefs.eqGains10 = Array(repeating: 0, count: 10)
        }
        prefs.eqGains10[band] = clamped
        engine.setEqBand(index: band, gainDb: clamped)
        savePrefsAsync()
    }

    func setEqPairedBand5(_ band5: Int, gainDb: Float) {
        let b1 = band5 * 2
        let b2 = b1 + 1
        setEqBand(b1, gainDb: gainDb)
        setEqBand(b2, gainDb: gainDb)
    }

    func applyEqPreset(_ preset: EqPreset) {
        prefs.eqGains10 = preset.gains10
        engine.applyAllEqBands(preset.gains10)
        savePrefsAsync()
    }

    func resetEq() {
        let zeros = Array(repeating: Float(0), count: 10)
        prefs.eqGains10 = zeros
        prefs.preampDb = 0
        prefs.stereoWidth = 1.0
        engine.applyAllEqBands(zeros)
        engine.setPreampDb(0)
        engine.setStereoWidth(1.0)
        savePrefsAsync()
    }

    func setEqTenBandMode(_ enabled: Bool) {
        prefs.eqTenBandMode = enabled
        savePrefsAsync()
    }

    func setPreampDb(_ db: Float) {
        let clamped = max(-12, min(12, db))
        prefs.preampDb = clamped
        engine.setPreampDb(clamped)
        savePrefsAsync()
    }

    func setStereoWidth(_ width: Float) {
        let clamped = max(0, min(2, width))
        prefs.stereoWidth = clamped
        engine.setStereoWidth(clamped)
        savePrefsAsync()
    }

    func setVolume(_ vol: Float) {
        let clamped = max(0, min(1, vol))
        prefs.volume = clamped
        engine.setVolume(clamped)
        savePrefsAsync()
    }

    func setHapticIntensity(_ intensity: HapticIntensity) {
        prefs.hapticIntensity = intensity
        savePrefsAsync()
    }

    func setThemeMode(_ mode: SoraThemeMode) {
        prefs.themeMode = mode
        savePrefsAsync()
    }

    func setSortOrder(_ order: SortOrder) {
        prefs.sortOrder = order
        recomputeSortedLibrary()
        savePrefsAsync()
    }

    func setSleepTimer(minutes: Int?) {
        engine.setSleepTimer(minutes: minutes)
        if let m = minutes {
            showToast("Sleep timer set for \(m) min")
        } else {
            showToast("Sleep timer cancelled")
        }
    }

    func onAppBackgrounded() {
        prefs.lastPositionMs = engine.currentPositionMs()
        prefs.activeIndex = queueState.currentIndex
        savePrefsAsync()
    }

    // MARK: - Playlists & M3U Export / Import

    func createPlaylist(name: String, initialTrack: TrackModel? = nil) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let pl = PlaylistModel(
            id: UUID(),
            name: trimmed,
            trackIds: initialTrack.map { [$0.id] } ?? [],
            createdAtMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
        playlists.insert(pl, at: 0)
        savePlaylistsAsync()
        showToast("Created playlist \"\(trimmed)\"")
    }

    func saveCurrentQueueAsPlaylist(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !queueState.queue.isEmpty else { return }
        let start = min(max(0, queueState.currentIndex), queueState.queue.count - 1)
        let ids = queueState.queue[start...].map { $0.track.id }
        let pl = PlaylistModel(
            id: UUID(),
            name: trimmed,
            trackIds: ids,
            createdAtMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
        playlists.insert(pl, at: 0)
        savePlaylistsAsync()
        showToast("Saved \(ids.count) tracks to \"\(trimmed)\"")
    }

    func addTrackToPlaylist(playlistId: UUID, track: TrackModel) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        playlists[idx].trackIds.append(track.id)
        savePlaylistsAsync()
        showToast("Added \"\(track.title)\" to \(playlists[idx].name)")
    }

    func deletePlaylist(playlistId: UUID) {
        playlists.removeAll { $0.id == playlistId }
        savePlaylistsAsync()
    }

    func tracksForPlaylist(_ playlist: PlaylistModel) -> [TrackModel] {
        let byId = Dictionary(uniqueKeysWithValues: rawTracks.map { ($0.id, $0) })
        return playlist.trackIds.compactMap { byId[$0] }
    }

    func coverForPlaylist(_ playlist: PlaylistModel) -> String {
        let byId = Dictionary(uniqueKeysWithValues: rawTracks.map { ($0.id, $0) })
        for id in playlist.trackIds {
            if let cover = byId[id]?.coverPath, !cover.isEmpty {
                return cover
            }
        }
        return ""
    }

    func playPlaylist(_ playlist: PlaylistModel) {
        let tracks = tracksForPlaylist(playlist)
        guard let first = tracks.first else {
            showToast("Playlist is empty")
            return
        }
        playSongFromContext(first, contextTracks: tracks)
    }

    func prepareM3UExport(for playlist: PlaylistModel) {
        let tracks = tracksForPlaylist(playlist)
        guard !tracks.isEmpty else {
            showToast("Playlist is empty")
            return
        }
        var lines: [String] = ["#EXTM3U"]
        for t in tracks {
            let sec = max(0, t.durationMs / 1000)
            lines.append("#EXTINF:\(sec),\(t.artist) - \(t.title)")
            lines.append(t.filePath)
        }
        let safe = playlist.name.replacingOccurrences(of: #"[^a-zA-Z0-9._ -]"#, with: "_", options: .regularExpression)
        exportM3UDocument = M3UPlaylistDocument(content: lines.joined(separator: "\n") + "\n")
        exportM3UFilename = (safe.isEmpty ? "playlist" : safe) + ".m3u"
        exportingM3U = true
    }

    func importPlaylistFromM3U(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            showToast("Could not read M3U file")
            return
        }

        let byPath = Dictionary(uniqueKeysWithValues: rawTracks.map { ($0.filePath, $0) })
        let byFileName = Dictionary(
            rawTracks.map { (URL(fileURLWithPath: $0.filePath).lastPathComponent.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let byTitle = Dictionary(
            rawTracks.map { ($0.title.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var matchedIds: [String] = []
        var pendingTitle: String? = nil

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXTINF:") {
                let afterComma = line.components(separatedBy: ",").dropFirst().joined(separator: ",")
                let titlePart = afterComma.components(separatedBy: " - ").last ?? afterComma
                pendingTitle = titlePart.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            } else if !line.hasPrefix("#") {
                let fileName = (line as NSString).lastPathComponent.lowercased()
                let found = byPath[line]
                    ?? byFileName[fileName]
                    ?? pendingTitle.flatMap { byTitle[$0] }
                if let found {
                    matchedIds.append(found.id)
                }
                pendingTitle = nil
            }
        }

        guard !matchedIds.isEmpty else {
            showToast("No matching library tracks found in M3U")
            return
        }

        let name = url.deletingPathExtension().lastPathComponent
        let pl = PlaylistModel(
            id: UUID(),
            name: name.isEmpty ? "Imported Playlist" : name,
            trackIds: matchedIds,
            createdAtMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
        playlists.insert(pl, at: 0)
        savePlaylistsAsync()
        showToast("Imported \(matchedIds.count) tracks into \"\(pl.name)\"")
    }

    // MARK: - Lyrics

    func loadLyricsForActiveTrack() {
        guard let active = queueState.activeTrack else { return }
        maybeLoadLyrics(active, force: true)
    }

    private func maybeLoadLyrics(_ track: TrackModel, force: Bool = false) {
        if !force && lastLoadedLyricsTrackId == track.id && !lyricsData.isEmpty {
            return
        }
        lastLoadedLyricsTrackId = track.id
        lyricsTask?.cancel()
        lyricsTask = Task {
            lyricsLoading = true
            lyricsData = LyricsData()
            let fetched = await LyricsRepository.getLyrics(for: track)
            if !Task.isCancelled {
                lyricsData = fetched
                lyricsLoading = false
            }
        }
    }

    // MARK: - Helpers

    private func recomputeSortedLibrary() {
        switch prefs.sortOrder {
        case .titleAsc:
            library = rawTracks.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .artistAsc:
            library = rawTracks.sorted {
                let cmp = $0.artist.localizedCaseInsensitiveCompare($1.artist)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .albumAsc:
            library = rawTracks.sorted {
                let cmp = $0.album.localizedCaseInsensitiveCompare($1.album)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .durationDesc:
            library = rawTracks.sorted { $0.durationMs > $1.durationMs }
        }
    }

    private func persistQueueDebounced(_ state: QueueState) {
        queuePersistTask?.cancel()
        queuePersistTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            await SoraStore.shared.saveQueue(items: state.queue, currentIndex: state.currentIndex)
            prefs.activeIndex = state.currentIndex
            await SoraStore.shared.savePreferences(prefs)
        }
    }

    private func savePrefsAsync() {
        let snapshot = prefs
        Task { await SoraStore.shared.savePreferences(snapshot) }
    }

    private func savePlaylistsAsync() {
        let snapshot = playlists
        Task { await SoraStore.shared.savePlaylists(snapshot) }
    }

    func showToast(_ message: String, canUndoQueue: Bool = false) {
        toastDismissTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            activeToast = SoraToastEvent(message, canUndoQueue: canUndoQueue)
        }
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) {
                activeToast = nil
            }
        }
    }
}
