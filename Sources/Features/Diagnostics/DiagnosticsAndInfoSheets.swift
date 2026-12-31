import SwiftUI
import UIKit

struct DiagnosticsSheet: View {
    @Environment(\.soraPalette) private var palette
    @Environment(\.soraAccent) private var accent

    let isBitPerfectMode: Bool
    let diagnostics: AudioDiagnostics?
    let onDismiss: () -> Void

    @State private var activeTab = 0 // 0 = Overview, 1 = Deep Dive, 2 = Crash Log
    @State private var crashLogText = SoraCrashLogger.readLog()
    @State private var copiedFeedback = false

    var body: some View {
        GeometryReader { geo in
            let m = SoraLayoutMetrics(width: geo.size.width, height: geo.size.height)

            ZStack(alignment: .bottom) {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .onTapGesture(perform: onDismiss)

                VStack(alignment: .leading, spacing: 16) {
                // Header
                HStack {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(palette.background)
                                .frame(width: 40, height: 40)
                                .neumorphicRaised(cornerRadius: 20, elevation: 4)
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(accent)
                        }
                        Text("Diagnostics")
                            .font(.system(size: 20, weight: .heavy))
                            .foregroundStyle(palette.textPrimary)
                    }
                    Spacer()
                    SoraNeuButton(size: 40, action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(palette.textSecondary)
                    }
                }

                // Segmented Toggle: Overview / Deep Dive / Crash Log
                HStack(spacing: 4) {
                    ForEach([(0, "Overview"), (1, "Deep Dive"), (2, "Crash Log")], id: \.0) { idx, label in
                        let active = activeTab == idx
                        Button {
                            activeTab = idx
                            if idx == 2 {
                                crashLogText = SoraCrashLogger.readLog()
                                copiedFeedback = false
                            }
                        } label: {
                            Text(label)
                                .font(.system(size: 12, weight: .heavy))
                                .foregroundStyle(active ? accent : palette.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(
                                    Group {
                                        if active {
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .fill(palette.background)
                                                .shadow(color: palette.shadowDark.opacity(0.55), radius: 3, x: 2, y: 2)
                                                .shadow(color: palette.shadowLight.opacity(0.7), radius: 3, x: -2, y: -2)
                                        }
                                    }
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(5)
                .neumorphicInset(cornerRadius: 20, background: palette.background)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        if activeTab == 2 {
                            crashLogView
                        } else if !isBitPerfectMode {
                            diagPlaceholder(
                                icon: "exclamationmark.triangle.fill",
                                tint: palette.accentAmber,
                                title: "DSP Engine Active",
                                body: "Bit-Perfect telemetry activates when Bit-Perfect Mode is enabled. Currently CoreAudio is running 10-band EQ & Stereo DSP."
                            )
                        } else if let diag = diagnostics {
                            if activeTab == 0 {
                                overviewContent(diag: diag)
                            } else {
                                deepDiveContent(diag: diag)
                            }
                        } else {
                            diagPlaceholder(
                                icon: "waveform.path.ecg",
                                tint: palette.accentBlue,
                                title: "Awaiting Stream Data",
                                body: "Start playing a track to capture live CoreAudio hardware route telemetry."
                            )
                        }
                    }
                    .padding(.bottom, 24)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
                .frame(maxWidth: m.sheetMaxWidth)
                .frame(height: geo.size.height * 0.84)
                .background(
                    RoundedRectangle(cornerRadius: 36, style: .continuous)
                        .fill(palette.background)
                        .ignoresSafeArea(edges: .bottom)
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }

    @ViewBuilder
    private func overviewContent(diag: AudioDiagnostics) -> some View {
        let confStyle: (String, Color) = {
            switch diag.confidenceLevel {
            case "HIGH": return ("checkmark.shield.fill", palette.accentEmerald)
            case "MEDIUM": return ("checkmark.circle.fill", palette.accentBlue)
            case "LOW": return ("exclamationmark.triangle.fill", palette.accentAmber)
            default: return ("waveform.path.ecg", palette.textMuted)
            }
        }()

        diagCard(icon: confStyle.0, tint: confStyle.1, label: "TRUST LEVEL", value: diag.confidenceLevel)
        diagCard(icon: "hifispeaker.fill", tint: palette.accentBlue, label: "AUDIO OUTPUT", value: diag.routeName)
        diagCard(
            icon: "dot.radiowaves.left.and.right",
            tint: diag.warnings.isEmpty ? palette.accentEmerald : palette.accentAmber,
            label: "SIGNAL PATH",
            value: diag.warnings.isEmpty ? "Format Match Detected" : "Format Mismatch Detected"
        )

        if !diag.warnings.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("ATTENTION REQUIRED")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(palette.accentAmber)
                ForEach(diag.warnings, id: \.self) { w in
                    Text("• \(w)")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textSecondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .neumorphicInset(cornerRadius: 24, background: palette.background)
        }
    }

    @ViewBuilder
    private func deepDiveContent(diag: AudioDiagnostics) -> some View {
        Text("SIGNAL TELEMETRY")
            .font(.system(size: 10, weight: .heavy))
            .tracking(1.0)
            .foregroundStyle(palette.textMuted)

        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("ORIGINAL SOURCE")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(palette.accentBlue)
                Text(String(format: "%.1f kHz", Double(diag.sourceSampleRate) / 1000.0))
                    .font(.system(size: 18, weight: .black))
                    .foregroundStyle(palette.textPrimary)
                Text("\(diag.sourceBitDepth)-bit · \(diag.sourceChannels)ch")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textSecondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .neumorphicRaised(cornerRadius: 20, elevation: 4)

            VStack(alignment: .leading, spacing: 4) {
                Text("COREAUDIO OUTPUT")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(diag.warnings.isEmpty ? palette.accentEmerald : palette.accentAmber)
                Text(String(format: "%.1f kHz", Double(diag.runtimeSampleRate) / 1000.0))
                    .font(.system(size: 18, weight: .black))
                    .foregroundStyle(palette.textPrimary)
                Text("\(diag.runtimeEncoding.replacingOccurrences(of: "PCM_", with: "")) · \(diag.runtimeChannels)ch")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textSecondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .neumorphicInset(cornerRadius: 20, background: palette.background)
        }

        Text("COREAUDIO CAPABILITIES")
            .font(.system(size: 10, weight: .heavy))
            .tracking(1.0)
            .foregroundStyle(palette.textMuted)

        VStack(spacing: 0) {
            capabilityRow(label: "Direct Hardware Route", badge: diag.directPlaybackSupported ? "Active" : "Wireless", positive: diag.directPlaybackSupported)
            Divider().overlay(palette.shadowDark.opacity(0.5))
            capabilityRow(label: "I/O Buffer Latency", badge: String(format: "%.1f ms", diag.ioBufferDurationMs), positive: true)
            Divider().overlay(palette.shadowDark.opacity(0.5))
            capabilityRow(label: "Routing Policy", badge: diag.routeType, positive: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .neumorphicInset(cornerRadius: 24, background: palette.background)

        Text("PIPELINE TRACE")
            .font(.system(size: 10, weight: .heavy))
            .tracking(1.0)
            .foregroundStyle(palette.textMuted)

        VStack(alignment: .leading, spacing: 4) {
            Text("> CoreAudio AVAudioEngine Active.")
                .foregroundStyle(Color(hex: 0x34D399))
            Text("> Route: \(diag.routeName) (\(diag.routeType))")
                .foregroundStyle(Color(hex: 0x9CA3AF))
            Text("> OS Trace: \(diag.confidenceReason)")
                .foregroundStyle(Color(hex: 0xD1D5DB))
            ForEach(diag.warnings, id: \.self) { w in
                Text("> WARN: \(w)")
                    .foregroundStyle(Color(hex: 0xFBBF24))
            }
            if diag.warnings.isEmpty {
                Text("> [OK] High Fidelity Path Secured.")
                    .fontWeight(.bold)
                    .foregroundStyle(Color(hex: 0x60A5FA))
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(palette.terminalBg))
    }

    @ViewBuilder
    private var crashLogView: some View {
        if crashLogText.isEmpty {
            diagPlaceholder(
                icon: "checkmark.circle.fill",
                tint: palette.accentEmerald,
                title: "No Crashes Recorded",
                body: "Sora is running clean. If an unexpected exception ever happens offline, its full stack trace will be saved here for easy copying."
            )
        } else {
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = crashLogText
                    copiedFeedback = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 13, weight: .bold))
                        Text(copiedFeedback ? "Copied!" : "Copy Log")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundStyle(accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .neumorphicRaised(cornerRadius: 16, elevation: 3)
                }
                .buttonStyle(.plain)

                Button {
                    SoraCrashLogger.clearLog()
                    crashLogText = ""
                    copiedFeedback = false
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trash")
                            .font(.system(size: 13, weight: .bold))
                        Text("Clear")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundStyle(palette.accentRed)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .neumorphicRaised(cornerRadius: 16, elevation: 3)
                }
                .buttonStyle(.plain)
            }

            ScrollView(.horizontal, showsIndicators: true) {
                Text(crashLogText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color(hex: 0xE5E7EB))
                    .padding(14)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(palette.terminalBg))
        }
    }

    private func diagPlaceholder(icon: String, tint: Color, title: String, body: String) -> some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(palette.background)
                    .frame(width: 72, height: 72)
                    .neumorphicInset(cornerRadius: 36, background: palette.background)
                Image(systemName: icon)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(.system(size: 18, weight: .heavy))
                .foregroundStyle(palette.textPrimary)
            Text(body)
                .font(.system(size: 13))
                .foregroundStyle(palette.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 12)
    }

    private func diagCard(icon: String, tint: Color, label: String, value: String) -> some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.background)
                    .frame(width: 50, height: 50)
                    .neumorphicRaised(cornerRadius: 16, elevation: 4)
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(1.0)
                    .foregroundStyle(palette.textMuted)
                Text(value)
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(16)
        .neumorphicInset(cornerRadius: 24, background: palette.background)
    }

    private func capabilityRow(label: String, badge: String, positive: Bool) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(palette.textSecondary)
            Spacer()
            Text(badge.uppercased())
                .font(.system(size: 10, weight: .black))
                .foregroundStyle(positive ? palette.accentEmerald : palette.textMuted)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(positive ? palette.accentEmeraldSoft : palette.surfaceInset))
        }
        .padding(.vertical, 10)
    }
}

struct AudioStreamInfoSheet: View {
    @Environment(\.soraPalette) private var palette
    let track: TrackModel
    let isBitPerfect: Bool
    let diagnostics: AudioDiagnostics?
    let onDismiss: () -> Void

    var body: some View {
        let sr = (diagnostics?.sourceSampleRate ?? 0) > 0 ? (diagnostics?.sourceSampleRate ?? 0) : track.sampleRate
        let bd = (diagnostics?.sourceBitDepth ?? 0) > 0 ? (diagnostics?.sourceBitDepth ?? 0) : track.bitDepth
        let ch = (diagnostics?.sourceChannels ?? 0) > 0 ? (diagnostics?.sourceChannels ?? 0) : track.channels
        let ext = track.format.isEmpty ? "AUDIO" : track.format.uppercased()
        let srLabel = sr > 0 ? (sr % 1000 == 0 ? "\(sr / 1000) kHz" : String(format: "%.1f kHz", Double(sr) / 1000.0)) : "Native"
        let bdLabel = bd > 0 ? "\(bd)-bit" : "16-bit"

        let fileName = track.filePath.isEmpty ? "—" : URL(fileURLWithPath: track.filePath).lastPathComponent
        let durationLabel = track.durationMs > 0 ? formatTimeMs(track.durationMs) : "—"

        let rows: [(String, String)] = [
            ("TITLE", track.title),
            ("ARTIST", track.artist),
            ("ALBUM", track.album.isEmpty ? "—" : track.album),
            ("DURATION", durationLabel),
            ("SOURCE FORMAT", "\(ext) Audio"),
            ("SAMPLE RATE", srLabel),
            ("BIT DEPTH", bdLabel),
            ("CHANNELS", ch == 1 ? "Mono (1ch)" : "Stereo (\(ch)ch)"),
            ("AUDIO ROUTING", isBitPerfect ? "Bit-Perfect CoreAudio" : "DSP Native"),
            ("FILE", fileName)
        ]

        GeometryReader { geo in
            let m = SoraLayoutMetrics(width: geo.size.width, height: geo.size.height)

            ZStack(alignment: .bottom) {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .onTapGesture(perform: onDismiss)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Audio Stream")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(palette.textPrimary)
                            Spacer()
                            SoraNeuButton(size: 38, action: onDismiss) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(palette.textSecondary)
                            }
                        }

                        VStack(spacing: 10) {
                            ForEach(rows, id: \.0) { label, value in
                                HStack(spacing: 12) {
                                    Text(label)
                                        .font(.system(size: 10, weight: .bold))
                                        .tracking(1.0)
                                        .foregroundStyle(palette.textSecondary)
                                    Spacer(minLength: 8)
                                    Text(value)
                                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                                        .foregroundStyle(label == "AUDIO ROUTING" && isBitPerfect ? palette.accentEmerald : palette.textPrimary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.trailing)
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 14)
                                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.background))
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 22)
                    .padding(.bottom, max(24, geo.safeAreaInsets.bottom + 14))
                }
                .frame(maxWidth: m.sheetMaxWidth)
                .frame(maxHeight: geo.size.height * 0.80)
                .background(
                    RoundedRectangle(cornerRadius: 32, style: .continuous)
                        .fill(palette.surfaceSheet)
                        .ignoresSafeArea(edges: .bottom)
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}
