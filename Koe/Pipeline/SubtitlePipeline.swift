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
    private(set) var activeSubtitle: SubtitleSegment?


    private let audioCaptureService = AudioCaptureService()
    private let appleSpeechService = AppleSpeechService()
    private let whisperKitService = WhisperKitService()
    private let translationCoordinator: TranslationCoordinator

    private var pipelineTask: Task<Void, Never>?
    private var feederTask: Task<Void, Never>?
    private var speechWatchdogTask: Task<Void, Never>?
    private var subtitleClearTask: Task<Void, Never>?

    // Monotonic counter for async ordering.
    private var activeRevision: UInt64 = 0

    // MARK: - Init

    init(translationProvider: TranslationProvider = AppleTranslationProvider()) {
        self.translationCoordinator = TranslationCoordinator(provider: translationProvider)
    }

    // MARK: - Pipeline Control

    func start(
        sttEngine: STTEngine,
        sourceLanguage: String,
        targetLanguage: String,
        allowServerRecognition: Bool = false
    ) async {
        do {
            // Engine-specific authorization checks
            switch sttEngine {
            case .appleSpeech:
                let status = await AppleSpeechService.requestAuthorization()
                guard status == .authorized else {
                    state = .error("Speech recognition not authorized")
                    return
                }
            case .whisperKit:
                guard await whisperKitService.isModelLoaded else {
                    state = .error("WhisperKit model not loaded")
                    return
                }
            }

            // Check translation language availability
            if sourceLanguage != targetLanguage {
                let availability = await AppleTranslationProvider.checkAvailability(
                    source: sourceLanguage,
                    target: targetLanguage
                )
                switch availability {
                case .installed:
                    print("[Koe] Translation language pair installed")
                case .supported:
                    state = .error("Translation language not downloaded. Go to System Settings → General → Language & Region → Translation Languages to download.")
                    return
                case .unsupported:
                    state = .error("Translation from \(sourceLanguage) to \(targetLanguage) is not supported by Apple.")
                    return
                @unknown default:
                    break
                }
            }

            activeRevision = 0
            activeSubtitle = nil

            try await audioCaptureService.startCapture()
            state = .running

            let audioCapture = audioCaptureService
            let coordinator = translationCoordinator

            // Start the selected STT engine and obtain the event stream.
            let eventStream: AsyncStream<SpeechEvent>
            switch sttEngine {
            case .appleSpeech:
                let speechService = appleSpeechService
                let speechLanguage = Self.speechRecognitionLocale(for: sourceLanguage)
                print("[Koe] Pipeline start (Apple Speech): source=\(sourceLanguage) speechLocale=\(speechLanguage) target=\(targetLanguage)")
                eventStream = await speechService.start(
                    language: speechLanguage,
                    allowServerRecognition: allowServerRecognition
                )

                // Feed audio to Apple Speech recognizer.
                feederTask = Task.detached {
                    for await audioChunk in audioCapture.audioStream {
                        guard !Task.isCancelled else { break }
                        await speechService.appendAudio(audioChunk)
                    }
                    await speechService.stop()
                }

            case .whisperKit:
                let whisperService = whisperKitService
                print("[Koe] Pipeline start (WhisperKit): source=\(sourceLanguage) target=\(targetLanguage)")
                eventStream = await whisperService.start(language: sourceLanguage)

                // Feed audio to WhisperKit recognizer.
                feederTask = Task.detached {
                    for await audioChunk in audioCapture.audioStream {
                        guard !Task.isCancelled else { break }
                        await whisperService.appendAudio(audioChunk)
                    }
                    await whisperService.stop()
                }
            }

            speechWatchdogTask?.cancel()
            speechWatchdogTask = Task.detached { [weak self] in
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled else { return }
                guard let self else { return }
                let shouldWarn = await MainActor.run {
                    self.state == .running && self.activeSubtitle == nil
                }
                if shouldWarn {
                    print("[Koe] No subtitle output after 8s. Check source language selection and whether system audio is playing.")
                }
            }

            // Process speech events — translate first, then display together.
            pipelineTask = Task.detached {
                var debounceTask: Task<Void, Never>?
                let maxDisplay = 80
                // Segment tracking for cumulative partial text (Apple Speech).
                var segmentOffset = 0
                var segmentStartTime: ContinuousClock.Instant?

                for await event in eventStream {
                    guard !Task.isCancelled else { break }

                    switch event {
                    case .partial(let fullText):
                        debounceTask?.cancel()

                        let segmentText = fullText.count > segmentOffset
                            ? String(fullText.suffix(fullText.count - segmentOffset))
                            : ""

                        guard !segmentText.trimmingCharacters(in: .whitespaces).isEmpty else {
                            continue
                        }

                        if segmentStartTime == nil {
                            segmentStartTime = .now
                        }

                        if ContinuousClock.now - segmentStartTime! >= .seconds(2) {
                            // 2s forced segment — await translation directly (blocks loop briefly).
                            segmentOffset = fullText.count
                            segmentStartTime = nil

                            let displayText = segmentText.count > maxDisplay
                                ? "…" + String(segmentText.suffix(maxDisplay))
                                : segmentText

                            print("[Koe] STT forced segment: \(segmentText)")

                            if let translated = try? await coordinator.translate(
                                segmentText,
                                from: sourceLanguage,
                                to: targetLanguage
                            ) {
                                let translatedDisplay = translated.count > maxDisplay
                                    ? "…" + String(translated.suffix(maxDisplay))
                                    : translated
                                await MainActor.run {
                                    self.activeRevision &+= 1
                                    self.activeSubtitle = SubtitleSegment(
                                        originalText: displayText,
                                        translatedText: translatedDisplay,
                                        timestamp: Date.timeIntervalSinceReferenceDate
                                    )
                                    self.scheduleSubtitleClear()
                                }
                            }
                        } else {
                            // Debounce: wait for speech pause, then translate and show.
                            let capturedSegment = segmentText
                            let capturedOffset = fullText.count
                            debounceTask = Task { @Sendable in
                                try? await Task.sleep(for: .seconds(0.5))
                                guard !Task.isCancelled else { return }

                                let displayText = capturedSegment.count > maxDisplay
                                    ? "…" + String(capturedSegment.suffix(maxDisplay))
                                    : capturedSegment

                                print("[Koe] STT debounce segment: \(capturedSegment)")

                                do {
                                    let translated = try await coordinator.translate(
                                        capturedSegment,
                                        from: sourceLanguage,
                                        to: targetLanguage
                                    )
                                    let translatedDisplay = translated.count > maxDisplay
                                        ? "…" + String(translated.suffix(maxDisplay))
                                        : translated

                                    guard !Task.isCancelled else { return }
                                    await MainActor.run {
                                        self.activeSubtitle = SubtitleSegment(
                                            originalText: displayText,
                                            translatedText: translatedDisplay,
                                            timestamp: Date.timeIntervalSinceReferenceDate
                                        )
                                        self.scheduleSubtitleClear()
                                    }
                                } catch {
                                    print("[Koe] Translation error: \(error.localizedDescription)")
                                }
                            }
                        }

                    case .final(let text):
                        debounceTask?.cancel()

                        let segmentText = text.count > segmentOffset
                            ? String(text.suffix(text.count - segmentOffset))
                            : text
                        segmentOffset = 0
                        segmentStartTime = nil

                        let displayText = segmentText.count > maxDisplay
                            ? "…" + String(segmentText.suffix(maxDisplay))
                            : segmentText

                        guard !displayText.trimmingCharacters(in: .whitespaces).isEmpty else {
                            continue
                        }

                        // Await translation directly — recognizer restarts after final.
                        print("[Koe] STT final: \(segmentText)")

                        do {
                            let translated = try await coordinator.translate(
                                segmentText,
                                from: sourceLanguage,
                                to: targetLanguage
                            )
                            let translatedDisplay = translated.count > maxDisplay
                                ? "…" + String(translated.suffix(maxDisplay))
                                : translated

                            await MainActor.run {
                                self.activeRevision &+= 1
                                self.activeSubtitle = SubtitleSegment(
                                    originalText: displayText,
                                    translatedText: translatedDisplay,
                                    timestamp: Date.timeIntervalSinceReferenceDate
                                )
                                self.scheduleSubtitleClear()
                            }
                        } catch {
                            print("[Koe] Translation error: \(error.localizedDescription)")
                            await MainActor.run {
                                self.activeRevision &+= 1
                                self.activeSubtitle = SubtitleSegment(
                                    originalText: displayText,
                                    translatedText: nil,
                                    timestamp: Date.timeIntervalSinceReferenceDate
                                )
                                self.scheduleSubtitleClear()
                            }
                        }
                    }
                }

                debounceTask?.cancel()
                print("[Koe] Speech stream ended")
            }
        } catch {
            print("[Koe] Start failed: \(error.localizedDescription)")
            state = .error(error.localizedDescription)
        }
    }

    func stop() async {
        pipelineTask?.cancel()
        pipelineTask = nil

        feederTask?.cancel()
        feederTask = nil

        speechWatchdogTask?.cancel()
        speechWatchdogTask = nil

        subtitleClearTask?.cancel()
        subtitleClearTask = nil

        await appleSpeechService.stop()
        await whisperKitService.stop()
        try? await audioCaptureService.stopCapture()

        state = .idle
        activeSubtitle = nil
        activeRevision = 0
    }

    // MARK: - WhisperKit Model Management

    func loadWhisperModel(
        variant: String? = nil,
        progressCallback: (@Sendable (Double) -> Void)? = nil,
        stateCallback: (@Sendable (WhisperModelState) -> Void)? = nil
    ) async throws {
        try await whisperKitService.loadModel(
            variant: variant ?? "openai_whisper-large-v3_turbo_954MB",
            progressCallback: progressCallback,
            stateCallback: stateCallback
        )
    }

    // MARK: - Internal

    /// Clear subtitle after 10s of inactivity.
    private func scheduleSubtitleClear() {
        subtitleClearTask?.cancel()
        subtitleClearTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            self.activeSubtitle = nil
        }
    }

    static func speechRecognitionLocale(for language: String) -> String {
        switch language {
        case "zh-Hans":
            return "zh-CN"
        case "zh-Hant":
            return "zh-TW"
        default:
            return language
        }
    }

}
