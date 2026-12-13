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
        let input = try CommandInput.parse(text)
        guard input.command == .hourly else { return nil }
        return .some(try count(of: input))
    }

    /// The count given after `hourly`, or nil for an unlimited timer.
    public static func count(of input: CommandInput) throws -> Int? {
        let words = input.objectWords
        if words.isEmpty { return nil }
        guard words.count == 1, words[0].allSatisfy({ $0.isASCII && $0.isNumber }), let count = Int(words[0]), (1...maximumCount).contains(count) else {
            throw HourlyInputError()
        }
        return count
    }

    /// The canonical input text, saved so that an empty Enter repeats it.
    public static func input(limit: Int?) -> String { limit.map { "\(keyword) \($0)" } ?? keyword }

    /// True when `text` starts the hourly timer, with or without a count.
    public static func matches(_ text: String) -> Bool { (try? parse(text)) != nil }

    /// The keyword when `text` is a shorter beginning of a command keyword, for Tab completion.
    public static func completion(for text: String) -> String? { CommandInput.completion(for: text) }
}

public struct HourlyInputError: Error, LocalizedError {
    public var errorDescription: String? { "hourly の後には1〜\(HourlyKeyword.maximumCount)の回数を指定してください（例: hourly 3）。" }
}
