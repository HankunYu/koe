import SwiftUI

/// Reactive overlay that observes the pipeline and renders subtitles.
/// Set this as the panel's content ONCE — SwiftUI handles all updates.
struct SubtitleOverlay: View {
    let pipeline: SubtitlePipeline

    var body: some View {
        let subtitle = pipeline.activeSubtitle

        VStack(spacing: 2) {
            if let subtitle {
                Text(subtitle.originalText)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(2)

                Text(subtitle.translatedText ?? subtitle.originalText)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
            }
        }
        .frame(minHeight: 44, alignment: .bottom)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(.black.opacity(0.75))
        )
        .frame(maxWidth: 800)
        .opacity(subtitle != nil ? 1 : 0)
        .frame(width: 800, height: 100, alignment: .bottom)
    }
}
