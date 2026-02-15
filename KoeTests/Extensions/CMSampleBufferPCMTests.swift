import Testing
import AVFoundation
@testable import Koe

@Test func monoBufferToFloatArray() {
    let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16000,
        channels: 1,
        interleaved: false
    )!

    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4)!
    buffer.frameLength = 4

    let data = buffer.floatChannelData![0]
    data[0] = 0.1
    data[1] = 0.2
    data[2] = 0.3
    data[3] = 0.4

    let floats = buffer.toFloatArray()
    #expect(floats != nil)
    #expect(floats!.count == 4)
    #expect(abs(floats![0] - 0.1) < 0.001)
    #expect(abs(floats![3] - 0.4) < 0.001)
}

@Test func stereoBufferDownmixToMono() {
    let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 48000,
        channels: 2,
        interleaved: false
    )!

    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2)!
    buffer.frameLength = 2

    let left = buffer.floatChannelData![0]
    let right = buffer.floatChannelData![1]
    left[0] = 0.4; right[0] = 0.6   // avg = 0.5
    left[1] = 0.8; right[1] = 0.2   // avg = 0.5

    let floats = buffer.toFloatArray()
    #expect(floats != nil)
    #expect(floats!.count == 2)
    #expect(abs(floats![0] - 0.5) < 0.001)
    #expect(abs(floats![1] - 0.5) < 0.001)
}
