import Foundation

enum SupportedLanguage: String, CaseIterable, Identifiable {
    case ja = "ja"
    case en = "en"
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case ko = "ko"
    case fr = "fr"
    case de = "de"
    case es = "es"
    case it = "it"
    case pt = "pt-BR"
    case ru = "ru"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ja: "日本語"
        case .en: "English"
        case .zhHans: "简体中文"
        case .zhHant: "繁體中文"
        case .ko: "한국어"
        case .fr: "Français"
        case .de: "Deutsch"
        case .es: "Español"
        case .it: "Italiano"
        case .pt: "Português"
        case .ru: "Русский"
        }
    }
}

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
    case preparing // CoreML compilation & prewarming
    case ready
    case error(String)
}

@Observable
final class AppState {
    var isCapturing = false
    var currentSegment: SubtitleSegment?
    var sourceLanguage: SupportedLanguage = .ja
    var targetLanguage: SupportedLanguage = .zhHans
    var allowServerRecognition: Bool = false
    var translationDebounce: Double = 0.5
    var sttEngine: STTEngine = .appleSpeech
    var whisperModelVariant: String = ""
    var whisperModelState: WhisperModelState = .notDownloaded
    var error: String?

    private enum Keys {
        static let source = "sourceLanguage"
        static let target = "targetLanguage"
        static let serverRecognition = "allowServerRecognition"
        static let debounce = "translationDebounce"
        static let sttEngine = "sttEngine"
        static let whisperModel = "whisperModelVariant"
    }

    init() {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: Keys.source),
           let lang = SupportedLanguage(rawValue: raw) {
            sourceLanguage = lang
        }
        if let raw = defaults.string(forKey: Keys.target),
           let lang = SupportedLanguage(rawValue: raw) {
            targetLanguage = lang
        }
        if defaults.object(forKey: Keys.serverRecognition) != nil {
            allowServerRecognition = defaults.bool(forKey: Keys.serverRecognition)
        }
        if defaults.object(forKey: Keys.debounce) != nil {
            translationDebounce = defaults.double(forKey: Keys.debounce)
        }
        if let raw = defaults.string(forKey: Keys.sttEngine),
           let engine = STTEngine(rawValue: raw) {
            sttEngine = engine
        }
        if let raw = defaults.string(forKey: Keys.whisperModel), !raw.isEmpty {
            whisperModelVariant = raw
        }
    }

    /// Returns the selected variant, falling back to a sensible default.
    var selectedWhisperVariant: String {
        whisperModelVariant.isEmpty
            ? "openai_whisper-large-v3_turbo_954MB"
            : whisperModelVariant
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(sourceLanguage.rawValue, forKey: Keys.source)
        defaults.set(targetLanguage.rawValue, forKey: Keys.target)
        defaults.set(allowServerRecognition, forKey: Keys.serverRecognition)
        defaults.set(translationDebounce, forKey: Keys.debounce)
        defaults.set(sttEngine.rawValue, forKey: Keys.sttEngine)
        defaults.set(whisperModelVariant, forKey: Keys.whisperModel)
    }
}
