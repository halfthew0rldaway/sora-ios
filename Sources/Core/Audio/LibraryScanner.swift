import Foundation
import AVFoundation
import CoreMedia
import CryptoKit
import UIKit

/// Native iOS incremental library scanner supporting both:
///  1. User-selected iOS Files folders (security-scoped bookmarks)
///  2. Sora's local Documents folder ("On My iPhone -> Sora" in the iOS Files app)
///
/// Extracts tags, exact sample rate/bit depth/channels, embedded artwork (with folder cover fallback),
/// and preserves Favorites + play history across rescans.
enum LibraryScanner {

    static let audioExtensions: Set<String> = [
        "flac", "alac", "wav", "aiff", "aif",
        "mp3", "aac", "m4a", "caf", "mp4", "m4b"
    ]

    private static let folderCoverNames: [String] = [
        "cover.jpg", "folder.jpg", "album.jpg", "front.jpg",
        "cover.png", "folder.png", "album.png", "front.png",
        "cover.jpeg", "folder.jpeg"
    ]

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

        var results: [TrackModel] = []
        results.reserveCapacity(audioURLs.count)

        for url in audioURLs {
            let path = url.standardizedFileURL.path
            if let old = existingByPath[path],
               old.durationMs > 0,
               old.artist != "Unknown Artist",
               !old.coverPath.isEmpty,
               FileManager.default.fileExists(atPath: old.coverPath) {
                results.append(old)
                continue
            }

            let extracted = await extractMetadata(for: url, previous: existingByPath[path])
            results.append(extracted)
        }

        return results
    }

    struct ImportResult: Sendable {
        let imported: [URL]
        let skippedNonAudio: Int
        let failed: Int
    }

    static func importAudioFiles(_ sourceURLs: [URL]) -> ImportResult {
        let fm = FileManager.default
        let destRoot = SoraStore.localMusicDirectory()
        var copied: [URL] = []
        var skippedNonAudio = 0
        var failed = 0

        for src in sourceURLs {
            let ext = src.pathExtension.lowercased()
            guard audioExtensions.contains(ext) else {
                skippedNonAudio += 1
                continue
            }

            let accessed = src.startAccessingSecurityScopedResource()
            defer { if accessed { src.stopAccessingSecurityScopedResource() } }

            // Avoid copying a file onto itself if it already lives in Sora's Documents folder
            if src.standardizedFileURL.deletingLastPathComponent().path == destRoot.standardizedFileURL.path {
                copied.append(src)
                continue
            }

            let baseName = src.deletingPathExtension().lastPathComponent
            var dest = destRoot.appendingPathComponent(src.lastPathComponent)
            var counter = 2

            let srcSize = (try? fm.attributesOfItem(atPath: src.path)[.size] as? Int64) ?? -1
            while fm.fileExists(atPath: dest.path) {
                let dstSize = (try? fm.attributesOfItem(atPath: dest.path)[.size] as? Int64) ?? -2
                if srcSize > 0 && srcSize == dstSize {
                    // Exact same file already imported
                    copied.append(dest)
                    dest = URL(fileURLWithPath: "")
                    break
                }
                dest = destRoot.appendingPathComponent("\(baseName) (\(counter)).\(ext)")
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
        return ImportResult(imported: copied, skippedNonAudio: skippedNonAudio, failed: failed)
    }

    private static func enumerateAudioFiles(in root: URL) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { url, err in
                SoraCrashLogger.logRuntimeIssue(context: "LibraryScanner.enum", message: "\(url.lastPathComponent): \(err.localizedDescription)")
                return true // Keep scanning other subfolders even if one subfolder fails!
            }
        ) else {
            return []
        }

        var files: [URL] = []
        while let item = enumerator.nextObject() as? URL {
            let ext = item.pathExtension.lowercased()
            if audioExtensions.contains(ext) {
                files.append(item)
            }
        }
        return files
    }

    private static func extractMetadata(for url: URL, previous: TrackModel?) async -> TrackModel {
        let path = url.standardizedFileURL.path
        let ext = url.pathExtension.lowercased()
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        let folderName = url.deletingLastPathComponent().lastPathComponent
        let stableId = previous?.id ?? stableTrackId(for: path)

        let asset = AVURLAsset(url: url)
        var title = fallbackTitle
        var artist = "Unknown Artist"
        var album = ""
        var durationMs: Int64 = previous?.durationMs ?? 0
        var sampleRate: Int = previous?.sampleRate ?? 0
        var bitDepth: Int = previous?.bitDepth ?? 0
        var channels: Int = previous?.channels ?? 2
        var coverPath = previous?.coverPath ?? ""

        // Duration
        if let cmDur = try? await asset.load(.duration) {
            let sec = CMTimeGetSeconds(cmDur)
            if sec.isFinite && sec > 0 {
                durationMs = Int64(sec * 1000.0)
            }
        }

        // Common Metadata (Title, Artist, Album, Embedded Artwork)
        if let items = try? await asset.load(.commonMetadata) {
            if let tItem = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierTitle).first,
               let val = try? await tItem.load(.stringValue),
               !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                title = val.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let aItem = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierArtist).first,
               let val = try? await aItem.load(.stringValue),
               !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                artist = val.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let alItem = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierAlbumName).first,
               let val = try? await alItem.load(.stringValue),
               !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                album = val.trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let cacheURL = SoraStore.coverFileURL(for: path)
            if FileManager.default.fileExists(atPath: cacheURL.path) {
                coverPath = cacheURL.path
            } else if let artItem = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierArtwork).first,
                      let artData = try? await artItem.load(.dataValue),
                      !artData.isEmpty {
                if let saved = saveNormalizedCover(artData, to: cacheURL) {
                    coverPath = saved
                }
            }
        }

        // Fallback: folder cover art (cover.jpg / folder.jpg / front.jpg)
        if coverPath.isEmpty || !FileManager.default.fileExists(atPath: coverPath) {
            coverPath = findFolderCoverArt(for: url) ?? ""
        }

        // Exact Audio Format Telemetry
        if sampleRate == 0 {
            if let audioTracks = try? await asset.loadTracks(withMediaType: .audio),
               let first = audioTracks.first,
               let descs = try? await first.load(.formatDescriptions),
               let desc = descs.first,
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                sampleRate = Int(asbd.mSampleRate.rounded())
                channels = max(1, Int(asbd.mChannelsPerFrame))
                bitDepth = Int(asbd.mBitsPerChannel)
            }
            if bitDepth == 0 {
                if let audioFile = try? AVAudioFile(forReading: url),
                   let bd = audioFile.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int,
                   bd > 0 {
                    bitDepth = bd
                    if sampleRate == 0 {
                        sampleRate = Int(audioFile.fileFormat.sampleRate.rounded())
                    }
                } else {
                    bitDepth = (ext == "flac" && sampleRate > 48_000) ? 24 : 16
                }
            }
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

    private static func saveNormalizedCover(_ rawData: Data, to destURL: URL) -> String? {
        guard let image = UIImage(data: rawData) else { return nil }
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
        guard let jpeg = outputImage.jpegData(compressionQuality: 0.86) else { return nil }
        do {
            try jpeg.write(to: destURL, options: .atomic)
            return destURL.path
        } catch {
            return nil
        }
    }

    private static func findFolderCoverArt(for audioURL: URL) -> String? {
        let dir = audioURL.deletingLastPathComponent()
        for name in folderCoverNames {
            let candidate = dir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate.path
            }
        }
        return nil
    }

    private static func stableTrackId(for path: String) -> String {
        let digest = SHA256.hash(data: Data(path.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}
