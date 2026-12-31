import Testing
import Foundation
@testable import CountdownCore

@Suite struct NewYearTests {
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    @Test func countsToTheNextJanuaryFirst() throws {
        let line = try CommandInput.parse("newyear")
        let eve = try NewYearRequest.parse(line, now: date("2026-12-31T23:59:59+09:00"), timeZone: tokyo)
        #expect(eve == NewYearRequest(input: "newyear", specification: .date(date("2027-01-01T00:00:00+09:00")), year: 2027))
        let after = try NewYearRequest.parse(line, now: date("2027-01-01T00:00:00+09:00"), timeZone: tokyo)
        #expect(after.year == 2028)
        #expect(after.specification == .date(date("2028-01-01T00:00:00+09:00")))
    }

    @Test func aTimeMakesItARehearsal() throws {
        let request = try NewYearRequest.parse(CommandInput.parse("newyear 15s"), now: date("2026-12-31T12:00:00+09:00"), timeZone: tokyo)
        #expect(request == NewYearRequest(input: "newyear 15s", specification: .duration(15), year: 2027))
        #expect(throws: NewYearInputError.invalidRehearsal) { try NewYearRequest.parse(CommandInput.parse("newyear abc")) }
    }

    @Test func startingLabelsSavesAndRepeats() throws {
        let now = date("2026-12-31T23:00:00+09:00")
        var note = TimerNote()
        try note.start(newYear: NewYearRequest(input: "newyear 15s", specification: .duration(15), year: 2027), now: now, order: 1)
        #expect(note.label == "2027年まで")
        #expect(note.deadline == now.addingTimeInterval(15))
        let saved = try JSONDecoder().decode(TimerNote.self, from: JSONEncoder().encode(note))
        #expect(saved.newYear == 2027)
        guard case .newYear(let again) = try TimerRequest.resolve("", previous: saved, library: AutomationLibrary()) else {
            Issue.record("Expected newyear again"); return
        }
        #expect(again.input == "newyear 15s")
        try note.start(newYear: NewYearRequest(input: "newyear", specification: .duration(15), year: 2028), now: now, order: 2)
        #expect(note.label == "2028年まで")
        try note.start(input: "3m", specification: .duration(180), now: now, order: 3)
        #expect(note.newYear == nil)
    }

    @Test func keepsTheUsersLabel() throws {
        var note = TimerNote()
        note.label = "カウントダウン"
        try note.start(newYear: NewYearRequest(input: "newyear", specification: .duration(15), year: 2027), now: Date(), order: 1)
        #expect(note.label == "カウントダウン")
    }
}
