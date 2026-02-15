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
