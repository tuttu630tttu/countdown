import Foundation

/// How a time such as `2h/4` or `17:00/30m` is cut into pieces.
public enum SplitRule: Codable, Equatable {
    /// `/4`: this many equal pieces.
    case count(Int)
    /// `/30m`: pieces of this length.
    case length(TimeInterval)
}

/// `2h/4`, `2h/30m`, `17:00/4`, `17:00/30m`: one time cut into pieces that each end with a notice.
///
/// - A number alone after `/` makes that many equal pieces; a length (`30m`) makes pieces of that length.
/// - Before `/` comes a length with a unit (`2h`) or a clock time with a colon (`17:00`, `:00`).
///   Colonless times such as `12/4` are left for dates.
/// - A length cut by a length puts the remainder last (`2h/50m` = 50m, 50m, 20m).
///   A clock time cut by a length puts it first, so the cuts fall on round times counted back from the end
///   (`17:00/30m` from 15:47 = until 16:00, then every 30m).
/// - A clock time is cut when its piece starts, because only then is the whole length known.
public enum SplitInput {
    public static let maximumPieces = 100
    public static let minimumPiece: TimeInterval = 1

    /// True when `text` is meant as a split, so it is read as a list.
    static func looksLikeSplit(_ text: String) -> Bool { text.contains("/") }

    /// The list elements for `object`, such as `2h/4`, with `label` on each.
    static func steps(_ object: String, label: String) throws -> [ListStep] {
        let pieces = object.split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard pieces.count == 2, !pieces[0].isEmpty, !pieces[1].isEmpty else { throw SplitInputError.invalid }
        let whole = try TimeSpecification.parse(pieces[0])
        let rule = try self.rule(pieces[1])
        switch whole {
        case .duration(let total):
            return try durationSteps(object: object, total: total, rule: rule, label: label)
        case .clock, .minuteOfHour:
            guard pieces[0].contains(":") else { throw SplitInputError.colonlessClock(pieces[0]) }
            if case .length(let length) = rule, length < minimumPiece { throw SplitInputError.pieceTooShort }
            let rounds: Int
            if case .count(let count) = rule { rounds = count } else { rounds = 1 }
            return [ListStep(object: object, specification: whole, label: label, rounds: rounds, split: rule)]
        case .date:
            throw SplitInputError.invalid
        }
    }

    static func rule(_ text: String) throws -> SplitRule {
        if text.utf8.allSatisfy({ (48...57).contains($0) }) {
            guard let count = Int(text), (2...maximumPieces).contains(count) else { throw SplitInputError.badCount }
            return .count(count)
        }
        guard case .duration(let length) = try? TimeSpecification.parse(text) else { throw SplitInputError.badLength(text) }
        return .length(length)
    }

    static func durationSteps(object: String, total: TimeInterval, rule: SplitRule, label: String) throws -> [ListStep] {
        switch rule {
        case .count(let count):
            let piece = total / Double(count)
            guard piece >= minimumPiece else { throw SplitInputError.pieceTooShort }
            return [ListStep(object: object, specification: .duration(piece), label: label, rounds: count)]
        case .length(let length):
            guard length < total else { throw SplitInputError.lengthNotShorter }
            guard length >= minimumPiece else { throw SplitInputError.pieceTooShort }
            let whole = Int(total / length)
            let remainder = total - Double(whole) * length
            guard whole + (remainder > 0 ? 1 : 0) <= maximumPieces else { throw SplitInputError.tooManyPieces }
            var steps = [ListStep(object: object, specification: .duration(length), label: label, rounds: whole)]
            if remainder > 0 { steps.append(ListStep(object: object, specification: .duration(remainder), label: label)) }
            return steps
        }
    }

    /// The pieces of `step`, a clock time with a rule, when it starts at `begin`.
    static func resolve(_ step: ListStep, from begin: Date, calendar: Calendar) throws -> [ListStep] {
        guard let rule = step.split else { return [step] }
        let end = try step.specification.deadline(from: begin, calendar: calendar)
        let total = end.timeIntervalSince(begin)
        func piece(_ seconds: TimeInterval, rounds: Int = 1) -> ListStep {
            ListStep(object: step.object, specification: .duration(seconds), label: step.label, rounds: rounds)
        }
        switch rule {
        case .count(let count):
            // Less than a second each: run the whole time as one piece.
            guard total / Double(count) >= minimumPiece else { return [piece(total)] }
            return [piece(total / Double(count), rounds: count)]
        case .length(let length):
            let whole = min(Int(total / length), maximumPieces)
            let remainder = total - Double(whole) * length
            guard whole > 0 else { return [piece(total)] }
            // A remainder under a second goes into the first piece rather than ending at once.
            if remainder < minimumPiece {
                return [piece(length + remainder)] + (whole > 1 ? [piece(length, rounds: whole - 1)] : [])
            }
            return [piece(remainder), piece(length, rounds: whole)]
        }
    }
}

public enum SplitInputError: Error, LocalizedError, Equatable {
    case invalid, badCount, pieceTooShort, lengthNotShorter, tooManyPieces
    case badLength(String)
    case colonlessClock(String)

    public var errorDescription: String? {
        switch self {
        case .invalid: return "区切りは 2h/4・2h/30m・17:00/4 のように書いてください。"
        case .badCount: return "/ の後の数は2〜\(SplitInput.maximumPieces)にしてください。"
        case .pieceTooShort: return "1区間は1秒以上にしてください。"
        case .lengthNotShorter: return "/ の後の長さは全体より短くしてください。"
        case .tooManyPieces: return "区切りは\(SplitInput.maximumPieces)個までです。"
        case .badLength(let text): return "/ の後は 4 のような数か 30m のような長さにしてください（\(text)）。"
        case .colonlessClock(let text): return "/ で区切る時刻はコロン付きで書いてください（\(text) → 例: 17:00/4）。"
        }
    }
}
