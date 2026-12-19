import Foundation

/// A built-in command typed as the first word of the input, such as `every`.
/// Commands are exact, case-sensitive single words; the rest of the line holds its options and object.
public struct InputCommand: Equatable, Sendable {
    /// The single word that starts the command.
    public let keyword: String
    /// Shown in messages such as automation name conflicts.
    public let title: String
    /// Option names this command accepts, without the leading `-`. Each takes one value.
    public let options: Set<String>

    public init(keyword: String, title: String, options: Set<String> = []) {
        self.keyword = keyword; self.title = title; self.options = options
    }

    /// `every 30m [-c 3]`: starts the object again each time it ends.
    public static let every = InputCommand(keyword: "every", title: "繰り返しタイマー", options: ["c"])
    /// `hourly [-c 3]`: a built-in alias of `every :00`.
    public static let hourly = InputCommand(keyword: "hourly", title: "毎時タイマー", options: ["c"])
    /// `help [topic]`: opens the usage window instead of starting a timer.
    public static let help = InputCommand(keyword: "help", title: "使い方")

    /// Every built-in command. Add new commands here so that parsing, completion and name checks see them.
    public static let all: [InputCommand] = [.every, .hourly, .help]

    public static func named(_ word: some StringProtocol) -> InputCommand? {
        all.first { $0.keyword == word }
    }
}

/// One line of input split into a command, its options and its object.
///
/// - `17:45`, `3m`, `作業と休憩` have no command: the whole line is the object.
/// - `every 30m -c 3` is the command `every` with the option `c` = `3` and the object `30m`.
/// - A word that starts with `-` and a letter, such as `-c`, is an option of the command and takes the next word as its value.
///   Options may come before or after the object. Without a command nothing is read as an option,
///   so an automation name may still start with `-`.
public struct CommandInput: Equatable {
    public var command: InputCommand?
    /// Option values by name, without the leading `-`.
    public var options: [String: String]
    /// The remaining words joined with single spaces. Empty when there were none.
    public var object: String
    /// The remaining words, for commands that read them one by one.
    public var objectWords: [String]

    public init(command: InputCommand? = nil, options: [String: String] = [:], object: String) {
        self.command = command
        self.options = options
        self.object = object
        objectWords = object.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    public static func parse(_ raw: String) throws -> CommandInput {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard let first = words.first, let command = InputCommand.named(first) else {
            return CommandInput(object: text)
        }
        return try parse(words: Array(words.dropFirst()), command: command)
    }

    /// Reads the words after the command keyword.
    static func parse(words: [String], command: InputCommand) throws -> CommandInput {
        var options: [String: String] = [:]
        var rest: [String] = []
        var index = 0
        while index < words.count {
            let word = words[index]
            guard let name = optionName(word) else {
                rest.append(word)
                index += 1
                continue
            }
            guard command.options.contains(name) else {
                throw CommandInputError.unknownOption(command: command.keyword, option: word)
            }
            guard options[name] == nil else { throw CommandInputError.duplicateOption(option: word) }
            guard index + 1 < words.count else { throw CommandInputError.missingValue(option: word) }
            options[name] = words[index + 1]
            index += 2
        }
        var input = CommandInput(command: command, options: options, object: rest.joined(separator: " "))
        input.objectWords = rest
        return input
    }

    /// `-c` → `c`. A minus followed by a digit, such as `-1`, is not an option.
    static func optionName(_ word: String) -> String? {
        guard word.count >= 2, word.hasPrefix("-"),
              let second = word.dropFirst().first, second.isASCII, second.isLetter else { return nil }
        return String(word.dropFirst())
    }

    /// The command keyword when `text` is a shorter beginning of exactly one of them, for Tab completion,
    /// or the whole `help every` line when `text` is `help ev`.
    public static func completion(for text: String) -> String? {
        if let topic = HelpTopic.completion(for: text) { return topic }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        let candidates = InputCommand.all.map(\.keyword).filter { $0 != value && $0.hasPrefix(value) }
        return candidates.count == 1 ? candidates[0] : nil
    }

    /// The command whose keyword is the first word of `name`, compared the way automation names are,
    /// so that an automation cannot hide a command.
    public static func conflictingCommand(forName name: String) -> InputCommand? {
        guard let first = AutomationDefinition.key(name).split(whereSeparator: { $0.isWhitespace }).first else { return nil }
        return InputCommand.all.first { AutomationDefinition.key($0.keyword) == first }
    }
}

public enum CommandInputError: Error, LocalizedError, Equatable {
    case unknownOption(command: String, option: String)
    case duplicateOption(option: String)
    case missingValue(option: String)

    public var errorDescription: String? {
        switch self {
        case .unknownOption(let command, let option): return "\(command) では \(option) を使えません。"
        case .duplicateOption(let option): return "\(option) は1回だけ指定してください。"
        case .missingValue(let option): return "\(option) の後に値を指定してください。"
        }
    }
}

/// What a timer runs: a time such as `17:45` or `3m`, or a saved automation.
public enum TimerObject {
    case time(input: String, specification: TimeSpecification)
    case automation(AutomationDefinition)

    /// Automation names win over time input; names that look like time input are rejected when saved.
    public static func resolve(_ text: String, library: AutomationLibrary) throws -> TimerObject {
        if let definition = library.named(text) { return .automation(definition) }
        return .time(input: text, specification: try TimeSpecification.parse(text))
    }
}
