import Testing
import Foundation
@testable import CountdownCore

@Suite struct EveryTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return value
    }
    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    private var now: Date { date("2026-11-10T10:37:12+09:00") }

    private func request(_ text: String, library: AutomationLibrary = AutomationLibrary()) throws -> RepeatRequest? {
        guard case .repeating(let request) = try TimerRequest.resolve(text, previous: nil, library: library) else { return nil }
        return request
    }

    private func started(_ text: String) throws -> TimerNote {
        var note = TimerNote()
        try note.start(repeating: try #require(try request(text)), now: now, order: 1, calendar: calendar)
        return note
    }

    // MARK: Input

    @Test func minuteOfHourIsAnObject() throws {
        #expect(try TimeSpecification.parse(":00") == .minuteOfHour(minute: 0))
        #expect(try TimeSpecification.parse(" :30 ") == .minuteOfHour(minute: 30))
        for text in [":", ":5", ":60", ":000", "::00", ":ab", ":３０", ":-1"] {
            #expect(throws: TimeInputError.invalid, "Unexpected acceptance: \(text)") { try TimeSpecification.parse(text) }
        }
        #expect(try TimeSpecification.minuteOfHour(minute: 0).deadline(from: now, calendar: calendar) == date("2026-11-10T11:00:00+09:00"))
        #expect(try TimeSpecification.minuteOfHour(minute: 30).deadline(from: now, calendar: calendar) == date("2026-11-10T11:30:00+09:00"))
        #expect(try TimeSpecification.minuteOfHour(minute: 40).deadline(from: now, calendar: calendar) == date("2026-11-10T10:40:00+09:00"))
        #expect(!TimeSpecification.minuteOfHour(minute: 0).canPause)
        // Without every, :00 runs once like any other time.
        guard case .timer(let input, let spec) = try TimerRequest.resolve(":00", previous: nil, library: AutomationLibrary()) else {
            Issue.record(":00 was not a timer"); return
        }
        #expect(input == ":00")
        #expect(spec == .minuteOfHour(minute: 0))
    }

    @Test func everyReadsItsObjectAndCount() throws {
        #expect(try request("every 30m") == RepeatRequest(input: "every 30m", object: "30m", specification: .duration(1800), limit: nil))
        let before = try request("every -c 3 30m")
        let after = try request(" every  30m -c 3 ")
        #expect(before == after)
        #expect(after?.input == "every 30m -c 3")
        #expect(after?.limit == 3)
        #expect(try request("every 12:00")?.specification == .clock(hour: 12, minute: 0, second: 0))
        #expect(try request("every :00")?.specification == .minuteOfHour(minute: 0))
    }

    @Test func badEveryInputIsAnError() {
        let library = AutomationLibrary(automations: [
            AutomationDefinition(name: "時間割", steps: [AutomationStep(label: "作業", duration: "25m")])
        ])
        #expect(throws: RepeatInputError.missingObject) { try request("every") }
        #expect(throws: RepeatInputError.missingObject) { try request("every -c 3") }
        #expect(throws: TimeInputError.invalid) { try request("every そのうち") }
        #expect(throws: TimeInputError.invalid) { try request("every 30m 3") }
        #expect(throws: RepeatInputError.automationNotSupported) { try request("every 時間割", library: library) }
        #expect(throws: RepeatInputError.invalidCount) { try request("every 30m -c 0") }
        #expect(throws: CommandInputError.duplicateOption(option: "-c")) { try request("every 30m -c 3 -c 4") }
        #expect(throws: CommandInputError.unknownOption(command: "every", option: "-n")) { try request("every 30m -n 3") }
        #expect(throws: CommandInputError.missingValue(option: "-c")) { try request("every 30m -c") }
    }

    // MARK: Rounds

    @Test func relativeTimeRepeatsFromTheEndOfTheLastRound() throws {
        var note = try started("every 30m")
        #expect(note.label == "30mごと")
        #expect(note.deadline == date("2026-11-10T11:07:12+09:00"))
        #expect(note.repeating?.progress == "1回目")
        expectFired(!note.completeIfNeeded(at: date("2026-11-10T11:07:11+09:00"), allowEffects: true, calendar: calendar))
        expectFired(note.completeIfNeeded(at: date("2026-11-10T11:07:12+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.repeating?.count == 1)
        #expect(note.repeating?.progress == "2回目")
        #expect(note.deadline == date("2026-11-10T11:37:12+09:00"))
        #expect(note.repeating?.notificationBody(final: false) == "30mが終わりました（1回目）")
        // A late tick keeps the rhythm instead of starting from the tick.
        expectFired(note.completeIfNeeded(at: date("2026-11-10T11:37:14+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.deadline == date("2026-11-10T12:07:12+09:00"))
    }

    @Test func stopsAfterTheCountAndShowsTheRound() throws {
        var note = try started("every 30m -c 2")
        #expect(note.repeating?.progress == "1/2回目")
        expectFired(note.completeIfNeeded(at: date("2026-11-10T11:07:12+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.repeating?.progress == "2/2回目")
        #expect(!note.isFinished(at: date("2026-11-10T11:07:12+09:00")))
        expectFired(note.completeIfNeeded(at: date("2026-11-10T11:37:12+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.repeating?.count == 2)
        #expect(note.repeating?.notificationBody(final: true) == "30mが終わりました（2/2回目） · 終了しました")
        #expect(note.isFinished(at: date("2026-11-10T11:37:12+09:00")))
        #expect(!note.isStopped)
        expectFired(!note.completeIfNeeded(at: date("2026-11-10T12:07:12+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.deadline == date("2026-11-10T11:37:12+09:00"))
    }

    @Test func sleepSkipsEndedRoundsWithoutEffects() throws {
        var note = try started("every 30m")
        expectFired(!note.completeIfNeeded(at: date("2026-11-10T13:00:00+09:00"), allowEffects: false, calendar: calendar))
        #expect(note.repeating?.count == 4)
        #expect(note.deadline == date("2026-11-10T13:07:12+09:00"))

        var limited = try started("every 30m -c 3")
        expectFired(!limited.completeIfNeeded(at: date("2026-11-10T16:00:00+09:00"), allowEffects: true, calendar: calendar))
        #expect(limited.repeating?.count == 3)
        #expect(limited.deadline == date("2026-11-10T12:07:12+09:00"))
        #expect(limited.isFinished(at: date("2026-11-10T16:00:00+09:00")))
    }

    @Test func clockTimesMoveToTheNextDay() throws {
        var note = try started("every 12:00")
        #expect(note.label == "毎日12:00")
        #expect(note.deadline == date("2026-11-10T12:00:00+09:00"))
        expectFired(note.completeIfNeeded(at: date("2026-11-10T12:00:00+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.deadline == date("2026-11-11T12:00:00+09:00"))
        #expect(note.repeating?.notificationBody(final: false) == "12:00になりました（1回目）")
    }

    @Test func minuteOfHourRepeatsEveryHour() throws {
        var note = try started("every :30")
        #expect(note.label == "毎時30分")
        #expect(note.deadline == date("2026-11-10T11:30:00+09:00"))
        expectFired(note.completeIfNeeded(at: date("2026-11-10T11:30:00+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.deadline == date("2026-11-10T12:30:00+09:00"))
        #expect(note.repeating?.notificationBody(final: false) == "30分になりました（1回目）")
        let hourly = try started("every :00")
        #expect(hourly.label == "毎時")
        let reached = RepeatRun(object: ":00", specification: .minuteOfHour(minute: 0), count: 2, limit: 3)
        #expect(reached.notificationBody(final: false) == "正時になりました（2/3回目）")
    }

    @Test func lastBoundaryPreviewsTheEnd() throws {
        let run = RepeatRun(object: "30m", specification: .duration(1800), limit: 3)
        #expect(try run.lastBoundary(from: now, calendar: calendar) == date("2026-11-10T12:07:12+09:00"))
        let hourly = RepeatRun(object: ":00", specification: .minuteOfHour(minute: 0), limit: 3)
        #expect(try hourly.lastBoundary(from: now, calendar: calendar) == date("2026-11-10T13:00:00+09:00"))
        let daily = RepeatRun(object: "12:00", specification: .clock(hour: 12, minute: 0, second: 0), limit: 2)
        #expect(try daily.lastBoundary(from: now, calendar: calendar) == date("2026-11-11T12:00:00+09:00"))
    }

    // MARK: Pause, stop and repeat

    @Test func onlyRelativeRepeatsPause() throws {
        var note = try started("every 30m")
        #expect(note.canPause)
        note.pause(at: date("2026-11-10T10:47:12+09:00"))
        #expect(note.pausedRemaining == 1200)
        expectFired(!note.completeIfNeeded(at: date("2026-11-10T12:00:00+09:00"), allowEffects: true, calendar: calendar))
        note.resume(at: date("2026-11-10T12:00:00+09:00"))
        #expect(note.deadline == date("2026-11-10T12:20:00+09:00"))
        expectFired(note.completeIfNeeded(at: date("2026-11-10T12:20:00+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.deadline == date("2026-11-10T12:50:00+09:00"))

        for text in ["every :00", "hourly", "every 12:00"] { #expect(try !started(text).canPause, "Unexpected pause: \(text)") }
    }

    @Test func stoppingWhilePausedEndsTheTimer() throws {
        var note = try started("every 30m")
        note.pause(at: date("2026-11-10T10:47:12+09:00"))
        let stopAt = date("2026-11-10T10:50:00+09:00")
        note.stopAutomation(at: stopAt)
        #expect(note.isStopped)
        #expect(!note.isRepeating)
        #expect(note.isFinished(at: stopAt))
        #expect(note.pausedRemaining == nil)
    }

    @Test func emptyEnterStartsAgainFromTheFirstRound() throws {
        var note = try started("every -c 3 30m")
        _ = note.completeIfNeeded(at: date("2026-11-10T11:07:12+09:00"), allowEffects: true, calendar: calendar)
        #expect(note.repeating?.count == 1)
        guard case .repeating(let again) = try TimerRequest.resolve("", previous: note, library: AutomationLibrary()) else {
            Issue.record("empty input did not repeat every"); return
        }
        #expect(again.input == "every 30m -c 3")
        try note.start(repeating: again, now: date("2026-11-10T11:10:00+09:00"), order: 2, calendar: calendar)
        #expect(note.repeating?.count == 0)
        #expect(note.deadline == date("2026-11-10T11:40:00+09:00"))
    }

    // MARK: Saved state

    private func legacyNote(input: String, aligned: Bool, count: Int? = nil, limit: Int? = nil) -> TimerNote {
        var note = TimerNote()
        note.input = input
        note.specification = aligned || input.hasPrefix("hourly") ? .duration(3600) : .duration(180)
        note.deadline = date("2026-11-10T11:00:00+09:00")
        note.hourlyAligned = aligned
        note.hourlyCount = count
        note.hourlyLimit = limit
        return note
    }

    private func roundTrip(_ notes: [TimerNote]) throws -> AppState {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = StateStore(url: directory.appendingPathComponent("state.json"))
        var state = AppState()
        state.open = notes
        try store.save(state)
        return try store.load()
    }

    @Test func oldHourlyStateIsConverted() throws {
        let state = try roundTrip([
            legacyNote(input: "hourly 3", aligned: true, count: 2, limit: 3),
            legacyNote(input: "hourly", aligned: false, count: 1),
            legacyNote(input: "3m", aligned: false),
        ])
        let running = state.open[0]
        #expect(running.repeating == RepeatRun(object: ":00", specification: .minuteOfHour(minute: 0), count: 2, limit: 3))
        #expect(running.input == "hourly -c 3")
        #expect(running.specification == .minuteOfHour(minute: 0))
        #expect(running.isRepeating)
        #expect(!running.canPause)
        #expect(running.hourlyAligned == nil)
        let stopped = state.open[1]
        #expect(stopped.repeating?.stopped == true)
        #expect(stopped.isStopped)
        #expect(stopped.input == "hourly")
        let plain = state.open[2]
        #expect(plain.repeating == nil)
        #expect(plain.input == "3m")
        #expect(plain.canPause)
        #expect(!plain.isStopped)
        // The converted note saves only the new fields.
        let saved = String(decoding: try JSONEncoder().encode(running), as: UTF8.self)
        #expect(!saved.contains("hourly" + "Aligned"))
        guard case .repeating(let again) = try TimerRequest.resolve("", previous: running, library: AutomationLibrary()) else {
            Issue.record("converted hourly did not repeat"); return
        }
        #expect(again == RepeatRequest.hourly(limit: 3))
    }
}

// #expect cannot call mutating methods on a captured value, so evaluate first.
private func expectFired(_ value: Bool) { #expect(value) }
