import Foundation
import AVFoundation
import CoreMedia
import CryptoKit
import UIKit

/// Native iOS incremental library scanner supporting:
///  1. User-selected iOS Files folders (security-scoped bookmarks)
///  2. Sora's local Documents folder ("On My iPhone -> Sora" in the iOS Files app)
///  3. Any audio container format (FLAC, ALAC, WAV, AIFF, MP3, M4A, AAC, CAF, MP4, MOV, AC3, OGG, Opus, MKA, etc.)
///     including magic-byte sniffing for files with missing or non-standard extensions!
///
/// Metadata & Artwork pipeline:
///  1. Native binary parser (`AudioMetadataParser`) — FLAC Vorbis/Picture, MP4/M4A/ALAC `ilst`/`covr`,
///     ID3v2.2/2.3/2.4 (`TIT2`/`TPE1`/`TALB`/`APIC`/`USLT`), WAV `LIST/INFO`/`ID3 `, AIFF `ID3 `, OGG/Opus.
///  2. `AVURLAsset` (`commonMetadata` + ALL `availableMetadataFormats` + `commonKey` fallback).
///  3. Smart filename fallback (`01 - Artist - Title` -> clean title & artist).
///  4. Normalized local-cached folder cover art + sibling-album cover sharing so covers always display across
///     vinyl, Explore, Player, Queue, Lyrics, and Lock Screen.
enum LibraryScanner {

    static let audioExtensions: Set<String> = [
        // CoreAudio & AVFoundation native lossless + lossy
        "flac", "alac", "wav", "wave", "aiff", "aif", "aifc",
        "mp3", "aac", "adts", "m4a", "m4b", "m4r", "m4p", "caf",
        "mp4", "mov", "m4v", "3gp", "3g2", "ac3", "eac3", "amr", "au", "snd",
        // Extended containers (parsed for full metadata/covers & played via compatibility path where supported)
        "ogg", "oga", "opus", "spx", "webm", "mka", "wma", "wv", "ape", "dsf", "dff"
    ]

    private static let folderCoverNames: [String] = [
        "cover.jpg", "folder.jpg", "album.jpg", "front.jpg", "artwork.jpg", "art.jpg",
        "cover.png", "folder.png", "album.png", "front.png", "artwork.png", "art.png",
        "cover.jpeg", "folder.jpeg", "album.jpeg", "front.jpeg", "cover.webp"
    ]

    struct ImportResult: Sendable {
        let imported: [URL]
        let skippedNonAudio: Int
        let skippedArchives: Int
        let failed: Int
    }

    static func isSupportedAudioFile(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if audioExtensions.contains(ext) { return true }
        return AudioMetadataParser.detectAudioFormat(at: url) != nil
    }

    static func scanDirectories(
        roots: [URL],
        existingTracks: [TrackModel]
    ) async -> [TrackModel] {
        let existingByPath = Dictionary(uniqueKeysWithValues: existingTracks.map { ($0.filePath, $0) })
        var audioURLs: [URL] = []
        var seenPaths = Set<String>()

        for root in roots {
            let found = enumerateAudioFiles(in: root)
            for url in found {
                let path = url.standardizedFileURL.path
                if seenPaths.insert(path).inserted {
                    audioURLs.append(url)
                }
            }
        }

        guard !audioURLs.isEmpty else { return [] }

        var results = await extractBatch(urls: audioURLs, existingByPath: existingByPath, forceReextractMissing: false)

        // Retain any previously-known track whose file is STILL readable on disk
        // (protects against transient iCloud/FileProvider glitches dropping tracks!)
        let scannedPaths = Set(results.map(\.filePath))
        for old in existingTracks where !scannedPaths.contains(old.filePath) {
            if !old.filePath.isEmpty && FileManager.default.fileExists(atPath: old.filePath) {
                results.append(old)
            }
        }

        return propagateAlbumCovers(results)
    }

    /// Self-healing pass for tracks already saved in `library.json`.
    /// When `forceAll == true` (one-time upgrade from older metadata schema), re-parses every
    /// readable track with the native binary parser while preserving favorites, play count & IDs.
    static func healMissingMetadata(tracks: [TrackModel], forceAll: Bool = false) async -> [TrackModel] {
        let targets = forceAll ? tracks : tracks.filter { needsEnrichment($0) }
        guard !targets.isEmpty else { return tracks }

        let existingByPath = Dictionary(uniqueKeysWithValues: tracks.map { ($0.filePath, $0) })
        let urls = targets.compactMap { t -> URL? in
            guard !t.filePath.isEmpty, FileManager.default.fileExists(atPath: t.filePath) else { return nil }
            return URL(fileURLWithPath: t.filePath)
        }
        guard !urls.isEmpty else { return tracks }

        let healed = await extractBatch(urls: urls, existingByPath: existingByPath, forceReextractMissing: true)
        let healedById = Dictionary(uniqueKeysWithValues: healed.map { ($0.id, $0) })
        let merged = tracks.map { healedById[$0.id] ?? $0 }
        return propagateAlbumCovers(merged)
    }

    static func needsEnrichment(_ track: TrackModel) -> Bool {
        let coverMissing = track.coverPath.isEmpty || !FileManager.default.fileExists(atPath: track.coverPath)
        return coverMissing || track.artist == "Unknown Artist" || track.durationMs <= 0 || track.sampleRate == 0
    }

    static func importAudioFiles(_ sourceURLs: [URL]) -> ImportResult {
        let fm = FileManager.default
        let destRoot = SoraStore.localMusicDirectory()
        var copied: [URL] = []
        var skippedNonAudio = 0
        var skippedArchives = 0
        var failed = 0

        for src in sourceURLs {
            let accessed = src.startAccessingSecurityScopedResource()
            defer { if accessed { src.stopAccessingSecurityScopedResource() } }

            let rawExt = src.pathExtension.lowercased()
            if ["zip", "rar", "7z", "tar", "gz"].contains(rawExt) {
                skippedArchives += 1
                continue
            }

            // Accept known audio extensions OR sniff magic bytes for extensionless/misnamed audio files
            let resolvedExt: String
            if audioExtensions.contains(rawExt) {
                resolvedExt = rawExt
            } else if let sniffed = AudioMetadataParser.detectAudioFormat(at: src) {
                resolvedExt = sniffed
            } else {
                skippedNonAudio += 1
                continue
            }

            // Avoid copying a file onto itself if it already lives in Sora's Documents folder
            if src.standardizedFileURL.deletingLastPathComponent().path == destRoot.standardizedFileURL.path && rawExt == resolvedExt {
                copied.append(src)
                continue
            }

            let baseName = rawExt.isEmpty ? src.lastPathComponent : src.deletingPathExtension().lastPathComponent
            let cleanBase = baseName.isEmpty ? "Imported_Track" : baseName
            let targetFileName = "\(cleanBase).\(resolvedExt)"
            var dest = destRoot.appendingPathComponent(targetFileName)
            var counter = 2

            let srcSize = (try? fm.attributesOfItem(atPath: src.path)[.size] as? Int64) ?? -1
            while fm.fileExists(atPath: dest.path) {
                let dstSize = (try? fm.attributesOfItem(atPath: dest.path)[.size] as? Int64) ?? -2
                if srcSize > 0 && srcSize == dstSize {
                    copied.append(dest)
                    dest = URL(fileURLWithPath: "")
                    break
                }
                dest = destRoot.appendingPathComponent("\(cleanBase) (\(counter)).\(resolvedExt)")
                counter += 1
            }
            if dest.path.isEmpty { continue }

            var copyErr: NSError?
            var coordErr: NSError?
            let coordinator = NSFileCoordinator(filePresenter: nil)
            coordinator.coordinate(readingItemAt: src, options: .withoutChanges, error: &coordErr) { coordinatedURL in
                do {
                    try fm.copyItem(at: coordinatedURL, to: dest)
                    copied.append(dest)
                } catch {
                    copyErr = error as NSError
                }
            }
            if let err = copyErr ?? coordErr {
                failed += 1
                SoraCrashLogger.logRuntimeIssue(context: "LibraryScanner.import", message: "\(src.lastPathComponent): \(err.localizedDescription)")
            }
        }
        return ImportResult(
            imported: copied,
            skippedNonAudio: skippedNonAudio,
            skippedArchives: skippedArchives,
            failed: failed
        )
    }

    // MARK: - Bounded Concurrent Batch Extraction

    private static func extractBatch(
        urls: [URL],
        existingByPath: [String: TrackModel],
        forceReextractMissing: Bool
    ) async -> [TrackModel] {
        var results = Array<TrackModel?>(repeating: nil, count: urls.count)
        let batchSize = 6

        var start = 0
        while start < urls.count {
            let end = min(urls.count, start + batchSize)
            await withTaskGroup(of: (Int, TrackModel).self) { group in
                for idx in start..<end {
                    let url = urls[idx]
                    let path = url.standardizedFileURL.path
                    let old = existingByPath[path]

                    if !forceReextractMissing,
                       let old,
                       !needsEnrichment(old) {
                        results[idx] = old
                        continue
                    }

                    group.addTask {
                        let extracted = await extractMetadata(for: url, previous: old)
                        return (idx, extracted)
                    }
                }
                for await (idx, model) in group {
                    results[idx] = model
                }
            }
            start = end
        }

        return results.compactMap { $0 }
    }

    private static func enumerateAudioFiles(in root: URL) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .ubiquitousItemDownloadingStatusKey],
            options: [.skipsPackageDescendants],
            errorHandler: { url, err in
                SoraCrashLogger.logRuntimeIssue(context: "LibraryScanner.enum", message: "\(url.lastPathComponent): \(err.localizedDescription)")
                return true
            }
        ) else {
            return []
        }

        var files: [URL] = []
        while let item = enumerator.nextObject() as? URL {
            let name = item.lastPathComponent
            // Trigger background iCloud download for evicted `.song.flac.icloud` placeholders
            if name.hasPrefix(".") && name.hasSuffix(".icloud") {
                let innerName = String(name.dropFirst().dropLast(".icloud".count))
                let innerExt = (innerName as NSString).pathExtension.lowercased()
                if audioExtensions.contains(innerExt) {
                    try? fm.startDownloadingUbiquitousItem(at: item)
                }
                continue
            }
            if name.hasPrefix(".") { continue }

            let ext = item.pathExtension.lowercased()
            if audioExtensions.contains(ext) {
                if let vals = try? item.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
                   vals.ubiquitousItemDownloadingStatus == .notDownloaded {
                    try? fm.startDownloadingUbiquitousItem(at: item)
                }
                files.append(item)
            } else if ext.isEmpty {
                let vals = try? item.resourceValues(forKeys: [.isRegularFileKey])
                if vals?.isRegularFile == true, AudioMetadataParser.detectAudioFormat(at: item) != nil {
                    files.append(item)
                }
            }
        }
        return files
    }

    // MARK: - Unified Binary + AVFoundation Metadata Extraction

    private static func extractMetadata(for url: URL, previous: TrackModel?) async -> TrackModel {
        let path = url.standardizedFileURL.path
        let rawExt = url.pathExtension.lowercased()
        let ext = rawExt.isEmpty ? (AudioMetadataParser.detectAudioFormat(at: url) ?? "audio") : rawExt
        let rawBaseName = rawExt.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        let folderName = url.deletingLastPathComponent().lastPathComponent
        let stableId = previous?.id ?? stableTrackId(for: path)

        // 1. Native binary header parse (FLAC Vorbis/Picture, MP4/M4A/ALAC ilst/covr, ID3v2/v1, WAV RIFF/ID3, AIFF, OGG/Opus)
        let binary = AudioMetadataParser.parse(url: url)

        var title = binary.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var artist = binary.artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var album = binary.album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var durationMs: Int64 = binary.durationMs > 0 ? binary.durationMs : (previous?.durationMs ?? 0)
        var sampleRate: Int = binary.sampleRate > 0 ? binary.sampleRate : (previous?.sampleRate ?? 0)
        var bitDepth: Int = binary.bitDepth > 0 ? binary.bitDepth : (previous?.bitDepth ?? 0)
        var channels: Int = binary.channels > 0 ? binary.channels : (previous?.channels ?? 0)

        // Prefer freshly extracted embedded artwork over stale/external paths
        let cacheURL = SoraStore.coverFileURL(for: path)
        var coverPath = ""
        if let binArt = binary.artworkData, !binArt.isEmpty,
           let saved = saveNormalizedCover(binArt, to: cacheURL) {
            coverPath = saved
        } else if FileManager.default.fileExists(atPath: cacheURL.path) {
            coverPath = cacheURL.path
        } else if let prevCover = previous?.coverPath,
                  !prevCover.isEmpty,
                  FileManager.default.fileExists(atPath: prevCover) {
            coverPath = prevCover
        }

        // 2. AVURLAsset pass (fills MP4/M4A/ALAC/AAC/CAF/MOV tags, duration, artwork & format telemetry)
        let asset = AVURLAsset(url: url)
        if durationMs <= 0 {
            if let cmDur = try? await asset.load(.duration) {
                let sec = CMTimeGetSeconds(cmDur)
                if sec.isFinite && sec > 0 {
                    durationMs = Int64(sec * 1000.0)
                }
            }
        }

        if title.isEmpty || artist.isEmpty || album.isEmpty || coverPath.isEmpty {
            var allItems: [AVMetadataItem] = (try? await asset.load(.commonMetadata)) ?? []
            if let formats = try? await asset.load(.availableMetadataFormats) {
                for fmt in formats {
                    if let fmtItems = try? await asset.loadMetadata(for: fmt) {
                        allItems.append(contentsOf: fmtItems)
                    }
                }
            }

            if title.isEmpty {
                title = await firstStringMetadata(
                    from: allItems,
                    identifiers: [.commonIdentifierTitle, .id3MetadataTitleDescription, .iTunesMetadataSongName, .quickTimeMetadataTitle],
                    commonKey: .commonKeyTitle
                ) ?? ""
            }
            if artist.isEmpty {
                artist = await firstStringMetadata(
                    from: allItems,
                    identifiers: [.commonIdentifierArtist, .id3MetadataLeadPerformer, .iTunesMetadataArtist, .iTunesMetadataAlbumArtist, .quickTimeMetadataArtist],
                    commonKey: .commonKeyArtist
                ) ?? ""
            }
            if album.isEmpty {
                album = await firstStringMetadata(
                    from: allItems,
                    identifiers: [.commonIdentifierAlbumName, .id3MetadataAlbumTitle, .iTunesMetadataAlbum, .quickTimeMetadataAlbum],
                    commonKey: .commonKeyAlbumName
                ) ?? ""
            }
            if coverPath.isEmpty {
                if let artData = await firstArtworkData(from: allItems),
                   let saved = saveNormalizedCover(artData, to: cacheURL) {
                    coverPath = saved
                }
            }
        }

        // 3. Smart filename fallback when file has no embedded title/artist tags
        let parsedName = AudioMetadataParser.parseFilenameFallback(rawBaseName)
        if title.isEmpty {
            title = parsedName.title
        }
        if artist.isEmpty {
            artist = parsedName.artist ?? "Unknown Artist"
        }

        // 4. Folder cover art fallback (`cover.jpg`, `folder.jpg`, `front.jpg`, or album folder image)
        // Normalized & cached into Sora's sandbox so it never breaks if external permissions change.
        if coverPath.isEmpty || !FileManager.default.fileExists(atPath: coverPath) {
            coverPath = findAndCacheFolderCoverArt(for: url) ?? ""
        }

        // 5. Exact Audio Format Telemetry fallback
        if sampleRate == 0 || channels == 0 || bitDepth == 0 {
            if let audioTracks = try? await asset.loadTracks(withMediaType: .audio),
               let first = audioTracks.first,
               let descs = try? await first.load(.formatDescriptions),
               let desc = descs.first,
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                if sampleRate == 0 && asbd.mSampleRate > 0 {
                    sampleRate = Int(asbd.mSampleRate.rounded())
                }
                if channels == 0 && asbd.mChannelsPerFrame > 0 {
                    channels = max(1, Int(asbd.mChannelsPerFrame))
                }
                if bitDepth == 0 && asbd.mBitsPerChannel > 0 {
                    bitDepth = Int(asbd.mBitsPerChannel)
                }
            }
            if sampleRate == 0 || bitDepth == 0 {
                if let audioFile = try? AVAudioFile(forReading: url) {
                    if sampleRate == 0 && audioFile.fileFormat.sampleRate > 0 {
                        sampleRate = Int(audioFile.fileFormat.sampleRate.rounded())
                    }
                    if channels == 0 && audioFile.fileFormat.channelCount > 0 {
                        channels = Int(audioFile.fileFormat.channelCount)
                    }
                    if bitDepth == 0,
                       let bd = audioFile.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int,
                       bd > 0 {
                        bitDepth = bd
                    }
                }
            }
        }
        if channels == 0 { channels = 2 }
        if bitDepth == 0 {
            bitDepth = (["flac", "wav", "aiff", "aif", "alac"].contains(ext) && sampleRate > 48_000) ? 24 : 16
        }

        return TrackModel(
            id: stableId,
            title: title,
            artist: artist,
            album: album,
            durationMs: durationMs,
            filePath: path,
            coverPath: coverPath,
            format: ext,
            sampleRate: sampleRate,
            bitDepth: bitDepth,
            channels: channels,
            folderName: folderName,
            isFavorite: previous?.isFavorite ?? false,
            playCount: previous?.playCount ?? 0,
            lastPlayedAtMs: previous?.lastPlayedAtMs ?? 0
        )
    }

    private static func firstStringMetadata(
        from items: [AVMetadataItem],
        identifiers: [AVMetadataIdentifier],
        commonKey: AVMetadataKey
    ) async -> String? {
        for identifier in identifiers {
            let matches = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier)
            for m in matches {
                if let val = try? await m.load(.stringValue) {
                    let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
            }
        }
        for m in items where m.commonKey == commonKey {
            if let val = try? await m.load(.stringValue) {
                let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    private static func firstArtworkData(from items: [AVMetadataItem]) async -> Data? {
        let artIds: [AVMetadataIdentifier] = [
            .commonIdentifierArtwork,
            .id3MetadataAttachedPicture,
            .iTunesMetadataCoverArt,
            .quickTimeMetadataArtwork
        ]
        for identifier in artIds {
            let matches = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier)
            for m in matches {
                if let found = await extractImageBytes(from: m) { return found }
            }
        }
        for m in items where m.commonKey == .commonKeyArtwork {
            if let found = await extractImageBytes(from: m) { return found }
        }
        return nil
    }

    private static func extractImageBytes(from item: AVMetadataItem) async -> Data? {
        if let data = try? await item.load(.dataValue), data.count > 32 {
            return data
        }
        if let val = try? await item.load(.value) {
            if let data = val as? Data, data.count > 32 {
                return data
            }
            if let dict = val as? [String: Any], let data = dict["data"] as? Data, data.count > 32 {
                return data
            }
        }
        return nil
    }

    /// Shares cover art among tracks belonging to the same album (or same non-root subfolder)
    /// when some tracks in an album have embedded art and sibling tracks do not.
    private static func propagateAlbumCovers(_ tracks: [TrackModel]) -> [TrackModel] {
        var coverByAlbum: [String: String] = [:]
        var coverByDir: [String: String] = [:]
        let docsPath = SoraStore.localMusicDirectory().standardizedFileURL.path

        for t in tracks where !t.coverPath.isEmpty && FileManager.default.fileExists(atPath: t.coverPath) {
            let albKey = t.album.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !albKey.isEmpty && coverByAlbum[albKey] == nil {
                coverByAlbum[albKey] = t.coverPath
            }
            let parentDir = URL(fileURLWithPath: t.filePath).deletingLastPathComponent().standardizedFileURL.path
            if parentDir != docsPath && coverByDir[parentDir] == nil {
                coverByDir[parentDir] = t.coverPath
            }
        }

        return tracks.map { t in
            guard t.coverPath.isEmpty || !FileManager.default.fileExists(atPath: t.coverPath) else { return t }
            let albKey = t.album.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let parentDir = URL(fileURLWithPath: t.filePath).deletingLastPathComponent().standardizedFileURL.path
            if !albKey.isEmpty, let shared = coverByAlbum[albKey] {
                var copy = t
                copy.coverPath = shared
                return copy
            }
            if parentDir != docsPath, let shared = coverByDir[parentDir] {
                var copy = t
                copy.coverPath = shared
                return copy
            }
            return t
        }
    }

    private static func saveNormalizedCover(_ rawData: Data, to destURL: URL) -> String? {
        guard let image = UIImage(data: rawData), image.size.width > 0, image.size.height > 0 else {
            return nil
        }
        let maxSide: CGFloat = 640
        let size = image.size
        let outputImage: UIImage
        if max(size.width, size.height) > maxSide {
            let scale = maxSide / max(size.width, size.height)
            let targetSize = CGSize(width: size.width * scale, height: size.height * scale)
            let renderer = UIGraphicsImageRenderer(size: targetSize)
            outputImage = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }
        } else {
            outputImage = image
        }
        guard let jpeg = outputImage.jpegData(compressionQuality: 0.88) else { return nil }
        do {
            try jpeg.write(to: destURL, options: .atomic)
            SoraImageCache.invalidate(path: destURL.path)
            return destURL.path
        } catch {
            return nil
        }
    }

    private static func findAndCacheFolderCoverArt(for audioURL: URL) -> String? {
        let dir = audioURL.deletingLastPathComponent()
        let fm = FileManager.default
        var candidateURL: URL?

        for name in folderCoverNames {
            let candidate = dir.appendingPathComponent(name)
            if fm.fileExists(atPath: candidate.path) {
                candidateURL = candidate
                break
            }
        }

        if candidateURL == nil {
            let docsPath = SoraStore.localMusicDirectory().standardizedFileURL.path
            if dir.standardizedFileURL.path != docsPath,
               let siblings = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                let imageExts: Set<String> = ["jpg", "jpeg", "png", "webp"]
                candidateURL = siblings.first(where: { imageExts.contains($0.pathExtension.lowercased()) })
            }
        }

        guard let found = candidateURL else { return nil }
        let cachedDest = SoraStore.coverFileURL(for: "folder|\(found.standardizedFileURL.path)")
        if fm.fileExists(atPath: cachedDest.path) {
            return cachedDest.path
        }
        if let rawData = try? Data(contentsOf: found),
           let saved = saveNormalizedCover(rawData, to: cachedDest) {
            return saved
        }
        return found.path
    }

    private static func stableTrackId(for path: String) -> String {
        let digest = SHA256.hash(data: Data(path.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}
