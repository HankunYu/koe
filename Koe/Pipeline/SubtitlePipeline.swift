import Foundation

@MainActor
@Observable
final class SubtitlePipeline {
    // MARK: - State

    enum State: Sendable, Equatable {
        case idle
        case running
        case error(String)
    }

    // MARK: - Properties

    private(set) var state: State = .idle
    private(set) var currentSubtitle: SubtitleSegment?

    private let audioCaptureService = AudioCaptureService()
    private let whisperService = WhisperService()
    private let translationCoordinator: TranslationCoordinator

    private var pipelineTask: Task<Void, Never>?

    // MARK: - Init

    init(translationProvider: TranslationProvider = AppleTranslationProvider()) {
        self.translationCoordinator = TranslationCoordinator(provider: translationProvider)
    }

    // MARK: - State Management

    func setState(_ newState: State) {
        state = newState
    }

    // MARK: - Pipeline Control

    func start(
        modelPath: String,
        sourceLanguage: String,
        targetLanguage: String
    ) async {
        do {
            whisperService.loadModel(at: modelPath)
            try await audioCaptureService.startCapture()
            state = .running

            let whisper = whisperService
            let audioCapture = audioCaptureService
            let coordinator = translationCoordinator

            pipelineTask = Task.detached {
                var accumulator = whisper.makeAccumulator()

                for await audioChunk in audioCapture.audioStream {
                    guard !Task.isCancelled else { break }

                    if let window = accumulator.append(audioChunk) {
                        do {
                            // Transcribe
                            let segments = try await whisper.transcribe(samples: window)
                            let fullText = segments.map(\.text).joined(separator: " ")
                            guard !fullText.isEmpty else { continue }

                            // Translate
                            let translated = try await coordinator.translate(
                                fullText,
                                from: sourceLanguage,
                                to: targetLanguage
                            )

                            // Update subtitle
                            let subtitle = SubtitleSegment(
                                originalText: fullText,
                                translatedText: translated,
                                timestamp: segments.first?.startTime ?? 0
                            )

                            await MainActor.run {
                                self.currentSubtitle = subtitle
                            }
                        } catch {
                            print("Pipeline error: \(error.localizedDescription)")
                        }
                    }
                }
            }
        } catch {
            state = .error(error.localizedDescription)
        }
    }

    func stop() async {
        pipelineTask?.cancel()
        pipelineTask = nil
        try? await audioCaptureService.stopCapture()
        state = .idle
        currentSubtitle = nil
    }
}
