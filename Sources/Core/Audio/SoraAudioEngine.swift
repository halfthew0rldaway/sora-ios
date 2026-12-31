import Foundation
import AVFoundation
import CoreMedia
import MediaPlayer
import UIKit

/// Native iOS CoreAudio / AVAudioEngine Audiophile Playback Engine with automatic AVPlayer fallback.
///
/// Primary path (99%+ of FLAC, ALAC, WAV, AIFF, MP3, M4A, AAC):
/// - `AVAudioPlayerNode` -> `AVAudioUnitEQ` (10-band parametric + globalGain Preamp) -> `mainMixerNode`
/// - Bit-Perfect Mode: bypasses EQ, resets preamp to 0 dB, locks node volume to 1.0, requests exact
///   native hardware sample rate via `AVAudioSession.setPreferredSampleRate`.
/// - DSP Mode: enables 10-band parametric EQ (`31..16k Hz`), Preamp (`-12..+12 dB`), and Mid/Side Width.
///
/// Safeguard fallback:
/// - If `AVAudioFile` / `AVAudioEngine` ever fails to open or decode a quirky container/codec,
///   logs the exact error to `SoraCrashLogger` (visible in Diagnostics -> Crash Log) and seamlessly
///   falls back to `AVPlayer` so the user's music ALWAYS plays.
final class SoraAudioEngine {

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let eqNode = AVAudioUnitEQ(numberOfBands: 10)
    private let feederQueue = DispatchQueue(label: "com.sora.audio.feeder", qos: .userInitiated)

    // Seamless fallback player if AVAudioFile/AVAudioEngine rejects a quirky file format
    private var fallbackPlayer: AVPlayer? = nil
    private var fallbackEndObserver: NSObjectProtocol? = nil
    private var fallbackStatusObservation: NSKeyValueObservation? = nil
    private var usingFallback: Bool = false

    private var currentFile: AVAudioFile?
    private var currentTrack: TrackModel?
    private var currentURL: URL?
    private var activeSecurityScopedRoot: URL?

    private var playToken: UInt64 = 0
    private var pendingBuffers: Int = 0
    private var reachedEOF: Bool = false
    private var baseFrameOffset: AVAudioFramePosition = 0
    private var totalFrames: AVAudioFramePosition = 0
    private var fileSampleRate: Double = 44_100
    private var fileBitDepth: Int = 16
    private var fileChannels: Int = 2
    private var lastKnownPositionMs: Int64 = 0

    // Audio settings mirrored onto feederQueue safely
    private var isBitPerfect: Bool = false
    private var eqGains10: [Float] = Array(repeating: 0, count: 10)
    private var preampDb: Float = 0
    private var stereoWidth: Float = 1.0
    private var volume: Float = 0.75
    private var isPlayingState: Bool = false

    // Sleep timer
    private var sleepTimerEndTime: Date? = nil
    private var progressTimer: Timer? = nil

    // Callbacks (always delivered on MainActor)
    var onStateChanged: ((PlaybackUiState) -> Void)?
    var onTrackFinished: (() -> Void)?
    var onRemoteNext: (() -> Void)?
    var onRemotePrev: (() -> Void)?
    var onRemoteTogglePlayPause: (() -> Void)?
    var onRemoteSeek: ((Int64) -> Void)?
    var onRouteNotice: ((String) -> Void)?

    init() {
        configureEqBands()
        attachNodes()
        setupAudioSessionObservers()
        setupRemoteCommands()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        cleanupFallbackPlayerLocked()
        progressTimer?.invalidate()
        engine.stop()
    }

    // MARK: - Setup

    private func configureEqBands() {
        for i in 0..<min(eqNode.bands.count, EqPreset.bandFrequencies10.count) {
            let band = eqNode.bands[i]
            band.filterType = .parametric
            band.frequency = EqPreset.bandFrequencies10[i]
            band.bandwidth = 1.0
            band.gain = 0.0
            band.bypass = false
        }
        eqNode.globalGain = 0.0
        eqNode.bypass = false
    }

    private func attachNodes() {
        engine.attach(playerNode)
        engine.attach(eqNode)
        engine.connect(playerNode, to: eqNode, format: nil)
        engine.connect(eqNode, to: engine.mainMixerNode, format: nil)
    }

    func setSecurityScopedRoot(_ url: URL?) {
        feederQueue.async { [weak self] in
            self?.activeSecurityScopedRoot = url
        }
    }

    /// Updates Lock Screen / Control Center metadata & cover art live when background
    /// enrichment finishes extracting tags/artwork for the currently loaded track.
    func refreshTrackMetadata(_ track: TrackModel) {
        feederQueue.async { [weak self] in
            guard let self, self.currentTrack?.id == track.id else { return }
            self.currentTrack = track
            self.publishStateLocked(updateNowPlaying: true)
        }
    }

    // MARK: - Playback Control

    func loadAndPlay(track: TrackModel, startPositionMs: Int64 = 0, autoPlay: Bool = true) {
        feederQueue.async { [weak self] in
            guard let self else { return }
            self.loadTrackLocked(track: track, startPositionMs: startPositionMs, autoPlay: autoPlay)
        }
    }

    func play() {
        feederQueue.async { [weak self] in
            guard let self else { return }
            guard let track = self.currentTrack else { return }
            if self.usingFallback, let fp = self.fallbackPlayer {
                if self.isPlayingState && fp.timeControlStatus == .playing { return }
                do {
                    try self.activateSession(preferredRate: self.fileSampleRate)
                    fp.volume = self.isBitPerfect ? 1.0 : self.volume
                    fp.play()
                    self.isPlayingState = true
                    self.publishStateLocked(updateNowPlaying: true)
                    self.startProgressTimerOnMain()
                } catch {
                    SoraCrashLogger.logRuntimeIssue(context: "AVPlayer.play", message: error.localizedDescription)
                }
                return
            }
            if self.isPlayingState && self.playerNode.isPlaying { return }
            if self.currentFile == nil {
                self.loadTrackLocked(track: track, startPositionMs: self.lastKnownPositionMs, autoPlay: true)
                return
            }
            do {
                try self.activateSession(preferredRate: self.fileSampleRate)
                if !self.engine.isRunning {
                    self.engine.prepare()
                    try self.engine.start()
                }
                if self.pendingBuffers == 0 {
                    self.loadTrackLocked(track: track, startPositionMs: self.lastKnownPositionMs, autoPlay: true)
                    return
                }
                self.playerNode.play()
                self.isPlayingState = true
                self.publishStateLocked(updateNowPlaying: true)
                self.startProgressTimerOnMain()
            } catch {
                SoraCrashLogger.logRuntimeIssue(context: "AudioEngine.play", message: error.localizedDescription)
                self.loadTrackLocked(track: track, startPositionMs: self.lastKnownPositionMs, autoPlay: true)
            }
        }
    }

    func pause() {
        feederQueue.async { [weak self] in
            guard let self else { return }
            self.lastKnownPositionMs = self.computePositionMsLocked()
            if self.usingFallback {
                self.fallbackPlayer?.pause()
            } else if self.playerNode.isPlaying {
                self.playerNode.pause()
            }
            self.isPlayingState = false
            self.publishStateLocked(updateNowPlaying: true)
            self.stopProgressTimerOnMain()
        }
    }

    func seek(toMs targetMs: Int64) {
        feederQueue.async { [weak self] in
            guard let self, let track = self.currentTrack else { return }
            let durationMs = self.computeDurationMsLocked()
            let clamped = max(0, min(targetMs, durationMs))
            if self.usingFallback, let fp = self.fallbackPlayer {
                let cm = CMTime(seconds: Double(clamped) / 1000.0, preferredTimescale: 1000)
                self.lastKnownPositionMs = clamped
                fp.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
                self.publishStateLocked(updateNowPlaying: true)
                return
            }
            let wasPlaying = self.isPlayingState
            self.loadTrackLocked(track: track, startPositionMs: clamped, autoPlay: wasPlaying)
        }
    }

    func currentPositionMs() -> Int64 {
        feederQueue.sync {
            computePositionMsLocked()
        }
    }

    // MARK: - Audio Mode & DSP

    func setBitPerfect(_ enabled: Bool) {
        feederQueue.async { [weak self] in
            guard let self else { return }
            self.isBitPerfect = enabled
            if self.usingFallback {
                self.fallbackPlayer?.volume = enabled ? 1.0 : self.volume
            } else {
                self.applyDspLocked()
            }
            if self.currentFile != nil || self.usingFallback {
                try? self.activateSession(preferredRate: self.fileSampleRate)
            }
            self.publishStateLocked(updateNowPlaying: false)
        }
    }

    func setEqBand(index: Int, gainDb: Float) {
        feederQueue.async { [weak self] in
            guard let self, index >= 0, index < 10 else { return }
            let clamped = max(-12, min(12, gainDb))
            self.eqGains10[index] = clamped
            if !self.isBitPerfect {
                self.eqNode.bands[index].gain = clamped
            }
        }
    }

    func applyAllEqBands(_ gains: [Float]) {
        feederQueue.async { [weak self] in
            guard let self else { return }
            for i in 0..<min(10, gains.count) {
                self.eqGains10[i] = max(-12, min(12, gains[i]))
            }
            self.applyDspLocked()
        }
    }

    func setPreampDb(_ db: Float) {
        feederQueue.async { [weak self] in
            guard let self else { return }
            self.preampDb = max(-12, min(12, db))
            if !self.isBitPerfect {
                self.eqNode.globalGain = self.preampDb
            }
        }
    }

    func setStereoWidth(_ width: Float) {
        feederQueue.async { [weak self] in
            guard let self else { return }
            self.stereoWidth = max(0.0, min(2.0, width))
        }
    }

    func setVolume(_ vol: Float) {
        feederQueue.async { [weak self] in
            guard let self else { return }
            self.volume = max(0.0, min(1.0, vol))
            if self.usingFallback {
                if !self.isBitPerfect {
                    self.fallbackPlayer?.volume = self.volume
                }
            } else if !self.isBitPerfect {
                self.playerNode.volume = self.volume
            }
            self.publishStateLocked(updateNowPlaying: false)
        }
    }

    func setSleepTimer(minutes: Int?) {
        feederQueue.async { [weak self] in
            guard let self else { return }
            if let mins = minutes, mins > 0 {
                self.sleepTimerEndTime = Date().addingTimeInterval(TimeInterval(mins * 60))
                self.startProgressTimerOnMain()
            } else {
                self.sleepTimerEndTime = nil
            }
            self.publishStateLocked(updateNowPlaying: false)
        }
    }

    func refreshDiagnostics() {
        feederQueue.async { [weak self] in
            self?.publishStateLocked(updateNowPlaying: false)
        }
    }

    // MARK: - CoreAudio Buffer Feeder (Runs exclusively on feederQueue)

    private func loadTrackLocked(track: TrackModel, startPositionMs: Int64, autoPlay: Bool) {
        playToken &+= 1
        let token = playToken

        cleanupFallbackPlayerLocked()
        usingFallback = false

        playerNode.stop()
        pendingBuffers = 0
        reachedEOF = false
        currentTrack = track
        currentFile = nil
        lastKnownPositionMs = max(0, startPositionMs)

        let url = URL(fileURLWithPath: track.filePath)
        currentURL = url

        // Ensure security scope is active if the file resides in a user-picked external folder
        _ = activeSecurityScopedRoot?.startAccessingSecurityScopedResource()
        let directAccess = url.startAccessingSecurityScopedResource()
        defer {
            if directAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        guard FileManager.default.fileExists(atPath: url.path) else {
            isPlayingState = false
            SoraCrashLogger.logRuntimeIssue(context: "AudioEngine.load", message: "File missing: \(url.path)")
            publishStateLocked(updateNowPlaying: true)
            DispatchQueue.main.async { [weak self] in
                self?.onRouteNotice?("Cannot access file — re-pick music folder if moved")
            }
            return
        }

        do {
            let file = try AVAudioFile(forReading: url)
            guard file.length > 0 else {
                throw NSError(domain: "SoraAudioEngine", code: -2, userInfo: [NSLocalizedDescriptionKey: "Audio file contains 0 frames"])
            }
            currentFile = file
            totalFrames = file.length
            let procFmt = file.processingFormat
            fileSampleRate = procFmt.sampleRate > 0 ? procFmt.sampleRate : (file.fileFormat.sampleRate > 0 ? file.fileFormat.sampleRate : 44_100)
            fileChannels = max(1, Int(procFmt.channelCount))
            if let bd = file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int, bd > 0 {
                fileBitDepth = bd
            } else if track.bitDepth > 0 {
                fileBitDepth = track.bitDepth
            } else {
                fileBitDepth = (track.format.lowercased() == "flac" && fileSampleRate > 48_000) ? 24 : 16
            }

            try activateSession(preferredRate: fileSampleRate)

            // Use a clean standard non-interleaved Float32 mono/stereo format without quirky embedded
            // channel layouts (some FLAC/ALAC files embed channel layouts or 5.1 surround layouts
            // that trigger kAudioUnitErr_FormatNotSupported -10868 in AVAudioUnitEQ!)
            let outputChannels = AVAudioChannelCount(min(2, max(1, fileChannels)))
            let cleanFormat = AVAudioFormat(
                standardFormatWithSampleRate: fileSampleRate,
                channels: outputChannels
            ) ?? procFmt

            engine.stop()
            engine.reset()
            engine.disconnectNodeOutput(playerNode)
            engine.disconnectNodeOutput(eqNode)
            engine.connect(playerNode, to: eqNode, format: cleanFormat)
            engine.connect(eqNode, to: engine.mainMixerNode, format: nil)
            applyDspLocked()

            let startFrame = AVAudioFramePosition((Double(max(0, startPositionMs)) / 1000.0) * fileSampleRate)
            let maxStart = max(0, file.length - min(1024, file.length))
            let safeStart = min(max(0, startFrame), maxStart)
            file.framePosition = safeStart
            baseFrameOffset = safeStart

            engine.prepare()
            try engine.start()

            // Pre-buffer 6 x ~0.35s (~2.1s CoreAudio lookahead: zero underruns with screen off)
            for _ in 0..<6 {
                if !scheduleNextBufferLocked(token: token, targetFormat: cleanFormat) { break }
            }

            if autoPlay && pendingBuffers > 0 {
                playerNode.play()
                isPlayingState = true
                startProgressTimerOnMain()
            } else {
                isPlayingState = false
                stopProgressTimerOnMain()
            }
            publishStateLocked(updateNowPlaying: true)
        } catch {
            SoraCrashLogger.logRuntimeIssue(
                context: "AudioEngine.load",
                message: "\(track.title) [\(track.format)]: \(error.localizedDescription) -> trying AVPlayer fallback"
            )
            // Seamless fallback: if AVAudioFile/AVAudioEngine rejects a quirky codec/header,
            // play cleanly with AVPlayer instead of failing silently!
            loadWithFallbackPlayerLocked(
                token: token,
                track: track,
                url: url,
                startPositionMs: startPositionMs,
                autoPlay: autoPlay,
                originalError: error
            )
        }
    }

    private func loadWithFallbackPlayerLocked(
        token: UInt64,
        track: TrackModel,
        url: URL,
        startPositionMs: Int64,
        autoPlay: Bool,
        originalError: Error
    ) {
        do {
            engine.stop()
            try activateSession(preferredRate: 0)

            let asset = AVURLAsset(url: url)
            let item = AVPlayerItem(asset: asset)
            let fp = AVPlayer(playerItem: item)
            fp.volume = isBitPerfect ? 1.0 : volume
            fallbackPlayer = fp
            usingFallback = true
            fileSampleRate = Double(track.sampleRate > 0 ? track.sampleRate : 44_100)
            fileBitDepth = track.bitDepth > 0 ? track.bitDepth : 16
            fileChannels = max(1, track.channels)

            fallbackEndObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.feederQueue.async {
                    guard token == self.playToken else { return }
                    self.isPlayingState = false
                    self.stopProgressTimerOnMain()
                    self.publishStateLocked(updateNowPlaying: true)
                    DispatchQueue.main.async {
                        self.onTrackFinished?()
                    }
                }
            }

            fallbackStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
                guard let self, observedItem.status == .failed else { return }
                let errText = observedItem.error?.localizedDescription ?? "Unsupported codec on iOS"
                self.feederQueue.async {
                    guard token == self.playToken else { return }
                    self.isPlayingState = false
                    self.stopProgressTimerOnMain()
                    SoraCrashLogger.logRuntimeIssue(context: "AVPlayer.statusFailed", message: "\(track.title) [.\(track.format)]: \(errText)")
                    self.publishStateLocked(updateNowPlaying: true)
                    DispatchQueue.main.async {
                        let ext = track.format.uppercased().isEmpty ? "AUDIO" : track.format.uppercased()
                        self.onRouteNotice?("iOS cannot decode .\(ext) natively — try FLAC, ALAC, WAV, AIFF, M4A, or MP3")
                    }
                }
            }

            if startPositionMs > 0 {
                let cm = CMTime(seconds: Double(startPositionMs) / 1000.0, preferredTimescale: 1000)
                fp.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
            }

            if autoPlay {
                fp.play()
                isPlayingState = true
                startProgressTimerOnMain()
            } else {
                isPlayingState = false
                stopProgressTimerOnMain()
            }
            publishStateLocked(updateNowPlaying: true)
        } catch {
            usingFallback = false
            isPlayingState = false
            SoraCrashLogger.logRuntimeIssue(
                context: "AVPlayer.fallback",
                message: "\(track.title): \(error.localizedDescription) (orig: \(originalError.localizedDescription))"
            )
            publishStateLocked(updateNowPlaying: true)
            DispatchQueue.main.async { [weak self] in
                self?.onRouteNotice?("Can't play \"\(track.title)\": \(originalError.localizedDescription)")
            }
        }
    }

    private func cleanupFallbackPlayerLocked() {
        fallbackStatusObservation?.invalidate()
        fallbackStatusObservation = nil
        if let obs = fallbackEndObserver {
            NotificationCenter.default.removeObserver(obs)
            fallbackEndObserver = nil
        }
        fallbackPlayer?.pause()
        fallbackPlayer?.replaceCurrentItem(with: nil)
        fallbackPlayer = nil
    }

    @discardableResult
    private func scheduleNextBufferLocked(token: UInt64, targetFormat: AVAudioFormat) -> Bool {
        guard token == playToken, let file = currentFile, !reachedEOF else { return false }

        let remaining = file.length - file.framePosition
        if remaining <= 0 {
            reachedEOF = true
            return false
        }

        let sr = file.processingFormat.sampleRate > 0 ? file.processingFormat.sampleRate : 44_100
        let chunkSize = AVAudioFrameCount(max(4096, Int(sr * 0.35)))
        let framesToRead = AVAudioFrameCount(min(AVAudioFramePosition(chunkSize), remaining))
        guard let readBuffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: framesToRead) else {
            reachedEOF = true
            return false
        }

        do {
            try file.read(into: readBuffer, frameCount: framesToRead)
        } catch {
            reachedEOF = true
            return false
        }

        if readBuffer.frameLength == 0 {
            reachedEOF = true
            return false
        }

        // Fold down multichannel (>2ch surround) to stereo OR strip quirky embedded channelLayouts
        let scheduleBuf: AVAudioPCMBuffer
        let srcChCount = Int(readBuffer.format.channelCount)
        let dstChCount = Int(targetFormat.channelCount)
        if srcChCount > 2 && dstChCount == 2,
           let stereoBuf = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: readBuffer.frameLength),
           let srcCh = readBuffer.floatChannelData,
           let dstCh = stereoBuf.floatChannelData {
            let frames = Int(readBuffer.frameLength)
            stereoBuf.frameLength = readBuffer.frameLength
            let dstL = dstCh[0]
            let dstR = dstCh[1]
            let fl = srcCh[0]
            let fr = srcCh[1]
            let fc: UnsafeMutablePointer<Float>? = srcChCount >= 3 ? srcCh[2] : nil
            let bl: UnsafeMutablePointer<Float>? = srcChCount >= 5 ? srcCh[4] : (srcChCount == 4 ? srcCh[2] : nil)
            let br: UnsafeMutablePointer<Float>? = srcChCount >= 6 ? srcCh[5] : (srcChCount == 4 ? srcCh[3] : nil)
            let norm: Float = (fc != nil && bl != nil) ? 0.52 : 0.65
            for i in 0..<frames {
                let c: Float = (fc != nil) ? (fc![i] * 0.7071) : 0.0
                let sl: Float = (bl != nil) ? (bl![i] * 0.7071) : 0.0
                let srVal: Float = (br != nil) ? (br![i] * 0.7071) : 0.0
                dstL[i] = max(-1.0, min(1.0, (fl[i] + c + sl) * norm))
                dstR[i] = max(-1.0, min(1.0, (fr[i] + c + srVal) * norm))
            }
            scheduleBuf = stereoBuf
        } else if readBuffer.format.channelLayout != nil && targetFormat.channelLayout == nil,
                  let cleanBuf = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: readBuffer.frameLength),
                  let srcCh = readBuffer.floatChannelData,
                  let dstCh = cleanBuf.floatChannelData {
            let frames = Int(readBuffer.frameLength)
            let chCount = min(srcChCount, dstChCount)
            cleanBuf.frameLength = readBuffer.frameLength
            for c in 0..<chCount {
                dstCh[c].update(from: srcCh[c], count: frames)
            }
            scheduleBuf = cleanBuf
        } else {
            scheduleBuf = readBuffer
        }

        // Real-time Mid/Side Stereo Width DSP (strictly skipped in Bit-Perfect mode)
        if !isBitPerfect && abs(stereoWidth - 1.0) > 0.01 && scheduleBuf.format.channelCount == 2 {
            if let channels = scheduleBuf.floatChannelData {
                let left = channels[0]
                let right = channels[1]
                let width = stereoWidth
                let count = Int(scheduleBuf.frameLength)
                for i in 0..<count {
                    let l = left[i]
                    let r = right[i]
                    let mid = 0.5 * (l + r)
                    let side = 0.5 * (l - r) * width
                    left[i] = max(-1.0, min(1.0, mid + side))
                    right[i] = max(-1.0, min(1.0, mid - side))
                }
            }
        }

        if file.framePosition >= file.length {
            reachedEOF = true
        }

        pendingBuffers += 1
        playerNode.scheduleBuffer(scheduleBuf, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self else { return }
            self.feederQueue.async {
                guard token == self.playToken else { return }
                self.pendingBuffers = max(0, self.pendingBuffers - 1)
                if !self.reachedEOF {
                    self.scheduleNextBufferLocked(token: token, targetFormat: targetFormat)
                } else if self.pendingBuffers == 0 {
                    self.isPlayingState = false
                    self.lastKnownPositionMs = self.computeDurationMsLocked()
                    self.publishStateLocked(updateNowPlaying: true)
                    self.stopProgressTimerOnMain()
                    DispatchQueue.main.async {
                        self.onTrackFinished?()
                    }
                }
            }
        }
        return true
    }

    private func applyDspLocked() {
        eqNode.bypass = isBitPerfect
        if isBitPerfect {
            eqNode.globalGain = 0.0
            playerNode.volume = 1.0
        } else {
            for i in 0..<min(10, eqNode.bands.count) {
                eqNode.bands[i].gain = eqGains10[i]
            }
            eqNode.globalGain = preampDb
            playerNode.volume = volume
        }
    }

    private func activateSession(preferredRate: Double) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [])
        if isBitPerfect && preferredRate > 0 {
            try? session.setPreferredSampleRate(preferredRate)
            try? session.setPreferredIOBufferDuration(0.01)
        } else {
            try? session.setPreferredSampleRate(0)
        }
        try session.setActive(true)
    }

    // MARK: - Position, Diagnostics & Now Playing

    private func computeDurationMsLocked() -> Int64 {
        if usingFallback, let item = fallbackPlayer?.currentItem {
            let sec = CMTimeGetSeconds(item.duration)
            if sec.isFinite && sec > 0 {
                return Int64(sec * 1000.0)
            }
        }
        if let file = currentFile, file.processingFormat.sampleRate > 0 {
            return Int64((Double(file.length) / file.processingFormat.sampleRate) * 1000.0)
        }
        return currentTrack?.durationMs ?? 0
    }

    private func computePositionMsLocked() -> Int64 {
        if usingFallback, let fp = fallbackPlayer {
            let sec = CMTimeGetSeconds(fp.currentTime())
            if sec.isFinite && sec >= 0 {
                let ms = Int64(sec * 1000.0)
                lastKnownPositionMs = ms
                return ms
            }
            return lastKnownPositionMs
        }
        if isPlayingState,
           let file = currentFile,
           file.processingFormat.sampleRate > 0,
           let nodeTime = playerNode.lastRenderTime,
           let playerTime = playerNode.playerTime(forNodeTime: nodeTime) {
            let played = max(0, playerTime.sampleTime)
            let frame = min(totalFrames, baseFrameOffset + played)
            let ms = Int64((Double(frame) / file.processingFormat.sampleRate) * 1000.0)
            lastKnownPositionMs = ms
            return ms
        }
        return lastKnownPositionMs
    }

    private func buildDiagnosticsLocked() -> (AudioDiagnostics, Bool) {
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs
        let firstOut = outputs.first
        let routeName = firstOut?.portName ?? "Built-in Speaker"
        let portType = firstOut?.portType ?? .builtInSpeaker

        let (routeTypeStr, isUsbDac): (String, Bool) = {
            switch portType {
            case .usbAudio: return ("USB_DAC", true)
            case .headphones: return ("WIRED_HEADPHONES", false)
            case .lineOut: return ("LINE_OUT", false)
            case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: return ("BLUETOOTH", false)
            case .airPlay: return ("AIRPLAY", false)
            case .carAudio: return ("CAR_AUDIO", false)
            case .HDMI: return ("HDMI", false)
            default: return ("INTERNAL_SPEAKER", false)
            }
        }()

        let hwRate = Int(session.sampleRate.rounded())
        let srcRate = Int(fileSampleRate.rounded())
        let hwCh = session.outputNumberOfChannels
        let ioMs = session.ioBufferDuration * 1000.0

        var warnings: [String] = []
        if usingFallback {
            warnings.append("Using AVPlayer compatibility decoder (EQ bypassed for this track)")
        }
        if isBitPerfect && srcRate > 0 && hwRate > 0 && abs(hwRate - srcRate) > 100 {
            warnings.append("CoreAudio output running at \(hwRate / 1000) kHz (source is \(srcRate / 1000) kHz)")
        }
        if isBitPerfect && routeTypeStr == "BLUETOOTH" {
            warnings.append("Bluetooth A2DP applies wireless codec compression (AAC/SBC)")
        }

        let confidence: String
        let reason: String
        if usingFallback {
            confidence = "COMPAT"
            reason = "AVPlayer compatibility decoding active"
        } else if !isBitPerfect {
            confidence = "DSP"
            reason = "10-Band Parametric EQ & Stereo DSP Active"
        } else if isUsbDac && warnings.isEmpty {
            confidence = "HIGH"
            reason = "Direct USB DAC CoreAudio output matched at \(hwRate) Hz with DSP bypassed"
        } else if warnings.isEmpty {
            confidence = "MEDIUM"
            reason = "CoreAudio \(routeName) output matched at \(hwRate) Hz with DSP bypassed"
        } else {
            confidence = "LOW"
            reason = warnings.first ?? "Hardware rate mismatch"
        }

        let diag = AudioDiagnostics(
            confidenceLevel: confidence,
            confidenceReason: reason,
            sourceSampleRate: srcRate,
            sourceBitDepth: fileBitDepth,
            sourceChannels: fileChannels,
            runtimeSampleRate: hwRate,
            runtimeEncoding: usingFallback ? "AVPLAYER_NATIVE" : "PCM_FLOAT32",
            runtimeChannels: hwCh,
            routeName: routeName,
            routeType: routeTypeStr,
            directPlaybackSupported: isUsbDac || portType == .headphones || portType == .lineOut,
            ioBufferDurationMs: ioMs,
            warnings: warnings
        )
        return (diag, isUsbDac)
    }

    private func publishStateLocked(updateNowPlaying: Bool) {
        let posMs = computePositionMsLocked()
        let durMs = computeDurationMsLocked()
        let (diag, isUsb) = buildDiagnosticsLocked()

        var sleepRem: Int64? = nil
        if let end = sleepTimerEndTime {
            let rem = end.timeIntervalSinceNow
            if rem <= 0 {
                sleepTimerEndTime = nil
                if isPlayingState {
                    if usingFallback {
                        fallbackPlayer?.pause()
                    } else {
                        playerNode.pause()
                    }
                    isPlayingState = false
                    stopProgressTimerOnMain()
                }
            } else {
                sleepRem = Int64(rem * 1000.0)
            }
        }

        let snapshot = PlaybackUiState(
            isPlaying: isPlayingState,
            positionMs: posMs,
            durationMs: durMs,
            isBitPerfect: isBitPerfect,
            usbDacConnected: isUsb,
            volume: volume,
            diagnostics: diag,
            sleepTimerRemainingMs: sleepRem
        )

        let trackForNowPlaying = currentTrack
        // Decode Lock Screen artwork off the main thread to avoid UI micro-stutters
        let preloadedArtwork: MPMediaItemArtwork? = {
            guard updateNowPlaying,
                  let cover = trackForNowPlaying?.coverPath,
                  !cover.isEmpty,
                  let image = UIImage(contentsOfFile: cover) else {
                return nil
            }
            return MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.onStateChanged?(snapshot)
            if updateNowPlaying, let track = trackForNowPlaying {
                self.updateNowPlayingInfo(track: track, positionMs: posMs, durationMs: durMs, isPlaying: snapshot.isPlaying, artwork: preloadedArtwork)
            }
        }
    }

    private func updateNowPlayingInfo(track: TrackModel, positionMs: Int64, durationMs: Int64, isPlaying: Bool, artwork: MPMediaItemArtwork?) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: Double(durationMs) / 1000.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(positionMs) / 1000.0,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let artwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: - Progress Timer (Runs ONLY while playing or sleep timer active -> 0 idle CPU!)

    private func startProgressTimerOnMain() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.progressTimer != nil { return }
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                self?.feederQueue.async {
                    self?.publishStateLocked(updateNowPlaying: false)
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.progressTimer = timer
        }
    }

    private func stopProgressTimerOnMain() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.sleepTimerEndTime != nil { return }
            self.progressTimer?.invalidate()
            self.progressTimer = nil
        }
    }

    // MARK: - iOS Audio Interruptions, Route Changes & Lock Screen Remote Commands

    private func setupAudioSessionObservers() {
        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
        nc.addObserver(
            self,
            selector: #selector(handleRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance()
        )
        nc.addObserver(
            self,
            selector: #selector(handleEngineConfigurationChange(_:)),
            name: .AVAudioEngineConfigurationChange,
            object: engine
        )
        nc.addObserver(
            self,
            selector: #selector(handleMediaServicesReset(_:)),
            name: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance()
        )
    }

    @objc private func handleEngineConfigurationChange(_ notification: Notification) {
        feederQueue.async { [weak self] in
            guard let self, !self.usingFallback, let track = self.currentTrack else { return }
            let wasPlaying = self.isPlayingState
            let resumeMs = self.computePositionMsLocked()
            if wasPlaying {
                self.loadTrackLocked(track: track, startPositionMs: resumeMs, autoPlay: true)
            } else {
                self.publishStateLocked(updateNowPlaying: false)
            }
        }
    }

    @objc private func handleMediaServicesReset(_ notification: Notification) {
        feederQueue.async { [weak self] in
            guard let self else { return }
            self.lastKnownPositionMs = self.computePositionMsLocked()
            self.isPlayingState = false
            self.cleanupFallbackPlayerLocked()
            self.usingFallback = false
            self.engine.stop()
            self.engine.reset()
            self.configureEqBands()
            self.attachNodes()
            self.publishStateLocked(updateNowPlaying: true)
            self.stopProgressTimerOnMain()
        }
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let typeVal = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeVal) else {
            return
        }
        switch type {
        case .began:
            pause()
        case .ended:
            if let optVal = info[AVAudioSessionInterruptionOptionKey] as? UInt {
                let options = AVAudioSession.InterruptionOptions(rawValue: optVal)
                if options.contains(.shouldResume) {
                    play()
                }
            }
        @unknown default:
            break
        }
    }

    @objc private func handleRouteChange(_ notification: Notification) {
        guard let info = notification.userInfo,
              let reasonVal = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonVal) else {
            return
        }
        if reason == .oldDeviceUnavailable {
            pause()
        }
        refreshDiagnostics()
    }

    private func setupRemoteCommands() {
        let cc = MPRemoteCommandCenter.shared()
        cc.playCommand.isEnabled = true
        cc.playCommand.addTarget { [weak self] _ in
            self?.play()
            return .success
        }
        cc.pauseCommand.isEnabled = true
        cc.pauseCommand.addTarget { [weak self] _ in
            self?.pause()
            return .success
        }
        cc.togglePlayPauseCommand.isEnabled = true
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.onRemoteTogglePlayPause?() }
            return .success
        }
        cc.nextTrackCommand.isEnabled = true
        cc.nextTrackCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.onRemoteNext?() }
            return .success
        }
        cc.previousTrackCommand.isEnabled = true
        cc.previousTrackCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.onRemotePrev?() }
            return .success
        }
        cc.changePlaybackPositionCommand.isEnabled = true
        cc.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let ms = Int64(posEvent.positionTime * 1000.0)
            DispatchQueue.main.async { self?.onRemoteSeek?(ms) }
            return .success
        }
    }
}
