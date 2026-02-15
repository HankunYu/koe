import Foundation

// MARK: - Protocol

protocol TranslationProvider: Sendable {
    func translate(_ text: String, from source: String, to target: String) async throws -> String
}

// MARK: - Coordinator

final class TranslationCoordinator: Sendable {
    private let provider: TranslationProvider

    init(provider: TranslationProvider) {
        self.provider = provider
    }

    func translate(_ text: String, from source: String, to target: String) async throws -> String {
        guard source != target else { return text }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return text }
        return try await provider.translate(text, from: source, to: target)
    }
}

// MARK: - Apple Translation Provider (placeholder)

struct AppleTranslationProvider: TranslationProvider {
    func translate(_ text: String, from source: String, to target: String) async throws -> String {
        // Apple's Translation framework requires SwiftUI .translationTask modifier.
        // This placeholder returns the original text.
        // Will be refined when integrating with SwiftUI in Task 7.
        return text
    }
}
