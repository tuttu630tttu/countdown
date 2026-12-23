import Testing
import Foundation
@testable import CountdownCore

@Suite struct SettingsTests {
    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    private func decode(_ text: String) throws -> Preferences { try SettingsFile.decode(Data(text.utf8)) }

    private func message(_ text: String) -> String {
        do { _ = try decode(text); return "" } catch { return (error as? SettingsError)?.message ?? "\(error)" }
    }

    @Test func everySettingSurvivesTheFile() throws {
        var preferences = Preferences()
        preferences.appearance.color = .purple
        preferences.appearance.opacity = 0.45
        preferences.appearance.floating = false
        preferences.appearance.followsSpaces = false
        preferences.appearance.overFullScreen = true
        preferences.displayMode = .automatic
        preferences.timeFormat = "[H時間]MM'分'"
        preferences.compactDoubleClickAction = .label
        preferences.longInputStyle = .overlay
        preferences.labelRatio = 0.35
        preferences.labelScale = 0.75
        preferences.compactLabelPosition = .bottom
        preferences.compactLabelAlignment = .left
        preferences.compactTimeAlignment = .right
        preferences.longLabelStyle = .wrap
        preferences.pauseEnabled = true
        preferences.soundEnabled = true
        preferences.notificationsEnabled = true
        preferences.confettiEnabled = true
        let restored = try SettingsFile.decode(SettingsFile.encode(preferences))
        #expect(restored == preferences)
    }

    @Test func fileListsEverySettingWithReadableValues() {
        let text = String(decoding: SettingsFile.encode(Preferences()), as: UTF8.self)
        for name in SettingsFile.names { #expect(text.contains("\"\(name)\":")) }
        #expect(text.contains("\"timer.display\": \"minutes\""))
        #expect(text.contains("\"newTimer.followSpaces\": true"))
        #expect(text.contains("\"newTimer.overFullScreen\": false"))
        #expect(text.contains("\"timer.format\": \"\""))
        #expect(text.contains("\"newTimer.opacity\": 0.70"))
        #expect(text.contains("\"finish.sound\": false"))
        #expect(text.contains("\"compact.labelRatio\": 0.00"))
        #expect(text.contains("\"compact.labelScale\": 1.00"))
        #expect(text.contains("\"compact.labelPosition\": \"top\""))
        #expect(text.contains("\"compact.labelAlign\": \"center\""))
        #expect(text.contains("\"compact.longLabel\": \"truncate\""))
        #expect(text.hasPrefix("{\n  \"newTimer.color\": \"yellow\",\n"))
    }

    @Test func sliderFractionsAreRoundedToTwoDecimals() throws {
        var preferences = Preferences()
        preferences.appearance.opacity = 0.683456
        #expect(try SettingsFile.decode(SettingsFile.encode(preferences)).appearance.opacity == 0.68)
    }

    @Test func missingNamesKeepTheirDefaults() throws {
        let preferences = try decode(#"{ "finish.sound": true }"#)
        #expect(preferences.soundEnabled)
        #expect(!preferences.pauseEnabled)
        #expect(preferences.effectiveDisplayMode == .minutes)
        #expect(preferences.appearance == Appearance())
        #expect(try decode("{}") == decode(String(decoding: SettingsFile.encode(Preferences()), as: UTF8.self)))
    }

    @Test func onlyFloatingTimersThatFollowShowOverFullScreen() {
        var look = Appearance()
        #expect(!look.showsOverFullScreen)
        look.overFullScreen = true
        #expect(look.showsOverFullScreen)
        look.floating = false
        #expect(!look.showsOverFullScreen)
        look.floating = true
        look.followsSpaces = false
        #expect(!look.showsOverFullScreen)
    }

    @Test func commentsAndTrailingCommaAreAccepted() throws {
        let preferences = try decode("""
        {
          // seconds while I test
          "timer.display": "seconds",
          "timer.pause": true,
        }
        """)
        #expect(preferences.effectiveDisplayMode == .seconds)
        #expect(preferences.showSeconds)
        #expect(preferences.pauseEnabled)
    }

    @Test func mistakesAreNamed() {
        #expect(message(#"{ "finish.sounds": true }"#).contains("「finish.sounds」という設定はありません"))
        #expect(message(#"{ "finish.sound": "true" }"#).contains("true か false"))
        #expect(message(#"{ "finish.sound": 1 }"#).contains("true か false"))
        #expect(message(#"{ "timer.display": "second" }"#).contains("\"seconds\"（時:分:秒）"))
        #expect(message(#"{ "timer.display": true }"#).contains("「timer.display」は"))
        #expect(message(#"{ "newTimer.opacity": 2 }"#).contains("0.15 から 1.0"))
        #expect(message(#"{ "newTimer.opacity": "0.5" }"#).contains("までの数"))
        #expect(message(#"{ "compact.labelRatio": 0.9 }"#).contains("0.0 から 0.6"))
        #expect(message(#"{ "compact.labelRatio": 0.9 }"#).contains("例: 0.3"))
        #expect(message(#"{ "compact.labelScale": 0.5 }"#).contains("0.6 から 1.0"))
        #expect(message(#"{ "timer.display": "seconds" "#).contains("JSONの形"))
        #expect(message(#"[ "timer.display" ]"#).contains("JSONの形"))
    }

    @Test func firstLaunchMovesSettingsOutOfStateJSON() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stateStore = StateStore(url: directory.appendingPathComponent("state.json"))
        // A state.json written before settings.json, with the old showSeconds flag and no displayMode.
        let old = #"{"version":1,"sequence":2,"open":[],"closed":[],"preferences":{"appearance":{"color":"mint","opacity":0.5,"floating":false},"showSeconds":true,"pauseEnabled":true,"soundEnabled":true,"notificationsEnabled":false,"confettiEnabled":false,"longInputStyle":"overlay"}}"#
        try Data(old.utf8).write(to: stateStore.url)
        var state = try stateStore.load()
        #expect(state.legacyPreferences?.appearance.color == .mint)

        let settingsStore = SettingsStore(url: directory.appendingPathComponent("settings.json"))
        let (preferences, data) = try settingsStore.loadAtLaunch(moving: &state)
        #expect(preferences.appearance.color == .mint)
        #expect(preferences.appearance.opacity == 0.5)
        #expect(!preferences.appearance.floating)
        #expect(preferences.appearance.followsSpaces) // not in old files
        #expect(!preferences.appearance.overFullScreen)
        #expect(preferences.effectiveDisplayMode == .seconds)
        #expect(preferences.pauseEnabled && preferences.soundEnabled)
        #expect(preferences.effectiveLongInputStyle == .overlay)
        #expect(try settingsStore.data() == data)
        #expect(try settingsStore.load() == preferences)
        #expect(String(decoding: data, as: UTF8.self).contains("\"timer.display\": \"seconds\""))

        #expect(state.legacyPreferences == nil)
        try stateStore.save(state)
        let saved = String(decoding: try Data(contentsOf: stateStore.url), as: UTF8.self)
        #expect(!saved.contains("\"preferences\""))
        #expect(try stateStore.load().sequence == 2)
    }

    @Test func settingsJSONWinsOverAnOldCopyInStateJSON() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(url: directory.appendingPathComponent("settings.json"))
        var current = Preferences()
        current.confettiEnabled = true
        try store.save(current)
        var state = AppState()
        var old = Preferences()
        old.soundEnabled = true
        state.legacyPreferences = old
        let (preferences, _) = try store.loadAtLaunch(moving: &state)
        #expect(preferences.confettiEnabled)
        #expect(!preferences.soundEnabled)
        #expect(state.legacyPreferences == nil)
    }

    @Test func brokenSettingsJSONKeepsTheOldCopyAndTheFile() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(url: directory.appendingPathComponent("settings.json"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let broken = Data(#"{ "finish.sound": yes }"#.utf8)
        try broken.write(to: store.url)
        var state = AppState()
        var old = Preferences()
        old.soundEnabled = true
        state.legacyPreferences = old
        #expect(throws: SettingsError.self) { try store.loadAtLaunch(moving: &state) }
        #expect(state.legacyPreferences == old)
        #expect(try Data(contentsOf: store.url) == broken)
    }

    @Test func freshInstallWritesTheDefaults() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(url: directory.appendingPathComponent("settings.json"))
        var state = AppState()
        let (preferences, data) = try store.loadAtLaunch(moving: &state)
        #expect(try preferences == SettingsFile.decode(SettingsFile.encode(Preferences())))
        #expect(preferences.effectiveDisplayMode == .minutes)
        #expect(!preferences.soundEnabled && !preferences.notificationsEnabled)
        #expect(try store.data() == data)
    }

    @Test func timeFormatIsCheckedWhenRead() throws {
        #expect(try decode(#"{ "timer.format": "H:MM:SS" }"#).timeFormat == "H:MM:SS")
        #expect(try decode(#"{ "timer.format": "" }"#).timeFormat == nil)
        #expect(message(#"{ "timer.format": "Q:MM" }"#).contains("「timer.format」: 「Q」は使えない記号"))
        #expect(message(#"{ "timer.format": 12 }"#).contains("「timer.format」は"))
    }
}
