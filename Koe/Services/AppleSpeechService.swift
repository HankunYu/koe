import AVFoundation
import Foundation
import Speech

/// Events emitted by the speech recognition service.
enum SpeechEvent: Sendable {
    case partial(String) // STT partial result, text may still change
    case final(String) // STT final result, segment is complete
}

/// Streaming speech recognition using Apple's SFSpeechRecognizer.
/// Provides real-time partial results, auto-restarts on final/error.
actor AppleSpeechService {
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var continuation: AsyncStream<SpeechEvent>.Continuation?
    private var restartTask: Task<Void, Never>?

    private var isRunning = false
    private var isRestarting = false

    private let audioFormat = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!

    // Audio chunks buffered while recognition request is being recreated.
    private var audioBuffer: [[Float]] = []

    // MARK: - Authorization

    nonisolated static func requestAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status)
            }
        }
    }

    // MARK: - Streaming

    private var useOnDeviceOnly = true

    /// Start streaming recognition. Returns an AsyncStream that yields SpeechEvents.
    func start(
        language: String,
        allowServerRecognition: Bool = false
    ) -> AsyncStream<SpeechEvent> {
        self.useOnDeviceOnly = !allowServerRecognition
        stopWithoutFinishingStream()

        let locale = Locale(identifier: language)
        recognizer = SFSpeechRecognizer(locale: locale)
        if let recognizer {
            print(
                "[Koe] Apple Speech: locale=\(language), available=\(recognizer.isAvailable), onDevice=\(recognizer.supportsOnDeviceRecognition)"
            )
        } else {
            print("[Koe] Apple Speech: failed to create recognizer for locale=\(language)")
        }
        isRunning = true
        isRestarting = false
        audioBuffer = []

        return AsyncStream { continuation in
            self.bind(continuation: continuation)
        }
    }

    /// Feed audio samples (16kHz mono Float32) into the recognizer.
    func appendAudio(_ samples: [Float]) {
        guard isRunning else { return }

        // Buffer audio when request is nil (during restart gap).
        guard let request else {
            audioBuffer.append(samples)
            return
        }

        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: audioFormat,
            frameCapacity: AVAudioFrameCount(samples.count)
        ) else { return }

        buffer.frameLength = AVAudioFrameCount(samples.count)
        memcpy(buffer.floatChannelData![0], samples, samples.count * MemoryLayout<Float>.size)
        request.append(buffer)
    }

    /// Stop recognition and clean up.
    func stop() {
        stopWithoutFinishingStream()
        continuation?.finish()
        continuation = nil
    }

    // MARK: - Internal

    private func bind(continuation: AsyncStream<SpeechEvent>.Continuation) {
        self.continuation = continuation

        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            Task {
                await self.stop()
            }
        }

        startRecognitionTask()
    }

    private func startRecognitionTask() {
        guard isRunning, !isRestarting else {
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            print("[Koe] Apple Speech: recognizer not available")
            stop()
            return
        }

        task?.cancel()
        request?.endAudio()

        let newRequest = SFSpeechAudioBufferRecognitionRequest()
        newRequest.shouldReportPartialResults = true
        newRequest.addsPunctuation = true
        newRequest.taskHint = .dictation
        if useOnDeviceOnly && recognizer.supportsOnDeviceRecognition {
            newRequest.requiresOnDeviceRecognition = true
        }
        request = newRequest

        if !audioBuffer.isEmpty {
            print("[Koe] Apple Speech: flushing \(audioBuffer.count) buffered audio chunks")
            for samples in audioBuffer {
                if let buffer = AVAudioPCMBuffer(
                    pcmFormat: audioFormat,
                    frameCapacity: AVAudioFrameCount(samples.count)
                ) {
                    buffer.frameLength = AVAudioFrameCount(samples.count)
                    memcpy(buffer.floatChannelData![0], samples, samples.count * MemoryLayout<Float>.size)
                    newRequest.append(buffer)
                }
            }
            audioBuffer = []
        }

        print("[Koe] Apple Speech: starting recognition task")

        task = recognizer.recognitionTask(with: newRequest) { [weak self] result, error in
            guard let self else { return }
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let errorMessage = error?.localizedDescription
            Task {
                await self.handleRecognitionCallback(
                    text: text,
                    isFinal: isFinal,
                    errorMessage: errorMessage
                )
            }
        }
    }

    private func handleRecognitionCallback(
        text: String?,
        isFinal: Bool,
        errorMessage: String?
    ) {
        guard isRunning else { return }

        if let text, !text.isEmpty {
            if isFinal {
                continuation?.yield(.final(text))
            } else {
                continuation?.yield(.partial(text))
            }

            if isFinal {
                scheduleRestart()
                return
            }
        }

        if let errorMessage {
            print("[Koe] Apple Speech error: \(errorMessage)")
            scheduleRestart()
        }
    }

    private func scheduleRestart() {
        guard isRunning, !isRestarting else { return }
        isRestarting = true

        // Set request to nil so audio gets buffered during restart gap.
        request = nil

        restartTask?.cancel()
        restartTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self.finishRestart()
        }
    }

    private func finishRestart() {
        guard isRunning else { return }
        isRestarting = false
        startRecognitionTask()
    }

    private func stopWithoutFinishingStream() {
        isRunning = false
        isRestarting = false

        restartTask?.cancel()
        restartTask = nil

        task?.cancel()
        request?.endAudio()
        task = nil
        request = nil

        audioBuffer = []
    }
}
