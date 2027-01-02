import SwiftUI

// MARK: - Staggered Page / Card Entrance Motion (React Bits + Motion restrained spring)

struct StaggeredEntranceModifier: ViewModifier {
    let index: Int
    @Environment(\.appReduceMotion) private var reduceMotion
    @State private var appeared = false

    func body(content: Content) -> some View {
        content
            .opacity(reduceMotion || appeared ? 1 : 0)
            .offset(y: reduceMotion || appeared ? 0 : 8)
            .scaleEffect(reduceMotion || appeared ? 1 : 0.985)
            .onAppear {
                guard !appeared else { return }
                if reduceMotion {
                    appeared = true
                } else {
                    withAnimation(.spring(duration: 0.36, bounce: 0.14).delay(Double(min(index, 6)) * 0.035)) {
                        appeared = true
                    }
                }
            }
    }
}

extension View {
    func staggeredEntrance(_ index: Int) -> some View {
        modifier(StaggeredEntranceModifier(index: index))
    }
}

// MARK: - NumberFlow-Inspired Slot-Machine Rolling Digits

struct RollingNumberText: View {
    let text: String
    var countsDown: Bool = false
    @Environment(\.appReduceMotion) private var reduceMotion

    var body: some View {
        Text(text)
            .monospacedDigit()
            .contentTransition(.numericText(countsDown: countsDown))
            .animation(AppMotion.numberSpin(reduceMotion), value: text)
    }
}

// MARK: - Motion-Inspired Spring Sliding Pill Bar (matchedGeometryEffect)

struct SlidingPillBar<Item: Hashable, Label: View>: View {
    let items: [Item]
    let selection: Item
    var activeFill: Color = Brand.buttonFill
    var inactiveFill: Color = Brand.surface2
    var showInactiveBorder: Bool = false
    var scrollable: Bool = false
    var spacing: CGFloat = 8
    var disabled: Bool = false
    let onSelect: (Item) -> Void
    @ViewBuilder let label: (Item, Bool) -> Label

    @Namespace private var indicatorNS
    @Environment(\.appReduceMotion) private var reduceMotion

    var body: some View {
        if scrollable {
            ScrollView(.horizontal, showsIndicators: false) {
                pillStack.padding(.vertical, 2)
            }
        } else {
            pillStack
        }
    }

    private var pillStack: some View {
        HStack(spacing: spacing) {
            ForEach(items, id: \.self) { item in
                let isSelected = item == selection
                Button {
                    guard !disabled else { return }
                    withAnimation(AppMotion.springPop(reduceMotion)) {
                        onSelect(item)
                    }
                    Haptics.selection()
                } label: {
                    label(item, isSelected)
                        .frame(maxWidth: scrollable ? nil : .infinity)
                        .background {
                            ZStack {
                                Capsule().fill(inactiveFill)
                                if showInactiveBorder {
                                    Capsule().stroke(Brand.cardLine, lineWidth: 0.75)
                                }
                                if isSelected {
                                    Capsule()
                                        .fill(activeFill)
                                        .matchedGeometryEffect(id: "sliding-pill", in: indicatorNS)
                                        .shadow(color: activeFill.opacity(0.24), radius: 6, y: 2)
                                }
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleButtonStyle(scale: 0.96))
                .disabled(disabled)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .animation(AppMotion.springPop(reduceMotion), value: selection)
    }
}

// MARK: - Circular Progress Ring (Smooth Draw 0 -> progress, Light/Dark Adaptive)

struct CircularProgressRing: View {
    let progress: Double
    var lineWidth: CGFloat = 10
    var accent: Color = Brand.cyan
    var secondaryAccent: Color? = nil
    var trackColor: Color? = nil
    var showGlow: Bool = true
    var animateProgress: Bool = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appReduceMotion) private var reduceMotion

    private var clamped: Double { min(max(progress, 0), 1) }

    var body: some View {
        ZStack {
            Circle()
                .stroke(
                    trackColor ?? (scheme == .dark ? Color.white.opacity(0.08) : Brand.line),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(
                    AngularGradient(
                        colors: [accent, secondaryAccent ?? accent.opacity(0.68), accent],
                        center: .center,
                        startAngle: .degrees(-90),
                        endAngle: .degrees(270)
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: showGlow && animateProgress && clamped > 0 ? accent.opacity(scheme == .dark ? 0.36 : 0.16) : .clear, radius: scheme == .dark ? 8 : 5)
                .animation(reduceMotion ? nil : (animateProgress ? .spring(response: 0.55, dampingFraction: 0.86) : .linear(duration: 0.10)), value: clamped)
        }
    }
}

// MARK: - Clean Self-Cleaning Pulse Ripple Ring (No repeatForever Animation Leaks!)

private struct PulseRippleRing: View {
    let color: Color
    let diameter: CGFloat
    let duration: Double
    let lineWidth: CGFloat
    let startOpacity: Double
    @State private var expanded = false

    var body: some View {
        Circle()
            .stroke(color.opacity(expanded ? 0.0 : startOpacity), lineWidth: lineWidth)
            .frame(width: diameter, height: diameter)
            .scaleEffect(expanded ? 1.28 : 0.94)
            .onAppear {
                withAnimation(.easeOut(duration: duration).repeatForever(autoreverses: false)) {
                    expanded = true
                }
            }
            .allowsHitTesting(false)
    }
}

// MARK: - Live Spherical Soundwave Visualizer (Pauses in Background, Inactive Tab, or Low Power Mode!)

struct SphericalWaveView: View {
    let accent: Color
    var secondary: Color = Brand.violet
    var active: Bool = true
    var particleRings: Int = 3
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appReduceMotion) private var reduceMotion

    private var shouldAnimate: Bool {
        active && !reduceMotion && scenePhase == .active && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    var body: some View {
        Group {
            if shouldAnimate {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
                    waveCanvas(t: timeline.date.timeIntervalSinceReferenceDate)
                }
            } else {
                waveCanvas(t: 0.6)
            }
        }
        .drawingGroup()
        .accessibilityHidden(true)
    }

    private func waveCanvas(t: Double) -> some View {
        Canvas { ctx, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let maxR = min(size.width, size.height) * 0.45

            let coreRect = CGRect(x: center.x - maxR * 0.55, y: center.y - maxR * 0.55, width: maxR * 1.1, height: maxR * 1.1)
            ctx.fill(
                Path(ellipseIn: coreRect),
                with: .radialGradient(
                    Gradient(colors: [accent.opacity(scheme == .dark ? 0.28 : 0.20), .clear]),
                    center: center,
                    startRadius: 2,
                    endRadius: maxR * 0.65
                )
            )

            for ring in 0..<particleRings {
                let baseR = maxR * (0.48 + Double(ring) * 0.22)
                let freq = Double(3 + ring * 2)
                let speed = 1.4 + Double(ring) * 0.55
                let amp = maxR * (0.055 + Double(ring) * 0.015)
                var path = Path()
                let steps = 36
                for i in 0...steps {
                    let theta = (Double(i) / Double(steps)) * .pi * 2
                    let wobble = sin(theta * freq + t * speed) * amp
                        + cos(theta * (freq - 1) - t * speed * 0.7) * amp * 0.5
                    let r = baseR + wobble
                    let pt = CGPoint(x: center.x + cos(theta) * r, y: center.y + sin(theta) * r)
                    if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                path.closeSubpath()
                let strokeColor = ring % 2 == 0 ? accent : secondary
                let alpha = scheme == .dark ? (0.55 - Double(ring) * 0.12) : (0.45 - Double(ring) * 0.10)
                ctx.stroke(path, with: .color(strokeColor.opacity(max(0.14, alpha))), lineWidth: ring == 0 ? 1.8 : 1.2)
            }

            let dots = 16
            for i in 0..<dots {
                let baseAngle = (Double(i) / Double(dots)) * .pi * 2 + t * 0.35
                let pulse = sin(t * 2.4 + Double(i) * 0.9)
                let r = maxR * (0.68 + 0.16 * pulse)
                let pt = CGPoint(x: center.x + cos(baseAngle) * r, y: center.y + sin(baseAngle) * r)
                let dotR: CGFloat = pulse > 0.3 ? 2.3 : 1.5
                ctx.fill(
                    Path(ellipseIn: CGRect(x: pt.x - dotR, y: pt.y - dotR, width: dotR * 2, height: dotR * 2)),
                    with: .color(accent.opacity(scheme == .dark ? 0.65 : 0.50))
                )
            }
        }
    }
}

// MARK: - Spatial Audio Core 2.0 (Open-Canvas Multi-Layer Kinetic Audio Centerpiece)

enum AudioCoreState: Equatable {
    case idle
    case playing
    case paused
    case looping
    case recording
    case analyzing
    case completed
}

/// Distinct acoustic visual signatures for 7-Step stages (PRD §8.1) & 100LS.
enum StageVisualStyle: Equatable {
    case standard
    case blindListen       // 7-Step 01: headphone wide wave
    case whisperShadow     // 7-Step 02: soft low-luminance wave
    case dualSync          // 7-Step 03: dual-layer cyan+emerald synchronized wave
    case textFocus         // 7-Step 04: calm subtitle focus aura
    case blindShadow       // 7-Step 05: high-energy blind shadowing wave
    case pinpointHard      // 7-Step 06: amber+cyan focused highlight ring
    case dualChannelRecord // 7-Step 07: dual-channel cyan+violet comparison wave

    static func forStage(track: LearningTrack, step: Int) -> StageVisualStyle {
        guard track == .seven else { return .standard }
        switch step {
        case 0: return .blindListen
        case 1: return .whisperShadow
        case 2: return .dualSync
        case 3: return .textFocus
        case 4: return .blindShadow
        case 5: return .pinpointHard
        case 6: return .dualChannelRecord
        default: return .standard
        }
    }

    var icon: String? {
        switch self {
        case .standard: return nil
        case .blindListen: return "headphones"
        case .whisperShadow: return "waveform.path"
        case .dualSync: return "waveform"
        case .textFocus: return "text.magnifyingglass"
        case .blindShadow: return "ear"
        case .pinpointHard: return "star.fill"
        case .dualChannelRecord: return "mic.and.signal.meter.fill"
        }
    }

    var secondaryAccent: Color? {
        switch self {
        case .dualSync: return Brand.success
        case .pinpointHard: return Brand.amber
        case .dualChannelRecord: return Brand.violet
        default: return nil
        }
    }

    var waveAmplitudeScale: Double {
        switch self {
        case .whisperShadow, .textFocus: return 0.62
        case .blindShadow, .dualSync: return 1.22
        default: return 1.0
        }
    }
}

struct AudioCoreView: View {
    let state: AudioCoreState
    let trackColor: Color
    let progress: Double
    let micLevel: CGFloat
    var diameter: CGFloat = 192
    var visualStyle: StageVisualStyle = .standard
    var animateProgress: Bool = true
    var centerValue: String? = nil
    var centerValueCountsDown: Bool = false
    var centerUnit: String? = nil
    var centerCaption: String? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appReduceMotion) private var reduceMotion
    @State private var breathe = false

    private var ambientAllowed: Bool {
        !reduceMotion && scenePhase == .active && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private var activeColor: Color {
        switch state {
        case .recording: return Brand.red
        case .analyzing: return Brand.violet
        case .completed: return Brand.success
        case .playing, .looping: return trackColor
        case .paused, .idle: return trackColor.opacity(0.82)
        }
    }

    private var coreFill: Color {
        switch state {
        case .recording: return Brand.stageRecordingBg
        case .analyzing: return Brand.stageAnalyzingBg
        default: return trackColor == Brand.violet ? Brand.violetSurface : Brand.stageTop
        }
    }

    private var coreRingColor: Color {
        switch state {
        case .recording: return Brand.stageRecordingRing
        case .analyzing: return Brand.stageAnalyzingRing
        default: return trackColor == Brand.violet ? Brand.violet.opacity(scheme == .dark ? 0.32 : 0.24) : Brand.stageRing
        }
    }

    var body: some View {
        ZStack {
            // 1. Soft breathing outer aura (3s cycle)
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            activeColor.opacity(scheme == .dark ? (state == .idle ? 0.14 : 0.28) : (state == .idle ? 0.10 : 0.18)),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: diameter * 0.22,
                        endRadius: diameter * 0.62
                    )
                )
                .frame(width: diameter * 1.22, height: diameter * 1.22)
                .scaleEffect(state == .recording ? 1.0 + micLevel * 0.18 : (ambientAllowed && breathe ? 1.04 : 0.96))

            // 2. Self-cleaning expanding pulse ripple (1.2s pink ripple when recording; 2.2s gentle ripple when playing)
            if ambientAllowed && state == .recording {
                PulseRippleRing(color: Brand.red, diameter: diameter * 0.88, duration: 1.2, lineWidth: 2.5, startOpacity: 0.45)
                    .id("ripple-rec")
            } else if ambientAllowed && (state == .playing || state == .looping) {
                PulseRippleRing(color: activeColor, diameter: diameter * 0.88, duration: 2.2, lineWidth: 1.6, startOpacity: 0.26)
                    .id("ripple-play")
            }

            // 3. Spatial core disc (Light #E3F7F8 -> Recording Blush Pink #FDECEF -> Analyzing #F1EEFF)
            Circle()
                .fill(coreFill)
                .frame(width: diameter * 0.86, height: diameter * 0.86)
                .overlay(Circle().stroke(coreRingColor, lineWidth: 1.5))
                .shadow(color: activeColor.opacity(scheme == .dark ? 0.18 : 0.08), radius: 14, y: 4)
                .scaleEffect(state == .recording ? 1.0 + micLevel * 0.08 : 1.0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: micLevel)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.26), value: state)

            // 4. Outer progress / loop ring
            CircularProgressRing(
                progress: state == .recording ? Double(max(0.14, micLevel)) : (state == .completed ? 1.0 : progress),
                lineWidth: state == .looping ? 7 : 5.5,
                accent: activeColor,
                secondaryAccent: state == .analyzing ? Brand.cyan : (visualStyle.secondaryAccent ?? activeColor.opacity(0.55)),
                trackColor: coreRingColor.opacity(0.75),
                showGlow: scheme == .dark && state != .idle,
                animateProgress: animateProgress
            )
            .frame(width: diameter * 0.80, height: diameter * 0.80)

            // 5. Inner reactive acoustic spectrum bars + flowing ring
            AcousticSpectrumCanvas(
                state: state,
                color: activeColor,
                secondaryColor: visualStyle.secondaryAccent,
                amplitudeScale: visualStyle.waveAmplitudeScale,
                progress: progress,
                micLevel: micLevel
            )
            .frame(width: diameter * 0.68, height: diameter * 0.68)

            // 6. Center focal typography / icon
            VStack(spacing: 2) {
                if let centerValue {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        RollingNumberText(text: centerValue, countsDown: centerValueCountsDown)
                            .font(.system(size: diameter * 0.24, weight: .bold, design: .rounded))
                            .foregroundStyle(Brand.ink)
                        if let centerUnit {
                            Text(centerUnit)
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(Brand.muted)
                        }
                    }
                    if let centerCaption {
                        Text(centerCaption)
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.3)
                            .foregroundStyle(activeColor)
                    }
                } else {
                    Image(systemName: centerIcon)
                        .font(.system(size: diameter * 0.16, weight: .semibold))
                        .foregroundStyle(activeColor)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .onAppear {
            guard ambientAllowed else { return }
            withAnimation(.easeInOut(duration: 3.0).repeatForever(autoreverses: true)) {
                breathe = true
            }
        }
        .accessibilityHidden(true)
    }

    private var centerIcon: String {
        switch state {
        case .recording: return "mic.fill"
        case .analyzing: return "sparkles"
        case .completed: return "checkmark"
        case .paused: return "pause.fill"
        case .playing, .looping: return visualStyle.icon ?? "waveform"
        case .idle: return visualStyle.icon ?? "headphones"
        }
    }
}

/// Multi-layer radial acoustic spectrum + flowing inner ring (stops cleanly in background / Low Power Mode)
private struct AcousticSpectrumCanvas: View {
    let state: AudioCoreState
    let color: Color
    var secondaryColor: Color? = nil
    var amplitudeScale: Double = 1.0
    let progress: Double
    let micLevel: CGFloat
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appReduceMotion) private var reduceMotion
    private let barCount = 24

    private var shouldTick: Bool {
        (state == .playing || state == .looping || state == .analyzing)
            && !reduceMotion
            && scenePhase == .active
            && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    var body: some View {
        Group {
            if shouldTick {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
                    canvas(phase: timeline.date.timeIntervalSinceReferenceDate)
                }
            } else {
                canvas(phase: progress * 14)
            }
        }
        .drawingGroup()
    }

    private func canvas(phase: Double) -> some View {
        Canvas { ctx, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let baseRadius = min(size.width, size.height) * 0.40

            if state != .idle {
                var contour = Path()
                let pts = 32
                for i in 0...pts {
                    let theta = (Double(i) / Double(pts)) * .pi * 2
                    let mod: Double
                    switch state {
                    case .recording:
                        mod = sin(theta * 5 + Double(micLevel) * 14) * (2.5 + Double(micLevel) * 8)
                    case .analyzing:
                        mod = sin(theta * 4 - phase * 5.0) * 4.5
                    case .playing, .looping:
                        mod = sin(theta * 4 + phase * 3.8) * 3.5 + cos(theta * 7 - phase * 2.4) * 2.0
                    default:
                        mod = 0
                    }
                    let r = baseRadius * 0.78 + mod
                    let p = CGPoint(x: center.x + cos(theta) * r, y: center.y + sin(theta) * r)
                    if i == 0 { contour.move(to: p) } else { contour.addLine(to: p) }
                }
                contour.closeSubpath()
                ctx.stroke(contour, with: .color(color.opacity(state == .paused ? 0.18 : 0.34)), lineWidth: 1.2)
                if let secondaryColor {
                    var dual = Path()
                    for i in 0...pts {
                        let theta = (Double(i) / Double(pts)) * .pi * 2
                        let mod = cos(theta * 5 - phase * 3.2) * 3.2 * amplitudeScale
                        let r = baseRadius * 0.64 + mod
                        let p = CGPoint(x: center.x + cos(theta) * r, y: center.y + sin(theta) * r)
                        if i == 0 { dual.move(to: p) } else { dual.addLine(to: p) }
                    }
                    dual.closeSubpath()
                    ctx.stroke(dual, with: .color(secondaryColor.opacity(0.32)), lineWidth: 1.1)
                }
            }

            for i in 0..<barCount {
                let angle = (Double(i) / Double(barCount)) * .pi * 2 - .pi / 2
                let amplitude: Double
                switch state {
                case .recording:
                    let harmonic = (sin(Double(i) * 1.3 + Double(micLevel) * 14) + 1) * 0.5
                    amplitude = 3.5 + Double(micLevel) * (12 + harmonic * 10)
                case .playing, .looping:
                    let wave = (sin(phase * 5.2 + Double(i) * 0.55) + cos(phase * 3.1 - Double(i) * 0.35) + 2) * 0.25
                    amplitude = (3 + wave * 12) * amplitudeScale
                case .analyzing:
                    let wave = (sin(phase * 6.5 - Double(i) * 0.45) + 1) * 0.5
                    amplitude = 4 + wave * 11
                case .paused:
                    amplitude = 4.5 * amplitudeScale
                case .completed:
                    amplitude = 6.5
                case .idle:
                    amplitude = 2.5
                }
                let innerR = baseRadius - amplitude * 0.32
                let outerR = baseRadius + amplitude * 0.68
                var bar = Path()
                bar.move(to: CGPoint(x: center.x + cos(angle) * innerR, y: center.y + sin(angle) * innerR))
                bar.addLine(to: CGPoint(x: center.x + cos(angle) * outerR, y: center.y + sin(angle) * outerR))
                let alpha: Double = state == .idle ? 0.24 : (state == .paused ? 0.40 : 0.78)
                let barColor = (secondaryColor != nil && i % 2 == 1) ? secondaryColor! : color
                ctx.stroke(bar, with: .color(barColor.opacity(alpha)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            }
        }
    }
}

// MARK: - Generative Editorial Course Artwork (Supports 3:4 Media Posters, Squares, and Hero Banners)

struct CourseArtwork: View {
    let title: String
    let seed: String
    var accent: Color = Brand.cyan
    var size: CGSize? = CGSize(width: 64, height: 64)
    var cornerRadius: CGFloat = 16
    var showInitial: Bool = true
    @Environment(\.colorScheme) private var scheme

    private var seedHash: Int {
        seed.unicodeScalars.reduce(17) { ($0 &* 31) &+ Int($1.value) }
    }

    private var secondaryTint: Color {
        let palette: [Color] = [Brand.violet, Brand.cyan, Brand.success, Brand.amber]
        return palette[abs(seedHash) % palette.count]
    }

    var body: some View {
        let content = ZStack {
            LinearGradient(
                colors: scheme == .dark
                    ? [accent.opacity(0.45), AppTheme.Dark.surface, secondaryTint.opacity(0.32)]
                    : [accent.opacity(0.24), AppTheme.Light.highlightCard, secondaryTint.opacity(0.20)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                Canvas { ctx, canvasSize in
                    let offsetShift = CGFloat((abs(seedHash) % 5) - 2) * 0.06
                    let center = CGPoint(x: canvasSize.width * (0.68 + offsetShift), y: canvasSize.height * 0.34)
                    for ring in 1...4 {
                        let r = min(w, h) * CGFloat(ring) * 0.23
                        let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                        ctx.stroke(
                            Path(ellipseIn: rect),
                            with: .color(accent.opacity(scheme == .dark ? 0.34 / Double(ring) : 0.28 / Double(ring))),
                            lineWidth: 1.3
                        )
                    }
                    for layer in 0..<2 {
                        var wave = Path()
                        let midY = canvasSize.height * (0.68 + CGFloat(layer) * 0.08)
                        let amp = max(4, canvasSize.height * (0.075 - CGFloat(layer) * 0.02))
                        for x in stride(from: CGFloat(0), through: canvasSize.width, by: 6) {
                            let norm = x / max(canvasSize.width, 1)
                            let y = midY + sin(norm * .pi * (3.5 + Double(layer)) + Double(seedHash % 7) + Double(layer) * 1.4) * amp
                            if x == 0 { wave.move(to: CGPoint(x: x, y: y)) }
                            else { wave.addLine(to: CGPoint(x: x, y: y)) }
                        }
                        let waveColor = layer == 0 ? accent : secondaryTint
                        ctx.stroke(wave, with: .color(waveColor.opacity(scheme == .dark ? 0.50 : 0.38)), lineWidth: layer == 0 ? 1.8 : 1.2)
                    }
                }
                .drawingGroup()
            }
            if showInitial {
                Text(String(title.prefix(1)).uppercased())
                    .font(.system(size: (size?.height ?? 140) * 0.34, weight: .bold, design: .rounded))
                    .foregroundStyle(scheme == .dark ? Color.white.opacity(0.92) : accent)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(scheme == .dark ? Color.white.opacity(0.08) : accent.opacity(0.16), lineWidth: 0.75)
        )
        .accessibilityHidden(true)

        if let size {
            content.frame(width: size.width, height: size.height)
        } else {
            content
        }
    }
}

// MARK: - Inline Flow Layout (Words & Chips)

struct WordFlowLayout: Layout {
    var spacing: CGFloat = 7
    var lineSpacing: CGFloat = 8
    var alignment: HorizontalAlignment = .leading

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = computeRows(maxWidth: maxWidth, subviews: subviews)
        let totalHeight = rows.reduce(CGFloat(0)) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * lineSpacing
        let widest = rows.map(\.width).max() ?? 0
        return CGSize(width: maxWidth.isFinite ? maxWidth : widest, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = computeRows(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            let startX: CGFloat
            switch alignment {
            case .center:
                startX = bounds.minX + max(0, (bounds.width - row.width) / 2)
            case .trailing:
                startX = bounds.maxX - row.width
            default:
                startX = bounds.minX
            }
            var x = startX
            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y + (row.height - item.size.height) / 2),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for idx in subviews.indices {
            let size = subviews[idx].sizeThatFits(.unspecified)
            let needed = current.items.isEmpty ? size.width : current.width + spacing + size.width
            if !current.items.isEmpty && needed > maxWidth {
                rows.append(current)
                current = Row()
            }
            current.width = current.items.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.items.append((idx, size))
        }
        if !current.items.isEmpty { rows.append(current) }
        return rows
    }
}
