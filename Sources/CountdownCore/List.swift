import Foundation

/// One element of a list after its groups are flattened: a time that runs once,
/// or `every`/`hourly` that runs the same time for several rounds.
public struct ListStep: Codable, Equatable {
    /// The time as typed, such as `25m`, `10:30` or `:00`.
    public var object: String
    public var specification: TimeSpecification
    /// From `-l`, or from the enclosing group's `-l`. Empty when none was given.
    public var label: String
    /// Rounds this element runs: 1 for a plain time, N for `every -c N`, nil for `every` without `-c` (only last).
    public var rounds: Int?
    /// For a clock time cut with `/` (`17:00/4`): how to cut it once the element starts.
    /// The run then replaces this element with its pieces. Nil for everything else.
    public var split: SplitRule?

    public init(object: String, specification: TimeSpecification, label: String = "", rounds: Int? = 1,
                split: SplitRule? = nil) {
        self.object = object; self.specification = specification; self.label = label; self.rounds = rounds
        self.split = split
    }
}

/// A line such as `25m -l 集中; 5m -l 休憩` that runs its elements one after another.
///
/// - `;` separates elements and `( )` groups them, as in a shell. Groups nest at most three deep.
/// - `-l ラベル` labels an element or a group; an element without its own label takes its group's.
/// - An element is a time (`25m`, `10:30`, `:00`), a time cut with `/` (`2h/4`, see `SplitInput`),
///   or `every`/`hourly` with a time.
///   `every` without `-c` never ends, so it may only be the last element.
/// - Each element starts when the one before it ends, so a time means the next such time after that end.
public struct ListRequest: Equatable {
    /// The input as typed, trimmed. An empty Enter runs it again from the start.
    public var input: String
    public var steps: [ListStep]

    public init(input: String, steps: [ListStep]) { self.input = input; self.steps = steps }

    public static let maximumDepth = 3
    public static let maximumLabelLength = 100

    /// True when `text` uses list syntax: `;`, `( )`, a `-l` label, or `/` that cuts a time (`2h/4`).
    /// Saved automation names are looked up before this, so a name containing these characters still works.
    public static func looksLikeList(_ text: String) -> Bool {
        text.contains(where: { ";()".contains($0) }) || SplitInput.looksLikeSplit(text)
            || text.split(whereSeparator: { $0.isWhitespace }).contains("-l")
    }

    public static func parse(_ raw: String, library: AutomationLibrary = AutomationLibrary()) throws -> ListRequest {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var parser = Parser(tokens: tokenize(input), library: library)
        let steps = try parser.list(depth: 0, label: "")
        guard parser.index == parser.tokens.count else { throw ListInputError.unbalancedParentheses }
        guard !steps.isEmpty else { throw ListInputError.emptyElement }
        if let open = steps.dropLast().first(where: { $0.rounds == nil }) {
            throw ListInputError.endlessNotLast(open.object)
        }
        return ListRequest(input: input, steps: steps)
    }

    enum Token: Equatable { case word(String), separator, open, close }

    static func tokenize(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var word = ""
        func flush() { if !word.isEmpty { tokens.append(.word(word)); word = "" } }
        for character in text {
            switch character {
            case ";": flush(); tokens.append(.separator)
            case "(": flush(); tokens.append(.open)
            case ")": flush(); tokens.append(.close)
            case _ where character.isWhitespace: flush()
            default: word.append(character)
            }
        }
        flush()
        return tokens
    }

    struct Parser {
        let tokens: [Token]
        let library: AutomationLibrary
        var index = 0

        init(tokens: [Token], library: AutomationLibrary) { self.tokens = tokens; self.library = library }

        /// Elements separated by `;` until `)` or the end. A trailing `;` is allowed.
        mutating func list(depth: Int, label: String) throws -> [ListStep] {
            var steps: [ListStep] = []
            while index < tokens.count, tokens[index] != .close {
                steps += try element(depth: depth, label: label)
                guard index < tokens.count, tokens[index] == .separator else { break }
                index += 1
            }
            return steps
        }

        mutating func element(depth: Int, label: String) throws -> [ListStep] {
            var words: [String] = []
            while index < tokens.count, case .word(let word) = tokens[index] { words.append(word); index += 1 }
            if index < tokens.count, tokens[index] == .open {
                guard words.isEmpty else {
                    if let first = words.first, InputCommand.named(first) != nil { throw ListInputError.repeatingListNotSupported }
                    throw ListInputError.wordsBeforeGroup(words.joined(separator: " "))
                }
                guard depth < ListRequest.maximumDepth else { throw ListInputError.tooDeep }
                index += 1
                let start = index
                // Read the group's own options first, so its label reaches the elements inside.
                var probe = self
                try probe.skipGroup()
                var options: [String] = []
                while probe.index < tokens.count, case .word(let word) = tokens[probe.index] { options.append(word); probe.index += 1 }
                let (groupLabel, rest) = try ListRequest.label(in: options)
                if let word = rest.first { throw ListInputError.unknownGroupOption(word) }
                index = start
                let steps = try list(depth: depth + 1, label: groupLabel ?? label)
                guard index < tokens.count, tokens[index] == .close else { throw ListInputError.unbalancedParentheses }
                guard !steps.isEmpty else { throw ListInputError.emptyElement }
                index = probe.index
                return steps
            }
            guard !words.isEmpty else {
                if index < tokens.count, tokens[index] == .close, depth == 0 { throw ListInputError.unbalancedParentheses }
                throw ListInputError.emptyElement
            }
            return try step(words, label: label)
        }

        /// Moves past the `)` that closes the group whose `(` was just read.
        mutating func skipGroup() throws {
            var open = 1
            while index < tokens.count {
                switch tokens[index] {
                case .open: open += 1
                case .close: open -= 1
                default: break
                }
                index += 1
                if open == 0 { return }
            }
            throw ListInputError.unbalancedParentheses
        }

        func step(_ words: [String], label inherited: String) throws -> [ListStep] {
            let (own, rest) = try ListRequest.label(in: words)
            let label = own ?? inherited
            guard let first = rest.first else { throw ListInputError.emptyElement }
            if let command = InputCommand.named(first) {
                let line = try CommandInput.parse(words: Array(rest.dropFirst()), command: command)
                if library.named(line.object) != nil { throw RepeatInputError.automationNotSupported }
                let request = try RepeatRequest.parse(line)
                return [ListStep(object: request.object, specification: request.specification, label: label, rounds: request.limit)]
            }
            if let option = rest.first(where: { CommandInput.optionName($0) != nil }) {
                throw ListInputError.optionNeedsCommand(option)
            }
            let object = rest.joined(separator: " ")
            if library.named(object) != nil { throw ListInputError.automationNotSupported(object) }
            if SplitInput.looksLikeSplit(object) { return try SplitInput.steps(object, label: label) }
            let specification = try TimeSpecification.parse(object)
            if case .date = specification { throw TimeInputError.invalid }
            return [ListStep(object: object, specification: specification, label: label)]
        }
    }

    /// Takes `-l value` out of `words`.
    static func label(in words: [String]) throws -> (String?, [String]) {
        var label: String?
        var rest: [String] = []
        var index = 0
        while index < words.count {
            guard words[index] == "-l" else { rest.append(words[index]); index += 1; continue }
            guard label == nil else { throw CommandInputError.duplicateOption(option: "-l") }
            guard index + 1 < words.count else { throw CommandInputError.missingValue(option: "-l") }
            label = words[index + 1]
            guard label!.count <= maximumLabelLength else { throw ListInputError.labelTooLong }
            index += 2
        }
        return (label, rest)
    }
}

public enum ListInputError: Error, LocalizedError, Equatable {
    case emptyElement, unbalancedParentheses, tooDeep, labelTooLong, repeatingListNotSupported
    case endlessNotLast(String)
    case optionNeedsCommand(String)
    case unknownGroupOption(String)
    case wordsBeforeGroup(String)
    case automationNotSupported(String)

    public var errorDescription: String? {
        switch self {
        case .emptyElement: return "; の間に時間がありません（例: 25m; 5m）。"
        case .unbalancedParentheses: return "( と ) の数が合っていません。"
        case .tooDeep: return "( ) の入れ子は\(ListRequest.maximumDepth)段までです。"
        case .labelTooLong: return "ラベルは\(ListRequest.maximumLabelLength)文字以内にしてください。"
        case .repeatingListNotSupported: return "every でリストを繰り返すのはまだ使えません。"
        case .endlessNotLast(let object): return "-c のない every \(object) は終わらないので、リストの最後にだけ置けます。"
        case .optionNeedsCommand(let option): return "\(option) は every・hourly に付けてください（時間に付けられるのは -l だけです）。"
        case .unknownGroupOption(let word): return "( ) の後には -l ラベルだけを書けます（\(word)）。"
        case .wordsBeforeGroup(let words): return "「\(words)」の後に ( ) は書けません。; で区切ってください。"
        case .automationNotSupported(let name): return "リストの中ではオートメーション（\(name)）はまだ使えません。"
        }
    }
}

/// The saved state of a running list: its elements and where it is.
public struct ListRun: Codable, Equatable {
    public var input: String
    public var steps: [ListStep]
    /// The element now running.
    public var index = 0
    /// Rounds of the current element that have ended.
    public var round = 0
    /// True after the user stopped the list.
    public var stopped = false

    public init(input: String, steps: [ListStep], index: Int = 0, round: Int = 0, stopped: Bool = false) {
        self.input = input; self.steps = steps; self.index = index; self.round = round; self.stopped = stopped
    }

    public init(_ request: ListRequest) { self.init(input: request.input, steps: request.steps) }

    public var current: ListStep { steps[index] }

    /// True when some element has a label: then the list sets the note's label for each element.
    public var ownsLabel: Bool { steps.contains { !$0.label.isEmpty } }

    /// Rounds in the whole list, or nil when the last element never ends.
    public var total: Int? {
        steps.reduce(Optional(0)) { sum, step in sum.flatMap { total in step.rounds.map { total + $0 } } }
    }

    /// The round now running, counted over the whole list from 1.
    public var position: Int {
        steps[..<index].reduce(0) { $0 + ($1.rounds ?? 0) } + min(round, (current.rounds ?? Int.max) - 1) + 1
    }

    /// What the progress line calls this run: the input itself for a lone split such as `2h/4`, otherwise リスト.
    public var title: String {
        let lone = !input.contains(where: { ";()".contains($0) }) && Set(steps.map(\.object)).count == 1
        return lone && SplitInput.looksLikeSplit(steps[0].object) ? steps[0].object : "リスト"
    }

    /// Replaces the current element, when it is a clock time cut with `/`, with its pieces from `begin`.
    mutating func resolveSplit(from begin: Date, calendar: Calendar) throws {
        guard current.split != nil, round == 0 else { return }
        steps.replaceSubrange(index...index, with: try SplitInput.resolve(current, from: begin, calendar: calendar))
    }

    /// `2/5`, or `6回目` when the last element never ends.
    public var progress: String { total.map { "\(position)/\($0)" } ?? "\(position)回目" }

    /// Steps past the round that just ended. Returns false at the end of the list, which stays on the last round.
    mutating func moveToNextRound() -> Bool {
        if let rounds = current.rounds, round + 1 >= rounds {
            guard index + 1 < steps.count else { round = rounds - 1; return false }
            index += 1
            round = 0
            return true
        }
        round += 1
        return true
    }

    /// Moves past the current round, which ended at `end`, and any later rounds that ended by `now`.
    /// Returns the next deadline and the rounds passed (including the one ending at `end`),
    /// or the last ended deadline with `finished` when the list has run out.
    mutating func catchUp(from end: Date, now: Date, calendar: Calendar) throws -> (deadline: Date, passed: Int, finished: Bool) {
        var last = end
        var passed = 1
        while true {
            guard moveToNextRound() else { return (last, passed, true) }
            try resolveSplit(from: last, calendar: calendar)
            if case .duration(let seconds) = current.specification, seconds > 0 {
                let remaining = current.rounds.map { $0 - round } ?? Int.max
                let ended = Int(min(max(0, now.timeIntervalSince(last) / seconds), Double(Int.max / 2)))
                if ended > 0 {
                    // Rounds passed during sleep, without stepping through them one by one.
                    let taken = min(ended, remaining)
                    passed += taken
                    last = last.addingTimeInterval(seconds * Double(taken))
                    round += taken - 1
                    continue
                }
            }
            let next = try current.specification.deadline(from: last, calendar: calendar)
            if next > now { return (next, passed, false) }
            passed += 1
            last = next
        }
    }

    /// The first deadline when the list starts at `now`. A list that starts with a time counts from today,
    /// like an automation, and starts with the first element that has not ended yet.
    /// When every element of today's plan has ended, it starts from the next such time, usually tomorrow,
    /// as running the list again after it ended would.
    public mutating func start(at now: Date, calendar: Calendar = .current) throws -> Date {
        index = 0
        round = 0
        stopped = false
        let original = steps
        var begin = now
        if current.split != nil { try resolveSplit(from: now, calendar: calendar) }
        else if case .clock = current.specification { begin = calendar.startOfDay(for: now).addingTimeInterval(-1) }
        let first = try current.specification.deadline(from: begin, calendar: calendar)
        if first > now { return first }
        let result = try catchUp(from: first, now: now, calendar: calendar)
        guard result.finished else { return result.deadline }
        steps = original
        index = 0
        round = 0
        try resolveSplit(from: now, calendar: calendar)
        return try current.specification.deadline(from: now, calendar: calendar)
    }

    /// When the whole list ends if it starts at `now`, or nil when its last element never ends.
    public func lastDeadline(from now: Date, calendar: Calendar = .current) throws -> Date? {
        guard total != nil else { return nil }
        var run = self
        var last = try run.start(at: now, calendar: calendar)
        while run.moveToNextRound() {
            try run.resolveSplit(from: last, calendar: calendar)
            if case .duration(let seconds) = run.current.specification, let rounds = run.current.rounds {
                last = last.addingTimeInterval(seconds * Double(rounds - run.round))
                run.round = rounds - 1
            } else {
                last = try run.current.specification.deadline(from: last, calendar: calendar)
            }
        }
        return last
    }
}
