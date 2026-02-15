import AppKit
import Foundation
import SwiftUI
import Translation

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

// MARK: - Apple Translation Provider

/// Uses Apple's Translation framework via a hidden SwiftUI host window.
/// Checks language availability before creating a session.
final class AppleTranslationProvider: TranslationProvider, @unchecked Sendable {
    private var session: TranslationSession?
    private var hostWindow: NSWindow?
    private var currentKey: String = ""

    /// Check if the language pair is downloaded and ready to use.
    static func checkAvailability(
        source: String,
        target: String
    ) async -> LanguageAvailability.Status {
        let availability = LanguageAvailability()
        let sourceLang = Locale.Language(identifier: source)
        let targetLang = Locale.Language(identifier: target)
        return await availability.status(from: sourceLang, to: targetLang)
    }

    @MainActor
    func ensureSession(source: String, target: String) {
        let key = "\(source)→\(target)"
        guard key != currentKey else { return }
        currentKey = key
        session = nil
        hostWindow?.close()

        let config = TranslationSession.Configuration(
            source: Locale.Language(identifier: source),
            target: Locale.Language(identifier: target)
        )

        let view = TranslationHostView(config: config) { [weak self] s in
            self?.session = s
        }

        let hosting = NSHostingView(rootView: view)
        let win = NSWindow(
            contentRect: NSRect(x: -9999, y: -9999, width: 1, height: 1),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        win.contentView = hosting
        win.isReleasedWhenClosed = false
        win.orderBack(nil)
        hostWindow = win
    }

    func translate(_ text: String, from source: String, to target: String) async throws -> String {
        await MainActor.run {
            ensureSession(source: source, target: target)
        }

        // Wait for session to become available
        for _ in 0..<30 {
            if session != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }

        guard let session else {
            throw TranslationError.sessionNotAvailable
        }

        let response = try await session.translate(text)
        return response.targetText
    }
}

// MARK: - Hidden Host View

private struct TranslationHostView: View {
    let config: TranslationSession.Configuration
    let onSession: @Sendable (TranslationSession) -> Void

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .translationTask(config) { session in
                onSession(session)
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(3600))
                }
            }
    }
}

// MARK: - Errors

enum TranslationError: Error, LocalizedError {
    case sessionNotAvailable
    case languageNotInstalled(String, String)

    var errorDescription: String? {
        switch self {
        case .sessionNotAvailable:
            return "Translation session not available"
        case .languageNotInstalled(let source, let target):
            return "Translation \(source) → \(target) not installed. Download in System Settings → General → Language & Region → Translation Languages."
        }
    }
}
