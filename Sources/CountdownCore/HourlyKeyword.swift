import Foundation

/// The built-in command that starts the hourly timer.
/// Kept in one place so that user-defined aliases can be added later.
public enum HourlyKeyword {
    public static let keyword = "hourly"

    /// True only for the exact keyword (surrounding whitespace ignored), like a command name.
    public static func matches(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines) == keyword
    }

    /// The keyword when `text` is a shorter beginning of it, for Tab completion.
    public static func completion(for text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value != keyword, keyword.hasPrefix(value) else { return nil }
        return keyword
    }
}
