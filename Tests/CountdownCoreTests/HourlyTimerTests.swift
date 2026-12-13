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
        #expect(note.hourlyAligned == true)
        #expect(note.isRepeating)
        #expect(!note.canPause)
        #expect(note.deadline == date("2026-11-10T11:00:00+09:00"))
        #expect(note.inputOrder == 3)
    }

    @Test func repeatsEveryHourWithOneEventPerBoundary() {
        var note = TimerNote()
        note.startHourly(now: now, order: 1, calendar: calendar)
        #expect(!note.completeIfNeeded(at: date("2026-11-10T10:59:59+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.completeIfNeeded(at: date("2026-11-10T11:00:00+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.deadline == date("2026-11-10T12:00:00+09:00"))
        #expect(!note.completeIfNeeded(at: date("2026-11-10T11:00:01+09:00"), allowEffects: true, calendar: calendar))
        #expect(!note.isFinished(at: date("2026-11-10T11:00:01+09:00")))
    }

    @Test func sleepAndRelaunchSkipToTheNextHourWithoutEffects() throws {
        var note = TimerNote()
        note.startHourly(now: now, order: 1, calendar: calendar)
        note = try JSONDecoder().decode(TimerNote.self, from: JSONEncoder().encode(note))
        #expect(note.hourlyAligned == true)
        #expect(!note.completeIfNeeded(at: date("2026-11-10T14:20:00+09:00"), allowEffects: false, calendar: calendar))
        #expect(note.deadline == date("2026-11-10T15:00:00+09:00"))
    }

    @Test func stoppingEndsTheRepetition() {
        var note = TimerNote()
        note.startHourly(now: now, order: 1, calendar: calendar)
        let stopAt = date("2026-11-10T10:40:00+09:00")
        note.stopAutomation(at: stopAt)
        #expect(note.isStopped)
        #expect(!note.isRepeating)
        #expect(note.isFinished(at: stopAt))
        #expect(!note.completeIfNeeded(at: date("2026-11-10T12:00:00+09:00"), allowEffects: true, calendar: calendar))
        #expect(note.deadline == stopAt)
    }

    @Test func normalStartClearsHourlyState() throws {
        var note = TimerNote()
        note.startHourly(now: now, order: 1, calendar: calendar)
        try note.start(input: "3m", specification: .duration(180), now: now, order: 2)
        #expect(note.hourlyAligned == false)
        #expect(!note.isRepeating)
        #expect(!note.isStopped)
    }

    @Test func resolvesHourlyKeywordAndRepeatsFromPrevious() throws {
        let library = AutomationLibrary()
        guard case .hourly = try TimerRequest.resolve(" hourly ", previous: nil, library: library) else {
            Issue.record("hourly was not resolved"); return
        }
        var previous = TimerNote()
        previous.startHourly(now: now, order: 1, calendar: calendar)
        guard case .hourly = try TimerRequest.resolve("", previous: previous, library: library) else {
            Issue.record("empty input did not repeat hourly"); return
        }
    }

    @Test func acceptsCommonSpellingsOfTheKeyword() throws {
        for text in ["hourly", "Hourly", "HOURLY", "ｈｏｕｒｌｙ", " hourly ", "every hour", "Every-Hour", "毎時", "まいじ", "マイジ",
                     "毎正時", "1時間ごと", "１時間ごと", "一時間ごと", "maiji"] {
            #expect(HourlyKeyword.matches(text), "Not accepted: \(text)")
            guard case .hourly = try TimerRequest.resolve(text, previous: nil, library: AutomationLibrary()) else {
                Issue.record("Not resolved as hourly: \(text)"); continue
            }
        }
        for text in ["", "hour", "毎", "毎日", "hourlyy", "1h"] { #expect(!HourlyKeyword.matches(text), "Unexpected: \(text)") }
    }

    @Test func completionPrefixesSkipTimesAndDigits() {
        for text in ["h", "Ho", "hour", "毎", "まい", "ma", "every"] { #expect(HourlyKeyword.isCompletionPrefix(text), "No completion: \(text)") }
        for text in ["", " ", "1", "12", "1h", "3m", "x", "毎日"] { #expect(!HourlyKeyword.isCompletionPrefix(text), "Unexpected completion: \(text)") }
    }

    @Test func anAutomationWithTheSameNameWins() throws {
        let library = AutomationLibrary(automations: [AutomationDefinition(name: "毎時", steps: [AutomationStep(label: "作業", duration: "25m")])])
        guard case .automation(let definition) = try TimerRequest.resolve("毎時", previous: nil, library: library) else {
            Issue.record("automation was not preferred"); return
        }
        #expect(definition.name == "毎時")
    }

    @Test func oldStateWithoutHourlyFieldStillLoads() throws {
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(TimerNote())) as? [String: Any])
        object.removeValue(forKey: "hourlyAligned")
        let note = try JSONDecoder().decode(TimerNote.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(note.hourlyAligned == nil)
        #expect(!note.isRepeating)
        #expect(!note.isStopped)
    }
}
