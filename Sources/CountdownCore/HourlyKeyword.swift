import Foundation

/// Words that start the hourly timer, with tolerance for case, width, spaces and common spellings.
public enum HourlyKeyword {
    /// The spelling shown in suggestions and completed into the input field.
    public static let displayName = "毎時"
    static let aliases = ["毎時", "まいじ", "マイジ", "毎正時", "1時間ごと", "一時間ごと", "hourly", "every hour", "maiji"]

    static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
    }

    /// True when `text` is one of the hourly keywords.
    public static func matches(_ text: String) -> Bool {
        let value = key(text)
        return !value.isEmpty && aliases.contains { key($0) == value }
    }

    /// True when `text` is the beginning of an hourly keyword, for completion.
    /// Inputs that are already valid times, or that start with a digit, are left alone.
    public static func isCompletionPrefix(_ text: String) -> Bool {
        let value = key(text)
        guard let first = value.first, !first.isNumber,
              (try? TimeSpecification.parse(text.trimmingCharacters(in: .whitespacesAndNewlines))) == nil else { return false }
        return aliases.contains { key($0).hasPrefix(value) }
    }
}
