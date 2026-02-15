import AVFoundation
import CoreMedia

extension CMSampleBuffer {
    /// Convert audio CMSampleBuffer to AVAudioPCMBuffer
    func toPCMBuffer() -> AVAudioPCMBuffer? {
        guard let formatDescription = formatDescription,
              let asbd = formatDescription.audioStreamBasicDescription else {
            return nil
        }

        guard let format = AVAudioFormat(
            standardFormatWithSampleRate: asbd.mSampleRate,
            channels: asbd.mChannelsPerFrame
        ) else { return nil }

        let frameCount = AVAudioFrameCount(UInt32(numSamples))
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            return nil
        }
        pcmBuffer.frameLength = frameCount

        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            self,
            at: 0,
            frameCount: Int32(frameCount),
            into: pcmBuffer.mutableAudioBufferList
        )

        return status == noErr ? pcmBuffer : nil
    }
}

extension AVAudioPCMBuffer {
    /// Extract float samples, downmixing to mono if stereo
    func toFloatArray() -> [Float]? {
        guard let floatChannelData else { return nil }

        let channelCount = Int(format.channelCount)
        let frameLength = Int(self.frameLength)

        if channelCount == 1 {
            return Array(UnsafeBufferPointer(start: floatChannelData[0], count: frameLength))
        }

        var mono = [Float](repeating: 0, count: frameLength)
        for frame in 0..<frameLength {
            var sum: Float = 0
            for channel in 0..<channelCount {
                sum += floatChannelData[channel][frame]
            }
            mono[frame] = sum / Float(channelCount)
        }
        return mono
    }
}
