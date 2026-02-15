import Foundation
import WhisperKit

/// Speech recognition using WhisperKit with energy-based VAD.
/// Accumulates audio in 2s segments, transcribes each as a final result.
actor WhisperKitService {
    private var whisperKit: WhisperKit?
    private var continuation: AsyncStream<SpeechEvent>.Continuation?
    private var isRunning = false

    // Audio accumulation
    private var speechBuffer: [Float] = []
    private var isSpeaking = false
    private var silenceSampleCount = 0
    private var transcribeTask: Task<Void, Never>?

    // Constants
    private let sampleRate = 16000
    private let energyThreshold: Float = 0.01
    private let silenceThresholdSamples: Int // 0.5s of silence triggers final
    private let maxSegmentSamples: Int       // 2s segment break

    private var language: String = "ja"

    init() {
        silenceThresholdSamples = sampleRate / 2 // 0.5s = 8000 samples
        maxSegmentSamples = sampleRate * 2        // 2s = 32000 samples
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
        speechBuffer = []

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

            if !isSpeaking {
                isSpeaking = true
                print("[Koe] WhisperKit: speech started")
            }

            // Emit as final when buffer reaches max segment duration.
            if speechBuffer.count >= maxSegmentSamples {
                let bufferCopy = speechBuffer
                speechBuffer = []

                transcribeTask?.cancel()
                transcribeTask = Task {
                    await transcribe(audio: bufferCopy)
                }
            }
        } else if isSpeaking {
            // Silence while previously speaking
            speechBuffer.append(contentsOf: samples)
            silenceSampleCount += samples.count

            if silenceSampleCount >= silenceThresholdSamples {
                // Speech ended
                let bufferCopy = speechBuffer
                isSpeaking = false
                silenceSampleCount = 0
                speechBuffer = []

                transcribeTask?.cancel()
                transcribeTask = Task {
                    await transcribe(audio: bufferCopy)
                }
            }
        }
    }

    func stop() {
        isRunning = false
        isSpeaking = false
        transcribeTask?.cancel()
        transcribeTask = nil
        speechBuffer = []
        silenceSampleCount = 0
        continuation?.finish()
        continuation = nil
    }

    // MARK: - Internal

    private func transcribe(audio: [Float]) async {
        guard isRunning, let whisperKit else { return }

        do {
            let options = DecodingOptions(
                task: .transcribe,
                language: language,
                usePrefillPrompt: true,
                wordTimestamps: false,
                chunkingStrategy: .vad
            )
            nonisolated(unsafe) let kit = whisperKit
            let results: [TranscriptionResult] = try await kit.transcribe(
                audioArray: audio,
                decodeOptions: options
            )

            guard isRunning else { return }

            let text = results.map(\.text).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard !text.isEmpty else { return }

            continuation?.yield(.final(text))
            print("[Koe] WhisperKit: \(text)")
        } catch is CancellationError {
            // Expected when a new segment supersedes the current one.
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
            return String(language.prefix(while: { $0 != "-" }))
        }
    }

    private static func rmsEnergy(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sumOfSquares = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return (sumOfSquares / Float(samples.count)).squareRoot()
    }
}
