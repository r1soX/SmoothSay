import Observation
import SmoothSayCore
import SwiftUI

@MainActor
@Observable
final class FloatingHUDModel {
    var state: DictationState = .idle
}

/// Compact dark glass capsule displaying live dictation progress, waveform,
/// completion preview, or error status inside ``FloatingHUDPanel``.
struct FloatingHUDView: View {
    let model: FloatingHUDModel

    var body: some View {
        Group {
            switch model.state {
            case .idle:
                EmptyView()
            case let .recording(level):
                RecordingWaveformContent(level: level)
            case .transcribing:
                ProgressStatusContent(title: "Transcribing…")
            case .polishing:
                ProgressStatusContent(title: "Polishing…")
            case .inserting:
                ProgressStatusContent(title: "Inserting…")
            case let .done(preview):
                DoneStatusContent(preview: preview)
            case let .error(error):
                ErrorStatusContent(message: error.localizedDescription)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
            Capsule()
                .fill(Color.black.opacity(0.76))
                .background(.ultraThinMaterial, in: Capsule())
        }
        .overlay {
            Capsule()
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        }
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }
}

private struct RecordingWaveformContent: View {
    private static let barWeights: [CGFloat] = [0.42, 0.68, 0.92, 1.0, 0.78, 1.0, 0.88, 0.64, 0.45]

    let level: Float

    var body: some View {
        let clampedLevel = level.isFinite ? CGFloat(min(max(level, 0), 1)) : 0
        HStack(spacing: 10) {
            Circle()
                .fill(Color.red)
                .frame(width: 8, height: 8)

            HStack(spacing: 3) {
                ForEach(Array(Self.barWeights.enumerated()), id: \.offset) { index, weight in
                    let height = barHeight(level: clampedLevel, weight: weight, index: index)
                    Capsule()
                        .fill(Color.white.opacity(0.92))
                        .frame(width: 3, height: height)
                }
            }
            .frame(height: 22)
            .animation(.easeOut(duration: 0.08), value: clampedLevel)
        }
    }

    private func barHeight(level: CGFloat, weight: CGFloat, index: Int) -> CGFloat {
        let minHeight: CGFloat = 4
        let maxHeight: CGFloat = 22
        let shaped = pow(level, 0.65)
        let phaseBoost = index.isMultiple(of: 2) ? 1.0 : 0.88
        let dynamic = (maxHeight - minHeight) * shaped * weight * phaseBoost
        return min(maxHeight, max(minHeight, minHeight + dynamic))
    }
}

private struct ProgressStatusContent: View {
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .tint(.white)

            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
        }
    }
}

private struct DoneStatusContent: View {
    let preview: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.green)

            Text(preview)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 260, alignment: .leading)
        }
    }
}

private struct ErrorStatusContent: View {
    let message: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.red)

            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: 280, alignment: .leading)
        }
    }
}
