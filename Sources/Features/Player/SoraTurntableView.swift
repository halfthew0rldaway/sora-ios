import SwiftUI

/// Isolated, physical 3D Sora Turntable with Metal shaders, inertia rotation,
/// interactive circular vinyl platter scrubbing, and articulated cylindrical tonearm.
struct SoraTurntableView: View {
    @Environment(\.soraPalette) private var palette
    @Environment(\.soraAccent) private var accent

    let size: CGFloat
    let song: TrackModel
    let isPlaying: Bool
    let isVisible: Bool
    let onTapDisc: () -> Void
    let onSwipeDown: () -> Void
    let onSwipeLeft: () -> Void
    let onScrubDeltaMs: (Int64) -> Void
    let onScrubTick: () -> Void

    // Inertia vinyl rotation state
    @State private var vinylAngleDeg: Double = 0
    @State private var angularVelocity: Double = 0
    @State private var lastFrameDate: Date? = nil

    // Circular platter scrubbing state
    @State private var isScrubbingPlatter: Bool = false
    @State private var lastDragAngleRad: Double? = nil
    @State private var tickAccumDeg: Double = 0
    @State private var seekAccumMs: Double = 0

    // Tonearm cue-lift pulse on track switch
    @State private var cueLiftOffset: Double = 0
    @State private var lastSongId: String = ""

    private var effectiveTonearmAngle: Double {
        let base = isPlaying ? 19.0 : 0.0
        return max(0, base + cueLiftOffset)
    }

    var body: some View {
        let isDark = palette.isDark
        let unit = size / 320.0
        let cornerR: CGFloat = min(46, max(28, size * 0.13))
        let cornerPad: CGFloat = max(12, 16 * unit)
        let screwSize: CGFloat = min(24, max(14, 19 * unit))
        let ledSize: CGFloat = min(14, max(9, 11 * unit))
        let spindleSize: CGFloat = min(13, max(8, 10 * unit))

        ZStack {
            // 1. Bead-Blasted Machined Plinth Deck (Metal Shader)
            Rectangle()
                .fill(palette.background)
                .colorEffect(
                    ShaderLibrary.soraPlinth(
                        .float2(Float(size), Float(size)),
                        .float(isDark ? 1.0 : 0.0)
                    )
                )

            // 2. Inner Chamfered Bevel + Deep Carved Platter Cavity + Graphite Platter Rim
            Canvas { ctx, canvasSize in
                let w = canvasSize.width
                let h = canvasSize.height
                let center = CGPoint(x: w / 2, y: h / 2)
                let maxR = min(w, h) / 2

                // Inner chamfered bevel
                let inset: CGFloat = 4
                let bevelRect = CGRect(x: inset, y: inset, width: w - inset * 2, height: h - inset * 2)
                let bevelPath = Path(roundedRect: bevelRect, cornerRadius: max(12, cornerR - 4), style: .continuous)
                ctx.stroke(
                    bevelPath,
                    with: .linearGradient(
                        Gradient(colors: isDark
                            ? [Color(hex: 0x343B4A).opacity(0.55), .clear, Color.black.opacity(0.55)]
                            : [Color.white.opacity(0.65), .clear, Color(hex: 0xC5CCD9).opacity(0.45)]),
                        startPoint: CGPoint(x: inset, y: inset),
                        endPoint: CGPoint(x: w - inset, y: h - inset)
                    ),
                    lineWidth: 1.25
                )

                // Deep 3D recessed circular platter well
                let wellR = maxR * 0.855
                let wellRect = CGRect(x: center.x - wellR, y: center.y - wellR, width: wellR * 2, height: wellR * 2)
                ctx.fill(
                    Path(ellipseIn: wellRect),
                    with: .linearGradient(
                        Gradient(colors: isDark
                            ? [Color(hex: 0x0A0C10), Color(hex: 0x161921), Color(hex: 0x2B313F)]
                            : [Color(hex: 0xBCC4D2), Color(hex: 0xDDE2EB), Color.white.opacity(0.95)]),
                        startPoint: CGPoint(x: center.x - wellR, y: center.y - wellR),
                        endPoint: CGPoint(x: center.x + wellR, y: center.y + wellR)
                    )
                )

                let floorR = wellR - 3
                let floorRect = CGRect(x: center.x - floorR, y: center.y - floorR, width: floorR * 2, height: floorR * 2)
                ctx.fill(
                    Path(ellipseIn: floorRect),
                    with: .radialGradient(
                        Gradient(colors: isDark
                            ? [Color(hex: 0x13161D), Color(hex: 0x0B0D11)]
                            : [Color(hex: 0xDDE2EC), Color(hex: 0xC9D0DE)]),
                        center: CGPoint(x: center.x + 5, y: center.y + 5),
                        startRadius: 0,
                        endRadius: floorR
                    )
                )

                // Cast shadow underneath elevated platter
                let platterR = maxR * 0.815
                let shadowCenter = CGPoint(x: center.x + 5, y: center.y + 6)
                let shadowR = platterR * 1.05
                ctx.fill(
                    Path(ellipseIn: CGRect(x: shadowCenter.x - shadowR, y: shadowCenter.y - shadowR, width: shadowR * 2, height: shadowR * 2)),
                    with: .radialGradient(
                        Gradient(colors: [Color.black.opacity(0.36), Color.black.opacity(0.12), .clear]),
                        center: shadowCenter,
                        startRadius: 0,
                        endRadius: shadowR
                    )
                )

                // Machined brushed-graphite platter rim
                let platterRect = CGRect(x: center.x - platterR, y: center.y - platterR, width: platterR * 2, height: platterR * 2)
                ctx.fill(
                    Path(ellipseIn: platterRect),
                    with: .linearGradient(
                        Gradient(colors: [Color(hex: 0x5A6475), Color(hex: 0x1F242D), Color(hex: 0x394150)]),
                        startPoint: CGPoint(x: center.x - platterR, y: center.y - platterR),
                        endPoint: CGPoint(x: center.x + platterR, y: center.y + platterR)
                    )
                )

                // Top-left metallic catch-light arc
                var catchArc = Path()
                catchArc.addArc(
                    center: center,
                    radius: platterR - 1.2,
                    startAngle: .degrees(190),
                    endAngle: .degrees(278),
                    clockwise: false
                )
                ctx.stroke(catchArc, with: .color(.white.opacity(0.36)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            }

            // 3. Rotating Machined Strobe Dots on Platter Rim
            Canvas { ctx, canvasSize in
                let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
                let strobeR = (min(canvasSize.width, canvasSize.height) / 2) * 0.815 - 2.6
                let baseRad = vinylAngleDeg * .pi / 180.0
                for deg in stride(from: 0, to: 360, by: 10) {
                    let rad = baseRad + Double(deg) * .pi / 180.0
                    let pt = CGPoint(
                        x: center.x + CGFloat(cos(rad)) * strobeR,
                        y: center.y + CGFloat(sin(rad)) * strobeR
                    )
                    let dot = Path(ellipseIn: CGRect(x: pt.x - 0.9, y: pt.y - 0.9, width: 1.8, height: 1.8))
                    ctx.fill(dot, with: .color(.white.opacity(0.24)))
                }
            }
            .allowsHitTesting(false)

            // 4. Three Machined Slotted Corner Screws
            VStack {
                HStack {
                    MachinedScrewView(isDark: isDark, screwSize: screwSize)
                    Spacer()
                    MachinedScrewView(isDark: isDark, screwSize: screwSize)
                }
                Spacer()
                HStack {
                    MachinedScrewView(isDark: isDark, screwSize: screwSize)
                    Spacer()
                    // Recessed Playback Status LED (tinted by album accent, amber while scrubbing)
                    Circle()
                        .fill(isDark ? Color(hex: 0x0E1015) : Color(hex: 0xD5DAE3))
                        .frame(width: ledSize, height: ledSize)
                        .overlay(
                            Circle()
                                .fill(
                                    isScrubbingPlatter
                                        ? palette.accentAmber
                                        : (isPlaying ? accent : (isDark ? Color(hex: 0x3B4252) : Color(hex: 0xB8C0CE)))
                                )
                                .padding(max(1.8, ledSize * 0.2))
                        )
                        .padding(3)
                }
            }
            .padding(cornerPad)
            .allowsHitTesting(false)

            // 5. Physical Vinyl Record Sitting on Platter (Direct Circular Scrubbing + Tap)
            let discSize = size * 0.765
            ZStack {
                // Vinyl Material Surface (Metal Shader)
                Circle()
                    .fill(palette.vinylBlack)
                    .colorEffect(
                        ShaderLibrary.soraVinyl(
                            .float2(Float(discSize), Float(discSize)),
                            .float(Float(vinylAngleDeg * .pi / 180.0))
                        )
                    )

                // Elevated Paper-Textured Center Album Art Label
                let labelSize = discSize * 0.39
                let artInnerSize = max(24, labelSize - 5)
                ZStack {
                    Circle()
                        .fill(Color(hex: 0xF8FAFC))
                        .frame(width: labelSize, height: labelSize)

                    if !song.coverPath.isEmpty {
                        SoraCoverArt(
                            coverPath: song.coverPath,
                            maxPixelSize: 384,
                            placeholderIconSize: max(18, labelSize * 0.24)
                        )
                        .frame(width: artInnerSize, height: artInnerSize)
                        .clipShape(Circle())
                        .id("\(song.id)_\(song.coverPath)")
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    } else {
                        // Editorial Vinyl Paper Center Label when track has no cover art
                        ZStack {
                            Circle()
                                .fill(
                                    RadialGradient(
                                        colors: isDark
                                            ? [Color(hex: 0x262B36), Color(hex: 0x1A1E26)]
                                            : [Color(hex: 0xF7F4EC), Color(hex: 0xE7E1D3)],
                                        center: .center,
                                        startRadius: 2,
                                        endRadius: artInnerSize * 0.52
                                    )
                                )
                            Circle()
                                .stroke(accent.opacity(0.45), lineWidth: 1.5)
                                .padding(max(4, artInnerSize * 0.06))

                            VStack(spacing: 2) {
                                Text((song.format.isEmpty ? "AUDIO" : song.format).uppercased())
                                    .font(.system(size: max(6.5, labelSize * 0.068), weight: .black, design: .monospaced))
                                    .tracking(0.8)
                                    .foregroundStyle(accent)
                                    .lineLimit(1)
                                Spacer(minLength: spindleSize + 6)
                                Text(song.title)
                                    .font(.system(size: max(7.5, labelSize * 0.082), weight: .heavy))
                                    .foregroundStyle(isDark ? Color(hex: 0xF3F6FA) : Color(hex: 0x1F2937))
                                    .lineLimit(1)
                                    .padding(.horizontal, max(6, labelSize * 0.12))
                                Text(song.artist)
                                    .font(.system(size: max(6.5, labelSize * 0.068), weight: .medium))
                                    .foregroundStyle(isDark ? Color(hex: 0x94A3B8) : Color(hex: 0x6B7280))
                                    .lineLimit(1)
                                    .padding(.horizontal, max(8, labelSize * 0.15))
                            }
                            .padding(.vertical, max(7, labelSize * 0.11))
                        }
                        .frame(width: artInnerSize, height: artInnerSize)
                        .clipShape(Circle())
                        .id("\(song.id)_label")
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }

                    Circle()
                        .stroke(Color(hex: 0x1A1D22), lineWidth: 2.5)
                        .frame(width: labelSize, height: labelSize)

                    // Subtle paper ring depression around spindle
                    Circle()
                        .stroke(Color.black.opacity(0.14), lineWidth: 1)
                        .frame(width: labelSize * 0.32, height: labelSize * 0.32)

                    // Metallic machined center spindle pin
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [.white, Color(hex: 0xD1D5DB), Color(hex: 0x9CA3AF)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(Circle().stroke(Color(hex: 0x6B7280).opacity(0.5), lineWidth: 0.75))
                        .frame(width: spindleSize, height: spindleSize)
                }
                .frame(width: labelSize, height: labelSize)
                .clipShape(Circle())
                .rotationEffect(.degrees(vinylAngleDeg.truncatingRemainder(dividingBy: 360)))
                .shadow(color: .black.opacity(0.55), radius: 4, x: 0, y: 2)
                .animation(.easeInOut(duration: 0.28), value: song.id)
            }
            .frame(width: discSize, height: discSize)
            .shadow(color: .black.opacity(0.55), radius: 6, x: 0, y: 3)
            .contentShape(Circle())
            .onTapGesture {
                onTapDisc()
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        let cx = discSize / 2
                        let cy = discSize / 2
                        let dx = value.location.x - cx
                        let dy = value.location.y - cy
                        // Ignore jitter near exact center spindle
                        guard (dx * dx + dy * dy) >= 400 else { return }

                        let curRad = atan2(Double(dy), Double(dx))
                        if !isScrubbingPlatter {
                            isScrubbingPlatter = true
                            lastDragAngleRad = curRad
                            tickAccumDeg = 0
                            seekAccumMs = 0
                            return
                        }
                        if let prev = lastDragAngleRad {
                            var deltaRad = curRad - prev
                            if deltaRad > .pi { deltaRad -= 2 * .pi }
                            if deltaRad < -.pi { deltaRad += 2 * .pi }
                            lastDragAngleRad = curRad

                            let deltaDeg = deltaRad * 180.0 / .pi
                            vinylAngleDeg = (vinylAngleDeg + deltaDeg + 36_000).truncatingRemainder(dividingBy: 36_000)

                            tickAccumDeg += deltaDeg
                            if abs(tickAccumDeg) >= 15.0 {
                                onScrubTick()
                                tickAccumDeg = tickAccumDeg.truncatingRemainder(dividingBy: 15.0)
                            }

                            // 360° clockwise = +15s, counter-clockwise = -15s
                            seekAccumMs += deltaDeg * (15_000.0 / 360.0)
                            if abs(seekAccumMs) >= 350.0 {
                                let commit = Int64(seekAccumMs)
                                seekAccumMs -= Double(commit)
                                onScrubDeltaMs(commit)
                            }
                        }
                    }
                    .onEnded { _ in
                        if abs(seekAccumMs) >= 80.0 {
                            onScrubDeltaMs(Int64(seekAccumMs))
                        }
                        seekAccumMs = 0
                        tickAccumDeg = 0
                        lastDragAngleRad = nil
                        isScrubbingPlatter = false
                    }
            )

            // 6. Layered 3D Cylindrical Tonearm with Pivot Housing, Counterweight, Headshell & Ruby Stylus
            TonearmLayerView(angleDeg: effectiveTonearmAngle, isDark: isDark)
                .allowsHitTesting(false)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerR, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerR, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: isDark
                            ? [Color(hex: 0x363D4C).opacity(0.85), Color(hex: 0x1F232C).opacity(0.35), Color(hex: 0x090B0F).opacity(0.90)]
                            : [Color.white.opacity(0.95), Color(hex: 0xE5E9F0).opacity(0.35), Color(hex: 0xC2C9D6).opacity(0.75)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.5
                )
        )
        .neumorphicRaised(cornerRadius: cornerR, elevation: 14)
        // Outer plinth swipe gestures (close Player / open Queue)
        .gesture(
            DragGesture(minimumDistance: 36)
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    if dy > 90 && abs(dy) > abs(dx) {
                        onSwipeDown()
                    } else if dx < -90 && abs(dx) > abs(dy) {
                        onSwipeLeft()
                    }
                }
        )
        // Lifecycle-aware 60Hz vinyl inertia loop (0 CPU/GPU when paused or hidden!)
        .background(
            TimelineView(.animation(paused: !isVisible || isScrubbingPlatter || (!isPlaying && angularVelocity <= 0.25))) { timeline in
                Color.clear
                    .onChange(of: timeline.date) { _, now in
                        if let prev = lastFrameDate {
                            let dt = min(0.05, max(0.0, now.timeIntervalSince(prev)))
                            let targetVel = isPlaying ? 105.0 : 0.0
                            let smoothing = 1.0 - exp(-dt / 0.75)
                            angularVelocity += (targetVel - angularVelocity) * smoothing
                            vinylAngleDeg = (vinylAngleDeg + angularVelocity * dt).truncatingRemainder(dividingBy: 36_000)
                            if !isPlaying && angularVelocity <= 0.25 {
                                angularVelocity = 0
                            }
                        }
                        lastFrameDate = now
                    }
            }
        )
        .onChange(of: isPlaying) { _, _ in
            lastFrameDate = Date()
        }
        .onChange(of: isVisible) { _, _ in
            lastFrameDate = nil
        }
        .onChange(of: song.id) { _, newId in
            if !lastSongId.isEmpty && lastSongId != newId && isPlaying && isVisible {
                withAnimation(.easeInOut(duration: 0.14)) { cueLiftOffset = -4.5 }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    withAnimation(.easeInOut(duration: 0.22)) { cueLiftOffset = 0 }
                }
            }
            lastSongId = newId
        }
        .onAppear {
            lastSongId = song.id
            lastFrameDate = Date()
        }
        .animation(.easeInOut(duration: 0.65), value: isPlaying)
    }
}

private struct MachinedScrewView: View {
    let isDark: Bool
    var screwSize: CGFloat = 19

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: isDark
                            ? [Color(hex: 0x0C0E13), Color(hex: 0x2D3342)]
                            : [Color(hex: 0xC2C9D6), Color(hex: 0xF8FAFC)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Circle()
                .fill(
                    LinearGradient(
                        colors: isDark
                            ? [Color(hex: 0x252A36), Color(hex: 0x151820)]
                            : [Color(hex: 0xF0F3F8), Color(hex: 0xD5DCE8)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .padding(max(1.8, screwSize * 0.13))

            Rectangle()
                .fill(isDark ? Color(hex: 0x0A0C10).opacity(0.85) : Color(hex: 0x9CA3AF).opacity(0.75))
                .frame(width: screwSize * 0.42, height: max(1.1, screwSize * 0.075))
                .rotationEffect(.degrees(45))
        }
        .frame(width: screwSize, height: screwSize)
    }
}

private struct TonearmLayerView: View, Animatable {
    var angleDeg: Double
    let isDark: Bool

    var animatableData: Double {
        get { angleDeg }
        set { angleDeg = newValue }
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let pivot = CGPoint(x: w * 0.865, y: h * 0.165)
            let baseR = w * 0.082
            let armLen = h * 0.43
            let tubeW = max(5, w * 0.022)

            ZStack {
                // Fixed pivot housing collar
                Circle()
                    .fill(
                        LinearGradient(
                            colors: isDark ? [Color(hex: 0x363C4B), Color(hex: 0x14171E)] : [.white, Color(hex: 0xD9DDE6)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: baseR * 2, height: baseR * 2)
                    .shadow(color: .black.opacity(isDark ? 0.5 : 0.2), radius: 5, x: 3, y: 4)
                    .overlay(
                        Circle()
                            .fill(isDark ? Color(hex: 0x1E222B) : Color(hex: 0xE5E9F0))
                            .frame(width: baseR * 1.55, height: baseR * 1.55)
                    )
                    .position(pivot)

                // Rotating arm + counterweight + headshell + cartridge + ruby stylus
                Canvas { ctx, _ in
                    ctx.translateBy(x: pivot.x, y: pivot.y)
                    ctx.rotate(by: .degrees(angleDeg))

                    let cwW = tubeW * 2.1
                    let cwH = w * 0.065
                    let cwRect = CGRect(x: -cwW / 2, y: -cwH - 3, width: cwW, height: cwH)

                    // Counterweight shadow + metallic cylinder
                    ctx.fill(
                        Path(roundedRect: cwRect.offsetBy(dx: 2.5, dy: 3), cornerRadius: 3),
                        with: .color(.black.opacity(0.2))
                    )
                    ctx.fill(
                        Path(roundedRect: cwRect, cornerRadius: 3),
                        with: .linearGradient(
                            Gradient(colors: [Color(hex: 0x9CA3AF), Color(hex: 0xE5E7EB), Color(hex: 0x6B7280)]),
                            startPoint: CGPoint(x: -cwW / 2, y: 0),
                            endPoint: CGPoint(x: cwW / 2, y: 0)
                        )
                    )

                    // Arm drop shadow
                    var shadowArm = Path()
                    shadowArm.move(to: CGPoint(x: 4, y: 1))
                    shadowArm.addLine(to: CGPoint(x: 4, y: armLen + 5))
                    ctx.stroke(shadowArm, with: .color(.black.opacity(0.24)), style: StrokeStyle(lineWidth: tubeW * 1.15, lineCap: .round))

                    // Cylindrical metallic arm tube
                    var arm = Path()
                    arm.move(to: CGPoint(x: 0, y: -4))
                    arm.addLine(to: CGPoint(x: 0, y: armLen))
                    ctx.stroke(
                        arm,
                        with: .linearGradient(
                            Gradient(colors: [Color(hex: 0xB0B7C3), Color(hex: 0xF3F4F6), Color(hex: 0x6B7280)]),
                            startPoint: CGPoint(x: -tubeW / 2, y: 0),
                            endPoint: CGPoint(x: tubeW / 2, y: 0)
                        ),
                        style: StrokeStyle(lineWidth: tubeW, lineCap: .round)
                    )

                    // Gimbal cap
                    let capR = baseR * 0.38
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: -capR, y: -capR, width: capR * 2, height: capR * 2)),
                        with: .linearGradient(
                            Gradient(colors: [Color(hex: 0xD1D5DB), Color(hex: 0x6B7280)]),
                            startPoint: CGPoint(x: -capR, y: -capR),
                            endPoint: CGPoint(x: capR, y: capR)
                        )
                    )

                    // Angled Headshell + Cartridge + Ruby Stylus
                    ctx.translateBy(x: 0, y: armLen)
                    ctx.rotate(by: .degrees(18))

                    let hsW = w * 0.072
                    let hsH = h * 0.115
                    let hsRect = CGRect(x: -hsW / 2, y: -4, width: hsW, height: hsH)

                    ctx.fill(
                        Path(roundedRect: hsRect.offsetBy(dx: 3, dy: 4), cornerRadius: 4),
                        with: .color(.black.opacity(0.28))
                    )
                    ctx.fill(
                        Path(roundedRect: hsRect, cornerRadius: 4),
                        with: .linearGradient(
                            Gradient(colors: [Color(hex: 0xF8FAFC), Color(hex: 0xDDE2EB), Color(hex: 0xBFC6D4)]),
                            startPoint: hsRect.origin,
                            endPoint: CGPoint(x: hsRect.maxX, y: hsRect.maxY)
                        )
                    )
                    ctx.stroke(Path(roundedRect: hsRect, cornerRadius: 4), with: .color(.white.opacity(0.7)), lineWidth: 1)

                    // Finger lift
                    var lift = Path()
                    lift.move(to: CGPoint(x: hsRect.maxX, y: hsRect.minY + hsH * 0.35))
                    lift.addLine(to: CGPoint(x: hsRect.maxX + 5, y: hsRect.minY + hsH * 0.22))
                    ctx.stroke(lift, with: .color(Color(hex: 0x9CA3AF)), style: StrokeStyle(lineWidth: 2, lineCap: .round))

                    // Dark cartridge block
                    let cartRect = CGRect(
                        x: hsRect.minX + hsW * 0.22,
                        y: hsRect.minY + hsH * 0.68,
                        width: hsW * 0.56,
                        height: hsH * 0.24
                    )
                    ctx.fill(Path(roundedRect: cartRect, cornerRadius: 2), with: .color(Color(hex: 0x374151)))

                    // Ruby stylus tip
                    var stylus = Path()
                    stylus.move(to: CGPoint(x: hsRect.minX + hsW * 0.68, y: hsRect.minY + hsH * 0.85))
                    stylus.addLine(to: CGPoint(x: hsRect.minX + hsW * 0.68, y: hsRect.maxY + 4))
                    ctx.stroke(stylus, with: .color(Color(hex: 0xEF4444)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                }
            }
        }
    }
}
