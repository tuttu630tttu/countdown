import Testing
import Foundation
@testable import CountdownCore

@Suite struct HourlyTimerTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return value
    }
    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    private var now: Date { date("2026-11-10T10:37:12+09:00") }

    @Test func nextHourIsStrictlyAfterTheGivenTime() {
        #expect(TimerNote.nextHour(after: now, calendar: calendar) == date("2026-11-10T11:00:00+09:00"))
        #expect(TimerNote.nextHour(after: date("2026-11-10T11:00:00+09:00"), calendar: calendar) == date("2026-11-10T12:00:00+09:00"))
        #expect(TimerNote.nextHour(after: date("2026-11-10T23:59:59+09:00"), calendar: calendar) == date("2026-11-11T00:00:00+09:00"))
    }

    @Test func startsAlignedToTheNextHour() {
        var note = TimerNote()
        note.startHourly(now: now, order: 3, calendar: calendar)
        #expect(note.repeating == RepeatRun(object: ":00", specification: .minuteOfHour(minute: 0)))
        #expect(note.input == "hourly")
        #expect(note.isRepeating)
        #expect(!note.canPause)
        #expect(note.deadline == date("2026-11-10T11:00:00+09:00"))
        #expect(note.inputOrder == 3)
    }

    @Test func keepsTheUserLabelAndFillsOnlyAnEmptyOne() {
        var empty = TimerNote()
        empty.startHourly(now: now, order: 1, calendar: calendar)
        #expect(empty.label == "毎時")
        var named = TimerNote()
        named.label = "水を飲む"
        named.startHourly(now: now, order: 1, calendar: calendar)
        #expect(named.label == "水を飲む")
    }

    @Test func repeatsEveryHourWithOneEventPerBoundary() {
        var note = TimerNote()
        note.startHourly(now: now, order: 1, calendar: calendar)
        expectFired(!note.completeIfNeeded(at: date("2026-11-10T10:59:59+09:00"), allowEffects: true, calendar: calendar))
        expectFired(note.completeIfNeeded(at: date("2026-11-10T11:00:00+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.deadline == date("2026-11-10T12:00:00+09:00"))
        expectFired(!note.completeIfNeeded(at: date("2026-11-10T11:00:01+09:00"), allowEffects: true, calendar: calendar))
        #expect(!note.isFinished(at: date("2026-11-10T11:00:01+09:00")))
    }

    @Test func sleepAndRelaunchSkipToTheNextHourWithoutEffects() throws {
        var note = TimerNote()
        note.startHourly(now: now, order: 1, calendar: calendar)
        note = try JSONDecoder().decode(TimerNote.self, from: JSONEncoder().encode(note))
        #expect(note.repeating != nil)
        expectFired(!note.completeIfNeeded(at: date("2026-11-10T14:20:00+09:00"), allowEffects: false, calendar: calendar))
        #expect(note.deadline == date("2026-11-10T15:00:00+09:00"))
    }

    @Test func countsEveryTopOfTheHourIncludingDuringSleep() throws {
        var note = TimerNote()
        note.startHourly(now: now, order: 1, calendar: calendar)
        #expect(note.repeating?.count == 0)
        expectFired(note.completeIfNeeded(at: date("2026-11-10T11:00:00+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.repeating?.count == 1)
        expectFired(!note.completeIfNeeded(at: date("2026-11-10T11:30:00+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.repeating?.count == 1)
        note = try JSONDecoder().decode(TimerNote.self, from: JSONEncoder().encode(note))
        expectFired(!note.completeIfNeeded(at: date("2026-11-10T14:20:00+09:00"), allowEffects: false, calendar: calendar))
        #expect(note.repeating?.count == 4)
        note.startHourly(now: date("2026-11-10T14:30:00+09:00"), order: 2, calendar: calendar)
        #expect(note.repeating?.count == 0)
    }

    @Test func parsesTheCountOption() throws {
        func request(_ text: String) throws -> RepeatRequest? {
            guard case .repeating(let request) = try TimerRequest.resolve(text, previous: nil, library: AutomationLibrary()) else { return nil }
            return request
        }
        #expect(try request("hourly") == RepeatRequest.hourly())
        #expect(try request(" hourly  -c 3 ") == RepeatRequest.hourly(limit: 3))
        #expect(try request("hourly -c 3")?.input == "hourly -c 3")
        #expect(try request("hourly") == RepeatRequest(input: "hourly", object: ":00", specification: .minuteOfHour(minute: 0), limit: nil))
        for text in ["hourly -c 0", "hourly -c -1", "hourly -c abc", "hourly -c ３", "hourly -c 8761", "hourly -c 1.5", "hourly -c +3"] {
            #expect(throws: RepeatInputError.invalidCount, "Unexpected acceptance: \(text)") { try request(text) }
        }
    }

    @Test func theOldCountWithoutOptionIsExplained() {
        #expect(throws: RepeatInputError.countNeedsOption("3")) {
            try TimerRequest.resolve("hourly 3", previous: nil, library: AutomationLibrary())
        }
        #expect(RepeatInputError.countNeedsOption("3").errorDescription == "回数は -c 3 で指定してください（例: hourly -c 3）。")
        #expect(throws: RepeatInputError.hourlyTakesNoObject) { try TimerRequest.resolve("hourly 30m", previous: nil, library: AutomationLibrary()) }
        #expect(throws: CommandInputError.duplicateOption(option: "-c")) {
            try TimerRequest.resolve("hourly -c 3 -c 4", previous: nil, library: AutomationLibrary())
        }
        #expect(throws: CommandInputError.unknownOption(command: "hourly", option: "-n")) {
            try TimerRequest.resolve("hourly -n 3", previous: nil, library: AutomationLibrary())
        }
    }

    @Test func stopsAfterTheGivenCountAndRepeatsIt() throws {
        var note = TimerNote()
        note.startHourly(now: now, order: 1, limit: 2, calendar: calendar)
        #expect(note.input == "hourly -c 2")
        expectFired(note.completeIfNeeded(at: date("2026-11-10T11:00:00+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.repeating?.count == 1)
        #expect(!note.isFinished(at: date("2026-11-10T11:00:00+09:00")))
        expectFired(note.completeIfNeeded(at: date("2026-11-10T12:00:00+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.repeating?.count == 2)
        #expect(note.isFinished(at: date("2026-11-10T12:00:00+09:00")))
        #expect(note.deadline == date("2026-11-10T12:00:00+09:00"))
        #expect(!note.isStopped)
        expectFired(!note.completeIfNeeded(at: date("2026-11-10T13:00:00+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.repeating?.count == 2)
        guard case .repeating(let request) = try TimerRequest.resolve("", previous: note, library: AutomationLibrary()) else {
            Issue.record("empty input did not repeat hourly -c 2"); return
        }
        #expect(request == RepeatRequest.hourly(limit: 2))
    }

    @Test func aLimitReachedDuringSleepFinishesQuietly() {
        var note = TimerNote()
        note.startHourly(now: now, order: 1, limit: 3, calendar: calendar)
        expectFired(!note.completeIfNeeded(at: date("2026-11-10T16:10:00+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.repeating?.count == 3)
        #expect(note.deadline == date("2026-11-10T13:00:00+09:00"))
        #expect(note.isFinished(at: date("2026-11-10T16:10:00+09:00")))
    }

    @Test func stoppingEndsTheRepetition() {
        var note = TimerNote()
        note.startHourly(now: now, order: 1, calendar: calendar)
        let stopAt = date("2026-11-10T10:40:00+09:00")
        note.stopAutomation(at: stopAt)
        #expect(note.isStopped)
        #expect(!note.isRepeating)
        #expect(note.isFinished(at: stopAt))
        expectFired(!note.completeIfNeeded(at: date("2026-11-10T12:00:00+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.deadline == stopAt)
    }

    @Test func normalStartClearsHourlyState() throws {
        var note = TimerNote()
        note.startHourly(now: now, order: 1, calendar: calendar)
        try note.start(input: "3m", specification: .duration(180), now: now, order: 2)
        #expect(note.repeating == nil)
        #expect(!note.isRepeating)
        #expect(!note.isStopped)
    }

    @Test func resolvesHourlyKeywordAndRepeatsFromPrevious() throws {
        let library = AutomationLibrary()
        guard case .repeating = try TimerRequest.resolve(" hourly ", previous: nil, library: library) else {
            Issue.record("hourly was not resolved"); return
        }
        var previous = TimerNote()
        previous.startHourly(now: now, order: 1, calendar: calendar)
        guard case .repeating = try TimerRequest.resolve("", previous: previous, library: library) else {
            Issue.record("empty input did not repeat hourly"); return
        }
    }

    @Test func onlyTheExactKeywordIsAccepted() throws {
        #expect(try CommandInput.parse("hourly").command == .hourly)
        #expect(try CommandInput.parse(" hourly\n").command == .hourly)
        for text in ["", "Hourly", "HOURLY", "ｈｏｕｒｌｙ", "hour", "hourlyy", "毎時", "1h"] {
            #expect(try CommandInput.parse(text).command == nil, "Unexpected: \(text)")
        }
        #expect(throws: (any Error).self) { try TimerRequest.resolve("Hourly", previous: nil, library: AutomationLibrary()) }
    }

    @Test func tabCompletesOnlyShorterPrefixes() {
        for text in ["h", "ho", "hour", "hourl", " hou"] { #expect(CommandInput.completion(for: text) == "hourly", "No completion: \(text)") }
        for text in ["", " ", "hourly", "H", "x", "1h", "hourlyy"] { #expect(CommandInput.completion(for: text) == nil, "Unexpected completion: \(text)") }
    }

    @Test func automationsCannotUseTheKeywordAsName() {
        for name in ["hourly", "Hourly", "ｈｏｕｒｌｙ", "hourly 3", "hourly abc", "every", "Every 30m"] {
            #expect(throws: AutomationError.self) {
                try AutomationDefinition(name: name, steps: [AutomationStep(label: "作業", duration: "25m")]).validate()
            }
        }
        #expect(throws: Never.self) {
            try AutomationDefinition(name: "hourly作業", steps: [AutomationStep(label: "作業", duration: "25m")]).validate()
        }
    }

    @Test func oldStateWithoutHourlyFieldStillLoads() throws {
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(TimerNote())) as? [String: Any])
        object.removeValue(forKey: "hourlyAligned")
        let note = try JSONDecoder().decode(TimerNote.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(note.hourlyAligned == nil)
        #expect(note.repeating == nil)
        #expect(!note.isRepeating)
        #expect(!note.isStopped)
    }
}

// #expect cannot call mutating methods on a captured value, so evaluate first.
private func expectFired(_ value: Bool) { #expect(value) }
