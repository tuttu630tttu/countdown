import Testing
import Foundation
@testable import CountdownCore

@Suite struct TimeFormatTests {
    private func text(_ pattern: String, _ seconds: TimeInterval) throws -> String {
        try TimeFormat(pattern).text(seconds: seconds)
    }

    private func message(_ pattern: String) -> String {
        do { _ = try TimeFormat(pattern); return "" } catch { return (error as? SettingsError)?.message ?? "\(error)" }
    }

    @Test func lettersArePaddedByHowManyAreWritten() throws {
        #expect(try text("HH:MM:SS", 3909) == "01:05:09")
        #expect(try text("H:M:S", 3909) == "1:5:9")
        #expect(try text("H:MM:SS", 3909) == "1:05:09")
        #expect(try text("SSS", 7) == "007")
    }

    @Test func theLargestUnitTakesEverythingAboveIt() throws {
        #expect(try text("M:SS", 7200) == "120:00")
        #expect(try text("H:MM", 3 * 86400) == "72:00")
        #expect(try text("M分", 3900) == "65分")
        #expect(try text("D日H時間", 93600) == "1日2時間")
        // Without hours, minutes carry the hours within the day.
        #expect(try text("D日M分", 86400 + 3600 + 60) == "1日61分")
    }

    @Test func roundsUpToTheSmallestUnitShown() throws {
        #expect(try text("M分", 59.5) == "1分")
        #expect(try text("M分", 61) == "2分")
        #expect(try text("H時間", 1) == "1時間")
        #expect(try text("MM:SS", 1.2) == "00:02")
        #expect(try text("MM:SS", 0) == "00:00")
        #expect(try text("MM:SS", -5) == "00:00")
        #expect(try text("MM:SS", .infinity) == "00:00")
    }

    @Test func bracketsHideZeroLeadingParts() throws {
        #expect(try text("[H時間]M分", 300) == "5分")
        #expect(try text("[H時間]M分", 3900) == "1時間5分")
        #expect(try text("[H:]MM:SS", 309) == "05:09")
        #expect(try text("[H:]MM:SS", 3909) == "1:05:09")
        #expect(try text("[D日][H時間]MM分SS秒", 200) == "03分20秒")
        #expect(try text("[D日][H時間]MM分SS秒", 7400) == "2時間03分20秒")
        // A larger unit that is not zero keeps the part, even when its own value is zero.
        #expect(try text("[D日][H時間]MM分", 86400 + 300) == "1日0時間05分")
        #expect(try text("[M分]S秒", 0) == "0秒")
    }

    @Test func quotesAndOtherCharactersAreShownAsTheyAre() throws {
        #expect(try text("'S' M", 120) == "S 2")
        #expect(try text("M'' ''", 60) == "1' '")
        #expect(try text("あと M min", 60) == "あと 1 min")
        #expect(try text("[H'H ']M'M'", 3660) == "1H 1M")
    }

    @Test func mistakesAreExplained() {
        #expect(message("H:MM:SS") == "")
        #expect(message("Q:MM").contains("「Q」は使えない記号"))
        #expect(message("hh:mm").contains("D（日）・H（時）・M（分）・S（秒）のどれか"))
        #expect(message("あと").contains("のどれか"))
        #expect(message("'M").contains("「'」が閉じていません"))
        #expect(message("[H時間M分").contains("「[」が閉じていません"))
        #expect(message("H]M").contains("「]」に対応する「[」"))
        #expect(message("[[H]]").contains("[ ] の中に [ ]"))
        #expect(message("[時間]M").contains("[ ] の中には"))
    }

    @Test func preferencesUseTheFormatWhenItIsSet() {
        var preferences = Preferences()
        preferences.displayMode = .seconds
        #expect(preferences.remainingText(seconds: 3909) == "01:05:09")
        preferences.timeFormat = "[H時間]M分"
        #expect(preferences.remainingText(seconds: 3909) == "1時間6分")
        preferences.timeFormat = ""
        #expect(preferences.remainingText(seconds: 3909) == "01:05:09")
    }
}
