import Foundation
import SwiftWhisper

// MARK: - Audio Accumulator

/// Accumulates audio samples and emits fixed-size windows with overlap
struct AudioAccumulator: Sendable {
    private var buffer: [Float] = []
    private let windowSize: Int
    private let overlapSize: Int

    init(windowSize: Int, overlapSize: Int = 0) {
        self.windowSize = windowSize
        self.overlapSize = overlapSize
    }

    /// Append samples; returns a window-sized chunk when enough data accumulates
    mutating func append(_ samples: [Float]) -> [Float]? {
        buffer.append(contentsOf: samples)
        guard buffer.count >= windowSize else { return nil }

        let segment = Array(buffer.prefix(windowSize))
        buffer = Array(buffer.suffix(overlapSize))
        return segment
    }

    mutating func flush() -> [Float]? {
        guard !buffer.isEmpty else { return nil }
        let remaining = buffer
        buffer = []
        return remaining
    }
}

// MARK: - Whisper Service

final class WhisperService: @unchecked Sendable {
    private var whisper: Whisper?
    private let sampleRate = 16000
    private let windowSeconds = 5
    private let overlapSeconds = 1
    private let queue = DispatchQueue(label: "com.hankun.koe.whisper")

    var isLoaded: Bool { whisper != nil }

    func loadModel(at path: String) {
        let url = URL(fileURLWithPath: path)
        whisper = Whisper(fromFileURL: url)
    }

    func transcribe(samples: [Float]) async throws -> [TranscriptionSegment] {
        guard let whisper else {
            throw WhisperServiceError.modelNotLoaded
        }

        let segments = try await whisper.transcribe(audioFrames: samples)
        return segments.map { segment in
            TranscriptionSegment(
                text: segment.text.trimmingCharacters(in: .whitespacesAndNewlines),
                startTime: TimeInterval(segment.startTime) / 1000.0,
                endTime: TimeInterval(segment.endTime) / 1000.0
            )
        }
    }

    func makeAccumulator() -> AudioAccumulator {
        AudioAccumulator(
            windowSize: sampleRate * windowSeconds,
            overlapSize: sampleRate * overlapSeconds
        )
    }
}

// MARK: - Transcription Segment

struct TranscriptionSegment: Sendable {
    let text: String
    let startTime: TimeInterval
    let endTime: TimeInterval
}

// MARK: - Errors

enum WhisperServiceError: Error, LocalizedError {
    case modelNotLoaded

    var errorDescription: String? {
        switch self {
        case .modelNotLoaded: return "Whisper model not loaded"
        }
    }
}
