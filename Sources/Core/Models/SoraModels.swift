import Foundation

struct TrackModel: Identifiable, Codable, Hashable, Equatable, Sendable {
    let id: String
    var title: String
    var artist: String
    var album: String = ""
    var durationMs: Int64 = 0
    var filePath: String = ""
    var coverPath: String = ""
    var format: String = ""
    var sampleRate: Int = 0
    var bitDepth: Int = 0
    var channels: Int = 2
    var folderName: String = ""
    var isFavorite: Bool = false
    var playCount: Int = 0
    var lastPlayedAtMs: Int64 = 0

    init(
        id: String,
        title: String,
        artist: String,
        album: String = "",
        durationMs: Int64 = 0,
        filePath: String = "",
        coverPath: String = "",
        format: String = "",
        sampleRate: Int = 0,
        bitDepth: Int = 0,
        channels: Int = 2,
        folderName: String = "",
        isFavorite: Bool = false,
        playCount: Int = 0,
        lastPlayedAtMs: Int64 = 0
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
        self.filePath = filePath
        self.coverPath = coverPath
        self.format = format
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.channels = channels
        self.folderName = folderName
        self.isFavorite = isFavorite
        self.playCount = playCount
        self.lastPlayedAtMs = lastPlayedAtMs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Untitled"
        artist = try c.decodeIfPresent(String.self, forKey: .artist) ?? "Unknown Artist"
        album = try c.decodeIfPresent(String.self, forKey: .album) ?? ""
        durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs) ?? 0
        filePath = try c.decodeIfPresent(String.self, forKey: .filePath) ?? ""
        coverPath = try c.decodeIfPresent(String.self, forKey: .coverPath) ?? ""
        format = try c.decodeIfPresent(String.self, forKey: .format) ?? ""
        sampleRate = try c.decodeIfPresent(Int.self, forKey: .sampleRate) ?? 0
        bitDepth = try c.decodeIfPresent(Int.self, forKey: .bitDepth) ?? 0
        channels = try c.decodeIfPresent(Int.self, forKey: .channels) ?? 2
        folderName = try c.decodeIfPresent(String.self, forKey: .folderName) ?? ""
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        playCount = try c.decodeIfPresent(Int.self, forKey: .playCount) ?? 0
        lastPlayedAtMs = try c.decodeIfPresent(Int64.self, forKey: .lastPlayedAtMs) ?? 0
    }

    var isHiRes: Bool {
        sampleRate > 48_000 || bitDepth >= 24 || ["flac", "wav", "alac", "aiff", "aif", "dsf", "dff", "wv"].contains(format.lowercased())
    }
}

struct QueueItem: Identifiable, Codable, Hashable, Equatable, Sendable {
    let instanceId: String
    var track: TrackModel
    var isUserQueued: Bool = false
    var origIndex: Int = 0

    var id: String { instanceId }
}

enum RepeatMode: String, Codable, CaseIterable, Sendable {
    case off
    case all
    case one

    func next() -> RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }
}

enum ShuffleMode: String, Codable, CaseIterable, Sendable {
    case off
    case on

    func toggled() -> ShuffleMode {
        self == .off ? .on : .off
    }
}

struct QueueState: Equatable, Sendable {
    var originalQueue: [TrackModel] = []
    var queue: [QueueItem] = []
    var currentIndex: Int = 0
    var shuffleMode: ShuffleMode = .off
    var repeatMode: RepeatMode = .off

    var activeItem: QueueItem? {
        guard !queue.isEmpty else { return nil }
        if queue.indices.contains(currentIndex) {
            return queue[currentIndex]
        }
        return queue.first
    }

    var activeTrack: TrackModel? {
        activeItem?.track
    }

    var userQueuedCount: Int {
        guard !queue.isEmpty, currentIndex + 1 < queue.count else { return 0 }
        return queue[(currentIndex + 1)...].filter { $0.isUserQueued }.count
    }

    var upcomingItems: [QueueItem] {
        guard !queue.isEmpty, currentIndex + 1 < queue.count else { return [] }
        return Array(queue[(currentIndex + 1)...])
    }
}

struct AudioDiagnostics: Equatable, Sendable {
    var confidenceLevel: String = "UNKNOWN"
    var confidenceReason: String = ""
    var sourceSampleRate: Int = 0
    var sourceBitDepth: Int = 0
    var sourceChannels: Int = 0
    var runtimeSampleRate: Int = 0
    var runtimeEncoding: String = "PCM_FLOAT32"
    var runtimeChannels: Int = 0
    var routeName: String = "Built-in Speaker"
    var routeType: String = "INTERNAL"
    var directPlaybackSupported: Bool = false
    var ioBufferDurationMs: Double = 0
    var warnings: [String] = []
}

struct PlaybackUiState: Equatable, Sendable {
    var isPlaying: Bool = false
    var positionMs: Int64 = 0
    var durationMs: Int64 = 0
    var isBitPerfect: Bool = false
    var usbDacConnected: Bool = false
    var volume: Float = 0.75
    var diagnostics: AudioDiagnostics? = nil
    var sleepTimerRemainingMs: Int64? = nil
}

struct LyricsLine: Identifiable, Codable, Equatable, Sendable {
    let timeMs: Int64
    let text: String

    var id: String { "\(timeMs)_\(text)" }
}

struct LyricsData: Codable, Equatable, Sendable {
    var plain: String? = nil
    var synced: [LyricsLine] = []
    var source: String = ""

    var isEmpty: Bool {
        synced.isEmpty && (plain?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }
}

enum HapticIntensity: String, Codable, CaseIterable, Sendable {
    case off
    case light
    case strong

    var label: String {
        switch self {
        case .off: return "Off"
        case .light: return "Light"
        case .strong: return "Strong"
        }
    }
}

enum SoraThemeMode: String, Codable, CaseIterable, Sendable {
    case light
    case dark
    case system

    var label: String {
        switch self {
        case .light: return "Alabaster"
        case .dark: return "Obsidian"
        case .system: return "System"
        }
    }
}

enum LibraryTab: String, CaseIterable, Identifiable, Sendable {
    case cards = "Cards"
    case tracks = "Tracks"
    case favorites = "Favorites"
    case albums = "Albums"
    case artists = "Artists"
    case folders = "Folders"
    case playlists = "Playlists"

    var id: String { rawValue }
    var label: String { rawValue }
}

enum SortOrder: String, Codable, CaseIterable, Identifiable, Sendable {
    case titleAsc = "title_asc"
    case artistAsc = "artist_asc"
    case albumAsc = "album_asc"
    case durationDesc = "duration_desc"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .titleAsc: return "Title A–Z"
        case .artistAsc: return "Artist A–Z"
        case .albumAsc: return "Album A–Z"
        case .durationDesc: return "Longest"
        }
    }
}

struct EqPreset: Identifiable, Equatable, Sendable {
    let name: String
    /// 10-band gains matching Sora's DSP frequencies: 31, 62, 125, 250, 500, 1k, 2k, 4k, 8k, 16k Hz
    let gains10: [Float]

    var id: String { name }

    static let bandFrequencies10: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let bandLabels10: [String] = ["31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
    static let bandLabels5: [String] = ["60", "230", "910", "3.6k", "14k"]

    static let presets: [EqPreset] = [
        EqPreset(name: "Harman Target", gains10: [4.5, 4.5, 1.0, 1.0, 0.0, 0.0, 1.5, 1.5, 3.0, 3.0]),
        EqPreset(name: "V-Shape", gains10: [5.0, 5.0, 2.0, 2.0, -1.5, -1.5, 3.0, 3.0, 4.0, 4.0]),
        EqPreset(name: "Vocal Presence", gains10: [-1.0, -1.0, 1.5, 1.5, 3.5, 3.5, 1.0, 1.0, -1.0, -1.0]),
        EqPreset(name: "Warm Analog", gains10: [2.5, 2.5, 3.0, 3.0, 1.0, 1.0, -1.5, -1.5, -3.0, -3.0]),
        EqPreset(name: "Classical", gains10: [1.0, 1.0, 0.0, 0.0, 1.5, 1.5, 2.0, 2.0, 1.0, 1.0]),
        EqPreset(name: "Reference Flat", gains10: Array(repeating: 0.0, count: 10))
    ]
}

struct PlaylistModel: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var trackIds: [String]
    var createdAtMs: Int64

    var trackCount: Int { trackIds.count }
}

struct UserPreferences: Codable, Equatable, Sendable {
    static let currentMetadataSchemaVersion = 2

    var folderBookmark: Data? = nil
    var isBitPerfect: Bool = false
    var shuffleMode: ShuffleMode = .off
    var repeatMode: RepeatMode = .off
    var hapticIntensity: HapticIntensity = .strong
    var themeMode: SoraThemeMode = .light
    var sortOrder: SortOrder = .titleAsc
    var eqGains10: [Float] = Array(repeating: 0.0, count: 10)
    var eqTenBandMode: Bool = false
    var preampDb: Float = 0.0
    var stereoWidth: Float = 1.0
    var activeIndex: Int = 0
    var lastPositionMs: Int64 = 0
    var volume: Float = 0.75
    var metadataSchemaVersion: Int = 0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        folderBookmark = try c.decodeIfPresent(Data.self, forKey: .folderBookmark)
        isBitPerfect = try c.decodeIfPresent(Bool.self, forKey: .isBitPerfect) ?? false
        shuffleMode = try c.decodeIfPresent(ShuffleMode.self, forKey: .shuffleMode) ?? .off
        repeatMode = try c.decodeIfPresent(RepeatMode.self, forKey: .repeatMode) ?? .off
        hapticIntensity = try c.decodeIfPresent(HapticIntensity.self, forKey: .hapticIntensity) ?? .strong
        themeMode = try c.decodeIfPresent(SoraThemeMode.self, forKey: .themeMode) ?? .light
        sortOrder = try c.decodeIfPresent(SortOrder.self, forKey: .sortOrder) ?? .titleAsc
        eqGains10 = try c.decodeIfPresent([Float].self, forKey: .eqGains10) ?? Array(repeating: 0.0, count: 10)
        eqTenBandMode = try c.decodeIfPresent(Bool.self, forKey: .eqTenBandMode) ?? false
        preampDb = try c.decodeIfPresent(Float.self, forKey: .preampDb) ?? 0.0
        stereoWidth = try c.decodeIfPresent(Float.self, forKey: .stereoWidth) ?? 1.0
        activeIndex = try c.decodeIfPresent(Int.self, forKey: .activeIndex) ?? 0
        lastPositionMs = try c.decodeIfPresent(Int64.self, forKey: .lastPositionMs) ?? 0
        volume = try c.decodeIfPresent(Float.self, forKey: .volume) ?? 0.75
        metadataSchemaVersion = try c.decodeIfPresent(Int.self, forKey: .metadataSchemaVersion) ?? 0
    }
}

struct SoraToastEvent: Identifiable, Equatable, Sendable {
    let id = UUID()
    let message: String
    let canUndoQueue: Bool

    init(_ message: String, canUndoQueue: Bool = false) {
        self.message = message
        self.canUndoQueue = canUndoQueue
    }
}
