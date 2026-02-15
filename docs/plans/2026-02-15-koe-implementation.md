# Koe Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Build a macOS native app that captures system audio, transcribes it with local Whisper, translates in real-time, and displays subtitles as a floating overlay.

**Architecture:** Menu bar app (no dock icon) built with SwiftUI + AppKit. A `SubtitlePipeline` orchestrates three services: `AudioCaptureService` (ScreenCaptureKit) streams PCM audio → `WhisperService` (SwiftWhisper wrapping whisper.cpp) transcribes to text → `TranslationService` (Apple Translation framework) translates → `SubtitlePanel` (NSPanel) displays result. All services communicate via Swift Concurrency (AsyncStream).

**Tech Stack:** Swift 6, SwiftUI, AppKit, ScreenCaptureKit, SwiftWhisper (whisper.cpp), Apple Translation framework, macOS 15.0+

---

## Task 1: Project Infrastructure

**Files:**
- Create: `.gitignore`
- Create: `project.yml` (xcodegen config)
- Create: `Koe/App/KoeApp.swift`
- Create: `Koe/Resources/Info.plist`
- Create: `Koe/Resources/Koe.entitlements`

**Step 1: Create `.gitignore`**

```gitignore
# Xcode
*.xcodeproj/
*.xcworkspace/
xcuserdata/
DerivedData/
build/
*.pbxuser
*.mode1v3
*.mode2v3
*.perspectivev3
*.moved-aside
*.hmap
*.ipa
*.dSYM.zip
*.dSYM

# Swift Package Manager
.build/
.swiftpm/
Package.resolved

# Whisper models (large binary files)
*.bin
*.mlmodel
*.mlmodelc

# macOS
.DS_Store
```

**Step 2: Create `project.yml` (xcodegen config)**

```yaml
name: Koe
options:
  bundleIdPrefix: com.hankun
  deploymentTarget:
    macOS: "15.0"
  xcodeVersion: "16.0"
  minimumXcodeGenVersion: "2.38"

packages:
  SwiftWhisper:
    url: https://github.com/exPHAT/SwiftWhisper.git
    branch: master

targets:
  Koe:
    type: application
    platform: macOS
    sources:
      - path: Koe
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.hankun.koe
        PRODUCT_NAME: Koe
        MARKETING_VERSION: "0.1.0"
        CURRENT_PROJECT_VERSION: 1
        SWIFT_VERSION: "6.0"
        MACOSX_DEPLOYMENT_TARGET: "15.0"
        INFOPLIST_FILE: Koe/Resources/Info.plist
        CODE_SIGN_ENTITLEMENTS: Koe/Resources/Koe.entitlements
        LD_RUNPATH_SEARCH_PATHS: "$(inherited) @executable_path/../Frameworks"
    dependencies:
      - package: SwiftWhisper
    entitlements:
      path: Koe/Resources/Koe.entitlements
    info:
      path: Koe/Resources/Info.plist

  KoeTests:
    type: bundle.unit-test
    platform: macOS
    sources:
      - path: KoeTests
    dependencies:
      - target: Koe
    settings:
      base:
        SWIFT_VERSION: "6.0"
```

**Step 3: Create `Koe/Resources/Info.plist`**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Koe</string>
    <key>CFBundleDisplayName</key>
    <string>Koe</string>
    <key>CFBundleIdentifier</key>
    <string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
    <key>CFBundleVersion</key>
    <string>$(CURRENT_PROJECT_VERSION)</string>
    <key>CFBundleShortVersionString</key>
    <string>$(MARKETING_VERSION)</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleExecutable</key>
    <string>$(EXECUTABLE_NAME)</string>
    <key>LSMinimumSystemVersion</key>
    <string>$(MACOSX_DEPLOYMENT_TARGET)</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>Koe captures system audio for real-time transcription and translation.</string>
</dict>
</plist>
```

Note: `LSUIElement = true` makes it a menu bar-only app (no dock icon).

**Step 4: Create `Koe/Resources/Koe.entitlements`**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key>
    <true/>
    <key>com.apple.security.screen-capture</key>
    <true/>
    <key>com.apple.security.network.client</key>
    <true/>
</dict>
</plist>
```

**Step 5: Create minimal `Koe/App/KoeApp.swift`**

```swift
import SwiftUI

@main
struct KoeApp: App {
    var body: some Scene {
        MenuBarExtra("Koe", systemImage: "captions.bubble") {
            Text("Koe - Real-time Subtitles")
                .font(.headline)
            Divider()
            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .menuBarExtraStyle(.menu)
    }
}
```

**Step 6: Install xcodegen and generate project**

Run: `brew install xcodegen && cd /Users/hankun/GitHub/koe && xcodegen generate`

Expected: `Generated Koe.xcodeproj`

**Step 7: Build to verify**

Run: `cd /Users/hankun/GitHub/koe && xcodebuild -project Koe.xcodeproj -scheme Koe -configuration Debug build 2>&1 | tail -5`

Expected: `BUILD SUCCEEDED`

**Step 8: Commit**

```bash
git add .gitignore project.yml Koe/ docs/
git commit -m "feat: project infrastructure with menu bar app shell"
```

---

## Task 2: Data Models & App State

**Files:**
- Create: `Koe/Models/Subtitle.swift`
- Create: `Koe/Models/AppState.swift`
- Create: `KoeTests/Models/SubtitleTests.swift`

**Step 1: Write the failing test**

Create `KoeTests/Models/SubtitleTests.swift`:

```swift
import Testing
@testable import Koe

@Test func subtitleSegmentCreation() {
    let segment = SubtitleSegment(
        originalText: "こんにちは",
        translatedText: "你好",
        timestamp: 1.5
    )
    #expect(segment.originalText == "こんにちは")
    #expect(segment.translatedText == "你好")
    #expect(segment.timestamp == 1.5)
}

@Test func subtitleSegmentWithoutTranslation() {
    let segment = SubtitleSegment(
        originalText: "Hello",
        translatedText: nil,
        timestamp: 0
    )
    #expect(segment.translatedText == nil)
    #expect(segment.displayText == "Hello")
}

@Test func subtitleSegmentDisplayText() {
    let segment = SubtitleSegment(
        originalText: "こんにちは",
        translatedText: "你好",
        timestamp: 0
    )
    #expect(segment.displayText == "你好")
}
```

**Step 2: Run test to verify it fails**

Run: `xcodebuild test -project Koe.xcodeproj -scheme KoeTests -configuration Debug 2>&1 | grep -E "(Test|FAIL|error:)" | head -10`

Expected: FAIL — `SubtitleSegment` not defined

**Step 3: Write `Koe/Models/Subtitle.swift`**

```swift
import Foundation

struct SubtitleSegment: Identifiable, Sendable {
    let id = UUID()
    let originalText: String
    let translatedText: String?
    let timestamp: TimeInterval

    var displayText: String {
        translatedText ?? originalText
    }
}
```

**Step 4: Write `Koe/Models/AppState.swift`**

```swift
import Foundation

@Observable
final class AppState {
    var isCapturing = false
    var currentSegment: SubtitleSegment?
    var sourceLanguage: String = "ja"
    var targetLanguage: String = "zh-Hans"
    var modelPath: String?
    var error: String?
}
```

**Step 5: Run tests to verify they pass**

Run: `xcodebuild test -project Koe.xcodeproj -scheme KoeTests -configuration Debug 2>&1 | grep -E "(Test|PASS|FAIL)" | head -10`

Expected: All 3 tests PASS

**Step 6: Commit**

```bash
git add Koe/Models/ KoeTests/Models/
git commit -m "feat: data models for subtitle segments and app state"
```

---

## Task 3: Audio Capture Service (ScreenCaptureKit)

**Files:**
- Create: `Koe/Extensions/CMSampleBuffer+PCM.swift`
- Create: `Koe/Services/AudioCaptureService.swift`
- Create: `KoeTests/Extensions/CMSampleBufferPCMTests.swift`

**Step 1: Write test for AVAudioPCMBuffer float extraction**

Create `KoeTests/Extensions/CMSampleBufferPCMTests.swift`:

```swift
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
    #expect(floats![0].isApproximatelyEqual(to: 0.1, absoluteTolerance: 0.001))
    #expect(floats![3].isApproximatelyEqual(to: 0.4, absoluteTolerance: 0.001))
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
    #expect(floats![0].isApproximatelyEqual(to: 0.5, absoluteTolerance: 0.001))
    #expect(floats![1].isApproximatelyEqual(to: 0.5, absoluteTolerance: 0.001))
}
```

**Step 2: Run test to verify it fails**

Run: `xcodebuild test -project Koe.xcodeproj -scheme KoeTests 2>&1 | grep -E "(FAIL|error:)" | head -5`

Expected: FAIL — `toFloatArray()` not defined

**Step 3: Write `Koe/Extensions/CMSampleBuffer+PCM.swift`**

```swift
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
            standardFormatWithSampleRate: asbd.pointee.mSampleRate,
            channels: asbd.pointee.mChannelsPerFrame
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
```

**Step 4: Run tests to verify they pass**

Run: `xcodebuild test -project Koe.xcodeproj -scheme KoeTests 2>&1 | grep -E "(PASS|FAIL)" | head -10`

Expected: PASS

**Step 5: Write `Koe/Services/AudioCaptureService.swift`**

```swift
import ScreenCaptureKit
import AVFoundation
import CoreMedia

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

        guard let display = content.displays.first else {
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
```

**Step 6: Build to verify compilation**

Run: `xcodebuild -project Koe.xcodeproj -scheme Koe build 2>&1 | tail -3`

Expected: `BUILD SUCCEEDED`

**Step 7: Commit**

```bash
git add Koe/Extensions/ Koe/Services/AudioCaptureService.swift KoeTests/Extensions/
git commit -m "feat: audio capture service with ScreenCaptureKit"
```

---

## Task 4: Whisper Speech Recognition Service

**Files:**
- Create: `Koe/Services/WhisperService.swift`
- Create: `KoeTests/Services/WhisperServiceTests.swift`

**Step 1: Write the failing test for audio segmentation logic**

Create `KoeTests/Services/WhisperServiceTests.swift`:

```swift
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
```

**Step 2: Run test to verify it fails**

Run: `xcodebuild test -project Koe.xcodeproj -scheme KoeTests 2>&1 | grep -E "(FAIL|error:)" | head -5`

Expected: FAIL — `AudioAccumulator` not defined

**Step 3: Write `Koe/Services/WhisperService.swift`**

```swift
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

actor WhisperService {
    private var whisper: Whisper?
    private let sampleRate = 16000
    private let windowSeconds = 5
    private let overlapSeconds = 1

    var isLoaded: Bool { whisper != nil }

    func loadModel(at path: String) throws {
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

struct TranscriptionSegment: Sendable {
    let text: String
    let startTime: TimeInterval
    let endTime: TimeInterval
}

enum WhisperServiceError: Error, LocalizedError {
    case modelNotLoaded

    var errorDescription: String? {
        switch self {
        case .modelNotLoaded: return "Whisper model not loaded"
        }
    }
}
```

**Step 4: Run tests to verify they pass**

Run: `xcodebuild test -project Koe.xcodeproj -scheme KoeTests 2>&1 | grep -E "(PASS|FAIL)" | head -10`

Expected: All tests PASS

**Step 5: Commit**

```bash
git add Koe/Services/WhisperService.swift KoeTests/Services/
git commit -m "feat: whisper service with audio accumulator"
```

---

## Task 5: Translation Service

**Files:**
- Create: `Koe/Services/TranslationService.swift`
- Create: `KoeTests/Services/TranslationServiceTests.swift`

**Step 1: Write the failing test**

Create `KoeTests/Services/TranslationServiceTests.swift`:

```swift
import Testing
@testable import Koe

@Test func mockTranslationProvider() async throws {
    let provider = MockTranslationProvider(fixedResult: "你好世界")
    let result = try await provider.translate("Hello World", from: "en", to: "zh-Hans")
    #expect(result == "你好世界")
}

@Test func passthroughWhenSameLanguage() async throws {
    let service = TranslationCoordinator(provider: MockTranslationProvider(fixedResult: "unused"))
    let result = try await service.translate("Hello", from: "en", to: "en")
    #expect(result == "Hello")
}

@Test func translationCoordinatorDelegates() async throws {
    let mock = MockTranslationProvider(fixedResult: "翻译结果")
    let service = TranslationCoordinator(provider: mock)
    let result = try await service.translate("原文", from: "ja", to: "zh-Hans")
    #expect(result == "翻译结果")
}

// MARK: - Mock

struct MockTranslationProvider: TranslationProvider {
    let fixedResult: String

    func translate(_ text: String, from source: String, to target: String) async throws -> String {
        fixedResult
    }
}
```

**Step 2: Run test to verify it fails**

Run: `xcodebuild test -project Koe.xcodeproj -scheme KoeTests 2>&1 | grep -E "(FAIL|error:)" | head -5`

Expected: FAIL — `TranslationProvider` not defined

**Step 3: Write `Koe/Services/TranslationService.swift`**

```swift
import Foundation
import Translation

// MARK: - Protocol

protocol TranslationProvider: Sendable {
    func translate(_ text: String, from source: String, to target: String) async throws -> String
}

// MARK: - Coordinator

final class TranslationCoordinator: Sendable {
    private let provider: TranslationProvider

    init(provider: TranslationProvider) {
        self.provider = provider
    }

    func translate(_ text: String, from source: String, to target: String) async throws -> String {
        guard source != target else { return text }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return text }
        return try await provider.translate(text, from: source, to: target)
    }
}

// MARK: - Apple Translation Provider

struct AppleTranslationProvider: TranslationProvider {
    func translate(_ text: String, from source: String, to target: String) async throws -> String {
        let sourceLanguage = Locale.Language(identifier: source)
        let targetLanguage = Locale.Language(identifier: target)

        let session = TranslationSession.Configuration(
            source: sourceLanguage,
            target: targetLanguage
        )

        // Apple Translation framework requires a SwiftUI .translationTask modifier
        // For non-UI contexts, we use the batch translation API
        let request = TranslationSession.Request(
            sourceText: text,
            clientIdentifier: "koe-translation"
        )

        // Note: The actual TranslationSession API may require initialization
        // via SwiftUI's .translationTask modifier. This will be refined during
        // integration. For now, this provides the correct interface shape.
        //
        // Alternative approach if direct API is not available:
        // Use LanguageTool or a simple REST-based translation as fallback.

        return text // Placeholder — refined in Task 7 integration
    }
}
```

> **Note:** Apple's Translation framework (macOS 15) has a SwiftUI-centric API using `.translationTask` modifier. The exact non-UI API shape may need adjustment during integration in Task 7. The protocol pattern ensures we can swap implementations easily.

**Step 4: Run tests to verify they pass**

Run: `xcodebuild test -project Koe.xcodeproj -scheme KoeTests 2>&1 | grep -E "(PASS|FAIL)" | head -10`

Expected: All tests PASS

**Step 5: Commit**

```bash
git add Koe/Services/TranslationService.swift KoeTests/Services/TranslationServiceTests.swift
git commit -m "feat: translation service with provider protocol"
```

---

## Task 6: Subtitle Overlay (NSPanel)

**Files:**
- Create: `Koe/UI/SubtitlePanel.swift`
- Create: `Koe/UI/SubtitleView.swift`

**Step 1: Write `Koe/UI/SubtitlePanel.swift`**

```swift
import AppKit
import SwiftUI

final class SubtitlePanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 100),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = false

        // Position at bottom center of main screen
        if let screen = NSScreen.main {
            let screenFrame = screen.visibleFrame
            let x = screenFrame.midX - frame.width / 2
            let y = screenFrame.origin.y + 80
            setFrameOrigin(NSPoint(x: x, y: y))
        }
    }

    func setSubtitleContent(_ view: some View) {
        contentView = NSHostingView(rootView: view)
    }

    /// Temporarily enable mouse events for dragging
    func enableInteraction() {
        ignoresMouseEvents = false
        isMovableByWindowBackground = true
    }

    func disableInteraction() {
        ignoresMouseEvents = true
        isMovableByWindowBackground = false
    }
}
```

**Step 2: Write `Koe/UI/SubtitleView.swift`**

```swift
import SwiftUI

struct SubtitleView: View {
    let originalText: String
    let translatedText: String?

    var body: some View {
        VStack(spacing: 4) {
            if let translatedText, !translatedText.isEmpty {
                // Original text (smaller, dimmed)
                Text(originalText)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(2)

                // Translated text (larger, prominent)
                Text(translatedText)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
            } else {
                // Only original text when no translation
                Text(originalText)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(.black.opacity(0.75))
        )
        .frame(maxWidth: 800)
    }
}
```

**Step 3: Build to verify compilation**

Run: `xcodebuild -project Koe.xcodeproj -scheme Koe build 2>&1 | tail -3`

Expected: `BUILD SUCCEEDED`

**Step 4: Commit**

```bash
git add Koe/UI/
git commit -m "feat: subtitle overlay panel with dual-line view"
```

---

## Task 7: Subtitle Pipeline (Integration)

**Files:**
- Create: `Koe/Pipeline/SubtitlePipeline.swift`
- Create: `KoeTests/Pipeline/SubtitlePipelineTests.swift`
- Modify: `Koe/App/KoeApp.swift` — wire everything together

**Step 1: Write the failing test**

Create `KoeTests/Pipeline/SubtitlePipelineTests.swift`:

```swift
import Testing
@testable import Koe

@Test func pipelineStateTransitions() async {
    let pipeline = SubtitlePipeline()
    #expect(pipeline.state == .idle)

    await pipeline.setState(.running)
    #expect(pipeline.state == .running)

    await pipeline.setState(.idle)
    #expect(pipeline.state == .idle)
}

@Test func pipelineTranscribeAndTranslate() async throws {
    let mock = MockTranslationProvider(fixedResult: "翻译结果")
    let coordinator = TranslationCoordinator(provider: mock)

    let segment = TranscriptionSegment(text: "原文テスト", startTime: 0, endTime: 1)
    let result = try await coordinator.translate(segment.text, from: "ja", to: "zh-Hans")
    #expect(result == "翻译结果")
}
```

**Step 2: Run test to verify it fails**

Run: `xcodebuild test -project Koe.xcodeproj -scheme KoeTests 2>&1 | grep -E "(FAIL|error:)" | head -5`

Expected: FAIL — `SubtitlePipeline` not defined

**Step 3: Write `Koe/Pipeline/SubtitlePipeline.swift`**

```swift
import Foundation

@Observable
final class SubtitlePipeline {
    enum State: Sendable {
        case idle
        case running
        case error(String)
    }

    private(set) var state: State = .idle
    private(set) var currentSubtitle: SubtitleSegment?

    private let audioCaptureService = AudioCaptureService()
    private let whisperService = WhisperService()
    private let translationCoordinator: TranslationCoordinator

    private var pipelineTask: Task<Void, Never>?

    init(translationProvider: TranslationProvider = AppleTranslationProvider()) {
        self.translationCoordinator = TranslationCoordinator(provider: translationProvider)
    }

    @MainActor
    func setState(_ newState: State) {
        state = newState
    }

    func start(
        modelPath: String,
        sourceLanguage: String,
        targetLanguage: String
    ) async {
        do {
            try await whisperService.loadModel(at: modelPath)
            try await audioCaptureService.startCapture()
            await setState(.running)

            pipelineTask = Task {
                var accumulator = await whisperService.makeAccumulator()

                for await audioChunk in audioCaptureService.audioStream {
                    guard !Task.isCancelled else { break }

                    if let window = accumulator.append(audioChunk) {
                        do {
                            // Transcribe
                            let segments = try await whisperService.transcribe(samples: window)
                            let fullText = segments.map(\.text).joined(separator: " ")
                            guard !fullText.isEmpty else { continue }

                            // Translate
                            let translated = try await translationCoordinator.translate(
                                fullText,
                                from: sourceLanguage,
                                to: targetLanguage
                            )

                            // Update subtitle
                            let subtitle = SubtitleSegment(
                                originalText: fullText,
                                translatedText: translated,
                                timestamp: segments.first?.startTime ?? 0
                            )

                            await MainActor.run {
                                self.currentSubtitle = subtitle
                            }
                        } catch {
                            print("Pipeline error: \(error.localizedDescription)")
                        }
                    }
                }
            }
        } catch {
            await setState(.error(error.localizedDescription))
        }
    }

    func stop() async {
        pipelineTask?.cancel()
        pipelineTask = nil
        try? await audioCaptureService.stopCapture()
        await setState(.idle)
        await MainActor.run {
            currentSubtitle = nil
        }
    }
}
```

**Step 4: Run tests to verify they pass**

Run: `xcodebuild test -project Koe.xcodeproj -scheme KoeTests 2>&1 | grep -E "(PASS|FAIL)" | head -10`

Expected: All tests PASS

**Step 5: Update `Koe/App/KoeApp.swift` — wire the full app**

```swift
import SwiftUI

@main
struct KoeApp: App {
    @State private var pipeline = SubtitlePipeline()
    @State private var subtitlePanel: SubtitlePanel?
    @State private var appState = AppState()

    var body: some Scene {
        MenuBarExtra("Koe", systemImage: menuBarIcon) {
            MenuBarContent(
                pipeline: pipeline,
                appState: appState,
                onToggle: toggleCapture,
                onQuit: { NSApplication.shared.terminate(nil) }
            )
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsPlaceholderView(appState: appState)
        }
    }

    private var menuBarIcon: String {
        switch pipeline.state {
        case .running: "captions.bubble.fill"
        case .error: "exclamationmark.triangle"
        case .idle: "captions.bubble"
        }
    }

    private func toggleCapture() {
        Task {
            switch pipeline.state {
            case .idle, .error:
                guard let modelPath = appState.modelPath else {
                    appState.error = "No Whisper model configured. Place a .bin model file and set its path."
                    return
                }
                showSubtitlePanel()
                await pipeline.start(
                    modelPath: modelPath,
                    sourceLanguage: appState.sourceLanguage,
                    targetLanguage: appState.targetLanguage
                )
            case .running:
                await pipeline.stop()
                hideSubtitlePanel()
            }
        }
    }

    private func showSubtitlePanel() {
        let panel = SubtitlePanel()
        panel.setSubtitleContent(
            SubtitleView(
                originalText: pipeline.currentSubtitle?.originalText ?? "",
                translatedText: pipeline.currentSubtitle?.translatedText
            )
        )
        panel.orderFront(nil)
        subtitlePanel = panel
    }

    private func hideSubtitlePanel() {
        subtitlePanel?.close()
        subtitlePanel = nil
    }
}

// MARK: - Menu Bar Content

private struct MenuBarContent: View {
    let pipeline: SubtitlePipeline
    let appState: AppState
    let onToggle: () -> Void
    let onQuit: () -> Void

    var body: some View {
        Text("Koe — Real-time Subtitles")
            .font(.headline)

        Divider()

        switch pipeline.state {
        case .idle:
            Button("Start Capture") { onToggle() }
        case .running:
            Button("Stop Capture") { onToggle() }
            if let subtitle = pipeline.currentSubtitle {
                Divider()
                Text(subtitle.displayText)
                    .font(.caption)
                    .lineLimit(2)
            }
        case .error(let message):
            Text("Error: \(message)")
                .foregroundStyle(.red)
            Button("Retry") { onToggle() }
        }

        Divider()

        SettingsLink {
            Text("Settings...")
        }

        Button("Quit") { onQuit() }
            .keyboardShortcut("q")
    }
}

// MARK: - Placeholder Settings

private struct SettingsPlaceholderView: View {
    @Bindable var appState: AppState

    var body: some View {
        Form {
            TextField("Model Path", text: Binding(
                get: { appState.modelPath ?? "" },
                set: { appState.modelPath = $0.isEmpty ? nil : $0 }
            ))

            TextField("Source Language", text: $appState.sourceLanguage)
            TextField("Target Language", text: $appState.targetLanguage)
        }
        .padding()
        .frame(width: 400)
    }
}
```

**Step 6: Build to verify compilation**

Run: `xcodebuild -project Koe.xcodeproj -scheme Koe build 2>&1 | tail -3`

Expected: `BUILD SUCCEEDED`

**Step 7: Commit**

```bash
git add Koe/Pipeline/ KoeTests/Pipeline/ Koe/App/KoeApp.swift
git commit -m "feat: subtitle pipeline integration and app wiring"
```

---

## Task 8: Subtitle Panel Live Updates

**Files:**
- Modify: `Koe/App/KoeApp.swift` — observe pipeline changes and update panel

**Step 1: Add observation for subtitle updates**

The SubtitlePanel needs to reactively update when `pipeline.currentSubtitle` changes. Replace the `showSubtitlePanel()` method and add an observation task:

In `KoeApp.swift`, add a `subtitleUpdateTask` and modify `showSubtitlePanel`:

```swift
// Add to KoeApp:
@State private var subtitleUpdateTask: Task<Void, Never>?

private func showSubtitlePanel() {
    let panel = SubtitlePanel()
    panel.orderFront(nil)
    subtitlePanel = panel

    // Observe subtitle changes and update panel content
    subtitleUpdateTask = Task { @MainActor in
        // Poll for changes (withObservationTracking alternative)
        while !Task.isCancelled {
            if let subtitle = pipeline.currentSubtitle {
                panel.setSubtitleContent(
                    SubtitleView(
                        originalText: subtitle.originalText,
                        translatedText: subtitle.translatedText
                    )
                )
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}

private func hideSubtitlePanel() {
    subtitleUpdateTask?.cancel()
    subtitleUpdateTask = nil
    subtitlePanel?.close()
    subtitlePanel = nil
}
```

**Step 2: Build to verify**

Run: `xcodebuild -project Koe.xcodeproj -scheme Koe build 2>&1 | tail -3`

Expected: `BUILD SUCCEEDED`

**Step 3: Commit**

```bash
git add Koe/App/KoeApp.swift
git commit -m "feat: live subtitle panel updates"
```

---

## Post-MVP Tasks (Not in this plan)

These can be tackled after the MVP works end-to-end:

1. **Model Download UI** — Download whisper models from Hugging Face with progress bar
2. **Apple Translation Refinement** — Use `.translationTask` SwiftUI modifier for proper async translation session
3. **LLM API Translation Backend** — Add Claude/DeepL as alternative `TranslationProvider`
4. **Settings Persistence** — Store preferences in UserDefaults or SwiftData
5. **Keyboard Shortcuts** — Global hotkey to toggle capture
6. **Subtitle Appearance** — Font size, colors, position, opacity settings
7. **AudioHardwareCreateProcessTap** — Alternative audio capture (macOS 14.4+) that doesn't require screen recording permission
8. **VAD (Voice Activity Detection)** — Only send audio to Whisper when speech is detected
9. **Streaming Whisper** — Reduce latency with shorter overlapping windows

---

## How to Get a Whisper Model (Manual for MVP)

```bash
# Download ggml-base model (~142MB, good for testing)
curl -L -o ~/Downloads/ggml-base.bin \
  https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin

# Or ggml-large-v3-turbo (~3GB, production quality)
curl -L -o ~/Downloads/ggml-large-v3-turbo.bin \
  https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo.bin
```

Set the model path in Settings after launching the app.
