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
    private(set) var previousSubtitle: SubtitleSegment?


    private let audioCaptureService = AudioCaptureService()
    private let appleSpeechService = AppleSpeechService()
    private let whisperKitService = WhisperKitService()
    private let translationCoordinator: TranslationCoordinator

    private var pipelineTask: Task<Void, Never>?
    private var feederTask: Task<Void, Never>?
    private var previousClearTask: Task<Void, Never>?
    private var speechWatchdogTask: Task<Void, Never>?

    // Monotonic counters for async ordering.
    private var activeRevision: UInt64 = 0
    private var finalRevision: UInt64 = 0

    // MARK: - Init

    init(translationProvider: TranslationProvider = AppleTranslationProvider()) {
        self.translationCoordinator = TranslationCoordinator(provider: translationProvider)
    }

    // MARK: - Pipeline Control

    func start(
        sttEngine: STTEngine,
        sourceLanguage: String,
        targetLanguage: String,
        allowServerRecognition: Bool = false,
        translationDebounce: Double = 0.5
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
            finalRevision = 0
            activeSubtitle = nil
            previousSubtitle = nil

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
                    self.state == .running && self.activeSubtitle == nil && self.previousSubtitle == nil
                }
                if shouldWarn {
                    print("[Koe] No subtitle output after 8s. Check source language selection and whether system audio is playing.")
                }
            }

            // Process speech events with segment-based display.
            pipelineTask = Task.detached {
                var partialTranslateTask: Task<Void, Never>?
                var finalTranslateTask: Task<Void, Never>?
                let maxDisplay = 80
                let segmentBreakThreshold = 50
                // Character offset from which current segment starts within the full STT text.
                var segmentOffset = 0

                for await event in eventStream {
                    guard !Task.isCancelled else { break }

                    switch event {
                    case .partial(let fullText):
                        let segmentText = fullText.count > segmentOffset
                            ? String(fullText.suffix(fullText.count - segmentOffset))
                            : fullText

                        // Force break: archive current segment and advance offset.
                        if segmentText.count > segmentBreakThreshold {
                            let archiveText = String(segmentText.prefix(segmentBreakThreshold))
                            segmentOffset = fullText.count - (segmentText.count - segmentBreakThreshold)

                            partialTranslateTask?.cancel()
                            let capturedArchive = archiveText
                            await MainActor.run {
                                self.activeRevision &+= 1
                                self.finalRevision &+= 1
                                // Move current active to previous with whatever translation we have.
                                self.previousSubtitle = SubtitleSegment(
                                    originalText: capturedArchive,
                                    translatedText: self.activeSubtitle?.translatedText,
                                    timestamp: Date.timeIntervalSinceReferenceDate
                                )
                                self.activeSubtitle = nil
                                self.schedulePreviousClear()
                            }
                            print("[Koe] Forced segment break at offset \(segmentOffset)")

                            // Translate the archived segment in background.
                            let archivedFinalRev = await MainActor.run { self.finalRevision }
                            finalTranslateTask?.cancel()
                            finalTranslateTask = Task {
                                do {
                                    let translated = try await coordinator.translate(
                                        capturedArchive,
                                        from: sourceLanguage,
                                        to: targetLanguage
                                    )
                                    await MainActor.run {
                                        guard self.finalRevision == archivedFinalRev else { return }
                                        self.previousSubtitle = SubtitleSegment(
                                            originalText: capturedArchive,
                                            translatedText: translated,
                                            timestamp: Date.timeIntervalSinceReferenceDate
                                        )
                                    }
                                } catch {
                                    print("[Koe] Translation error: \(error.localizedDescription)")
                                }
                            }
                        }

                        // Display remaining text after offset.
                        let currentText = fullText.count > segmentOffset
                            ? String(fullText.suffix(fullText.count - segmentOffset))
                            : fullText
                        let displayText = currentText.count > maxDisplay
                            ? "…" + String(currentText.suffix(maxDisplay))
                            : currentText

                        guard !displayText.trimmingCharacters(in: .whitespaces).isEmpty else {
                            continue
                        }

                        let revision = await MainActor.run { () -> UInt64 in
                            self.activeRevision &+= 1
                            let currentRevision = self.activeRevision
                            self.activeSubtitle = SubtitleSegment(
                                originalText: displayText,
                                translatedText: self.activeSubtitle?.translatedText,
                                timestamp: Date.timeIntervalSinceReferenceDate
                            )
                            print("[Koe] STT partial: \(currentText)")
                            return currentRevision
                        }

                        let capturedText = currentText
                        let capturedDisplay = displayText
                        partialTranslateTask?.cancel()
                        partialTranslateTask = Task { @Sendable in
                            try? await Task.sleep(for: .seconds(translationDebounce))
                            guard !Task.isCancelled else { return }

                            do {
                                let translated = try await coordinator.translate(
                                    capturedText,
                                    from: sourceLanguage,
                                    to: targetLanguage
                                )
                                let translatedDisplay = translated.count > maxDisplay
                                    ? "…" + String(translated.suffix(maxDisplay))
                                    : translated

                                await MainActor.run {
                                    guard self.activeRevision == revision,
                                          self.activeSubtitle != nil else { return }

                                    self.activeSubtitle = SubtitleSegment(
                                        originalText: capturedDisplay,
                                        translatedText: translatedDisplay,
                                        timestamp: Date.timeIntervalSinceReferenceDate
                                    )
                                }
                            } catch {
                                print("[Koe] Translation error: \(error.localizedDescription)")
                            }
                        }

                    case .final(let text):
                        partialTranslateTask?.cancel()

                        // Use text after segment offset for display.
                        let segmentText = text.count > segmentOffset
                            ? String(text.suffix(text.count - segmentOffset))
                            : text
                        let displayText = segmentText.count > maxDisplay
                            ? "…" + String(segmentText.suffix(maxDisplay))
                            : segmentText

                        // Reset offset for the next recognition task.
                        segmentOffset = 0

                        guard !displayText.trimmingCharacters(in: .whitespaces).isEmpty else {
                            await MainActor.run {
                                self.activeRevision &+= 1
                                self.activeSubtitle = nil
                            }
                            continue
                        }

                        let fallbackTranslation = await MainActor.run { () -> String? in
                            self.activeSubtitle?.translatedText
                        }

                        let revisions = await MainActor.run { () -> (final: UInt64, active: UInt64) in
                            self.activeRevision &+= 1
                            self.finalRevision &+= 1
                            let currentFinalRevision = self.finalRevision
                            let currentActiveRevision = self.activeRevision
                            self.activeSubtitle = SubtitleSegment(
                                originalText: displayText,
                                translatedText: fallbackTranslation,
                                timestamp: Date.timeIntervalSinceReferenceDate
                            )
                            print("[Koe] STT final: \(segmentText)")
                            return (currentFinalRevision, currentActiveRevision)
                        }

                        finalTranslateTask?.cancel()
                        finalTranslateTask = Task {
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
                                    guard self.finalRevision == revisions.final else { return }
                                    self.previousSubtitle = SubtitleSegment(
                                        originalText: displayText,
                                        translatedText: translatedDisplay,
                                        timestamp: Date.timeIntervalSinceReferenceDate
                                    )
                                    if self.activeRevision == revisions.active {
                                        self.activeSubtitle = nil
                                    }
                                    self.schedulePreviousClear()
                                }
                            } catch {
                                print("[Koe] Final translation error: \(error.localizedDescription)")
                                await MainActor.run {
                                    guard self.finalRevision == revisions.final else { return }
                                    self.previousSubtitle = SubtitleSegment(
                                        originalText: displayText,
                                        translatedText: fallbackTranslation,
                                        timestamp: Date.timeIntervalSinceReferenceDate
                                    )
                                    if self.activeRevision == revisions.active {
                                        self.activeSubtitle = nil
                                    }
                                    self.schedulePreviousClear()
                                }
                            }
                        }
                    }
                }

                partialTranslateTask?.cancel()
                finalTranslateTask?.cancel()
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

        previousClearTask?.cancel()
        previousClearTask = nil

        speechWatchdogTask?.cancel()
        speechWatchdogTask = nil

        await appleSpeechService.stop()
        await whisperKitService.stop()
        try? await audioCaptureService.stopCapture()

        state = .idle
        activeSubtitle = nil
        previousSubtitle = nil
        activeRevision = 0
        finalRevision = 0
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

    /// Clear previousSubtitle after a minimum display duration.
    private func schedulePreviousClear() {
        previousClearTask?.cancel()
        previousClearTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self.previousSubtitle = nil
        }
    }
}
