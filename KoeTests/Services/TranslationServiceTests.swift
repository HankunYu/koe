import Testing
@testable import Koe

@Test func mockTranslationProvider() async throws {
    let provider = MockTranslationProvider(fixedResult: "你好世界")
    let result = try await provider.translate("Hello World", from: "en", to: "zh-Hans")
    #expect(result == "你好世界")
}

@Test func passthroughWhenSameLanguage() async throws {
    let service = TranslationCoordinator(provider: MockTranslationProvider(fixedResult: "unused"))
    let result = try await service.translate("Hello", from: "en", to: "en")
    #expect(result == "Hello")
}

@Test func translationCoordinatorDelegates() async throws {
    let mock = MockTranslationProvider(fixedResult: "翻译结果")
    let service = TranslationCoordinator(provider: mock)
    let result = try await service.translate("原文", from: "ja", to: "zh-Hans")
    #expect(result == "翻译结果")
}

@Test func emptyTextPassthrough() async throws {
    let service = TranslationCoordinator(provider: MockTranslationProvider(fixedResult: "unused"))
    let result = try await service.translate("  ", from: "ja", to: "zh-Hans")
    #expect(result == "  ")
}

// MARK: - Mock

struct MockTranslationProvider: TranslationProvider {
    let fixedResult: String

    func translate(_ text: String, from source: String, to target: String) async throws -> String {
        fixedResult
    }
}
