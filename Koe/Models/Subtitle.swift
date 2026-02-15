import Foundation

struct SubtitleSegment: Identifiable, Sendable {
    let id = UUID()
    let originalText: String
    let translatedText: String?
    let timestamp: TimeInterval

    var displayText: String {
        translatedText ?? originalText
    }
}
