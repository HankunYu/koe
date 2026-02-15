import ScreenCaptureKit
import AVFoundation
import CoreMedia
import Foundation
import AppKit

final class AudioCaptureService: NSObject, @unchecked Sendable {
    private var stream: SCStream?
    private var audioConverter: AVAudioConverter?
    private let audioQueue = DispatchQueue(label: "com.hankun.koe.audio")

    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16000,
        channels: 1,
        interleaved: false
    )!

    private var continuation: AsyncStream<[Float]>.Continuation?
#if DEBUG
    private var debugDidLogInputFormat = false
#endif

    /// AsyncStream of 16kHz mono Float32 audio chunks
    var audioStream: AsyncStream<[Float]> {
        AsyncStream { continuation in
            self.continuation = continuation
        }
    }

    func startCapture() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: true
        )

        let preferredDisplayID = NSScreen.main?
            .deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID

        let selectedDisplay = content.displays.first {
            guard let preferredDisplayID else { return false }
            return $0.displayID == preferredDisplayID
        } ?? content.displays.first

        guard let display = selectedDisplay else {
            throw AudioCaptureError.noDisplay
        }

        let filter = SCContentFilter(
            display: display,
            excludingApplications: [],
            exceptingWindows: []
        )

        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 2
        // Minimize video overhead
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.showsCursor = false

        #if DEBUG
        debugDidLogInputFormat = false
        #endif
        stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream?.addStreamOutput(self, type: .screen, sampleHandlerQueue: .global())
        try stream?.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        try await stream?.startCapture()
    }

    func stopCapture() async throws {
        try await stream?.stopCapture()
        stream = nil
        audioConverter = nil
        continuation?.finish()
        continuation = nil
    }

    private func convert(buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if audioConverter == nil {
            audioConverter = AVAudioConverter(from: buffer.format, to: targetFormat)
        }
        guard let converter = audioConverter else { return nil }

        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let outputFrameCount = AVAudioFrameCount(Double(buffer.frameLength) * ratio)
        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: outputFrameCount
        ) else { return nil }

        var inputConsumed = false
        var error: NSError?

        let status = converter.convert(to: outputBuffer, error: &error) { _, outStatus in
            if inputConsumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            inputConsumed = true
            outStatus.pointee = .haveData
            return buffer
        }

        return status != .error ? outputBuffer : nil
    }
}

extension AudioCaptureService: SCStreamOutput {
    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .audio,
              sampleBuffer.isValid,
              sampleBuffer.numSamples > 0 else { return }

        guard let pcmBuffer = sampleBuffer.toPCMBuffer(),
              let converted = convert(buffer: pcmBuffer),
              let floats = converted.toFloatArray() else { return }

#if DEBUG
        if !debugDidLogInputFormat {
            debugDidLogInputFormat = true
            print(
                "[Koe] Audio input format: sampleRate=\(pcmBuffer.format.sampleRate) channels=\(pcmBuffer.format.channelCount) commonFormat=\(pcmBuffer.format.commonFormat.rawValue) interleaved=\(pcmBuffer.format.isInterleaved)"
            )
        }
#endif

        continuation?.yield(floats)
    }
}

extension AudioCaptureService: SCStreamDelegate {
    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        continuation?.finish()
    }
}

enum AudioCaptureError: Error, LocalizedError {
    case noDisplay

    var errorDescription: String? {
        switch self {
        case .noDisplay: return "No display found for audio capture"
        }
    }
}
