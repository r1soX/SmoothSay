import SwiftUI

/// Visual animation style displayed inside the floating HUD during voice recording.
enum HUDAnimationStyle: String, CaseIterable, Identifiable, Sendable {
    case classicBars
    case fluidWave
    case voiceOrb
    case pulseDots
    case spectrum

    var id: String { rawValue }

    func displayName(in uiLanguage: AppInterfaceLanguage) -> String {
        switch self {
        case .classicBars:
            return uiLanguage.localized("Полоски", "Classic Bars")
        case .fluidWave:
            return uiLanguage.localized("Живая волна", "Fluid Wave")
        case .voiceOrb:
            return uiLanguage.localized("Сфера", "Voice Orb")
        case .pulseDots:
            return uiLanguage.localized("Точки", "Pulse Dots")
        case .spectrum:
            return uiLanguage.localized("Спектр", "Spectrum")
        }
    }
}

/// Screen anchor position for the floating dictation HUD panel.
enum HUDPosition: String, CaseIterable, Identifiable, Sendable {
    case bottomCenter
    case topCenter

    var id: String { rawValue }

    func displayName(in uiLanguage: AppInterfaceLanguage) -> String {
        switch self {
        case .bottomCenter:
            return uiLanguage.localized("Снизу по центру", "Bottom Center")
        case .topCenter:
            return uiLanguage.localized("Сверху по центру", "Top Center")
        }
    }
}

/// Renders the live voice-reactive recording indicator inside the HUD and Settings preview
/// across 5 harmonized native SwiftUI animation styles, with Reduce Motion support.
struct HUDRecordingAnimationView: View {
    let style: HUDAnimationStyle
    let level: Float
    var externalTime: TimeInterval?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clampedLevel: CGFloat {
        level.isFinite ? CGFloat(min(max(level, 0), 1)) : 0
    }

    var body: some View {
        if reduceMotion {
            ReduceMotionLevelIndicator(level: clampedLevel)
        } else if let externalTime {
            animationContent(time: externalTime)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                animationContent(time: context.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    @ViewBuilder
    private func animationContent(time: TimeInterval) -> some View {
        switch style {
        case .classicBars:
            ClassicBarsAnimation(level: clampedLevel, time: time)
        case .fluidWave:
            FluidWaveAnimation(level: clampedLevel, time: time)
        case .voiceOrb:
            VoiceOrbAnimation(level: clampedLevel, time: time)
        case .pulseDots:
            PulseDotsAnimation(level: clampedLevel, time: time)
        case .spectrum:
            SpectrumAnimation(level: clampedLevel, time: time)
        }
    }
}

private struct ReduceMotionLevelIndicator: View {
    let level: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(SmoothSayTheme.brandEmerald.opacity(0.45 + 0.55 * level))
            .frame(width: 58, height: 8)
            .frame(height: 24)
    }
}

private struct ClassicBarsAnimation: View {
    private static let weights: [CGFloat] = [0.40, 0.66, 0.90, 1.0, 0.80, 1.0, 0.86, 0.62, 0.42]
    let level: CGFloat
    let time: TimeInterval

    var body: some View {
        let shaped = pow(level, 0.65)
        HStack(spacing: 3.5) {
            ForEach(Array(Self.weights.enumerated()), id: \.offset) { index, weight in
                let ripple = 0.84 + 0.16 * sin(time * 5.0 + Double(index) * 0.7)
                let height = min(22, max(4, 4 + (18 * shaped * weight * ripple)))
                Capsule()
                    .fill(Color.white.opacity(0.92))
                    .frame(width: 3, height: height)
            }
        }
        .frame(width: 60, height: 24)
    }
}

private struct FluidWaveAnimation: View {
    let level: CGFloat
    let time: TimeInterval

    var body: some View {
        let phase = time * 4.2
        Canvas { graphics, size in
            let midY = size.height / 2
            let amplitude = max(2.2, (size.height * 0.42) * pow(level, 0.6))

            drawWave(
                in: &graphics,
                size: size,
                midY: midY,
                amplitude: amplitude,
                frequency: 2.2,
                phase: phase,
                color: SmoothSayTheme.brandEmerald.opacity(0.95),
                lineWidth: 2.2
            )
            drawWave(
                in: &graphics,
                size: size,
                midY: midY,
                amplitude: amplitude * 0.72,
                frequency: 3.1,
                phase: phase * 1.35 + 1.2,
                color: Color.cyan.opacity(0.75),
                lineWidth: 1.7
            )
            drawWave(
                in: &graphics,
                size: size,
                midY: midY,
                amplitude: amplitude * 0.45,
                frequency: 1.7,
                phase: phase * 0.8 + 2.4,
                color: Color.white.opacity(0.65),
                lineWidth: 1.3
            )
        }
        .frame(width: 64, height: 24)
    }

    // swiftlint:disable:next function_parameter_count
    private func drawWave(
        in graphics: inout GraphicsContext,
        size: CGSize,
        midY: CGFloat,
        amplitude: CGFloat,
        frequency: Double,
        phase: Double,
        color: Color,
        lineWidth: CGFloat
    ) {
        var path = Path()
        let steps = 28
        for step in 0...steps {
            let progress = Double(step) / Double(steps)
            let posX = CGFloat(progress) * size.width
            let envelope = sin(progress * .pi)
            let angle = (progress * frequency * 2.0 * .pi) + phase
            let posY = midY + CGFloat(sin(angle) * envelope) * amplitude
            if step == 0 {
                path.move(to: CGPoint(x: posX, y: posY))
            } else {
                path.addLine(to: CGPoint(x: posX, y: posY))
            }
        }
        graphics.stroke(path, with: .color(color), lineWidth: lineWidth)
    }
}

private struct VoiceOrbAnimation: View {
    let level: CGFloat
    let time: TimeInterval

    var body: some View {
        let breathe = 0.5 + 0.5 * sin(time * 3.4)
        let energy = max(0.15, pow(level, 0.55))
        let outerScale = 0.80 + (0.30 * energy) + (0.06 * breathe)
        let coreSize = 10 + (6 * energy)

        ZStack {
            Circle()
                .stroke(
                    AngularGradient(
                        colors: [SmoothSayTheme.brandEmerald, .cyan, .teal, SmoothSayTheme.brandEmerald],
                        center: .center,
                        angle: .radians(time * 1.8)
                    ),
                    lineWidth: 1.8
                )
                .frame(width: 18, height: 18)
                .scaleEffect(outerScale)
                .opacity(0.50 + 0.45 * energy)

            Circle()
                .fill(
                    RadialGradient(
                        colors: [.white, SmoothSayTheme.brandEmerald, .teal.opacity(0.85)],
                        center: .center,
                        startRadius: 1,
                        endRadius: 9
                    )
                )
                .frame(width: coreSize, height: coreSize)
                .shadow(color: SmoothSayTheme.brandEmerald.opacity(0.70), radius: 4)
        }
        .frame(width: 60, height: 24)
    }
}

private struct PulseDotsAnimation: View {
    private let dotCount = 7
    let level: CGFloat
    let time: TimeInterval

    var body: some View {
        let phase = time * 5.2
        let energy = max(0.18, pow(level, 0.6))

        HStack(spacing: 4.5) {
            ForEach(0..<dotCount, id: \.self) { index in
                let wave = 0.5 + 0.5 * sin(phase - Double(index) * 0.65)
                let centerWeight = 1.0 - abs(Double(index) - 3.0) * 0.16
                let scale = 0.55 + (0.72 * wave * energy * centerWeight)
                let offsetY = -CGFloat(wave * 5.0 * energy * centerWeight)

                Circle()
                    .fill(Color.white.opacity(0.55 + 0.45 * wave))
                    .frame(width: 5, height: 5)
                    .scaleEffect(scale)
                    .offset(y: offsetY)
            }
        }
        .frame(width: 60, height: 24)
    }
}

private struct SpectrumAnimation: View {
    private static let weights: [CGFloat] = [
        0.26, 0.42, 0.58, 0.74, 0.88, 0.96, 1.0, 0.94, 1.0, 0.96, 0.88, 0.74, 0.58, 0.42, 0.26,
    ]
    let level: CGFloat
    let time: TimeInterval

    var body: some View {
        let phase = time * 6.5
        let shaped = pow(level, 0.58)

        HStack(spacing: 2.2) {
            ForEach(Array(Self.weights.enumerated()), id: \.offset) { index, weight in
                let ripple = 0.72 + 0.28 * sin(phase + Double(index) * 0.75)
                let height = min(22, max(3.5, 3.5 + (18.5 * shaped * weight * ripple)))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [SmoothSayTheme.brandEmerald, .cyan, .blue],
                            startPoint: .bottom,
                            endPoint: .top
                        )
                    )
                    .frame(width: 2.4, height: height)
            }
        }
        .frame(width: 64, height: 24)
    }
}
