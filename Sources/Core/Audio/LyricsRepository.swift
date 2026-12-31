import Foundation

/// Offline-first Lyrics Repository:
///  1. Persistent offline cache (`SoraStore`)
///  2. Local sidecar `.lrc` file alongside the audio file
///  3. `lrclib.net` API (exact -> sanitized -> search) with automatic offline caching
enum LyricsRepository {

    private static let userAgent = "SoraNativePlayer/2.0 (iOS)"

    static func getLyrics(for track: TrackModel) async -> LyricsData {
        let key = "\(track.artist.lowercased())|\(track.title.lowercased())"

        // 1. Offline cache
        if let cached = await SoraStore.shared.loadCachedLyrics(key: key), !cached.isEmpty {
            return cached
        }

        // 2. Sidecar .lrc next to audio file
        if let rawLrc = findSidecarLrc(filePath: track.filePath) {
            let synced = parseLrc(rawLrc)
            let data = synced.isEmpty
                ? LyricsData(plain: rawLrc, synced: [], source: "Local .lrc")
                : LyricsData(plain: nil, synced: synced, source: "Local .lrc")
            await SoraStore.shared.saveCachedLyrics(key: key, data: data)
            return data
        }

        // 2b. Embedded lyrics inside FLAC Vorbis comments / ID3v2 USLT
        if !track.filePath.isEmpty {
            let url = URL(fileURLWithPath: track.filePath)
            let embedded = await Task.detached(priority: .utility) {
                AudioMetadataParser.parse(url: url).lyrics
            }.value
            if let raw = embedded?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                let synced = parseLrc(raw)
                let data = synced.isEmpty
                    ? LyricsData(plain: raw, synced: [], source: "Embedded")
                    : LyricsData(plain: nil, synced: synced, source: "Embedded")
                await SoraStore.shared.saveCachedLyrics(key: key, data: data)
                return data
            }
        }

        // 3. lrclib.net lookup
        let fetched = await fetchFromLrcLib(artist: track.artist, title: track.title, durationMs: track.durationMs)
        if !fetched.isEmpty {
            await SoraStore.shared.saveCachedLyrics(key: key, data: fetched)
        }
        return fetched
    }

    private static func findSidecarLrc(filePath: String) -> String? {
        guard !filePath.isEmpty else { return nil }
        let url = URL(fileURLWithPath: filePath)
        let lrcURL = url.deletingPathExtension().appendingPathExtension("lrc")
        guard FileManager.default.fileExists(atPath: lrcURL.path),
              let text = try? String(contentsOf: lrcURL, encoding: .utf8),
              !text.isEmpty else {
            return nil
        }
        return text
    }

    private struct LrcLibResponse: Decodable {
        let plainLyrics: String?
        let syncedLyrics: String?
        let duration: Double?
    }

    private static func fetchFromLrcLib(artist: String, title: String, durationMs: Int64) async -> LyricsData {
        let durSec = Int((durationMs > 0 ? durationMs : 165_000) / 1000)

        if let exact = await queryDirect(artist: artist, title: title, durSec: durSec) {
            return exact
        }

        let cleanTitle = sanitizeTitle(title)
        let cleanArtist = sanitizeArtist(artist)
        if cleanTitle != title || cleanArtist != artist {
            if let sanitized = await queryDirect(artist: cleanArtist, title: cleanTitle, durSec: durSec) {
                return sanitized
            }
        }

        return await querySearch(artist: cleanArtist, title: cleanTitle, durSec: durSec) ?? LyricsData()
    }

    private static func queryDirect(artist: String, title: String, durSec: Int) async -> LyricsData? {
        var comps = URLComponents(string: "https://lrclib.net/api/get")
        comps?.queryItems = [
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "duration", value: "\(durSec)")
        ]
        guard let url = comps?.url, let data = await httpGet(url: url),
              let decoded = try? JSONDecoder().decode(LrcLibResponse.self, from: data) else {
            return nil
        }
        return toLyricsData(decoded)
    }

    private static func querySearch(artist: String, title: String, durSec: Int) async -> LyricsData? {
        var comps = URLComponents(string: "https://lrclib.net/api/search")
        comps?.queryItems = [
            URLQueryItem(name: "q", value: "\(artist) \(title)")
        ]
        guard let url = comps?.url, let data = await httpGet(url: url),
              let list = try? JSONDecoder().decode([LrcLibResponse].self, from: data),
              !list.isEmpty else {
            return nil
        }

        if let best = list.first(where: { item in
            let hasSynced = !(item.syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let d = item.duration ?? -1
            return hasSynced && d > 0 && abs(d - Double(durSec)) < 10.0
        }) {
            return toLyricsData(best)
        }

        if let fallback = list.first(where: { item in
            let hasSynced = !(item.syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let hasPlain = !(item.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            return hasSynced || hasPlain
        }) {
            return toLyricsData(fallback)
        }
        return nil
    }

    private static func toLyricsData(_ resp: LrcLibResponse) -> LyricsData? {
        let syncedRaw = resp.syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines)
        let plainRaw = resp.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines)
        let synced = (syncedRaw?.isEmpty == false) ? parseLrc(syncedRaw!) : []
        let plain = (plainRaw?.isEmpty == false) ? plainRaw : nil
        guard !synced.isEmpty || plain != nil else { return nil }
        return LyricsData(plain: plain, synced: synced, source: "LRCLIB")
    }

    private static func httpGet(url: URL) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 6.0)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return data
        } catch {
            return nil
        }
    }

    private static func sanitizeTitle(_ title: String) -> String {
        var out = title.replacingOccurrences(of: #"[(\[{].*?[)\]}]"#, with: "", options: .regularExpression)
        out = out.replacingOccurrences(
            of: #"-\s*(live|remastered|remaster|bonus track|edit|mix).*"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func sanitizeArtist(_ artist: String) -> String {
        var out = artist.replacingOccurrences(of: #",.*$"#, with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: #"feat\..*"#, with: "", options: [.regularExpression, .caseInsensitive])
        out = out.replacingOccurrences(of: #"ft\..*"#, with: "", options: [.regularExpression, .caseInsensitive])
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseLrc(_ lrc: String) -> [LyricsLine] {
        guard let regex = try? NSRegularExpression(pattern: #"\[(\d+):(\d+)[.:](\d+)\]"#) else {
            return []
        }
        var lines: [LyricsLine] = []
        for rawLine in lrc.components(separatedBy: .newlines) {
            let nsLine = rawLine as NSString
            let range = NSRange(location: 0, length: nsLine.length)
            let matches = regex.matches(in: rawLine, range: range)
            guard !matches.isEmpty else { continue }

            let cleanedText = regex.stringByReplacingMatches(in: rawLine, range: range, withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanedText.isEmpty else { continue }

            for m in matches {
                guard m.numberOfRanges >= 4 else { continue }
                let minVal = Int64(nsLine.substring(with: m.range(at: 1))) ?? 0
                let secVal = Int64(nsLine.substring(with: m.range(at: 2))) ?? 0
                let fracStr = nsLine.substring(with: m.range(at: 3))
                let fracMs: Int64
                switch fracStr.count {
                case 1: fracMs = (Int64(fracStr) ?? 0) * 100
                case 2: fracMs = (Int64(fracStr) ?? 0) * 10
                default: fracMs = Int64(String(fracStr.prefix(3))) ?? 0
                }
                lines.append(LyricsLine(timeMs: minVal * 60_000 + secVal * 1000 + fracMs, text: cleanedText))
            }
        }
        return lines.sorted { $0.timeMs < $1.timeMs }
    }
}
