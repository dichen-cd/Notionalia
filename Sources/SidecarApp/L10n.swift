import Foundation

/// English-first strings. Every user-visible string lives in `en.json`; code
/// only references keys so adding a locale later needs no logic changes.
enum L10n {
    private static let table: [String: String] = load()

    static func t(_ key: String) -> String {
        table[key] ?? key
    }

    static func t(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: table[key] ?? key, arguments: arguments)
    }

    private static func load() -> [String: String] {
        for subdirectory in [nil, "Resources"] as [String?] {
            guard let url = Bundle.module.url(forResource: "en",
                                              withExtension: "json",
                                              subdirectory: subdirectory),
                  let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
                continue
            }
            return decoded
        }
        Log.write("locales/en.json not found in bundle; falling back to keys")
        return [:]
    }
}
