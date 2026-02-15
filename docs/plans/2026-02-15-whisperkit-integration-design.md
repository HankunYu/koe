# WhisperKit Integration Design

## Goal

Add WhisperKit as an alternative STT backend alongside Apple Speech, primarily for better Japanese recognition quality.

## Key Decisions

- **Library**: WhisperKit (argmaxinc/WhisperKit) via SPM
- **Model**: large-v3-turbo (default, auto-download from HuggingFace)
- **Engine switching**: User manual selection in Settings
- **Audio segmentation**: VAD-driven (WhisperKit built-in EnergyVAD)
- **Partial result threshold**: 2 seconds of continuous speech

## Architecture

### STT Protocol

Both engines produce the same `SpeechEvent` stream (`.partial` / `.final`). The pipeline doesn't need to know which engine is active.

```
                    ┌─────────────────┐
                    │  SpeechEvent    │
                    │  AsyncStream    │
                    └────────┬────────┘
                             │
              ┌──────────────┴──────────────┐
              │                             │
   ┌──────────┴──────────┐    ┌─────────────┴────────────┐
   │  AppleSpeechService │    │  WhisperKitService       │
   │  (streaming)        │    │  (VAD + batch transcribe) │
   └─────────────────────┘    └──────────────────────────┘
```

### WhisperKitService VAD Logic

```
Audio in → EnergyVAD detection
                │
        ┌───────┴───────┐
        │               │
    speaking         silence
        │               │
    accumulate      had speech?
        │               │
        │          yes → transcribe → .final
        │          no  → ignore
        │
    >2s continuous?
        │
    yes → transcribe → .partial, continue accumulating
```

State machine:
- `silence → speaking`: start accumulating audio
- `speaking → silence`: transcribe accumulated audio, emit `.final`
- `speaking > 2s`: transcribe current buffer, emit `.partial`, continue

### Model Management

- Auto-download large-v3-turbo on first WhisperKit selection
- Use WhisperKit.download() with progress callback
- Store in app cache directory (managed by WhisperKit/HubApi)

## File Changes

### New Files

| File | Purpose |
|------|---------|
| `Koe/Services/WhisperKitService.swift` | WhisperKit wrapper: audio accumulation, VAD, transcription → SpeechEvent stream |

### Modified Files

| File | Changes |
|------|---------|
| `project.yml` | Add WhisperKit SPM dependency |
| `AppState.swift` | Add `STTEngine` enum, `whisperModelState`, persist engine selection |
| `SubtitlePipeline.swift` | Branch on `sttEngine` to start Apple Speech or WhisperKit |
| `KoeApp.swift` | Settings UI: engine picker, model download progress |

### Unchanged Files

- `AudioCaptureService.swift` — same 16kHz mono Float output
- `TranslationService.swift` — translation layer is STT-agnostic
- `SubtitleView.swift` / `SubtitlePanel.swift` — UI unchanged

## AppState Additions

```swift
enum STTEngine: String, CaseIterable {
    case appleSpeech = "Apple Speech"
    case whisperKit = "WhisperKit"
}

enum WhisperModelState {
    case notDownloaded
    case downloading(progress: Double)
    case ready
    case error(String)
}

// New fields
var sttEngine: STTEngine = .appleSpeech
var whisperModelState: WhisperModelState = .notDownloaded
```

## Settings UI

```
┌──────────────────────────────────┐
│ Recognition                       │
│  Engine: [Apple Speech ▼]        │
│                                   │
│  (WhisperKit selected:)          │
│  Model: large-v3-turbo           │
│  Status: ████████░░ 80%          │
│                                   │
│  (Apple Speech selected:)        │
│  □ Allow Server Recognition      │
│                                   │
│  Translation Delay: [0.5s]       │
└──────────────────────────────────┘
```
