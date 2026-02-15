import Testing
@testable import Koe

@Test func audioAccumulatorSegmentation() {
    var accumulator = AudioAccumulator(windowSize: 16000 * 5) // 5 seconds at 16kHz

    // Feed less than 5 seconds — should not produce a segment
    let smallChunk = [Float](repeating: 0.1, count: 16000) // 1 second
    let result1 = accumulator.append(smallChunk)
    #expect(result1 == nil)

    // Feed enough to fill the window
    let bigChunk = [Float](repeating: 0.2, count: 16000 * 4) // 4 more seconds
    let result2 = accumulator.append(bigChunk)
    #expect(result2 != nil)
    #expect(result2!.count == 16000 * 5)
}

@Test func audioAccumulatorOverlap() {
    var accumulator = AudioAccumulator(windowSize: 100, overlapSize: 20)

    // Fill the window
    let chunk = [Float](repeating: 0.5, count: 100)
    let result = accumulator.append(chunk)
    #expect(result != nil)
    #expect(result!.count == 100)

    // After producing a segment, the overlap portion should remain
    let small = [Float](repeating: 0.3, count: 80) // 80 + 20 overlap = 100
    let result2 = accumulator.append(small)
    #expect(result2 != nil)
    #expect(result2!.count == 100)
}
