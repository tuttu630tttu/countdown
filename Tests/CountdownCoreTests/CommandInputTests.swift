import Testing
import Foundation
@testable import CountdownCore

@Suite struct CommandInputTests {
    /// A command with options, so that option parsing is checked before any built-in command uses it.
    private let sample = InputCommand(keyword: "sample", title: "テスト", options: ["c"])

    /// Parses the words after the keyword, as if `command` were registered.
    private func parse(_ words: [String], command: InputCommand) throws -> CommandInput {
        try CommandInput.parse(words: words, command: command)
    }

    @Test func inputWithoutACommandIsAllObject() throws {
        for text in ["17:45", " 3m ", "作業と休憩", "朝 の 準備", "-c 3", "Every 30m"] {
            let input = try CommandInput.parse(text)
            #expect(input.command == nil, "Unexpected command: \(text)")
            #expect(input.options.isEmpty)
            #expect(input.object == text.trimmingCharacters(in: .whitespaces), "Unexpected object: \(text)")
        }
    }

    @Test func theFirstWordSelectsABuiltInCommand() throws {
        let plain = try CommandInput.parse(" hourly ")
        #expect(plain.command == .hourly)
        #expect(plain.object == "")
        #expect(plain.objectWords.isEmpty)
        let counted = try CommandInput.parse("every   30m -c 3")
        #expect(counted.command == .every)
        #expect(counted.objectWords == ["30m"])
        #expect(counted.options == ["c": "3"])
        for text in ["Hourly", "HOURLY", "hourlyy", "ｈｏｕｒｌｙ"] {
            #expect(try CommandInput.parse(text).command == nil, "Unexpected command: \(text)")
        }
    }

    @Test func optionsMayComeBeforeOrAfterTheObject() throws {
        let before = try parse(["-c", "3", "30m"], command: sample)
        let after = try parse(["30m", "-c", "3"], command: sample)
        for input in [before, after] {
            #expect(input.options == ["c": "3"])
            #expect(input.object == "30m")
        }
        let none = try parse(["30m"], command: sample)
        #expect(none.options.isEmpty)
    }

    @Test func badOptionsAreErrors() {
        #expect(throws: CommandInputError.unknownOption(command: "sample", option: "-x")) {
            try parse(["-x", "3", "30m"], command: sample)
        }
        #expect(throws: CommandInputError.duplicateOption(option: "-c")) {
            try parse(["-c", "3", "-c", "4", "30m"], command: sample)
        }
        #expect(throws: CommandInputError.missingValue(option: "-c")) {
            try parse(["30m", "-c"], command: sample)
        }
        #expect(throws: CommandInputError.unknownOption(command: "every", option: "-x")) {
            try CommandInput.parse("every 30m -x 3")
        }
    }

    @Test func aMinusFollowedByADigitIsNotAnOption() throws {
        #expect(CommandInput.optionName("-c") == "c")
        #expect(CommandInput.optionName("-count") == "count")
        for word in ["-", "-1", "--", "c", "-ｃ"] { #expect(CommandInput.optionName(word) == nil, "Unexpected option: \(word)") }
        #expect(try parse(["-1"], command: sample).objectWords == ["-1"])
    }

    @Test func objectsResolveToAutomationsBeforeTimes() throws {
        let library = AutomationLibrary(automations: [
            AutomationDefinition(name: "朝 の 準備", steps: [AutomationStep(label: "作業", duration: "25m")])
        ])
        guard case .automation(let definition) = try TimerObject.resolve("朝 の 準備", library: library) else {
            Issue.record("automation was not resolved"); return
        }
        #expect(definition.name == "朝 の 準備")
        guard case .time(let input, let spec) = try TimerObject.resolve("3m", library: library) else {
            Issue.record("time was not resolved"); return
        }
        #expect(input == "3m")
        #expect(spec == .duration(180))
        #expect(throws: TimeInputError.invalid) { try TimerObject.resolve("そのうち", library: library) }
    }

    @Test func timerRequestsKeepTheirBehavior() throws {
        let library = AutomationLibrary(automations: [
            AutomationDefinition(name: "朝 の 準備", steps: [AutomationStep(label: "作業", duration: "25m")])
        ])
        guard case .timer(let input, _) = try TimerRequest.resolve("  17:45 ", previous: nil, library: library) else {
            Issue.record("time was not resolved"); return
        }
        #expect(input == "17:45")
        guard case .automation = try TimerRequest.resolve("朝 の 準備", previous: nil, library: library) else {
            Issue.record("automation with spaces was not resolved"); return
        }
        guard case .repeating(let request) = try TimerRequest.resolve("hourly -c 5", previous: nil, library: library) else {
            Issue.record("hourly was not resolved"); return
        }
        #expect(request == RepeatRequest.hourly(limit: 5))
        #expect(throws: RepeatInputError.invalidCount) { try TimerRequest.resolve("hourly -c -1", previous: nil, library: library) }
    }

    @Test func completionNamesOnlyBuiltInCommands() {
        #expect(CommandInput.completion(for: "hou") == "hourly")
        #expect(CommandInput.completion(for: "ev") == "every")
        #expect(CommandInput.completion(for: "hourly") == nil)
        #expect(CommandInput.completion(for: "x") == nil)
    }

    @Test func automationNamesCannotStartWithACommand() {
        #expect(CommandInput.conflictingCommand(forName: "Hourly 作業") == .hourly)
        #expect(CommandInput.conflictingCommand(forName: "every 作業") == .every)
        #expect(CommandInput.conflictingCommand(forName: "hourly作業") == nil)
        #expect(CommandInput.conflictingCommand(forName: "作業 hourly") == nil)
    }
}
