import SwiftUI

/// Reactive overlay that observes the pipeline and renders subtitles.
/// Set this as the panel's content ONCE — SwiftUI handles all updates.
struct SubtitleOverlay: View {
    let pipeline: SubtitlePipeline

    var body: some View {
        let active = pipeline.activeSubtitle
        let previous = pipeline.previousSubtitle
        let hasContent = active != nil || previous != nil

        VStack(spacing: 6) {
            if let prev = previous {
                SubtitleLine(
                    originalText: prev.originalText,
                    translatedText: prev.translatedText,
                    style: .dimmed
                )
            }
            if let act = active {
                SubtitleLine(
                    originalText: act.originalText,
                    translatedText: act.translatedText,
                    style: .prominent
                )
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(.black.opacity(0.75))
        )
        .frame(maxWidth: 800)
        .opacity(hasContent ? 1 : 0)
        .frame(width: 800, height: 100, alignment: .bottom)
    }
}

// MARK: - Subtitle Line

private enum SubtitleLineStyle {
    case prominent
    case dimmed
}

private struct SubtitleLine: View {
    let originalText: String
    let translatedText: String?
    let style: SubtitleLineStyle

    private var opacity: Double {
        style == .prominent ? 1.0 : 0.5
    }

    var body: some View {
        VStack(spacing: 2) {
            if let translatedText, !translatedText.isEmpty {
                Text(originalText)
                    .font(.system(size: style == .prominent ? 14 : 12, weight: .regular))
                    .foregroundStyle(.white.opacity(0.7 * opacity))
                    .lineLimit(2)

                Text(translatedText)
                    .font(.system(size: style == .prominent ? 20 : 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(opacity))
                    .lineLimit(2)
            } else {
                Text(originalText)
                    .font(.system(size: style == .prominent ? 20 : 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(opacity))
                    .lineLimit(2)
            }
        }
    }
}
