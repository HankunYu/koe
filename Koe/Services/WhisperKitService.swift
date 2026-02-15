import Foundation
import WhisperKit

/// Speech recognition using WhisperKit with energy-based VAD.
/// Accumulates audio, detects speech/silence boundaries,
/// and transcribes speech segments via WhisperKit.
actor WhisperKitService {
    private var whisperKit: WhisperKit?
    private var continuation: AsyncStream<SpeechEvent>.Continuation?
    private var isRunning = false

    // Audio accumulation
    private var speechBuffer: [Float] = []
    private var isSpeaking = false
    private var silenceSampleCount = 0
    private var speechSampleCount = 0
    private var transcribeTask: Task<Void, Never>?
    private var isTranscribing = false

    // Constants
    private let sampleRate = 16000
    private let energyThreshold: Float = 0.01
    private let silenceThresholdSamples: Int // 0.5s of silence triggers final
    private let partialThresholdSamples: Int // 2s of speech triggers partial

    // Track last transcription to avoid duplicate emissions.
    private var lastTranscription = ""

    private var language: String = "ja"

    init() {
        silenceThresholdSamples = sampleRate / 2 // 0.5s = 8000 samples
        partialThresholdSamples = sampleRate * 2  // 2s = 32000 samples
    }

    // MARK: - Model Management

    /// Download model and initialize WhisperKit.
    nonisolated func loadModel(
        variant: String = "openai_whisper-large-v3_turbo_954MB",
        progressCallback: (@Sendable (Double) -> Void)? = nil,
        stateCallback: (@Sendable (WhisperModelState) -> Void)? = nil
    ) async throws {
        // Step 1: Download model with progress reporting.
        stateCallback?(.downloading(progress: 0))
        let modelFolder = try await WhisperKit.download(
            variant: variant,
            progressCallback: { progress in
                progressCallback?(progress.fractionCompleted)
                stateCallback?(.downloading(progress: progress.fractionCompleted))
            }
        )

        // Step 2: Initialize WhisperKit with the downloaded model.
        stateCallback?(.preparing)
        let config = WhisperKitConfig(
            modelFolder: modelFolder.path,
            verbose: true,
            prewarm: false,
            load: true,
            download: false
        )
        let kit = try await WhisperKit(config)
        await setWhisperKit(kit)
        stateCallback?(.ready)
    }

    private func setWhisperKit(_ kit: WhisperKit) {
        self.whisperKit = kit
    }

    var isModelLoaded: Bool {
        whisperKit != nil
    }

    /// Check whether a model variant has already been downloaded locally.
    nonisolated static func isModelDownloaded(variant: String) -> Bool {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let modelDir = base
            .appendingPathComponent("huggingface/models/argmaxinc/whisperkit-coreml")
            .appendingPathComponent(variant)
        let requiredFiles = ["AudioEncoder.mlmodelc", "MelSpectrogram.mlmodelc", "TextDecoder.mlmodelc"]
        return requiredFiles.allSatisfy {
            FileManager.default.fileExists(atPath: modelDir.appendingPathComponent($0).path)
        }
    }

    // MARK: - Streaming

    func start(language: String) -> AsyncStream<SpeechEvent> {
        stop()

        self.language = Self.whisperLanguageCode(for: language)
        isRunning = true
        isSpeaking = false
        silenceSampleCount = 0
        speechSampleCount = 0
        speechBuffer = []
        lastTranscription = ""

        return AsyncStream { continuation in
            self.continuation = continuation
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                Task { await self.stop() }
            }
        }
    }

    func appendAudio(_ samples: [Float]) {
        guard isRunning, whisperKit != nil else { return }

        let energy = Self.rmsEnergy(samples)

        if energy > energyThreshold {
            // Speech detected
            silenceSampleCount = 0
            speechBuffer.append(contentsOf: samples)
            speechSampleCount += samples.count

            if !isSpeaking {
                isSpeaking = true
                print("[Koe] WhisperKit: speech started")
            }

            // Emit partial every 2s of continuous speech, but only if not already transcribing.
            if speechSampleCount >= partialThresholdSamples {
                speechSampleCount = 0 // Reset counter, keep buffer for final

                if !isTranscribing {
                    let bufferCopy = speechBuffer
                    transcribeTask = Task {
                        await transcribeAndEmit(audio: bufferCopy, isFinal: false)
                    }
                }
            }
        } else if isSpeaking {
            // Silence while previously speaking
            speechBuffer.append(contentsOf: samples) // Include trailing silence
            silenceSampleCount += samples.count

            if silenceSampleCount >= silenceThresholdSamples {
                // Speech ended
                let bufferCopy = speechBuffer
                isSpeaking = false
                silenceSampleCount = 0
                speechSampleCount = 0
                speechBuffer = []
                lastTranscription = ""

                transcribeTask?.cancel()
                transcribeTask = Task {
                    await transcribeAndEmit(audio: bufferCopy, isFinal: true)
                }
                print("[Koe] WhisperKit: speech ended, transcribing \(bufferCopy.count) samples")
            }
        }
        // If silence and not speaking, discard audio
    }

    func stop() {
        isRunning = false
        isSpeaking = false
        transcribeTask?.cancel()
        transcribeTask = nil
        isTranscribing = false
        speechBuffer = []
        silenceSampleCount = 0
        speechSampleCount = 0
        lastTranscription = ""
        continuation?.finish()
        continuation = nil
    }

    // MARK: - Internal

    private func transcribeAndEmit(audio: [Float], isFinal: Bool) async {
        guard isRunning, let whisperKit else { return }

        isTranscribing = true
        defer { isTranscribing = false }

        do {
            let options = DecodingOptions(
                task: .transcribe,
                language: language,
                usePrefillPrompt: true,
                wordTimestamps: false,
                chunkingStrategy: .vad
            )
            // Local binding avoids sending actor-isolated property across isolation boundary.
            nonisolated(unsafe) let kit = whisperKit
            let results: [TranscriptionResult] = try await kit.transcribe(
                audioArray: audio,
                decodeOptions: options
            )

            guard isRunning else { return }

            let text = results.map(\.text).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard !text.isEmpty else { return }

            // Avoid emitting identical partial results.
            if !isFinal && text == lastTranscription { return }
            lastTranscription = text

            if isFinal {
                continuation?.yield(.final(text))
                print("[Koe] WhisperKit final: \(text)")
            } else {
                continuation?.yield(.partial(text))
                print("[Koe] WhisperKit partial: \(text)")
            }
        } catch is CancellationError {
            // Expected when a final transcription supersedes a partial — not an error.
            print("[Koe] WhisperKit transcription cancelled (superseded)")
        } catch {
            print("[Koe] WhisperKit transcription error: \(error.localizedDescription)")
        }
    }

    /// Convert BCP 47 language tags to Whisper's simple language codes.
    private static func whisperLanguageCode(for language: String) -> String {
        switch language {
        case "zh-Hans", "zh-Hant", "zh-CN", "zh-TW":
            return "zh"
        case "pt-BR":
            return "pt"
        default:
            // Strip region subtag if present (e.g. "en-US" -> "en").
            return String(language.prefix(while: { $0 != "-" }))
        }
    }

    private static func rmsEnergy(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sumOfSquares = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return (sumOfSquares / Float(samples.count)).squareRoot()
    }
}
