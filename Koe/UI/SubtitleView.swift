import SwiftUI

struct SubtitleView: View {
    let originalText: String
    let translatedText: String?

    var body: some View {
        VStack(spacing: 4) {
            if let translatedText, !translatedText.isEmpty {
                // Original text (smaller, dimmed)
                Text(originalText)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(2)

                // Translated text (larger, prominent)
                Text(translatedText)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
            } else {
                // Only original text when no translation
                Text(originalText)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(.black.opacity(0.75))
        )
        .frame(maxWidth: 800)
    }
}
