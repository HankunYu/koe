import Foundation

struct SubtitleSegment: Identifiable, Sendable {
    let id = UUID()
    var originalText: String
    var translatedText: String?
    let timestamp: TimeInterval

    var displayText: String {
        translatedText ?? originalText
    }
}
