import Testing
@testable import Koe

@Test func subtitleSegmentCreation() {
    let segment = SubtitleSegment(
        originalText: "こんにちは",
        translatedText: "你好",
        timestamp: 1.5
    )
    #expect(segment.originalText == "こんにちは")
    #expect(segment.translatedText == "你好")
    #expect(segment.timestamp == 1.5)
}

@Test func subtitleSegmentWithoutTranslation() {
    let segment = SubtitleSegment(
        originalText: "Hello",
        translatedText: nil,
        timestamp: 0
    )
    #expect(segment.translatedText == nil)
    #expect(segment.displayText == "Hello")
}

@Test func subtitleSegmentDisplayText() {
    let segment = SubtitleSegment(
        originalText: "こんにちは",
        translatedText: "你好",
        timestamp: 0
    )
    #expect(segment.displayText == "你好")
}
