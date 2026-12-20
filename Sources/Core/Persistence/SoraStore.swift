import Foundation
import CryptoKit

/// Atomic, zero-dependency local persistence store in Application Support/Sora/.
/// Stores library metadata, queue state, playlists, preferences, lyrics cache, and cover art files.
actor SoraStore {
    static let shared = SoraStore()

    private let baseDir: URL
    private let coversDir: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("Sora", isDirectory: true)
        let covers = dir.appendingPathComponent("covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: covers, withIntermediateDirectories: true)
        self.baseDir = dir
        self.coversDir = covers
    }

    nonisolated static func coverFileURL(for key: String) -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let covers = appSupport
            .appendingPathComponent("Sora", isDirectory: true)
            .appendingPathComponent("covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: covers, withIntermediateDirectories: true)
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return covers.appendingPathComponent("cover_\(hex).jpg")
    }

    nonisolated static func localMusicDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        return docs
    }

    // MARK: - Tracks
    func loadTracks() -> [TrackModel] {
        read([TrackModel].self, file: "library.json") ?? []
    }

    func saveTracks(_ tracks: [TrackModel]) {
        write(tracks, file: "library.json")
    }

    // MARK: - Queue
    struct SavedQueuePayload: Codable {
        var items: [QueueItem]
        var currentIndex: Int
    }

    func loadQueue() -> SavedQueuePayload? {
        read(SavedQueuePayload.self, file: "queue.json")
    }

    func saveQueue(items: [QueueItem], currentIndex: Int) {
        write(SavedQueuePayload(items: items, currentIndex: currentIndex), file: "queue.json")
    }

    // MARK: - Playlists
    func loadPlaylists() -> [PlaylistModel] {
        read([PlaylistModel].self, file: "playlists.json") ?? []
    }

    func savePlaylists(_ playlists: [PlaylistModel]) {
        write(playlists, file: "playlists.json")
    }

    // MARK: - Preferences
    func loadPreferences() -> UserPreferences {
        read(UserPreferences.self, file: "prefs.json") ?? UserPreferences()
    }

    func savePreferences(_ prefs: UserPreferences) {
        write(prefs, file: "prefs.json")
    }

    // MARK: - Lyrics Cache
    func loadCachedLyrics(key: String) -> LyricsData? {
        let map = read([String: LyricsData].self, file: "lyrics_cache.json") ?? [:]
        return map[key]
    }

    func saveCachedLyrics(key: String, data: LyricsData) {
        var map = read([String: LyricsData].self, file: "lyrics_cache.json") ?? [:]
        map[key] = data
        write(map, file: "lyrics_cache.json")
    }

    // MARK: - Atomic Helpers
    private func read<T: Decodable>(_ type: T.Type, file: String) -> T? {
        let url = baseDir.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    private func write<T: Encodable>(_ value: T, file: String) {
        let url = baseDir.appendingPathComponent(file)
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
