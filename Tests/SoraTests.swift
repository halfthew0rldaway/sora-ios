import XCTest
@testable import Sora

final class SoraTests: XCTestCase {

    private func makeTracks(_ count: Int) -> [TrackModel] {
        (0..<count).map { i in
            TrackModel(
                id: "t\(i)",
                title: "Track \(i)",
                artist: "Artist \(i % 3)",
                album: "Album \(i % 2)",
                durationMs: 180_000,
                filePath: "/music/track_\(i).flac",
                format: "flac",
                sampleRate: 96_000,
                bitDepth: 24
            )
        }
    }

    private func writeTempFile(name: String, data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sora_test_\(UUID().uuidString)_\(name)")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func appendUInt32BE(_ d: inout Data, _ v: UInt32) {
        d.append(UInt8((v >> 24) & 0xFF))
        d.append(UInt8((v >> 16) & 0xFF))
        d.append(UInt8((v >> 8) & 0xFF))
        d.append(UInt8(v & 0xFF))
    }

    private func appendUInt32LE(_ d: inout Data, _ v: UInt32) {
        d.append(UInt8(v & 0xFF))
        d.append(UInt8((v >> 8) & 0xFF))
        d.append(UInt8((v >> 16) & 0xFF))
        d.append(UInt8((v >> 24) & 0xFF))
    }

    private func appendUInt16LE(_ d: inout Data, _ v: UInt16) {
        d.append(UInt8(v & 0xFF))
        d.append(UInt8((v >> 8) & 0xFF))
    }

    private func appendSynchsafe32(_ d: inout Data, _ v: UInt32) {
        d.append(UInt8((v >> 21) & 0x7F))
        d.append(UInt8((v >> 14) & 0x7F))
        d.append(UInt8((v >> 7) & 0x7F))
        d.append(UInt8(v & 0x7F))
    }

    // MARK: - Queue State Machine Tests

    func testPlaySongFromContextPreservesUserQueuedSongs() {
        let library = makeTracks(6)
        var state = QueueManager.setQueue(state: QueueState(), tracks: library, startIndex: 0)
        state = QueueManager.addToQueue(state: state, song: library[4])
        state = QueueManager.addToQueue(state: state, song: library[5])

        XCTAssertEqual(state.userQueuedCount, 2)

        // Switching to a different library song must NEVER destroy queued songs
        let switched = QueueManager.playSongFromContext(state: state, song: library[2], contextTracks: library)
        XCTAssertEqual(switched.activeTrack?.id, "t2")
        XCTAssertEqual(switched.userQueuedCount, 2)
        XCTAssertEqual(switched.upcomingItems.prefix(2).map(\.track.id), ["t4", "t5"])
    }

    func testPlayNextInsertsImmediatelyAfterActiveTrack() {
        let library = makeTracks(5)
        var state = QueueManager.setQueue(state: QueueState(), tracks: library, startIndex: 1)
        state = QueueManager.addToQueue(state: state, song: library[4])
        state = QueueManager.playNext(state: state, song: library[3])

        XCTAssertEqual(state.upcomingItems.prefix(2).map(\.track.id), ["t3", "t4"])
    }

    func testShuffleKeepsActiveAndUserQueuedSongsInPlace() {
        let library = makeTracks(10)
        var state = QueueManager.setQueue(state: QueueState(), tracks: library, startIndex: 0)
        state = QueueManager.addToQueue(state: state, song: library[8])
        state = QueueManager.addToQueue(state: state, song: library[9])

        let shuffled = QueueManager.toggleShuffle(state: state)
        XCTAssertEqual(shuffled.shuffleMode, .on)
        XCTAssertEqual(shuffled.activeTrack?.id, "t0")
        XCTAssertEqual(shuffled.upcomingItems.prefix(2).map(\.track.id), ["t8", "t9"])

        let unshuffled = QueueManager.toggleShuffle(state: shuffled)
        XCTAssertEqual(unshuffled.shuffleMode, .off)
        XCTAssertEqual(unshuffled.upcomingItems.prefix(2).map(\.track.id), ["t8", "t9"])
    }

    func testQueue500OpStressTestMaintainsValidBounds() {
        let library = makeTracks(25)
        var state = QueueManager.setQueue(state: QueueState(), tracks: library, startIndex: 0)

        for step in 0..<500 {
            switch step % 7 {
            case 0:
                state = QueueManager.addToQueue(state: state, song: library[step % library.count])
            case 1:
                state = QueueManager.playNext(state: state, song: library[(step + 3) % library.count])
            case 2:
                state = QueueManager.next(state: state)
            case 3:
                state = QueueManager.prev(state: state)
            case 4:
                state = QueueManager.toggleShuffle(state: state)
            case 5:
                if state.queue.count > 2 {
                    state = QueueManager.removeItem(state: state, index: state.queue.count - 1)
                }
            default:
                state = QueueManager.playSongFromContext(state: state, song: library[step % library.count], contextTracks: library)
            }

            if !state.queue.isEmpty {
                XCTAssertTrue(state.queue.indices.contains(state.currentIndex))
            } else {
                XCTAssertEqual(state.currentIndex, 0)
            }
        }
    }

    // MARK: - Lyrics & Layout Tests

    func testLrcParserHandlesMultiTimestampAndFractions() {
        let raw = """
        [00:12.50]First line
        [00:20.5][01:05.125]Chorus line
        [00:15.00]Second line
        """
        let lines = LyricsRepository.parseLrc(raw)
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(lines[0].timeMs, 12_500)
        XCTAssertEqual(lines[0].text, "First line")
        XCTAssertEqual(lines[1].timeMs, 15_000)
        XCTAssertEqual(lines[2].timeMs, 20_500)
        XCTAssertEqual(lines[2].text, "Chorus line")
        XCTAssertEqual(lines[3].timeMs, 65_125)
        XCTAssertEqual(lines[3].text, "Chorus line")
    }

    func testLayoutMetricsScaleResponsivelyAcrossDevices() {
        let se = SoraLayoutMetrics(width: 375, height: 667)
        let ip11 = SoraLayoutMetrics(width: 414, height: 896)
        let proMax = SoraLayoutMetrics(width: 430, height: 932)
        let landscape = SoraLayoutMetrics(width: 896, height: 414)
        let ipad = SoraLayoutMetrics(width: 1024, height: 1366)

        XCTAssertTrue(se.isCompactWidth)
        XCTAssertTrue(se.isCompactHeight)
        XCTAssertFalse(ip11.isCompactWidth)
        XCTAssertFalse(ip11.isLandscape)
        XCTAssertTrue(landscape.isLandscape)
        XCTAssertTrue(ipad.isPad)

        XCTAssertGreaterThan(ip11.turntableSize, se.turntableSize)
        XCTAssertGreaterThanOrEqual(proMax.turntableSize, ip11.turntableSize)
        XCTAssertGreaterThan(ipad.turntableSize, proMax.turntableSize)
        XCTAssertGreaterThanOrEqual(ip11.turntableSize, 340)

        XCTAssertLessThanOrEqual(se.cardMaxWidth, se.width)
        XCTAssertLessThanOrEqual(ip11.cardMaxWidth, ip11.width)
        XCTAssertLessThanOrEqual(landscape.sheetMaxWidth, 600)
        XCTAssertLessThanOrEqual(ipad.sheetMaxWidth, 620)
    }

    // MARK: - Universal Binary Metadata & Artwork Parser Tests

    func testFlacParserExtractsStreamInfoVorbisCommentsAndFrontCover() throws {
        var flac = Data("fLaC".utf8)

        // Block 0: STREAMINFO (34 bytes) -> 96000 Hz, 2 ch, 24-bit, 960000 samples (10.0s)
        var streamInfo = Data(repeating: 0, count: 34)
        let sr: UInt64 = 96_000
        let chMinus1: UInt64 = 1 // 2 channels
        let bpsMinus1: UInt64 = 23 // 24-bit
        let totalSamples: UInt64 = 960_000
        let srHi: UInt64 = (sr & 0x0F) << 4
        let chBits: UInt64 = (chMinus1 & 0x07) << 1
        let bpsHi: UInt64 = (bpsMinus1 >> 4) & 0x01
        let bpsLo: UInt64 = (bpsMinus1 & 0x0F) << 4
        let sampHi: UInt64 = (totalSamples >> 32) & 0x0F
        streamInfo[10] = UInt8((sr >> 12) & 0xFF)
        streamInfo[11] = UInt8((sr >> 4) & 0xFF)
        streamInfo[12] = UInt8(srHi | chBits | bpsHi)
        streamInfo[13] = UInt8(bpsLo | sampHi)
        streamInfo[14] = UInt8((totalSamples >> 24) & 0xFF)
        streamInfo[15] = UInt8((totalSamples >> 16) & 0xFF)
        streamInfo[16] = UInt8((totalSamples >> 8) & 0xFF)
        streamInfo[17] = UInt8(totalSamples & 0xFF)
        flac.append(contentsOf: [0x00, 0x00, 0x00, 34])
        flac.append(streamInfo)

        // Block 4: VORBIS_COMMENT
        var vc = Data()
        let vendor = Data("SoraTest".utf8)
        appendUInt32LE(&vc, UInt32(vendor.count))
        vc.append(vendor)
        let comments = [
            "TITLE=Panasea",
            "ARTIST=rumahsakit",
            "ALBUM=1+2",
            "LYRICS=[00:05.00]Testing embedded lyrics"
        ]
        appendUInt32LE(&vc, UInt32(comments.count))
        for c in comments {
            let b = Data(c.utf8)
            appendUInt32LE(&vc, UInt32(b.count))
            vc.append(b)
        }
        flac.append(0x04)
        flac.append(UInt8((vc.count >> 16) & 0xFF))
        flac.append(UInt8((vc.count >> 8) & 0xFF))
        flac.append(UInt8(vc.count & 0xFF))
        flac.append(vc)

        // Block 6: PICTURE (type 4 = Back Cover, followed by type 3 = Front Cover)
        func makePicBlock(type: UInt32, imgBytes: Data) -> Data {
            var p = Data()
            appendUInt32BE(&p, type)
            let mime = Data("image/jpeg".utf8)
            appendUInt32BE(&p, UInt32(mime.count))
            p.append(mime)
            appendUInt32BE(&p, 0) // desc
            appendUInt32BE(&p, 500) // w
            appendUInt32BE(&p, 500) // h
            appendUInt32BE(&p, 24) // depth
            appendUInt32BE(&p, 0) // colors
            appendUInt32BE(&p, UInt32(imgBytes.count))
            p.append(imgBytes)
            return p
        }

        let backImg = Data(repeating: 0xAA, count: 64)
        let frontImg = Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(repeating: 0x55, count: 60)

        let backBlock = makePicBlock(type: 4, imgBytes: backImg)
        flac.append(0x06)
        flac.append(UInt8((backBlock.count >> 16) & 0xFF))
        flac.append(UInt8((backBlock.count >> 8) & 0xFF))
        flac.append(UInt8(backBlock.count & 0xFF))
        flac.append(backBlock)

        let frontBlock = makePicBlock(type: 3, imgBytes: frontImg)
        flac.append(0x86) // isLast = true, type = 6
        flac.append(UInt8((frontBlock.count >> 16) & 0xFF))
        flac.append(UInt8((frontBlock.count >> 8) & 0xFF))
        flac.append(UInt8(frontBlock.count & 0xFF))
        flac.append(frontBlock)

        let url = try writeTempFile(name: "test.flac", data: flac)
        let parsed = AudioMetadataParser.parse(url: url)

        XCTAssertEqual(parsed.title, "Panasea")
        XCTAssertEqual(parsed.artist, "rumahsakit")
        XCTAssertEqual(parsed.album, "1+2")
        XCTAssertEqual(parsed.lyrics, "[00:05.00]Testing embedded lyrics")
        XCTAssertEqual(parsed.sampleRate, 96_000)
        XCTAssertEqual(parsed.bitDepth, 24)
        XCTAssertEqual(parsed.channels, 2)
        XCTAssertEqual(parsed.durationMs, 10_000)
        XCTAssertEqual(parsed.artworkData, frontImg) // Front cover (type 3) must win over Back cover (type 4)
        XCTAssertEqual(AudioMetadataParser.detectAudioFormat(at: url), "flac")
    }

    func testId3v23AndNonSynchsafeId3v24ArtworkExtraction() throws {
        func makeFrame(id: String, payload: Data, synchsafe: Bool) -> Data {
            var f = Data(id.utf8)
            if synchsafe {
                appendSynchsafe32(&f, UInt32(payload.count))
            } else {
                appendUInt32BE(&f, UInt32(payload.count))
            }
            f.append(contentsOf: [0x00, 0x00]) // flags
            f.append(payload)
            return f
        }

        // Test ID3v2.4 with a non-synchsafe APIC frame (> 127 bytes, e.g. 200 bytes -> 0x000000C8 has bit 7 set!)
        var apic = Data([0x03]) // UTF-8
        apic.append(Data("image/jpeg".utf8))
        apic.append(0x00)
        apic.append(0x03) // Front Cover
        apic.append(0x00) // empty description
        let fakeJpeg = Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(repeating: 0x42, count: 196)
        apic.append(fakeJpeg)

        var frames = Data()
        frames.append(makeFrame(id: "TIT2", payload: Data([0x03]) + Data("BIRDS OF A FEATHER".utf8), synchsafe: true))
        frames.append(makeFrame(id: "TPE1", payload: Data([0x03]) + Data("Billie Eilish".utf8), synchsafe: true))
        frames.append(makeFrame(id: "TALB", payload: Data([0x03]) + Data("HIT ME HARD AND SOFT".utf8), synchsafe: true))
        frames.append(makeFrame(id: "APIC", payload: apic, synchsafe: false)) // intentionally non-synchsafe!
        frames.append(makeFrame(id: "USLT", payload: Data([0x03]) + Data("eng".utf8) + Data([0x00]) + Data("I want you to stay".utf8), synchsafe: true))

        var mp3 = Data("ID3".utf8)
        mp3.append(contentsOf: [0x04, 0x00, 0x00]) // ID3v2.4.0
        appendSynchsafe32(&mp3, UInt32(frames.count))
        mp3.append(frames)

        let url = try writeTempFile(name: "song.mp3", data: mp3)
        let parsed = AudioMetadataParser.parse(url: url)

        XCTAssertEqual(parsed.title, "BIRDS OF A FEATHER")
        XCTAssertEqual(parsed.artist, "Billie Eilish")
        XCTAssertEqual(parsed.album, "HIT ME HARD AND SOFT")
        XCTAssertEqual(parsed.lyrics, "I want you to stay")
        XCTAssertEqual(parsed.artworkData, fakeJpeg)
        XCTAssertEqual(AudioMetadataParser.detectAudioFormat(at: url), "mp3")
    }

    func testMp4AtomParserExtractsTitleArtistAlbumCoverAndDuration() throws {
        func makeBox(_ type: Data, _ payload: Data) -> Data {
            var b = Data()
            appendUInt32BE(&b, UInt32(8 + payload.count))
            b.append(type)
            b.append(payload)
            return b
        }
        func makeIlstEntry(_ typeBytes: [UInt8], _ value: Data) -> Data {
            var dataAtomPayload = Data(repeating: 0, count: 8) // type + locale
            dataAtomPayload.append(value)
            return makeBox(Data(typeBytes), makeBox(Data("data".utf8), dataAtomPayload))
        }

        // ftyp
        let ftyp = makeBox(Data("ftyp".utf8), Data("M4A ".utf8) + Data(repeating: 0, count: 8))

        // mvhd v0: timescale 1000, duration 210_000 ms (3:30)
        var mvhdPayload = Data(repeating: 0, count: 20)
        var ts = Data(); appendUInt32BE(&ts, 1000)
        var dur = Data(); appendUInt32BE(&dur, 210_000)
        mvhdPayload.replaceSubrange(12..<16, with: ts)
        mvhdPayload.replaceSubrange(16..<20, with: dur)
        let mvhd = makeBox(Data("mvhd".utf8), mvhdPayload)

        let coverBytes = Data([0x89, 0x50, 0x4E, 0x47]) + Data(repeating: 0x33, count: 60)
        var ilstBody = Data()
        ilstBody.append(makeIlstEntry([0xA9, 0x6E, 0x61, 0x6D], Data("When will this all end?".utf8)))
        ilstBody.append(makeIlstEntry([0xA9, 0x41, 0x52, 0x54], Data("Conversation Without Talk".utf8)))
        ilstBody.append(makeIlstEntry([0xA9, 0x61, 0x6C, 0x62], Data("Late Night".utf8)))
        ilstBody.append(makeIlstEntry(Array("covr".utf8), coverBytes))
        let ilst = makeBox(Data("ilst".utf8), ilstBody)

        let metaBox = makeBox(Data("meta".utf8), Data(repeating: 0, count: 4) + ilst)
        let udta = makeBox(Data("udta".utf8), metaBox)
        let moov = makeBox(Data("moov".utf8), mvhd + udta)

        let url = try writeTempFile(name: "track.m4a", data: ftyp + moov)
        let parsed = AudioMetadataParser.parse(url: url)

        XCTAssertEqual(parsed.title, "When will this all end?")
        XCTAssertEqual(parsed.artist, "Conversation Without Talk")
        XCTAssertEqual(parsed.album, "Late Night")
        XCTAssertEqual(parsed.durationMs, 210_000)
        XCTAssertEqual(parsed.artworkData, coverBytes)
        XCTAssertEqual(AudioMetadataParser.detectAudioFormat(at: url), "m4a")
    }

    func testWavParserExtractsFormatDurationAndListInfo() throws {
        var fmt = Data()
        appendUInt16LE(&fmt, 1) // PCM
        appendUInt16LE(&fmt, 2) // 2 channels
        appendUInt32LE(&fmt, 44_100) // sample rate
        appendUInt32LE(&fmt, 176_400) // byteRate = 44100 * 2 * 2
        appendUInt16LE(&fmt, 4) // blockAlign
        appendUInt16LE(&fmt, 16) // bitDepth

        func makeInfoField(_ id: String, _ str: String) -> Data {
            var b = Data(str.utf8)
            b.append(0x00)
            var out = Data(id.utf8)
            appendUInt32LE(&out, UInt32(b.count))
            out.append(b)
            if (b.count & 1) == 1 { out.append(0x00) }
            return out
        }

        var listPayload = Data("INFO".utf8)
        listPayload.append(makeInfoField("INAM", "Studio Master"))
        listPayload.append(makeInfoField("IART", "Sora Band"))
        listPayload.append(makeInfoField("IPRD", "Analog Sessions"))

        let pcmData = Data(repeating: 0, count: 176_400 * 2) // exactly 2 seconds

        var body = Data("WAVE".utf8)
        body.append(Data("fmt ".utf8)); appendUInt32LE(&body, UInt32(fmt.count)); body.append(fmt)
        body.append(Data("LIST".utf8)); appendUInt32LE(&body, UInt32(listPayload.count)); body.append(listPayload)
        body.append(Data("data".utf8)); appendUInt32LE(&body, UInt32(pcmData.count)); body.append(pcmData)

        var wav = Data("RIFF".utf8)
        appendUInt32LE(&wav, UInt32(body.count))
        wav.append(body)

        let url = try writeTempFile(name: "master.wav", data: wav)
        let parsed = AudioMetadataParser.parse(url: url)

        XCTAssertEqual(parsed.title, "Studio Master")
        XCTAssertEqual(parsed.artist, "Sora Band")
        XCTAssertEqual(parsed.album, "Analog Sessions")
        XCTAssertEqual(parsed.sampleRate, 44_100)
        XCTAssertEqual(parsed.bitDepth, 16)
        XCTAssertEqual(parsed.channels, 2)
        XCTAssertEqual(parsed.durationMs, 2_000)
        XCTAssertEqual(AudioMetadataParser.detectAudioFormat(at: url), "wav")
    }

    func testFilenameFallbackAndCorruptFileSafety() throws {
        let p1 = AudioMetadataParser.parseFilenameFallback("01 - rumahsakit - Panasea")
        XCTAssertEqual(p1.title, "Panasea")
        XCTAssertEqual(p1.artist, "rumahsakit")

        let p2 = AudioMetadataParser.parseFilenameFallback("Billie Eilish - BIRDS OF A FEATHER")
        XCTAssertEqual(p2.title, "BIRDS OF A FEATHER")
        XCTAssertEqual(p2.artist, "Billie Eilish")

        let p3 = AudioMetadataParser.parseFilenameFallback("03. Yellow")
        XCTAssertEqual(p3.title, "Yellow")
        XCTAssertNil(p3.artist)

        // Truncated/corrupt garbage bytes must never crash
        let junkURL = try writeTempFile(name: "corrupt.flac", data: Data([0x66, 0x4C, 0x61, 0x43, 0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x01, 0x02, 0x03]))
        let parsed = AudioMetadataParser.parse(url: junkURL)
        XCTAssertNil(parsed.title)
        XCTAssertEqual(parsed.durationMs, 0)
    }

    func testLegacyPreferencesJsonDecodesSafelyWithoutDataLoss() throws {
        // Simulates a v2.0.4 prefs.json lacking the newer `metadataSchemaVersion` key
        let legacyJSON = """
        {
          "isBitPerfect": true,
          "volume": 0.85,
          "themeMode": "dark",
          "activeIndex": 3,
          "lastPositionMs": 42000
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(UserPreferences.self, from: legacyJSON)
        XCTAssertTrue(decoded.isBitPerfect)
        XCTAssertEqual(decoded.volume, 0.85, accuracy: 0.001)
        XCTAssertEqual(decoded.themeMode, .dark)
        XCTAssertEqual(decoded.activeIndex, 3)
        XCTAssertEqual(decoded.lastPositionMs, 42_000)
        XCTAssertEqual(decoded.metadataSchemaVersion, 0) // triggers one-time v2.0.5 enrichment
    }
}
