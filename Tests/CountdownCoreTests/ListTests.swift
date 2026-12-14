import Testing
import Foundation
@testable import CountdownCore

@Suite struct ListTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return value
    }
    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    private func at(_ time: String, day: Int = 10) -> Date { date("2026-11-\(day)T\(time)+09:00") }
    private var now: Date { at("10:37:12") }
    private let library = AutomationLibrary(automations: [
        AutomationDefinition(name: "時間割", steps: [AutomationStep(label: "作業", duration: "25m")]),
        AutomationDefinition(name: "朝(平日)", steps: [AutomationStep(label: "支度", duration: "30m")]),
    ])

    private func request(_ text: String) throws -> ListRequest? {
        guard case .list(let request) = try TimerRequest.resolve(text, previous: nil, library: library) else { return nil }
        return request
    }

    private func steps(_ text: String) throws -> [ListStep] { try #require(try request(text)).steps }

    private func started(_ text: String, at start: Date? = nil) throws -> TimerNote {
        var note = TimerNote()
        try note.start(list: try #require(try request(text)), now: start ?? now, order: 1, calendar: calendar)
        return note
    }

    // MARK: Input

    @Test func semicolonsMakeAList() throws {
        #expect(try steps("25m; 5m") == [
            ListStep(object: "25m", specification: .duration(1500)),
            ListStep(object: "5m", specification: .duration(300)),
        ])
        #expect(try steps("25m;5m") == steps(" 25m ; 5m ; "))
        #expect(try request(" 25m; 5m ")?.input == "25m; 5m")
        #expect(try steps("10:30; :00; 1h30m").map(\.specification) == [
            .clock(hour: 10, minute: 30, second: 0), .minuteOfHour(minute: 0), .duration(5400),
        ])
    }

    @Test func labelsComeFromTheElementOrItsGroup() throws {
        #expect(try steps("25m -l 集中; -l 休憩 5m").map(\.label) == ["集中", "休憩"])
        #expect(try steps("(25m; 5m -l 休憩) -l ポモ; 10m").map(\.label) == ["ポモ", "休憩", ""])
        #expect(try steps("((25m) -l 内; 5m) -l 外").map(\.label) == ["内", "外"])
        // A label alone also makes a one-element list.
        #expect(try steps("25m -l 集中") == [ListStep(object: "25m", specification: .duration(1500), label: "集中")])
    }

    @Test func repeatsAreElements() throws {
        #expect(try steps("5m; every 30m -c 3 -l 作業; hourly -c 2") == [
            ListStep(object: "5m", specification: .duration(300)),
            ListStep(object: "30m", specification: .duration(1800), label: "作業", rounds: 3),
            ListStep(object: ":00", specification: .minuteOfHour(minute: 0), rounds: 2),
        ])
        #expect(try steps("25m; every 5m").last?.rounds == nil)
        #expect(try steps("25m; (5m; hourly)").last?.rounds == nil)
        #expect(throws: ListInputError.endlessNotLast("5m")) { try request("every 5m; 25m") }
        #expect(throws: ListInputError.endlessNotLast(":00")) { try request("(25m; hourly); 5m") }
    }

    @Test func groupsNestThreeDeep() throws {
        #expect(try steps("(((25m)))").count == 1)
        #expect(throws: ListInputError.tooDeep) { try request("((((25m))))") }
    }

    @Test func badListsAreErrors() {
        #expect(throws: ListInputError.emptyElement) { try request("25m;;5m") }
        #expect(throws: ListInputError.emptyElement) { try request("; 5m") }
        #expect(throws: ListInputError.emptyElement) { try request("25m; ()") }
        #expect(throws: ListInputError.unbalancedParentheses) { try request("(25m; 5m") }
        #expect(throws: ListInputError.unbalancedParentheses) { try request("25m; 5m)") }
        #expect(throws: ListInputError.wordsBeforeGroup("25m")) { try request("25m (5m)") }
        #expect(throws: ListInputError.unknownGroupOption("5m")) { try request("(25m) 5m") }
        #expect(throws: ListInputError.optionNeedsCommand("-c")) { try request("25m -c 3; 5m") }
        #expect(throws: ListInputError.repeatingListNotSupported) { try request("every -c 2 (25m; 5m)") }
        #expect(throws: ListInputError.automationNotSupported("時間割")) { try request("時間割; 5m") }
        #expect(throws: RepeatInputError.automationNotSupported) { try request("every -c 2 時間割; 5m") }
        #expect(throws: CommandInputError.duplicateOption(option: "-l")) { try request("25m -l a -l b; 5m") }
        #expect(throws: CommandInputError.missingValue(option: "-l")) { try request("25m -l") }
        #expect(throws: CommandInputError.unknownOption(command: "every", option: "-n")) { try request("every 5m -n 2; 5m") }
        #expect(throws: ListInputError.labelTooLong) { try request("25m -l \(String(repeating: "a", count: 101))") }
        #expect(throws: TimeInputError.invalid) { try request("25m; そのうち") }
        #expect(throws: TimeInputError.invalid) { try request("25 m; 5m") }
    }

    @Test func automationNamesWinOverListSyntax() throws {
        guard case .automation(let definition) = try TimerRequest.resolve("朝(平日)", previous: nil, library: library) else {
            Issue.record("朝(平日) was not the automation"); return
        }
        #expect(definition.name == "朝(平日)")
        // Inputs without list syntax keep their old meaning.
        guard case .timer = try TimerRequest.resolve("25m", previous: nil, library: library) else {
            Issue.record("25m was not a timer"); return
        }
        guard case .repeating = try TimerRequest.resolve("every 30m -c 2", previous: nil, library: library) else {
            Issue.record("every 30m was not repeating"); return
        }
    }

    // MARK: Running

    @Test func elementsRunOneAfterAnother() throws {
        var note = try started("25m -l 集中; 5m -l 休憩")
        #expect(note.label == "集中")
        #expect(note.labelIsAutomatic)
        #expect(note.isRepeating)
        #expect(note.canPause)
        #expect(note.deadline == at("11:02:12"))
        #expect(note.list?.progress == "1/2")
        expectFired(!note.completeIfNeeded(at: at("11:02:11"), allowEffects: true, calendar: calendar))
        // A late tick still starts the next element from the end of the last one.
        expectFired(note.completeIfNeeded(at: at("11:02:14"), allowEffects: true, calendar: calendar))
        #expect(note.label == "休憩")
        #expect(note.list?.progress == "2/2")
        #expect(note.deadline == at("11:07:12"))
        expectFired(note.completeIfNeeded(at: at("11:07:12"), allowEffects: true, calendar: calendar))
        #expect(note.isFinished(at: at("11:07:12")))
        #expect(!note.isStopped)
        expectFired(!note.completeIfNeeded(at: at("12:00:00"), allowEffects: true, calendar: calendar))
        #expect(note.deadline == at("11:07:12"))
    }

    @Test func unlabelledListsKeepTheUserLabel() throws {
        var note = TimerNote()
        note.label = "勉強"
        try note.start(list: try #require(try request("25m; 5m")), now: now, order: 1, calendar: calendar)
        #expect(!note.labelIsAutomatic)
        _ = note.completeIfNeeded(at: at("11:02:12"), allowEffects: true, calendar: calendar)
        #expect(note.label == "勉強")
    }

    @Test func timesAreTheNextOneAfterThePreviousEnd() throws {
        var note = try started("23:50; 0:15", at: at("23:00:00"))
        #expect(note.deadline == at("23:50:00"))
        expectFired(note.completeIfNeeded(at: at("23:50:00"), allowEffects: true, calendar: calendar))
        #expect(note.deadline == at("00:15:00", day: 11))

        var mixed = try started("30m; :00; 10:30", at: at("09:45:00"))
        _ = mixed.completeIfNeeded(at: at("10:15:00"), allowEffects: true, calendar: calendar)
        #expect(mixed.deadline == at("11:00:00"))
        _ = mixed.completeIfNeeded(at: at("11:00:00"), allowEffects: true, calendar: calendar)
        #expect(mixed.deadline == at("10:30:00", day: 11))
    }

    @Test func aListStartingWithATimeStartsFromTodaysPlan() throws {
        // 8:50 has passed, so the list starts on its second element, still counted from 8:50.
        let note = try started("8:50 -l 1限; 30m -l 休憩; 10:30 -l 2限", at: at("09:00:00"))
        #expect(note.label == "休憩")
        #expect(note.deadline == at("09:20:00"))
        #expect(note.list?.progress == "2/3")
        // When today's plan is over, it runs as the next day's, like Enter after it ended.
        let tomorrow = try started("8:50; 10:30", at: at("11:00:00"))
        #expect(tomorrow.deadline == at("08:50:00", day: 11))
        #expect(tomorrow.list?.progress == "1/2")
        // A list that starts with a duration always starts now.
        #expect(try started("30m; 8:50", at: at("11:00:00")).deadline == at("11:30:00"))
    }

    @Test func repeatsInAListCountTheirRounds() throws {
        var note = try started("5m -l 準備; every 30m -c 2 -l 作業; 10m")
        #expect(note.list?.progress == "1/4")
        _ = note.completeIfNeeded(at: at("10:42:12"), allowEffects: true, calendar: calendar)
        #expect(note.label == "作業")
        #expect(note.deadline == at("11:12:12"))
        _ = note.completeIfNeeded(at: at("11:12:12"), allowEffects: true, calendar: calendar)
        #expect(note.list?.progress == "3/4")
        #expect(note.deadline == at("11:42:12"))
        _ = note.completeIfNeeded(at: at("11:42:12"), allowEffects: true, calendar: calendar)
        #expect(note.label == "")
        #expect(note.deadline == at("11:52:12"))
        let run = ListRun(try #require(try request("5m; every 30m -c 2; 10m")))
        #expect(try run.lastDeadline(from: now, calendar: calendar) == at("11:52:12"))
    }

    @Test func anEndlessLastElementKeepsGoing() throws {
        var note = try started("10m; every 30m")
        #expect(note.list?.total == nil)
        #expect(try note.list?.lastDeadline(from: now, calendar: calendar) == nil)
        _ = note.completeIfNeeded(at: at("10:47:12"), allowEffects: true, calendar: calendar)
        #expect(note.list?.progress == "2回目")
        // Sleep: rounds are skipped arithmetically and nothing fires.
        expectFired(!note.completeIfNeeded(at: at("20:00:00"), allowEffects: false, calendar: calendar))
        #expect(note.deadline == at("20:17:12"))
        #expect(note.list?.progress == "20回目")
        note.stopAutomation(at: at("20:01:00"))
        #expect(note.isStopped)
        #expect(!note.isRepeating)
    }

    @Test func sleepPastTheEndFinishesQuietly() throws {
        var note = try started("25m; every 5m -c 3")
        expectFired(!note.completeIfNeeded(at: at("15:00:00"), allowEffects: true, calendar: calendar))
        #expect(note.deadline == at("11:17:12"))
        #expect(note.isFinished(at: at("15:00:00")))
        #expect(note.list?.progress == "4/4")
    }

    @Test func pausingDelaysTheRestOfTheList() throws {
        var note = try started("10m; 5m")
        note.pause(at: at("10:40:12"))
        note.resume(at: at("10:50:12"))
        #expect(note.deadline == at("10:57:12"))
        _ = note.completeIfNeeded(at: at("10:57:12"), allowEffects: true, calendar: calendar)
        #expect(note.deadline == at("11:02:12"))
    }

    @Test func emptyEnterRunsTheListAgain() throws {
        var note = try started("25m -l 集中; 5m")
        _ = note.completeIfNeeded(at: at("11:30:00"), allowEffects: true, calendar: calendar)
        guard case .list(let again) = try TimerRequest.resolve("", previous: note, library: library) else {
            Issue.record("Empty Enter did not repeat the list"); return
        }
        #expect(again.input == "25m -l 集中; 5m")
        try note.start(list: again, now: at("12:00:00"), order: 2, calendar: calendar)
        #expect(note.list?.progress == "1/2")
        #expect(note.label == "集中")
        try note.start(input: "3m", specification: .duration(180), now: at("12:01:00"), order: 3)
        #expect(note.list == nil)
    }

    // MARK: Saving

    @Test func aRunningListSurvivesSaveAndLoad() throws {
        var note = try started("25m -l 集中; every 5m -c 2")
        _ = note.completeIfNeeded(at: at("11:02:12"), allowEffects: true, calendar: calendar)
        let restored = try JSONDecoder().decode(TimerNote.self, from: JSONEncoder().encode(note))
        #expect(restored.list == note.list)
        #expect(restored.deadline == note.deadline)
        let old = Data(#"{"id":"9F3C8D4E-1C1B-4B1E-9F0A-3C2E5D6A7B8C","label":"","completionHandled":false,"inputOrder":1,"appearance":{"color":"yellow","opacity":0.7,"floating":true}}"#.utf8)
        #expect(try JSONDecoder().decode(TimerNote.self, from: old).list == nil)
    }
}

private func expectFired(_ value: Bool) { #expect(value) }
