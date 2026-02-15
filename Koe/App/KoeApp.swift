import SwiftUI
import WhisperKit

@main
struct KoeApp: App {
    @State private var pipeline = SubtitlePipeline()
    @State private var subtitlePanel: SubtitlePanel?
    @State private var appState = AppState()

    var body: some Scene {
        MenuBarExtra("Koe", systemImage: "captions.bubble") {
            MenuBarContent(
                pipeline: pipeline,
                appState: appState,
                onToggle: toggleCapture,
                onQuit: { NSApplication.shared.terminate(nil) }
            )
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(appState: appState, pipeline: pipeline)
                .onAppear { NSApp.activate() }
        }
    }

    private func toggleCapture() {
        Task {
            switch pipeline.state {
            case .idle, .error:
                if appState.sttEngine == .whisperKit {
                    if case .notDownloaded = appState.whisperModelState {
                        await downloadWhisperModel()
                        return
                    }
                    if case .downloading = appState.whisperModelState {
                        return
                    }
                    if case .error = appState.whisperModelState {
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

    private func downloadWhisperModel() async {
        let variant = appState.selectedWhisperVariant
        appState.whisperModelState = .downloading(progress: 0)
        do {
            try await pipeline.loadWhisperModel(
                variant: variant,
                stateCallback: { state in
                    Task { @MainActor in
                        appState.whisperModelState = state
                    }
                }
            )
        } catch {
            appState.whisperModelState = .error(error.localizedDescription)
        }
    }

    private func showSubtitlePanel() {
        hideSubtitlePanel()

        let panel = SubtitlePanel()
        // Set the overlay ONCE — SwiftUI observes @Observable pipeline automatically.
        panel.setSubtitleContent(SubtitleOverlay(pipeline: pipeline))
        panel.orderFront(nil)
        subtitlePanel = panel
    }

    private func hideSubtitlePanel() {
        subtitlePanel?.orderOut(nil)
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
            if let subtitle = pipeline.activeSubtitle ?? pipeline.previousSubtitle {
                Divider()
                Text(subtitle.displayText)
                    .font(.caption)
                    .lineLimit(2)
            }
        case .error(let message):
            Text("Error: \(message)")
                .foregroundStyle(.red)
            Button("Retry") { onToggle() }
            if message.contains("not downloaded") || message.contains("not installed") {
                Button("Open Translation Settings") {
                    openTranslationSettings()
                }
            }
        }

        Divider()

        SettingsLink {
            Text("Settings...")
        }

        Button("Quit") { onQuit() }
            .keyboardShortcut("q")
    }
}

// MARK: - Settings

struct SettingsView: View {
    @Bindable var appState: AppState
    var pipeline: SubtitlePipeline
    @State private var availableModels: [String] = []

    var body: some View {
        Form {
            Section("Language") {
                Picker("Source", selection: $appState.sourceLanguage) {
                    ForEach(SupportedLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                Picker("Target", selection: $appState.targetLanguage) {
                    ForEach(SupportedLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                Button("Download Translation Languages...") {
                    openTranslationSettings()
                }
                .font(.caption)
            }

            Section("Recognition") {
                Picker("Engine", selection: $appState.sttEngine) {
                    ForEach(STTEngine.allCases) { engine in
                        Text(engine.displayName).tag(engine)
                    }
                }

                if appState.sttEngine == .whisperKit {
                    Picker("Model", selection: $appState.whisperModelVariant) {
                        ForEach(availableModels, id: \.self) { model in
                            Text(WhisperModelInfo.displayName(for: model))
                                .tag(model)
                        }
                    }

                    WhisperModelStatusView(
                        state: appState.whisperModelState,
                        onDownload: { downloadModel() }
                    )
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
        }
        .formStyle(.grouped)
        .padding()
        .frame(width: 350, height: 350)
        .onAppear { loadAvailableModels() }
        .onChange(of: appState.sourceLanguage) { appState.save() }
        .onChange(of: appState.targetLanguage) { appState.save() }
        .onChange(of: appState.sttEngine) { appState.save() }
        .onChange(of: appState.allowServerRecognition) { appState.save() }
        .onChange(of: appState.translationDebounce) { appState.save() }
        .onChange(of: appState.whisperModelVariant) {
            appState.save()
            appState.whisperModelState = .notDownloaded
            updateModelStateForCurrentVariant()
        }
    }

    private func loadAvailableModels() {
        let recommended = WhisperKit.recommendedModels()
        availableModels = recommended.supported
        if appState.whisperModelVariant.isEmpty {
            appState.whisperModelVariant = recommended.default
            appState.save()
        }
        updateModelStateForCurrentVariant()
    }

    private func updateModelStateForCurrentVariant() {
        // Skip if model is already loaded in memory or actively downloading/preparing.
        switch appState.whisperModelState {
        case .downloading, .preparing, .ready:
            return
        case .notDownloaded, .error:
            break
        }
        let variant = appState.selectedWhisperVariant
        if WhisperKitService.isModelDownloaded(variant: variant) {
            appState.whisperModelState = .notDownloaded
            // Auto-load since files exist on disk — download step will be skipped.
            downloadModel()
        }
    }

    private func downloadModel() {
        Task {
            let variant = appState.selectedWhisperVariant
            appState.whisperModelState = .downloading(progress: 0)
            do {
                try await pipeline.loadWhisperModel(
                    variant: variant,
                    stateCallback: { state in
                        Task { @MainActor in
                            appState.whisperModelState = state
                        }
                    }
                )
            } catch {
                appState.whisperModelState = .error(error.localizedDescription)
            }
        }
    }
}

// MARK: - WhisperKit Model Status

private struct WhisperModelStatusView: View {
    let state: WhisperModelState
    var onDownload: () -> Void

    var body: some View {
        switch state {
        case .notDownloaded:
            HStack {
                Label("Model not downloaded", systemImage: "arrow.down.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Download") { onDownload() }
                    .controlSize(.small)
            }
        case .downloading(let progress):
            HStack {
                Text("Downloading...")
                    .font(.caption)
                ProgressView(value: progress)
            }
        case .preparing:
            HStack {
                Text("Preparing model...")
                    .font(.caption)
                ProgressView()
                    .controlSize(.small)
            }
        case .ready:
            Label("Model ready", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .error(let message):
            HStack {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
                Spacer()
                Button("Retry") { onDownload() }
                    .controlSize(.small)
            }
        }
    }
}

// MARK: - Helpers

private func openTranslationSettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings") {
        NSWorkspace.shared.open(url)
    }
}
