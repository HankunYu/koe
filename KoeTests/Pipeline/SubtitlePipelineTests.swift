import Testing
@testable import Koe

@Test @MainActor func pipelineInitialState() async {
    let pipeline = SubtitlePipeline()
    #expect(pipeline.state == .idle)
    #expect(pipeline.activeSubtitle == nil)
    #expect(pipeline.previousSubtitle == nil)
}

@Test func pipelineTranscribeAndTranslate() async throws {
    let mock = MockTranslationProvider(fixedResult: "翻译结果")
    let coordinator = TranslationCoordinator(provider: mock)
    let result = try await coordinator.translate("原文テスト", from: "ja", to: "zh-Hans")
    #expect(result == "翻译结果")
}

@Test @MainActor func speechLocaleMapping() {
    #expect(SubtitlePipeline.speechRecognitionLocale(for: "zh-Hans") == "zh-CN")
    #expect(SubtitlePipeline.speechRecognitionLocale(for: "zh-Hant") == "zh-TW")
    #expect(SubtitlePipeline.speechRecognitionLocale(for: "ja") == "ja")
}
