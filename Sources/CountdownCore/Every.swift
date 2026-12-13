import Foundation

/// A timer that starts its object again each time it ends: `every 30m`, `every 12:00`, `every :00`.
/// `hourly` is a built-in alias of `every :00`.
public struct RepeatRequest: Equatable {
    /// The canonical input, saved so that an empty Enter repeats it, such as `every 30m -c 3` or `hourly`.
    public var input: String
    /// The object as typed, such as `30m` or `:00`.
    public var object: String
    public var specification: TimeSpecification
    /// Stops after this many rounds; nil repeats until stopped.
    public var limit: Int?

    /// One year of hours, matching the 365-day limit of other inputs.
    public static let maximumCount = 24 * 365

    public init(input: String, object: String, specification: TimeSpecification, limit: Int?) {
        self.input = input; self.object = object; self.specification = specification; self.limit = limit
    }

    /// `every :00`, as `hourly` writes it.
    public static func hourly(limit: Int? = nil) -> RepeatRequest {
        RepeatRequest(input: InputCommand.hourly.keyword + (limit.map { " -c \($0)" } ?? ""),
                      object: ":00", specification: .minuteOfHour(minute: 0), limit: limit)
    }

    /// Reads a line whose command is `every` or `hourly`.
    public static func parse(_ line: CommandInput) throws -> RepeatRequest {
        guard let command = line.command else { throw TimeInputError.invalid }
        let limit = try count(line.options["c"])
        if command == .hourly {
            guard line.objectWords.isEmpty else {
                if line.objectWords.count == 1, line.objectWords[0].allSatisfy({ $0.isASCII && $0.isNumber }) {
                    throw RepeatInputError.countNeedsOption(line.objectWords[0])
                }
                throw RepeatInputError.hourlyTakesNoObject
            }
            return .hourly(limit: limit)
        }
        guard !line.object.isEmpty else { throw RepeatInputError.missingObject }
        let specification = try TimeSpecification.parse(line.object)
        if case .date = specification { throw TimeInputError.invalid }
        let input = [command.keyword, line.object] + (limit.map { ["-c", String($0)] } ?? [])
        return RepeatRequest(input: input.joined(separator: " "), object: line.object, specification: specification, limit: limit)
    }

    static func count(_ value: String?) throws -> Int? {
        guard let value else { return nil }
        guard value.allSatisfy({ $0.isASCII && $0.isNumber }), let count = Int(value),
              (1...maximumCount).contains(count) else { throw RepeatInputError.invalidCount }
        return count
    }
}

public enum RepeatInputError: Error, LocalizedError, Equatable {
    case invalidCount, missingObject, hourlyTakesNoObject, automationNotSupported
    case countNeedsOption(String)

    public var errorDescription: String? {
        switch self {
        case .invalidCount: return "-c には1〜\(RepeatRequest.maximumCount)の回数を指定してください（例: every 30m -c 3）。"
        case .missingObject: return "every の後に 30m・12:00・:00 のような時間を指定してください。"
        case .automationNotSupported: return "オートメーションの繰り返しはまだ使えません。every には 30m・12:00・:00 のような時間を指定してください。"
        case .hourlyTakesNoObject: return "hourly には回数（-c 3）だけを指定できます。"
        case .countNeedsOption(let count): return "回数は -c \(count) で指定してください（例: hourly -c \(count)）。"
        }
    }
}

/// The saved state of a repeating timer: its object, the rounds finished so far and the limit.
public struct RepeatRun: Codable, Equatable {
    public var object: String
    public var specification: TimeSpecification
    /// Rounds that have ended since the timer started.
    public var count = 0
    /// Stops after this many rounds; nil repeats until stopped.
    public var limit: Int?
    /// True after the user stopped the timer.
    public var stopped = false

    public init(object: String, specification: TimeSpecification, count: Int = 0, limit: Int? = nil, stopped: Bool = false) {
        self.object = object; self.specification = specification; self.count = count; self.limit = limit; self.stopped = stopped
    }

    /// Short description used as the default label and in the progress line: 毎時, 毎時30分, 毎日12:00, 30mごと.
    public var title: String {
        switch specification {
        case .minuteOfHour(let minute): return minute == 0 ? "毎時" : "毎時\(minute)分"
        case .clock(let hour, let minute, let second): return "毎日" + Self.clockText(hour, minute, second)
        case .duration, .date: return "\(object)ごと"
        }
    }

    static func clockText(_ hour: Int, _ minute: Int, _ second: Int) -> String {
        second == 0 ? String(format: "%d:%02d", hour, minute) : String(format: "%d:%02d:%02d", hour, minute, second)
    }

    /// `2/3回目`, or `2回目` without a limit: the round now running.
    public var progress: String {
        let current = limit.map { min(count + 1, $0) } ?? count + 1
        return limit.map { "\(current)/\($0)回目" } ?? "\(current)回目"
    }

    /// Notification text for the round that just ended, which `count` already includes.
    public func notificationBody(final: Bool) -> String {
        let round = limit.map { "\(count)/\($0)回目" } ?? "\(count)回目"
        let event: String
        switch specification {
        case .minuteOfHour(0): event = "正時になりました"
        case .minuteOfHour(let minute): event = "\(minute)分になりました"
        case .clock(let hour, let minute, let second): event = "\(Self.clockText(hour, minute, second))になりました"
        case .duration, .date: event = "\(object)が終わりました"
        }
        return "\(event)（\(round)）" + (final ? " · 終了しました" : "")
    }

    /// The end of the round that starts at `date`.
    public func nextBoundary(after date: Date, calendar: Calendar = .current) throws -> Date {
        try specification.deadline(from: date, calendar: calendar)
    }

    /// When the last round ends, for the preview of a limited timer started at `now`.
    public func lastBoundary(from now: Date, calendar: Calendar = .current) throws -> Date {
        let first = try nextBoundary(after: now, calendar: calendar)
        guard let limit, limit > 1 else { return first }
        switch specification {
        case .duration(let seconds): return first.addingTimeInterval(seconds * Double(limit - 1))
        case .minuteOfHour: return calendar.date(byAdding: .hour, value: limit - 1, to: first) ?? first
        case .clock: return calendar.date(byAdding: .day, value: limit - 1, to: first) ?? first
        case .date: return first
        }
    }
}
