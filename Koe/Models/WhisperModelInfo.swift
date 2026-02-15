import Foundation

/// Display name formatting for WhisperKit model variant strings.
enum WhisperModelInfo {
    static func displayName(for variant: String) -> String {
        // e.g. "openai_whisper-large-v3_turbo_954MB" -> "Large V3 Turbo (954 MB)"
        // e.g. "openai_whisper-tiny.en" -> "Tiny (English)"
        // e.g. "distil-whisper_distil-large-v3_594MB" -> "Distil Large V3 (594 MB)"
        var name = variant

        // Strip repo prefix
        if name.hasPrefix("openai_whisper-") {
            name = String(name.dropFirst("openai_whisper-".count))
        } else if name.hasPrefix("distil-whisper_distil-") {
            name = "distil-" + String(name.dropFirst("distil-whisper_distil-".count))
        }

        // Extract size suffix (e.g. "954MB")
        var sizeSuffix: String?
        if let range = name.range(of: "_\\d+MB$", options: .regularExpression) {
            let matched = String(name[range].dropFirst()) // drop leading "_"
            sizeSuffix = matched
            name = String(name[name.startIndex..<range.lowerBound])
        }

        // Handle English-only marker
        let isEnglish = name.hasSuffix(".en")
        if isEnglish {
            name = String(name.dropLast(3))
        }

        // Replace separators and capitalize parts
        let parts = name.split(separator: "-").flatMap { $0.split(separator: "_") }
        var display = parts.map { part -> String in
            let s = String(part)
            // Keep version identifiers like "v2", "v3" as-is but capitalize
            if s.count <= 3, s.hasPrefix("v"), s.dropFirst().allSatisfy(\.isNumber) {
                return s.uppercased()
            }
            return s.prefix(1).uppercased() + s.dropFirst()
        }.joined(separator: " ")

        // Build parenthetical info
        var info: [String] = []
        if isEnglish { info.append("English") }
        if let size = sizeSuffix {
            let formatted = size.replacingOccurrences(of: "MB", with: " MB")
            info.append(formatted)
        }
        if !info.isEmpty {
            display += " (\(info.joined(separator: ", ")))"
        }

        return display
    }
}
