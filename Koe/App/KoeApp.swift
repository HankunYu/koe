import SwiftUI

@main
struct KoeApp: App {
    @State private var pipeline = SubtitlePipeline()
    @State private var subtitlePanel: SubtitlePanel?
    @State private var subtitleUpdateTask: Task<Void, Never>?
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
        panel.orderFront(nil)
        subtitlePanel = panel

        subtitleUpdateTask = Task { @MainActor in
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
