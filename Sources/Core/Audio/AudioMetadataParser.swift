import Foundation

/// Zero-dependency, bounds-checked native binary metadata, artwork & format sniffer.
///
/// Why this exists on iOS:
/// Apple's `AVURLAsset.commonMetadata` returns empty `[]` for FLAC Vorbis comments and
/// FLAC `METADATA_BLOCK_PICTURE` covers, frequently misses WAV `LIST/INFO`/`ID3 `,
/// AIFF `ID3 `, OGG/Opus Vorbis comments, non-synchsafe ID3v2.4 APIC frames, and some
/// M4A/ALAC/MP4 `ilst` atoms.
///
/// Memory & safety design:
/// - Reads only a 256 KB initial prefix buffer, then uses on-demand `readSlice` seeks
///   for large embedded artwork (up to 24 MB) so scanning 6 files concurrently never
///   spikes RAM on 4 GB iPhones while still decoding huge Bandcamp/Qobuz PNG covers.
///
/// Supported containers:
/// - FLAC (`fLaC`, with or without prepended ID3v2): `STREAMINFO`, `VORBIS_COMMENT`, `PICTURE`
/// - MP4 / M4A / ALAC / M4B / M4R (`ftyp`): `mvhd`, `udta`/`meta`/`ilst` (`©nam`, `©ART`, `aART`, `©alb`, `©lyr`, `covr`), `stsd`
/// - MP3 / ID3v2.2 / v2.3 / v2.4 & ID3v1: `TIT2`/`TT2`, `TPE1`/`TP1`, `TPE2`/`TP2`, `TALB`/`TAL`, `APIC`/`PIC`, `USLT`
/// - WAV (`RIFF`/`WAVE`): `fmt `, `data` duration, `LIST/INFO` (`INAM`/`IART`/`IPRD`), embedded `ID3 `/`id3 `
/// - AIFF / AIFC (`FORM`/`AIFF`/`AIFC`): `COMM`, `NAME`, `AUTH`, embedded `ID3 `
/// - OGG Vorbis / Opus (`OggS`): `OpusHead`/`vorbis` + `OpusTags`/`vorbis` comments + Base64 `METADATA_BLOCK_PICTURE`
/// - Magic-byte container detection (`detectAudioFormat`) for extensionless / misnamed files
/// - Smart filename fallback (`01 - Artist - Title` / `Artist - Title`) when tags are absent
struct ParsedAudioMetadata: Sendable {
    var title: String?
    var artist: String?
    var album: String?
    var lyrics: String?
    var artworkData: Data?
    var durationMs: Int64 = 0
    var sampleRate: Int = 0
    var bitDepth: Int = 0
    var channels: Int = 0
}

enum AudioMetadataParser {

    private static let initialPrefixBytes: UInt64 = 256 * 1024
    private static let maxArtworkPayloadBytes: UInt64 = 24 * 1024 * 1024

    /// Sniffs the first 32 bytes of a file to identify its real audio container format,
    /// even if the file has no extension or a generic `.bin`/`.dat` extension.
    static func detectAudioFormat(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 64), head.count >= 4 else { return nil }

        if head.hasASCII("fLaC", at: 0) { return "flac" }
        if head.count >= 12 && head.hasASCII("RIFF", at: 0) && head.hasASCII("WAVE", at: 8) { return "wav" }
        if head.count >= 12 && head.hasASCII("FORM", at: 0) && (head.hasASCII("AIFF", at: 8) || head.hasASCII("AIFC", at: 8)) { return "aiff" }
        if head.hasASCII("caff", at: 0) { return "caf" }
        if head.hasASCII("wvpk", at: 0) { return "wv" }
        if head.hasASCII("MAC ", at: 0) { return "ape" }
        if head.hasASCII("DSD ", at: 0) { return "dsf" }
        if head.hasASCII("FRM8", at: 0) { return "dff" }
        if head.hasASCII("#!AMR", at: 0) { return "amr" }
        if head.hasASCII(".snd", at: 0) { return "au" }
        if head.hasASCII("ADIF", at: 0) { return "aac" }
        if head.hasASCII("OggS", at: 0) {
            if head.range(of: Data("OpusHead".utf8)) != nil { return "opus" }
            return "ogg"
        }
        if head.count >= 12 && head.hasASCII("ftyp", at: 4) {
            let brand = String(data: head[8..<12], encoding: .ascii) ?? ""
            if brand.hasPrefix("M4A") || brand.hasPrefix("M4B") || brand.hasPrefix("M4P") { return "m4a" }
            if brand.hasPrefix("qt") { return "mov" }
            return "m4a"
        }
        if head.count >= 4 && head[0] == 0x1A && head[1] == 0x45 && head[2] == 0xDF && head[3] == 0xA3 {
            return "mka"
        }
        if head.hasASCII("ID3", at: 0) {
            // Could be MP3 or ID3-wrapped FLAC
            if head.count >= 10 {
                let id3Len = Int(head.readSynchsafe32(at: 6))
                let after = UInt64(10 + id3Len)
                try? handle.seek(toOffset: after)
                if let magic = try? handle.read(upToCount: 4), magic.hasASCII("fLaC", at: 0) {
                    return "flac"
                }
            }
            return "mp3"
        }
        // Raw MPEG audio frame sync (MP3 / ADTS AAC)
        if head[0] == 0xFF && (head[1] & 0xE0) == 0xE0 {
            let layerBits = (head[1] >> 1) & 0x03
            return layerBits == 0 ? "aac" : "mp3"
        }
        return nil
    }

    static func parse(url: URL) -> ParsedAudioMetadata {
        var meta = ParsedAudioMetadata()
        guard let handle = try? FileHandle(forReadingFrom: url) else { return meta }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        guard fileSize >= 12 else { return meta }
        try? handle.seek(toOffset: 0)

        let prefixLen = Int(min(fileSize, initialPrefixBytes))
        guard let prefix = try? handle.read(upToCount: prefixLen), prefix.count >= 12 else {
            return meta
        }

        let ext = url.pathExtension.lowercased()

        // 1. Prepended ID3v2 header (MP3, some FLAC, AAC/ADTS, etc.)
        var offsetAfterID3: UInt64 = 0
        if prefix.hasASCII("ID3", at: 0) {
            let (id3Meta, endOffset) = parseID3v2FromFile(handle: handle, fileSize: fileSize, prefix: prefix, start: 0)
            merge(&meta, from: id3Meta)
            offsetAfterID3 = endOffset
        }

        // 2. FLAC (`fLaC`) — either at byte 0 or immediately after prepended ID3v2
        if offsetAfterID3 + 4 <= fileSize,
           let flacSig = readSlice(handle: handle, prefix: prefix, offset: offsetAfterID3, count: 4),
           flacSig.hasASCII("fLaC", at: 0) {
            let flacMeta = parseFLAC(handle: handle, fileSize: fileSize, prefix: prefix, start: offsetAfterID3)
            merge(&meta, from: flacMeta, preferIncoming: true)
            return meta
        }

        // 3. MP4 / M4A / ALAC / M4B / MOV (`ftyp` box at byte 4)
        if prefix.hasASCII("ftyp", at: 4) {
            let mp4Meta = parseMP4(handle: handle, fileSize: fileSize, prefix: prefix)
            merge(&meta, from: mp4Meta, preferIncoming: true)
            return meta
        }

        // 4. WAV (`RIFF....WAVE`)
        if prefix.hasASCII("RIFF", at: 0) && prefix.hasASCII("WAVE", at: 8) {
            let wavMeta = parseWAV(handle: handle, fileSize: fileSize, prefix: prefix)
            merge(&meta, from: wavMeta, preferIncoming: true)
            return meta
        }

        // 5. AIFF / AIFC (`FORM....AIFF` / `AIFC`)
        if prefix.hasASCII("FORM", at: 0) && (prefix.hasASCII("AIFF", at: 8) || prefix.hasASCII("AIFC", at: 8)) {
            let aiffMeta = parseAIFF(handle: handle, fileSize: fileSize, prefix: prefix)
            merge(&meta, from: aiffMeta, preferIncoming: true)
            return meta
        }

        // 6. OGG Vorbis / Opus (`OggS`)
        if prefix.hasASCII("OggS", at: 0) {
            let oggMeta = parseOGG(handle: handle, fileSize: fileSize, prefix: prefix)
            merge(&meta, from: oggMeta, preferIncoming: true)
            return meta
        }

        // 7. ID3v1 fallback at last 128 bytes for older MP3s with no ID3v2
        if (ext == "mp3" || meta.title == nil) && fileSize >= 128 {
            try? handle.seek(toOffset: fileSize - 128)
            if let tail = try? handle.read(upToCount: 128), tail.count == 128, tail.hasASCII("TAG", at: 0) {
                let id3v1 = parseID3v1(tail)
                merge(&meta, from: id3v1, preferIncoming: false)
            }
        }

        return meta
    }

    /// Parses a clean fallback `(title, artist)` from filenames like:
    /// - `"01 - rumahsakit - Panasea"` -> `("Panasea", "rumahsakit")`
    /// - `"Billie Eilish - BIRDS OF A FEATHER"` -> `("BIRDS OF A FEATHER", "Billie Eilish")`
    /// - `"03. Yellow"` -> `("Yellow", nil)`
    static func parseFilenameFallback(_ rawBaseName: String) -> (title: String, artist: String?) {
        var cleaned = rawBaseName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return ("Untitled", nil) }

        if let range = cleaned.range(of: #"^\d{1,2}(?:[-.]\d{1,2})?\s*[-._)\]]\s*"#, options: .regularExpression) {
            let stripped = String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty { cleaned = stripped }
        }

        let parts = cleaned.components(separatedBy: " - ")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if parts.count >= 2 {
            let artist = parts[0]
            let title = parts.dropFirst().joined(separator: " - ")
            if !artist.isEmpty && !title.isEmpty {
                return (title, artist)
            }
        }
        return (cleaned, nil)
    }

    // MARK: - FLAC Parser (Streaming-safe for huge embedded covers)

    private static func parseFLAC(handle: FileHandle, fileSize: UInt64, prefix: Data, start: UInt64) -> ParsedAudioMetadata {
        var meta = ParsedAudioMetadata()
        var pos = start + 4 // skip "fLaC"
        var bestPicPriority = -1
        var guardBlocks = 0

        while pos + 4 <= fileSize && guardBlocks < 128 {
            guardBlocks += 1
            guard let hdr = readSlice(handle: handle, prefix: prefix, offset: pos, count: 4), hdr.count == 4 else { break }
            let header = hdr[0]
            let isLast = (header & 0x80) != 0
            let blockType = header & 0x7F
            let blockLen = UInt64((Int(hdr[1]) << 16) | (Int(hdr[2]) << 8) | Int(hdr[3]))
            pos += 4

            guard pos + blockLen <= fileSize else { break }

            switch blockType {
            case 0: // STREAMINFO (34 bytes)
                if blockLen >= 18,
                   let info = readSlice(handle: handle, prefix: prefix, offset: pos, count: 18),
                   info.count == 18 {
                    let b10 = UInt64(info[10])
                    let b11 = UInt64(info[11])
                    let b12 = UInt64(info[12])
                    let b13 = UInt64(info[13])
                    let b14 = UInt64(info[14])
                    let b15 = UInt64(info[15])
                    let b16 = UInt64(info[16])
                    let b17 = UInt64(info[17])

                    let sr = Int((b10 << 12) | (b11 << 4) | (b12 >> 4))
                    let ch = Int(((b12 >> 1) & 0x07) + 1)
                    let bps = Int((((b12 & 0x01) << 4) | (b13 >> 4)) + 1)
                    let totalSamples = ((b13 & 0x0F) << 32) | (b14 << 24) | (b15 << 16) | (b16 << 8) | b17

                    if sr > 0 {
                        meta.sampleRate = sr
                        meta.channels = ch
                        meta.bitDepth = bps
                        if totalSamples > 0 {
                            meta.durationMs = Int64((Double(totalSamples) / Double(sr)) * 1000.0)
                        }
                    }
                }

            case 4: // VORBIS_COMMENT
                if blockLen > 0 && blockLen <= maxArtworkPayloadBytes,
                   let payload = readSlice(handle: handle, prefix: prefix, offset: pos, count: Int(blockLen)) {
                    parseVorbisComments(data: payload, start: 0, length: payload.count, into: &meta, bestPicPriority: &bestPicPriority)
                }

            case 6: // PICTURE (METADATA_BLOCK_PICTURE)
                if blockLen > 32 && blockLen <= maxArtworkPayloadBytes,
                   let payload = readSlice(handle: handle, prefix: prefix, offset: pos, count: Int(blockLen)),
                   let (picType, imgData) = parseFlacPictureBlock(data: payload, start: 0, length: payload.count) {
                    let prio = (picType == 3) ? 10 : (picType == 0 ? 5 : 1)
                    if prio > bestPicPriority {
                        bestPicPriority = prio
                        meta.artworkData = imgData
                    }
                }

            default:
                break
            }

            pos += blockLen
            if isLast { break }
        }
        return meta
    }

    private static func parseVorbisComments(
        data: Data,
        start: Int,
        length: Int,
        into meta: inout ParsedAudioMetadata,
        bestPicPriority: inout Int
    ) {
        let end = min(data.count, start + length)
        var pos = start
        guard pos + 4 <= end else { return }

        let vendorLen = Int(data.readUInt32LE(at: pos))
        pos += 4
        guard vendorLen >= 0, pos + vendorLen + 4 <= end else { return }
        pos += vendorLen

        let count = Int(data.readUInt32LE(at: pos))
        pos += 4

        var albumArtist: String?
        let safeCount = min(count, 256)
        for _ in 0..<safeCount {
            guard pos + 4 <= end else { break }
            let itemLen = Int(data.readUInt32LE(at: pos))
            pos += 4
            guard itemLen >= 0, pos + itemLen <= end else { break }

            if let entry = String(data: data[pos..<(pos + itemLen)], encoding: .utf8),
               let eqIdx = entry.firstIndex(of: "=") {
                let key = entry[..<eqIdx].uppercased()
                let value = String(entry[entry.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    switch key {
                    case "TITLE":
                        if meta.title == nil { meta.title = value }
                    case "ARTIST":
                        if meta.artist == nil { meta.artist = value }
                    case "ALBUMARTIST", "ALBUM ARTIST":
                        if albumArtist == nil { albumArtist = value }
                    case "ALBUM":
                        if meta.album == nil { meta.album = value }
                    case "LYRICS", "UNSYNCEDLYRICS", "SYNCEDLYRICS":
                        if meta.lyrics == nil { meta.lyrics = value }
                    case "METADATA_BLOCK_PICTURE":
                        if let rawPic = Data(base64Encoded: value, options: .ignoreUnknownCharacters),
                           let (picType, imgData) = parseFlacPictureBlock(data: rawPic, start: 0, length: rawPic.count) {
                            let prio = (picType == 3) ? 10 : (picType == 0 ? 5 : 1)
                            if prio > bestPicPriority {
                                bestPicPriority = prio
                                meta.artworkData = imgData
                            }
                        }
                    default:
                        break
                    }
                }
            }
            pos += itemLen
        }

        if meta.artist == nil, let aa = albumArtist {
            meta.artist = aa
        }
    }

    private static func parseFlacPictureBlock(data: Data, start: Int, length: Int) -> (UInt32, Data)? {
        let end = min(data.count, start + length)
        var pos = start
        guard pos + 8 <= end else { return nil }

        let picType = data.readUInt32BE(at: pos)
        pos += 4
        let mimeLen = Int(data.readUInt32BE(at: pos))
        pos += 4
        guard mimeLen >= 0, pos + mimeLen + 4 <= end else { return nil }
        pos += mimeLen

        let descLen = Int(data.readUInt32BE(at: pos))
        pos += 4
        guard descLen >= 0, pos + descLen + 20 <= end else { return nil }
        pos += descLen

        // Skip width(4), height(4), depth(4), indexedColors(4)
        pos += 16
        let imgLen = Int(data.readUInt32BE(at: pos))
        pos += 4
        guard imgLen > 32, pos + imgLen <= end else { return nil }

        return (picType, Data(data[pos..<(pos + imgLen)]))
    }

    // MARK: - MP4 / M4A / ALAC / M4B Atom Parser

    private static func parseMP4(handle: FileHandle, fileSize: UInt64, prefix: Data) -> ParsedAudioMetadata {
        var meta = ParsedAudioMetadata()
        var pos: UInt64 = 0
        var guardBoxes = 0

        while pos + 8 <= fileSize && guardBoxes < 64 {
            guardBoxes += 1
            guard let box = readMP4BoxHeader(handle: handle, fileSize: fileSize, prefix: prefix, offset: pos) else { break }
            if box.type == "moov" {
                let payloadSize = box.end - box.payloadStart
                if payloadSize > 0 && payloadSize <= maxArtworkPayloadBytes,
                   let moovData = readSlice(handle: handle, prefix: prefix, offset: box.payloadStart, count: Int(payloadSize)) {
                    var albumArtist: String?
                    parseMP4Container(data: moovData, range: 0..<moovData.count, into: &meta, albumArtist: &albumArtist, depth: 0)
                    if meta.artist == nil, let aa = albumArtist {
                        meta.artist = aa
                    }
                }
                break
            }
            if box.end <= pos { break }
            pos = box.end
        }
        return meta
    }

    private struct MP4BoxHeader {
        let type: String
        let payloadStart: UInt64
        let end: UInt64
    }

    private static func readMP4BoxHeader(handle: FileHandle, fileSize: UInt64, prefix: Data, offset: UInt64) -> MP4BoxHeader? {
        guard offset + 8 <= fileSize,
              let hdr = readSlice(handle: handle, prefix: prefix, offset: offset, count: 8),
              hdr.count == 8 else { return nil }
        let rawSize = UInt64(hdr.readUInt32BE(at: 0))
        let type = String(data: hdr[4..<8], encoding: .isoLatin1) ?? ""

        if rawSize == 0 {
            return MP4BoxHeader(type: type, payloadStart: offset + 8, end: fileSize)
        } else if rawSize == 1 {
            guard offset + 16 <= fileSize,
                  let ext = readSlice(handle: handle, prefix: prefix, offset: offset + 8, count: 8),
                  ext.count == 8 else { return nil }
            let hi = UInt64(ext.readUInt32BE(at: 0))
            let lo = UInt64(ext.readUInt32BE(at: 4))
            let size64 = (hi << 32) | lo
            guard size64 >= 16 else { return nil }
            return MP4BoxHeader(type: type, payloadStart: offset + 16, end: min(fileSize, offset + size64))
        } else {
            guard rawSize >= 8 else { return nil }
            return MP4BoxHeader(type: type, payloadStart: offset + 8, end: min(fileSize, offset + rawSize))
        }
    }

    private static func parseMP4Container(
        data: Data,
        range: Range<Int>,
        into meta: inout ParsedAudioMetadata,
        albumArtist: inout String?,
        depth: Int
    ) {
        guard depth < 8 else { return }
        var pos = range.lowerBound
        let end = min(range.upperBound, data.count)

        while pos + 8 <= end {
            let size32 = Int(data.readUInt32BE(at: pos))
            let boxType = String(data: data[(pos + 4)..<(pos + 8)], encoding: .isoLatin1) ?? ""
            var headerLen = 8
            var boxSize = size32
            if size32 == 0 {
                boxSize = end - pos
            } else if size32 == 1 {
                guard pos + 16 <= end else { break }
                let hi = UInt64(data.readUInt32BE(at: pos + 8))
                let lo = UInt64(data.readUInt32BE(at: pos + 12))
                let full = (hi << 32) | lo
                guard full >= 16, full <= UInt64(end - pos) else { break }
                boxSize = Int(full)
                headerLen = 16
            }
            guard boxSize >= headerLen, pos + boxSize <= end else { break }

            let payloadStart = pos + headerLen
            let boxEnd = pos + boxSize

            switch boxType {
            case "mvhd":
                parseMP4Mvhd(data: data, start: payloadStart, end: boxEnd, into: &meta)
            case "udta", "trak", "mdia", "minf", "stbl":
                parseMP4Container(data: data, range: payloadStart..<boxEnd, into: &meta, albumArtist: &albumArtist, depth: depth + 1)
            case "meta":
                // `meta` is a FullBox (4 bytes version/flags) before child boxes (`hdlr`, `ilst`)
                if payloadStart + 4 <= boxEnd {
                    parseMP4Container(data: data, range: (payloadStart + 4)..<boxEnd, into: &meta, albumArtist: &albumArtist, depth: depth + 1)
                }
            case "ilst":
                parseMP4Ilst(data: data, range: payloadStart..<boxEnd, into: &meta, albumArtist: &albumArtist)
            case "stsd":
                parseMP4Stsd(data: data, start: payloadStart, end: boxEnd, into: &meta)
            default:
                break
            }

            pos = boxEnd
        }
    }

    private static func parseMP4Mvhd(data: Data, start: Int, end: Int, into meta: inout ParsedAudioMetadata) {
        guard start + 20 <= end else { return }
        let version = data[start]
        if version == 1 && start + 32 <= end {
            let timescale = data.readUInt32BE(at: start + 20)
            let hi = UInt64(data.readUInt32BE(at: start + 24))
            let lo = UInt64(data.readUInt32BE(at: start + 28))
            let dur = (hi << 32) | lo
            if timescale > 0 && dur > 0 {
                meta.durationMs = Int64((Double(dur) / Double(timescale)) * 1000.0)
            }
        } else if version == 0 && start + 20 <= end {
            let timescale = data.readUInt32BE(at: start + 12)
            let dur = data.readUInt32BE(at: start + 16)
            if timescale > 0 && dur > 0 {
                meta.durationMs = Int64((Double(dur) / Double(timescale)) * 1000.0)
            }
        }
    }

    private static func parseMP4Stsd(data: Data, start: Int, end: Int, into meta: inout ParsedAudioMetadata) {
        // FullBox header(4) + entryCount(4) + AudioSampleEntry (min 36 bytes)
        let entryPos = start + 8
        guard entryPos + 36 <= end else { return }
        let codec = String(data: data[(entryPos + 4)..<(entryPos + 8)], encoding: .isoLatin1) ?? ""
        if ["mp4a", "alac", "fLaC", "Opus", "ac-3", "ec-3", "lpcm"].contains(codec) {
            let ch = Int(data.readUInt16BE(at: entryPos + 24))
            let sampleSize = Int(data.readUInt16BE(at: entryPos + 26))
            let srFixed = data.readUInt32BE(at: entryPos + 32)
            let sr = Int(srFixed >> 16)
            if ch > 0 && meta.channels == 0 { meta.channels = ch }
            if sr > 0 && meta.sampleRate == 0 { meta.sampleRate = sr }
            if sampleSize > 0 && meta.bitDepth == 0 { meta.bitDepth = sampleSize }

            // Exact bit depth & sample rate for ALAC magic cookie (nested `alac` child box after 36-byte AudioSampleEntry)
            if codec == "alac", entryPos + 36 < end,
               let alacTag = data[(entryPos + 36)..<end].range(of: Data("alac".utf8)) {
                let cPos = alacTag.upperBound
                // After 'alac': version/flags(4) + frameLength(4) + compat(1) + bitDepth(1) + ... + channels(1) + ... + sampleRate(4 at +24)
                if cPos + 28 <= end {
                    let bd = Int(data[cPos + 9])
                    let alacCh = Int(data[cPos + 13])
                    let alacSr = Int(data.readUInt32BE(at: cPos + 24))
                    if bd > 0 { meta.bitDepth = bd }
                    if alacCh > 0 { meta.channels = alacCh }
                    if alacSr > 0 { meta.sampleRate = alacSr }
                }
            }
        }
    }

    private static func parseMP4Ilst(
        data: Data,
        range: Range<Int>,
        into meta: inout ParsedAudioMetadata,
        albumArtist: inout String?
    ) {
        var pos = range.lowerBound
        let end = min(range.upperBound, data.count)

        while pos + 8 <= end {
            let itemSize = Int(data.readUInt32BE(at: pos))
            guard itemSize >= 8, pos + itemSize <= end else { break }
            let itemType = data[(pos + 4)..<(pos + 8)]
            let itemEnd = pos + itemSize

            // Locate nested `data` atom inside this ilst item
            var subPos = pos + 8
            while subPos + 16 <= itemEnd {
                let subSize = Int(data.readUInt32BE(at: subPos))
                guard subSize >= 16, subPos + subSize <= itemEnd else { break }
                if data.hasASCII("data", at: subPos + 4) {
                    let valueStart = subPos + 16 // skip size(4) + 'data'(4) + typeIndicator(4) + locale(4)
                    let valueData = data[valueStart..<(subPos + subSize)]

                    if itemType == Data("covr".utf8) {
                        if meta.artworkData == nil && valueData.count > 32 {
                            meta.artworkData = Data(valueData)
                        }
                    } else if let text = String(data: valueData, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                        if itemType == Data([0xA9, 0x6E, 0x61, 0x6D]) { // ©nam
                            if meta.title == nil { meta.title = text }
                        } else if itemType == Data([0xA9, 0x41, 0x52, 0x54]) { // ©ART
                            if meta.artist == nil { meta.artist = text }
                        } else if itemType == Data("aART".utf8) {
                            if albumArtist == nil { albumArtist = text }
                        } else if itemType == Data([0xA9, 0x61, 0x6C, 0x62]) { // ©alb
                            if meta.album == nil { meta.album = text }
                        } else if itemType == Data([0xA9, 0x6C, 0x79, 0x72]) { // ©lyr
                            if meta.lyrics == nil { meta.lyrics = text }
                        }
                    }
                    break
                }
                subPos += subSize
            }
            pos = itemEnd
        }
    }

    // MARK: - ID3v2 Parser (v2.2 / v2.3 / v2.4 with non-synchsafe v2.4 APIC recovery)

    private static func parseID3v2FromFile(
        handle: FileHandle,
        fileSize: UInt64,
        prefix: Data,
        start: UInt64
    ) -> (ParsedAudioMetadata, UInt64) {
        guard start + 10 <= fileSize,
              let hdr = readSlice(handle: handle, prefix: prefix, offset: start, count: 10),
              hdr.count == 10,
              hdr.hasASCII("ID3", at: 0) else {
            return (ParsedAudioMetadata(), start)
        }
        let tagSize = UInt64(hdr.readSynchsafe32(at: 6))
        let totalLen = min(fileSize - start, min(10 + tagSize, maxArtworkPayloadBytes))
        guard let fullTag = readSlice(handle: handle, prefix: prefix, offset: start, count: Int(totalLen)) else {
            return (ParsedAudioMetadata(), start + 10 + tagSize)
        }
        let (meta, _) = parseID3v2(data: fullTag, start: 0)
        return (meta, start + 10 + tagSize)
    }

    static func parseID3v2(data: Data, start: Int) -> (ParsedAudioMetadata, Int) {
        var meta = ParsedAudioMetadata()
        guard start + 10 <= data.count, data.hasASCII("ID3", at: start) else {
            return (meta, start)
        }

        let major = data[start + 3]
        let flags = data[start + 5]
        let tagSize = Int(data.readSynchsafe32(at: start + 6))
        let tagEnd = min(data.count, start + 10 + tagSize)
        let isUnsyncTag = (flags & 0x80) != 0

        var pos = start + 10

        // Skip optional extended header (v2.3 / v2.4)
        if (flags & 0x40) != 0 && pos + 4 <= tagEnd {
            let extSize = (major >= 4) ? Int(data.readSynchsafe32(at: pos)) : Int(data.readUInt32BE(at: pos))
            let advance = (major >= 4) ? extSize : (extSize + 4)
            if advance > 0 && pos + advance <= tagEnd {
                pos += advance
            }
        }

        var albumArtist: String?
        var bestPicPriority = -1
        let headerLen = (major == 2) ? 6 : 10

        while pos + headerLen <= tagEnd {
            if data[pos] == 0 { break } // padding reached

            let frameId: String
            let frameSize: Int
            var frameFlags: UInt16 = 0

            if major == 2 {
                guard let id = String(data: data[pos..<(pos + 3)], encoding: .ascii) else { break }
                frameId = id
                frameSize = (Int(data[pos + 3]) << 16) | (Int(data[pos + 4]) << 8) | Int(data[pos + 5])
                pos += 6
            } else {
                guard let id = String(data: data[pos..<(pos + 4)], encoding: .ascii) else { break }
                frameId = id
                let rawSizeBE = Int(data.readUInt32BE(at: pos + 4))
                let syncSize = Int(data.readSynchsafe32(at: pos + 4))
                if major >= 4 {
                    // Handle non-standard ID3v2.4 frames written with raw big-endian sizes (iTunes/Windows taggers)
                    let hasHighBit = (data[pos + 4] | data[pos + 5] | data[pos + 6] | data[pos + 7]) & 0x80 != 0
                    if hasHighBit {
                        frameSize = rawSizeBE
                    } else if rawSizeBE != syncSize {
                        let syncNext = pos + 10 + syncSize
                        let rawNext = pos + 10 + rawSizeBE
                        let syncValid = syncNext == tagEnd || (syncNext < tagEnd && isLikelyID3FrameOrPadding(data, at: syncNext))
                        let rawValid = rawNext == tagEnd || (rawNext < tagEnd && isLikelyID3FrameOrPadding(data, at: rawNext))
                        frameSize = (!syncValid && rawValid) ? rawSizeBE : syncSize
                    } else {
                        frameSize = syncSize
                    }
                } else {
                    frameSize = rawSizeBE
                }
                frameFlags = (UInt16(data[pos + 8]) << 8) | UInt16(data[pos + 9])
                pos += 10
            }

            guard frameSize > 0, pos + frameSize <= tagEnd else { break }
            var payload = Data(data[pos..<(pos + frameSize)])
            pos += frameSize

            let frameUnsync = isUnsyncTag || (major >= 4 && (frameFlags & 0x0002) != 0)
            if major >= 4 && (frameFlags & 0x0001) != 0 && payload.count > 4 {
                payload = Data(payload.dropFirst(4))
            }
            if frameUnsync {
                payload = removeUnsync(payload)
            }

            switch frameId {
            case "TIT2", "TT2":
                if let text = decodeID3TextFrame(payload), !text.isEmpty { meta.title = text }
            case "TPE1", "TP1":
                if let text = decodeID3TextFrame(payload), !text.isEmpty { meta.artist = text }
            case "TPE2", "TP2":
                if let text = decodeID3TextFrame(payload), !text.isEmpty { albumArtist = text }
            case "TALB", "TAL":
                if let text = decodeID3TextFrame(payload), !text.isEmpty { meta.album = text }
            case "USLT":
                if meta.lyrics == nil, let text = decodeID3USLTFrame(payload), !text.isEmpty { meta.lyrics = text }
            case "APIC":
                if let (picType, img) = decodeID3APICFrame(payload) {
                    let prio = (picType == 3) ? 10 : (picType == 0 ? 5 : 1)
                    if prio > bestPicPriority {
                        bestPicPriority = prio
                        meta.artworkData = img
                    }
                }
            case "PIC":
                if let (picType, img) = decodeID3PICFrame(payload) {
                    let prio = (picType == 3) ? 10 : (picType == 0 ? 5 : 1)
                    if prio > bestPicPriority {
                        bestPicPriority = prio
                        meta.artworkData = img
                    }
                }
            default:
                break
            }
        }

        if meta.artist == nil, let aa = albumArtist {
            meta.artist = aa
        }
        return (meta, start + 10 + tagSize)
    }

    private static func isLikelyID3FrameOrPadding(_ data: Data, at offset: Int) -> Bool {
        guard offset < data.count else { return true }
        if data[offset] == 0 { return true }
        guard offset + 4 <= data.count else { return false }
        for i in 0..<4 {
            let b = data[offset + i]
            let isUpper = (b >= 0x41 && b <= 0x5A)
            let isDigit = (b >= 0x30 && b <= 0x39)
            if !isUpper && !isDigit { return false }
        }
        return true
    }

    private static func decodeID3TextFrame(_ payload: Data) -> String? {
        guard payload.count >= 2 else { return nil }
        let encoding = payload[payload.startIndex]
        let raw = payload.dropFirst()
        let text = decodeID3String(Data(raw), encoding: encoding)
        return text?
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeID3USLTFrame(_ payload: Data) -> String? {
        guard payload.count >= 5 else { return nil }
        let encoding = payload[payload.startIndex]
        var idx = payload.startIndex + 4
        let isUTF16 = (encoding == 1 || encoding == 2)
        if isUTF16 {
            while idx + 1 < payload.endIndex {
                if payload[idx] == 0 && payload[idx + 1] == 0 {
                    idx += 2
                    break
                }
                idx += 2
            }
        } else {
            while idx < payload.endIndex {
                if payload[idx] == 0 {
                    idx += 1
                    break
                }
                idx += 1
            }
        }
        guard idx < payload.endIndex else { return nil }
        return decodeID3String(Data(payload[idx..<payload.endIndex]), encoding: encoding)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeID3APICFrame(_ payload: Data) -> (UInt8, Data)? {
        guard payload.count >= 8 else { return nil }
        let encoding = payload[payload.startIndex]
        var idx = payload.startIndex + 1

        while idx < payload.endIndex && payload[idx] != 0 {
            idx += 1
        }
        idx += 1
        guard idx < payload.endIndex else { return nil }

        let picType = payload[idx]
        idx += 1

        let isUTF16 = (encoding == 1 || encoding == 2)
        if isUTF16 {
            while idx + 1 < payload.endIndex {
                if payload[idx] == 0 && payload[idx + 1] == 0 {
                    idx += 2
                    break
                }
                idx += 2
            }
        } else {
            while idx < payload.endIndex {
                if payload[idx] == 0 {
                    idx += 1
                    break
                }
                idx += 1
            }
        }

        guard idx + 32 <= payload.endIndex else { return nil }
        return (picType, Data(payload[idx..<payload.endIndex]))
    }

    private static func decodeID3PICFrame(_ payload: Data) -> (UInt8, Data)? {
        guard payload.count >= 10 else { return nil }
        let encoding = payload[payload.startIndex]
        let picType = payload[payload.startIndex + 4]
        var idx = payload.startIndex + 5
        let isUTF16 = (encoding == 1 || encoding == 2)
        if isUTF16 {
            while idx + 1 < payload.endIndex {
                if payload[idx] == 0 && payload[idx + 1] == 0 {
                    idx += 2
                    break
                }
                idx += 2
            }
        } else {
            while idx < payload.endIndex {
                if payload[idx] == 0 {
                    idx += 1
                    break
                }
                idx += 1
            }
        }
        guard idx + 32 <= payload.endIndex else { return nil }
        return (picType, Data(payload[idx..<payload.endIndex]))
    }

    private static func decodeID3String(_ bytes: Data, encoding: UInt8) -> String? {
        guard !bytes.isEmpty else { return nil }
        switch encoding {
        case 0:
            return String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1)
        case 1:
            return String(data: bytes, encoding: .utf16) ?? String(data: bytes, encoding: .utf16LittleEndian)
        case 2:
            return String(data: bytes, encoding: .utf16BigEndian)
        case 3:
            return String(data: bytes, encoding: .utf8)
        default:
            return String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1)
        }
    }

    private static func removeUnsync(_ data: Data) -> Data {
        var out = Data()
        out.reserveCapacity(data.count)
        var i = data.startIndex
        while i < data.endIndex {
            let b = data[i]
            out.append(b)
            if b == 0xFF && i + 1 < data.endIndex && data[i + 1] == 0x00 {
                i += 2
            } else {
                i += 1
            }
        }
        return out
    }

    private static func parseID3v1(_ tail: Data) -> ParsedAudioMetadata {
        func readField(_ range: Range<Int>) -> String? {
            let s = String(data: tail[range], encoding: .isoLatin1)?
                .replacingOccurrences(of: "\0", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (s?.isEmpty == false) ? s : nil
        }
        var meta = ParsedAudioMetadata()
        meta.title = readField(3..<33)
        meta.artist = readField(33..<63)
        meta.album = readField(63..<93)
        return meta
    }

    // MARK: - WAV (RIFF / LIST INFO / ID3) Parser

    private static func parseWAV(handle: FileHandle, fileSize: UInt64, prefix: Data) -> ParsedAudioMetadata {
        var meta = ParsedAudioMetadata()
        var byteRate: UInt32 = 0
        var dataChunkSize: UInt32 = 0

        var pos: UInt64 = 12
        var guardChunks = 0

        while pos + 8 <= fileSize && guardChunks < 64 {
            guardChunks += 1
            guard let hdr = readSlice(handle: handle, prefix: prefix, offset: pos, count: 8), hdr.count == 8 else { break }
            let chunkId = String(data: hdr[0..<4], encoding: .ascii) ?? ""
            let chunkSize = UInt64(hdr.readUInt32LE(at: 4))
            let payloadStart = pos + 8
            guard payloadStart <= fileSize else { break }
            let safeSize = min(chunkSize, fileSize - payloadStart)

            switch chunkId {
            case "fmt ":
                if safeSize >= 16, let fmt = readSlice(handle: handle, prefix: prefix, offset: payloadStart, count: 16) {
                    meta.channels = Int(fmt.readUInt16LE(at: 2))
                    meta.sampleRate = Int(fmt.readUInt32LE(at: 4))
                    byteRate = fmt.readUInt32LE(at: 8)
                    meta.bitDepth = Int(fmt.readUInt16LE(at: 14))
                }
            case "data":
                dataChunkSize = UInt32(min(safeSize, UInt64(UInt32.max)))
            case "LIST":
                if safeSize >= 4 && safeSize <= 512 * 1024,
                   let listData = readSlice(handle: handle, prefix: prefix, offset: payloadStart, count: Int(safeSize)),
                   listData.hasASCII("INFO", at: 0) {
                    parseRiffInfo(listData, into: &meta)
                }
            case "id3 ", "ID3 ":
                if safeSize >= 10 && safeSize <= maxArtworkPayloadBytes,
                   let id3Data = readSlice(handle: handle, prefix: prefix, offset: payloadStart, count: Int(safeSize)) {
                    let (id3Meta, _) = parseID3v2(data: id3Data, start: 0)
                    merge(&meta, from: id3Meta, preferIncoming: true)
                }
            default:
                break
            }

            let padded = chunkSize + (chunkSize & 1)
            if padded == 0 && chunkId != "data" { break }
            pos = payloadStart + padded
        }

        if byteRate > 0 && dataChunkSize > 0 {
            meta.durationMs = Int64((Double(dataChunkSize) / Double(byteRate)) * 1000.0)
        }
        return meta
    }

    private static func parseRiffInfo(_ data: Data, into meta: inout ParsedAudioMetadata) {
        var pos = 4
        while pos + 8 <= data.count {
            let id = String(data: data[pos..<(pos + 4)], encoding: .ascii) ?? ""
            let len = Int(data.readUInt32LE(at: pos + 4))
            pos += 8
            guard len >= 0, pos + len <= data.count else { break }
            let val = (String(data: data[pos..<(pos + len)], encoding: .utf8)
                ?? String(data: data[pos..<(pos + len)], encoding: .isoLatin1))?
                .replacingOccurrences(of: "\0", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let val, !val.isEmpty {
                switch id {
                case "INAM": if meta.title == nil { meta.title = val }
                case "IART": if meta.artist == nil { meta.artist = val }
                case "IPRD": if meta.album == nil { meta.album = val }
                default: break
                }
            }
            pos += len + (len & 1)
        }
    }

    // MARK: - AIFF / AIFC Parser

    private static func parseAIFF(handle: FileHandle, fileSize: UInt64, prefix: Data) -> ParsedAudioMetadata {
        var meta = ParsedAudioMetadata()
        var pos: UInt64 = 12
        var guardChunks = 0

        while pos + 8 <= fileSize && guardChunks < 64 {
            guardChunks += 1
            guard let hdr = readSlice(handle: handle, prefix: prefix, offset: pos, count: 8), hdr.count == 8 else { break }
            let chunkId = String(data: hdr[0..<4], encoding: .ascii) ?? ""
            let chunkSize = UInt64(hdr.readUInt32BE(at: 4))
            let payloadStart = pos + 8
            guard payloadStart <= fileSize else { break }
            let safeSize = min(chunkSize, fileSize - payloadStart)

            switch chunkId {
            case "COMM":
                if safeSize >= 18, let comm = readSlice(handle: handle, prefix: prefix, offset: payloadStart, count: 18) {
                    meta.channels = Int(comm.readUInt16BE(at: 0))
                    let sampleFrames = comm.readUInt32BE(at: 2)
                    meta.bitDepth = Int(comm.readUInt16BE(at: 6))
                    let sr = readIEEE80Extended(comm, at: 8)
                    if sr > 0 && sr.isFinite {
                        meta.sampleRate = Int(sr.rounded())
                        if sampleFrames > 0 {
                            meta.durationMs = Int64((Double(sampleFrames) / sr) * 1000.0)
                        }
                    }
                }
            case "NAME":
                if safeSize <= 4096, let d = readSlice(handle: handle, prefix: prefix, offset: payloadStart, count: Int(safeSize)),
                   let s = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                    if meta.title == nil { meta.title = s }
                }
            case "AUTH":
                if safeSize <= 4096, let d = readSlice(handle: handle, prefix: prefix, offset: payloadStart, count: Int(safeSize)),
                   let s = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                    if meta.artist == nil { meta.artist = s }
                }
            case "ID3 ", "id3 ":
                if safeSize >= 10 && safeSize <= maxArtworkPayloadBytes,
                   let id3Data = readSlice(handle: handle, prefix: prefix, offset: payloadStart, count: Int(safeSize)) {
                    let (id3Meta, _) = parseID3v2(data: id3Data, start: 0)
                    merge(&meta, from: id3Meta, preferIncoming: true)
                }
            default:
                break
            }

            let padded = chunkSize + (chunkSize & 1)
            if padded == 0 && chunkId != "SSND" { break }
            pos = payloadStart + padded
        }
        return meta
    }

    private static func readIEEE80Extended(_ data: Data, at offset: Int) -> Double {
        guard offset + 10 <= data.count else { return 0 }
        let exp = Int(((UInt16(data[offset]) & 0x7F) << 8) | UInt16(data[offset + 1]))
        var mantissa: UInt64 = 0
        for i in 0..<8 {
            mantissa = (mantissa << 8) | UInt64(data[offset + 2 + i])
        }
        guard exp != 0 || mantissa != 0 else { return 0 }
        return ldexp(Double(mantissa), exp - 16383 - 63)
    }

    // MARK: - OGG (Vorbis / Opus) Parser

    private static func parseOGG(handle: FileHandle, fileSize: UInt64, prefix: Data) -> ParsedAudioMetadata {
        var meta = ParsedAudioMetadata()
        var bestPicPriority = -1

        // Reassemble up to 48 Ogg header pages (supports embedded base64 covers up to ~3 MB)
        var streamPayload = Data()
        var pos: UInt64 = 0
        var pages = 0

        while pos + 27 <= fileSize && pages < 48 && streamPayload.count < 4 * 1024 * 1024 {
            guard let pageHdr = readSlice(handle: handle, prefix: prefix, offset: pos, count: 27),
                  pageHdr.count == 27,
                  pageHdr.hasASCII("OggS", at: 0) else { break }
            let segCount = Int(pageHdr[26])
            let segOffset = pos + 27
            guard segOffset + UInt64(segCount) <= fileSize,
                  let segTable = readSlice(handle: handle, prefix: prefix, offset: segOffset, count: segCount) else { break }

            var bodyLen = 0
            for i in 0..<segCount {
                bodyLen += Int(segTable[i])
            }
            let bodyOffset = segOffset + UInt64(segCount)
            guard bodyOffset + UInt64(bodyLen) <= fileSize else { break }
            if bodyLen > 0, let body = readSlice(handle: handle, prefix: prefix, offset: bodyOffset, count: bodyLen) {
                streamPayload.append(body)
            }
            pos = bodyOffset + UInt64(bodyLen)
            pages += 1
        }

        // OpusHead (channels + sample rate)
        if let opusHead = streamPayload.range(of: Data("OpusHead".utf8)),
           opusHead.lowerBound + 16 <= streamPayload.count {
            let base = opusHead.lowerBound
            meta.channels = max(1, Int(streamPayload[base + 9]))
            meta.sampleRate = 48_000
            meta.bitDepth = 16
        }

        // Vorbis ID header (\x01vorbis)
        let vorbisIdSig = Data([0x01, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73])
        if let vHead = streamPayload.range(of: vorbisIdSig),
           vHead.lowerBound + 16 <= streamPayload.count {
            let base = vHead.lowerBound
            meta.channels = max(1, Int(streamPayload[base + 11]))
            meta.sampleRate = Int(streamPayload.readUInt32LE(at: base + 12))
            meta.bitDepth = 16
        }

        // OpusTags comments
        if let opusTags = streamPayload.range(of: Data("OpusTags".utf8)) {
            let start = opusTags.upperBound
            parseVorbisComments(data: streamPayload, start: start, length: streamPayload.count - start, into: &meta, bestPicPriority: &bestPicPriority)
        }

        // Vorbis comments (\x03vorbis)
        let vorbisCommentSig = Data([0x03, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73])
        if let vComm = streamPayload.range(of: vorbisCommentSig) {
            let start = vComm.upperBound
            parseVorbisComments(data: streamPayload, start: start, length: streamPayload.count - start, into: &meta, bestPicPriority: &bestPicPriority)
        }

        return meta
    }

    // MARK: - Helpers

    private static func readSlice(handle: FileHandle, prefix: Data, offset: UInt64, count: Int) -> Data? {
        guard count > 0 else { return nil }
        if offset + UInt64(count) <= UInt64(prefix.count) {
            let lo = Int(offset)
            return Data(prefix[lo..<(lo + count)])
        }
        do {
            try handle.seek(toOffset: offset)
            return try handle.read(upToCount: count)
        } catch {
            return nil
        }
    }

    private static func merge(_ dst: inout ParsedAudioMetadata, from src: ParsedAudioMetadata, preferIncoming: Bool = false) {
        if preferIncoming {
            if let v = src.title, !v.isEmpty { dst.title = v }
            if let v = src.artist, !v.isEmpty { dst.artist = v }
            if let v = src.album, !v.isEmpty { dst.album = v }
            if let v = src.lyrics, !v.isEmpty { dst.lyrics = v }
            if let v = src.artworkData, !v.isEmpty { dst.artworkData = v }
            if src.durationMs > 0 { dst.durationMs = src.durationMs }
            if src.sampleRate > 0 { dst.sampleRate = src.sampleRate }
            if src.bitDepth > 0 { dst.bitDepth = src.bitDepth }
            if src.channels > 0 { dst.channels = src.channels }
        } else {
            if dst.title == nil, let v = src.title, !v.isEmpty { dst.title = v }
            if dst.artist == nil, let v = src.artist, !v.isEmpty { dst.artist = v }
            if dst.album == nil, let v = src.album, !v.isEmpty { dst.album = v }
            if dst.lyrics == nil, let v = src.lyrics, !v.isEmpty { dst.lyrics = v }
            if dst.artworkData == nil, let v = src.artworkData, !v.isEmpty { dst.artworkData = v }
            if dst.durationMs == 0 && src.durationMs > 0 { dst.durationMs = src.durationMs }
            if dst.sampleRate == 0 && src.sampleRate > 0 { dst.sampleRate = src.sampleRate }
            if dst.bitDepth == 0 && src.bitDepth > 0 { dst.bitDepth = src.bitDepth }
            if dst.channels == 0 && src.channels > 0 { dst.channels = src.channels }
        }
    }
}

private extension Data {
    func hasASCII(_ str: String, at offset: Int) -> Bool {
        let bytes = Array(str.utf8)
        guard offset >= 0, offset + bytes.count <= count else { return false }
        for i in 0..<bytes.count {
            if self[startIndex + offset + i] != bytes[i] { return false }
        }
        return true
    }

    func readUInt16LE(at offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= count else { return 0 }
        let i = startIndex + offset
        return UInt16(self[i]) | (UInt16(self[i + 1]) << 8)
    }

    func readUInt16BE(at offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= count else { return 0 }
        let i = startIndex + offset
        return (UInt16(self[i]) << 8) | UInt16(self[i + 1])
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= count else { return 0 }
        let i = startIndex + offset
        return UInt32(self[i])
            | (UInt32(self[i + 1]) << 8)
            | (UInt32(self[i + 2]) << 16)
            | (UInt32(self[i + 3]) << 24)
    }

    func readUInt32BE(at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= count else { return 0 }
        let i = startIndex + offset
        return (UInt32(self[i]) << 24)
            | (UInt32(self[i + 1]) << 16)
            | (UInt32(self[i + 2]) << 8)
            | UInt32(self[i + 3])
    }

    func readSynchsafe32(at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= count else { return 0 }
        let i = startIndex + offset
        return (UInt32(self[i] & 0x7F) << 21)
            | (UInt32(self[i + 1] & 0x7F) << 14)
            | (UInt32(self[i + 2] & 0x7F) << 7)
            | UInt32(self[i + 3] & 0x7F)
    }
}
