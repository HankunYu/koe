# WhisperKit Integration Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Add WhisperKit as an alternative STT backend with VAD-driven segmentation for better Japanese recognition.

**Architecture:** Introduce WhisperKitService alongside AppleSpeechService, both producing `AsyncStream<SpeechEvent>`. The pipeline branches on user-selected engine. WhisperKit uses energy-based VAD to detect speech boundaries, emitting `.partial` every 2s of continuous speech and `.final` on silence.

**Tech Stack:** WhisperKit (SPM), Swift 6.0, macOS 15.0, CoreML

**Design doc:** `docs/plans/2026-02-15-whisperkit-integration-design.md`

---

### Task 1: Add WhisperKit SPM dependency

**Files:**
- Modify: `project.yml`

**Step 1: Update project.yml with WhisperKit package**

Add SPM packages section and WhisperKit dependency to the Koe target:

```yaml
name: Koe
options:
  bundleIdPrefix: com.hankun
  deploymentTarget:
    macOS: "15.0"
  xcodeVersion: "16.0"
  minimumXcodeGenVersion: "2.38"

packages:
  WhisperKit:
    url: https://github.com/argmaxinc/WhisperKit.git
    from: "0.15.0"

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
        ENABLE_APP_SANDBOX: "NO"
    dependencies:
      - package: WhisperKit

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
        GENERATE_INFOPLIST_FILE: "YES"
```

**Step 2: Regenerate Xcode project**

Run: `cd /Users/hankun/GitHub/koe && xcodegen generate`
Expected: "Generated project" success message

**Step 3: Resolve packages and verify build**

Run: `xcodebuild -project Koe.xcodeproj -scheme Koe -resolvePackageDependencies`
Then: `xcodebuild -project Koe.xcodeproj -scheme Koe build -quiet`
Expected: BUILD SUCCEEDED

**Step 4: Commit**

```
git add project.yml Koe.xcodeproj
git commit -m "chore: add WhisperKit SPM dependency"
```

---

### Task 2: Update AppState with STT engine selection

**Files:**
- Modify: `Koe/Models/AppState.swift`

**Step 1: Add STTEngine enum and WhisperModelState**

Add before the `AppState` class definition (after `SupportedLanguage`):

```swift
enum STTEngine: String, CaseIterable, Identifiable {
    case appleSpeech
    case whisperKit

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .appleSpeech: "Apple Speech"
        case .whisperKit: "WhisperKit"
        }
    }
}

enum WhisperModelState: Equatable {
    case notDownloaded
    case downloading(progress: Double)
    case ready
    case error(String)
}
```

**Step 2: Add new fields to AppState**

Add to the property list:

```swift
var sttEngine: STTEngine = .appleSpeech
var whisperModelState: WhisperModelState = .notDownloaded
```

Add persistence key:

```swift
static let sttEngine = "sttEngine"
```

Add to `init()`:

```swift
if let raw = defaults.string(forKey: Keys.sttEngine),
   let engine = STTEngine(rawValue: raw) {
    sttEngine = engine
}
```

Add to `save()`:

```swift
defaults.set(sttEngine.rawValue, forKey: Keys.sttEngine)
```

**Step 3: Build and verify**

Run: `xcodebuild -project Koe.xcodeproj -scheme Koe build -quiet`
Expected: BUILD SUCCEEDED

**Step 4: Commit**

```
git add Koe/Models/AppState.swift
git commit -m "feat: add STT engine selection to AppState"
```

---

### Task 3: Create WhisperKitService

**Files:**
- Create: `Koe/Services/WhisperKitService.swift`

This is the core new component. It wraps WhisperKit to produce the same `AsyncStream<SpeechEvent>` as AppleSpeechService.

**Step 1: Write WhisperKitService**

```swift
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

    // Constants
    private let sampleRate = 16000
    private let energyThreshold: Float = 0.01
    private let silenceThresholdSamples: Int // 0.5s of silence triggers final
    private let partialThresholdSamples: Int // 2s of speech triggers partial

    // Track last transcription to avoid duplicate emissions.
    private var lastTranscription = ""

    init() {
        silenceThresholdSamples = sampleRate / 2 // 0.5s = 8000 samples
        partialThresholdSamples = sampleRate * 2  // 2s = 32000 samples
    }

    // MARK: - Model Management

    /// Download model and initialize WhisperKit. Calls progress on main actor.
    nonisolated func loadModel(
        variant: String = "large-v3-turbo",
        progressCallback: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        let config = WhisperKitConfig(
            model: variant,
            verbose: true,
            prewarm: true,
            load: true,
            download: true
        )
        let kit = try await WhisperKit(config)
        await setWhisperKit(kit)
    }

    private func setWhisperKit(_ kit: WhisperKit) {
        self.whisperKit = kit
    }

    var isModelLoaded: Bool {
        whisperKit != nil
    }

    // MARK: - Streaming

    func start(language: String) -> AsyncStream<SpeechEvent> {
        stop()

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

            // Emit partial every 2s of continuous speech
            if speechSampleCount >= partialThresholdSamples {
                let bufferCopy = speechBuffer
                speechSampleCount = 0 // Reset counter, keep buffer for final

                transcribeTask?.cancel()
                transcribeTask = Task {
                    await transcribeAndEmit(audio: bufferCopy, isFinal: false)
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

        do {
            let options = DecodingOptions(
                task: .transcribe,
                usePrefillPrompt: true,
                wordTimestamps: false,
                chunkingStrategy: .vad
            )
            let results = try await whisperKit.transcribe(
                audioArray: audio,
                decodeOptions: options
            )

            guard isRunning else { return }

            let text = results.compactMap { $0.text }.joined(separator: " ")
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
        } catch {
            print("[Koe] WhisperKit transcription error: \(error.localizedDescription)")
        }
    }

    private static func rmsEnergy(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sumOfSquares = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return (sumOfSquares / Float(samples.count)).squareRoot()
    }
}
```

**Step 2: Build and verify**

Run: `xcodebuild -project Koe.xcodeproj -scheme Koe build -quiet`
Expected: BUILD SUCCEEDED

**Step 3: Commit**

```
git add Koe/Services/WhisperKitService.swift
git commit -m "feat: add WhisperKitService with VAD-driven transcription"
```

---

### Task 4: Update SubtitlePipeline for engine switching

**Files:**
- Modify: `Koe/Pipeline/SubtitlePipeline.swift`

**Step 1: Add WhisperKitService and engine-aware start**

Changes to `SubtitlePipeline`:

1. Add `whisperKitService` property alongside `appleSpeechService`
2. Add `sttEngine` parameter to `start()`
3. Branch on engine: Apple Speech path (existing logic) vs WhisperKit path
4. Update `stop()` to handle both engines

Key changes:
- Add property: `private let whisperKitService = WhisperKitService()`
- Add parameter `sttEngine: STTEngine` to `start()`
- When `sttEngine == .whisperKit`: skip speech authorization check, use `whisperKitService.start()` instead of `appleSpeechService.start()`
- In feeder task: feed audio to the selected service
- In `stop()`: stop the active service

The speech event processing loop (lines 117-321) stays identical — both engines produce the same `AsyncStream<SpeechEvent>`.

**Step 2: Build and verify**

Run: `xcodebuild -project Koe.xcodeproj -scheme Koe build -quiet`
Expected: BUILD SUCCEEDED

**Step 3: Commit**

```
git add Koe/Pipeline/SubtitlePipeline.swift
git commit -m "feat: support WhisperKit engine in subtitle pipeline"
```

---

### Task 5: Update KoeApp for engine switching and model management

**Files:**
- Modify: `Koe/App/KoeApp.swift`

**Step 1: Update toggleCapture to pass sttEngine**

In `toggleCapture()`, pass `appState.sttEngine` to `pipeline.start()`. When WhisperKit is selected and model is not loaded, trigger model download first.

```swift
private func toggleCapture() {
    Task {
        switch pipeline.state {
        case .idle, .error:
            if appState.sttEngine == .whisperKit {
                guard case .ready = appState.whisperModelState else {
                    await downloadWhisperModel()
                    return
                }
            }
            await pipeline.start(
                sttEngine: appState.sttEngine,
                sourceLanguage: appState.sourceLanguage.rawValue,
                targetLanguage: appState.targetLanguage.rawValue,
                allowServerRecognition: appState.allowServerRecognition,
                translationDebounce: appState.translationDebounce
            )
            if pipeline.state == .running {
                showSubtitlePanel()
            } else {
                hideSubtitlePanel()
            }
        case .running:
            await pipeline.stop()
            hideSubtitlePanel()
        }
    }
}
```

**Step 2: Add model download function**

```swift
private func downloadWhisperModel() async {
    appState.whisperModelState = .downloading(progress: 0)
    do {
        try await pipeline.loadWhisperModel { progress in
            Task { @MainActor in
                appState.whisperModelState = .downloading(progress: progress)
            }
        }
        appState.whisperModelState = .ready
    } catch {
        appState.whisperModelState = .error(error.localizedDescription)
    }
}
```

**Step 3: Update SettingsView**

Add engine picker and conditional controls:

```swift
Section("Recognition") {
    Picker("Engine", selection: $appState.sttEngine) {
        ForEach(STTEngine.allCases) { engine in
            Text(engine.displayName).tag(engine)
        }
    }

    if appState.sttEngine == .whisperKit {
        WhisperModelStatusView(state: appState.whisperModelState)
    }

    if appState.sttEngine == .appleSpeech {
        Toggle("Allow Server Recognition", isOn: $appState.allowServerRecognition)
    }

    HStack {
        Text("Translation Delay")
        Slider(value: $appState.translationDebounce, in: 0.1...2.0, step: 0.1)
        Text("\(appState.translationDebounce, specifier: "%.1f")s")
            .monospacedDigit()
            .frame(width: 35)
    }
}
```

**Step 4: Add WhisperModelStatusView**

```swift
private struct WhisperModelStatusView: View {
    let state: WhisperModelState

    var body: some View {
        switch state {
        case .notDownloaded:
            Label("Model not downloaded (will download on first use)", systemImage: "arrow.down.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .downloading(let progress):
            HStack {
                Text("Downloading model...")
                ProgressView(value: progress)
            }
        case .ready:
            Label("large-v3-turbo ready", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .error(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.red)
        }
    }
}
```

**Step 5: Add onChange for sttEngine persistence**

Add alongside existing onChange handlers:
```swift
.onChange(of: appState.sttEngine) { appState.save() }
```

**Step 6: Build and verify**

Run: `xcodebuild -project Koe.xcodeproj -scheme Koe build -quiet`
Expected: BUILD SUCCEEDED

**Step 7: Commit**

```
git add Koe/App/KoeApp.swift
git commit -m "feat: add STT engine picker and WhisperKit model management UI"
```

---

### Task 6: Final integration verification

**Step 1: Full build**

Run: `xcodebuild -project Koe.xcodeproj -scheme Koe build -quiet`
Expected: BUILD SUCCEEDED

**Step 2: Run tests**

Run: `xcodebuild -project Koe.xcodeproj -scheme KoeTests test -quiet`
Expected: All existing tests pass

**Step 3: Final commit (if any fixups needed)**

```
git commit -m "fix: integration fixups for WhisperKit"
```
