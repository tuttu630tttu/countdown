import Foundation

/// `newyear`: counts down to the next January 1, 0:00, then celebrates on the whole screen.
/// `newyear 15s` is a rehearsal: the same show at the end of the given time.
public struct NewYearRequest: Equatable {
    /// The canonical input, saved so that an empty Enter repeats it.
    public var input: String
    public var specification: TimeSpecification
    /// The year being welcomed.
    public var year: Int

    /// The last seconds that are counted on the whole screen.
    public static let countdownSeconds = 10

    public static func parse(_ line: CommandInput, now: Date = Date(), timeZone: TimeZone = .current) throws -> NewYearRequest {
        guard line.command == .newyear else { throw TimeInputError.invalid }
        let next = try nextNewYear(after: now, timeZone: timeZone)
        guard !line.object.isEmpty else {
            return NewYearRequest(input: InputCommand.newyear.keyword, specification: .date(next.date), year: next.year)
        }
        guard let specification = try? TimeSpecification.parse(line.object) else { throw NewYearInputError.invalidRehearsal }
        return NewYearRequest(input: "\(InputCommand.newyear.keyword) \(line.object)", specification: specification, year: next.year)
    }

    /// Always the Gregorian January 1, also when the Mac uses the Japanese calendar.
    static func nextNewYear(after now: Date, timeZone: TimeZone) throws -> (date: Date, year: Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let year = calendar.component(.year, from: now) + 1
        guard let date = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) else { throw TimeInputError.invalid }
        return (date, year)
    }

    static func label(year: Int) -> String { "\(year)年まで" }
}

public enum NewYearInputError: Error, LocalizedError, Equatable {
    case invalidRehearsal

    public var errorDescription: String? {
        "newyear だけで次の1月1日0:00まで数えます。リハーサルは newyear 15s のように時間を付けてください。"
    }
}
