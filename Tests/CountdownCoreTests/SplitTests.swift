import Testing
import Foundation
@testable import CountdownCore

@Suite struct SplitTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return value
    }
    private func at(_ time: String, day: Int = 10) -> Date {
        ISO8601DateFormatter().date(from: "2026-11-\(day)T\(time)+09:00")!
    }
    private var now: Date { at("10:37:12") }

    private func request(_ text: String) throws -> ListRequest? {
        guard case .list(let request) = try TimerRequest.resolve(text, previous: nil, library: AutomationLibrary()) else {
            return nil
        }
        return request
    }

    private func steps(_ text: String) throws -> [ListStep] { try #require(try request(text)).steps }

    private func started(_ text: String, at start: Date? = nil) throws -> TimerNote {
        var note = TimerNote()
        try note.start(list: try #require(try request(text)), now: start ?? now, order: 1, calendar: calendar)
        return note
    }

    // MARK: Input

    @Test func aNumberCutsIntoEqualPieces() throws {
        #expect(try steps("2h/4") == [ListStep(object: "2h/4", specification: .duration(1800), rounds: 4)])
        #expect(try steps("1h30m/3").first?.specification == .duration(1800))
        #expect(try steps(" 2h / 4 ") == steps("2h/4").map { step in
            var copy = step; copy.object = "2h / 4"; return copy
        })
    }

    @Test func aLengthCutsWithTheRemainderLast() throws {
        #expect(try steps("2h/30m") == [ListStep(object: "2h/30m", specification: .duration(1800), rounds: 4)])
        #expect(try steps("2h/50m") == [
            ListStep(object: "2h/50m", specification: .duration(3000), rounds: 2),
            ListStep(object: "2h/50m", specification: .duration(1200)),
        ])
    }

    @Test func aClockTimeIsCutWhenItStarts() throws {
        #expect(try steps("17:00/4") == [
            ListStep(object: "17:00/4", specification: .clock(hour: 17, minute: 0, second: 0), rounds: 4, split: .count(4)),
        ])
        #expect(try steps(":00/30m").first?.split == .length(1800))
    }

    @Test func splitsAreListElements() throws {
        #expect(try steps("2h/4 -l 勉強; 10m -l 休憩").map(\.label) == ["勉強", "休憩"])
        #expect(try steps("(1h/2; 5m) -l 作業").map(\.label) == ["作業", "作業"])
        #expect(try request("2h/4")?.input == "2h/4")
    }

    @Test func badSplitsAreRejected() throws {
        #expect(throws: SplitInputError.badCount) { try request("2h/1") }
        #expect(throws: SplitInputError.badCount) { try request("2h/101") }
        #expect(throws: SplitInputError.lengthNotShorter) { try request("2h/2h") }
        #expect(throws: SplitInputError.lengthNotShorter) { try request("2h/3h") }
        #expect(throws: SplitInputError.pieceTooShort) { try request("3s/4") }
        #expect(throws: SplitInputError.tooManyPieces) { try request("200m/1m") }
        #expect(throws: SplitInputError.badLength("x")) { try request("2h/x") }
        #expect(throws: SplitInputError.badLength("17:00")) { try request("2h/17:00") }
        #expect(throws: SplitInputError.colonlessClock("17")) { try request("17/4") }
        #expect(throws: SplitInputError.colonlessClock("1700")) { try request("1700/4") }
        #expect(throws: SplitInputError.invalid) { try request("2h/") }
        #expect(throws: SplitInputError.invalid) { try request("/4") }
        #expect(throws: SplitInputError.invalid) { try request("2h/4/2") }
        #expect(throws: TimeInputError.invalid) { try request("そのうち/4") }
    }

    // MARK: Running

    @Test func piecesRunOneAfterAnother() throws {
        var note = try started("2h/4")
        #expect(note.list?.title == "2h/4")
        #expect(note.list?.progress == "1/4")
        #expect(note.deadline == at("11:07:12"))
        #expect(note.canPause)
        expectFired(note.completeIfNeeded(at: at("11:07:12"), allowEffects: true, calendar: calendar))
        #expect(note.list?.progress == "2/4")
        #expect(note.deadline == at("11:37:12"))
        #expect(try ListRun(try #require(try request("2h/4"))).lastDeadline(from: now, calendar: calendar) == at("12:37:12"))
        #expect(try ListRun(try #require(try request("2h/50m"))).lastDeadline(from: now, calendar: calendar) == at("12:37:12"))
    }

    @Test func aClockTimeIsCutFromTheStart() throws {
        var note = try started("17:00/4", at: at("15:00:00"))
        #expect(note.list?.title == "17:00/4")
        #expect(note.list?.progress == "1/4")
        #expect(note.deadline == at("15:30:00"))
        _ = note.completeIfNeeded(at: at("15:30:00"), allowEffects: true, calendar: calendar)
        #expect(note.deadline == at("16:00:00"))
        #expect(try ListRun(try #require(try request("17:00/4"))).lastDeadline(from: at("15:00:00"), calendar: calendar)
            == at("17:00:00"))
    }

    @Test func aClockCutByALengthPutsTheRemainderFirst() throws {
        var note = try started("17:00/30m", at: at("15:47:00"))
        #expect(note.list?.progress == "1/3")
        #expect(note.deadline == at("16:00:00"))
        _ = note.completeIfNeeded(at: at("16:00:00"), allowEffects: true, calendar: calendar)
        #expect(note.deadline == at("16:30:00"))
        #expect(note.list?.progress == "2/3")
        _ = note.completeIfNeeded(at: at("16:30:00"), allowEffects: true, calendar: calendar)
        #expect(note.deadline == at("17:00:00"))
        // A remainder under a second joins the first piece instead of ending at once.
        let exact = try started("17:00/30m", at: at("15:59:59").addingTimeInterval(0.5))
        #expect(exact.deadline == at("16:30:00"))
        #expect(exact.list?.progress == "1/2")
    }

    @Test func aClockSplitInAListIsCutFromThePreviousEnd() throws {
        var note = try started("10m -l 準備; 12:00/2 -l 作業")
        #expect(note.list?.title == "リスト")
        #expect(note.list?.progress == "1/3")
        _ = note.completeIfNeeded(at: at("10:47:12"), allowEffects: true, calendar: calendar)
        // 10:47:12 to 12:00 is 72m48s, so each half is 36m24s.
        #expect(note.label == "作業")
        #expect(note.deadline == at("11:23:36"))
        #expect(note.list?.progress == "2/3")
        let restored = try JSONDecoder().decode(TimerNote.self, from: JSONEncoder().encode(note))
        #expect(restored.list == note.list)
        _ = note.completeIfNeeded(at: at("11:23:36"), allowEffects: true, calendar: calendar)
        #expect(note.deadline == at("12:00:00"))
        #expect(try ListRun(try #require(try request("10m; 12:00/2"))).lastDeadline(from: now, calendar: calendar)
            == at("12:00:00"))
    }

    @Test func sleepThroughPiecesSkipsThem() throws {
        var note = try started("2h/4")
        expectFired(!note.completeIfNeeded(at: at("12:00:00"), allowEffects: false, calendar: calendar))
        #expect(note.list?.progress == "3/4")
        #expect(note.deadline == at("12:07:12"))
    }

    @Test func emptyEnterCutsAgain() throws {
        var note = try started("17:00/4", at: at("15:00:00"))
        _ = note.completeIfNeeded(at: at("17:00:00"), allowEffects: true, calendar: calendar)
        guard case .list(let again) = try TimerRequest.resolve("", previous: note, library: AutomationLibrary()) else {
            Issue.record("Empty Enter did not repeat the split"); return
        }
        try note.start(list: again, now: at("16:00:00", day: 11), order: 2, calendar: calendar)
        #expect(note.deadline == at("16:15:00", day: 11))
        #expect(note.list?.progress == "1/4")
    }
}

private func expectFired(_ value: Bool) { #expect(value) }
