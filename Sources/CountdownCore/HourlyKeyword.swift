import Foundation

/// The built-in `hourly [回数]` command that starts the hourly timer.
/// Kept in one place so that user-defined aliases can be added later.
public enum HourlyKeyword {
    public static let keyword = "hourly"
    /// One year of hours, matching the 365-day limit of other inputs.
    public static let maximumCount = 24 * 365

    /// Parses `hourly` or `hourly 3`. Returns nil when the input is not the hourly command,
    /// `.some(nil)` for an unlimited timer, and `.some(n)` for a timer that stops after n tops of the hour.
    public static func parse(_ text: String) throws -> Int?? {
        let words = text.split(whereSeparator: { $0.isWhitespace })
        guard words.first == Substring(keyword) else { return nil }
        if words.count == 1 { return .some(nil) }
        guard words.count == 2, words[1].allSatisfy({ $0.isASCII && $0.isNumber }), let count = Int(words[1]), (1...maximumCount).contains(count) else {
            throw HourlyInputError()
        }
        return .some(count)
    }

    /// The canonical input text, saved so that an empty Enter repeats it.
    public static func input(limit: Int?) -> String { limit.map { "\(keyword) \($0)" } ?? keyword }

    /// True when `text` starts the hourly timer, with or without a count.
    public static func matches(_ text: String) -> Bool { (try? parse(text)) != nil }

    /// The keyword when `text` is a shorter beginning of it, for Tab completion.
    public static func completion(for text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value != keyword, keyword.hasPrefix(value) else { return nil }
        return keyword
    }
}

public struct HourlyInputError: Error, LocalizedError {
    public var errorDescription: String? { "hourly の後には1〜\(HourlyKeyword.maximumCount)の回数を指定してください（例: hourly 3）。" }
}
