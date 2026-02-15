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
