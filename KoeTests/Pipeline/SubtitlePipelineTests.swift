import Testing
@testable import Koe

@Test @MainActor func pipelineStateTransitions() async {
    let pipeline = SubtitlePipeline()
    #expect(pipeline.state == .idle)

    pipeline.setState(.running)
    #expect(pipeline.state == .running)

    pipeline.setState(.idle)
    #expect(pipeline.state == .idle)
}

@Test func pipelineTranscribeAndTranslate() async throws {
    let mock = MockTranslationProvider(fixedResult: "翻译结果")
    let coordinator = TranslationCoordinator(provider: mock)

    let segment = TranscriptionSegment(text: "原文テスト", startTime: 0, endTime: 1)
    let result = try await coordinator.translate(segment.text, from: "ja", to: "zh-Hans")
    #expect(result == "翻译结果")
}
