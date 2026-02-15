import SwiftUI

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
            SettingsView(appState: appState)
                .onAppear { NSApp.activate() }
        }
    }

    private func toggleCapture() {
        Task {
            switch pipeline.state {
            case .idle, .error:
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
                Toggle("Allow Server Recognition", isOn: $appState.allowServerRecognition)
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
        .frame(width: 350, height: 300)
        .onChange(of: appState.sourceLanguage) { appState.save() }
        .onChange(of: appState.targetLanguage) { appState.save() }
        .onChange(of: appState.allowServerRecognition) { appState.save() }
        .onChange(of: appState.translationDebounce) { appState.save() }
    }
}

// MARK: - Helpers

private func openTranslationSettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings") {
        NSWorkspace.shared.open(url)
    }
}
