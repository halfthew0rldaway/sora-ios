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

        // Turntable grows generously from SE -> iPhone 11 -> Pro Max -> iPad
        XCTAssertGreaterThan(ip11.turntableSize, se.turntableSize)
        XCTAssertGreaterThanOrEqual(proMax.turntableSize, ip11.turntableSize)
        XCTAssertGreaterThan(ipad.turntableSize, proMax.turntableSize)
        // iPhone 11 turntable should use a large, balanced share of the 414pt screen width
        XCTAssertGreaterThanOrEqual(ip11.turntableSize, 340)

        // Card width stays safely inside screen bounds on every form factor
        XCTAssertLessThanOrEqual(se.cardMaxWidth, se.width)
        XCTAssertLessThanOrEqual(ip11.cardMaxWidth, ip11.width)
        XCTAssertLessThanOrEqual(landscape.sheetMaxWidth, 600)
        XCTAssertLessThanOrEqual(ipad.sheetMaxWidth, 620)
    }
}
