import Testing
import Foundation
@testable import CountdownCore

@Suite struct KeybindingsTests {
    private func chord(_ text: String) throws -> KeyChord { try KeyChord(parsing: text) }

    @Test func parsesModifiersInAnyOrderAndSpelling() throws {
        let expected = KeyChord(key: "t", command: true, shift: true)
        #expect(try chord("cmd+shift+t") == expected)
        #expect(try chord("Shift+Command+T") == expected)
        #expect(try chord("⇧+⌘+t") == expected)
        #expect(try chord("cmd+shift+t").description == "cmd+shift+t")
        #expect(try chord("ctrl+opt+shift+cmd+k").symbol == "⌃⌥⇧⌘K")
        #expect(try chord("alt+cmd+-") == KeyChord(key: "-", command: true, option: true))
    }

    @Test func plusKeyHasSeveralSpellings() throws {
        let plus = KeyChord(key: "+", command: true)
        #expect(try chord("cmd++") == plus)
        #expect(try chord("cmd+plus") == plus)
        // Written with Shift, a symbol is read on a US keyboard: ⇧= is +.
        #expect(try chord("cmd+shift+=") == plus)
        #expect(try chord("cmd+shift++") == plus)
        #expect(try chord("opt+cmd++") == KeyChord(key: "+", command: true, option: true))
        #expect(plus.description == "cmd++")
        #expect(try chord(plus.description) == plus)
    }

    @Test func typedShiftedSymbolKeepsTheTypedCharacter() {
        // On a JIS keyboard ⇧- types =; the event already says =, so it must not become +.
        #expect(KeyChord(key: "=", command: true, shift: true) == KeyChord(key: "=", command: true))
        #expect(KeyChord(key: "T", command: true, shift: true) == KeyChord(key: "t", command: true, shift: true))
    }

    @Test func namedKeys() throws {
        #expect(try chord("f5").isUsable)
        #expect(try chord("cmd+up").symbol == "⌘↑")
        #expect(try chord("ctrl+space").symbol == "⌃Space")
        #expect(throws: KeybindingError.self) { try chord("cmd+pageup") }
        #expect(throws: KeybindingError.self) { try chord("hyper+t") }
        #expect(throws: KeybindingError.self) { try chord("cmd+") }
    }

    @Test func plainKeysAreNotShortcuts() throws {
        #expect(!(try chord("t")).isUsable)
        #expect(!(try chord("shift+t")).isUsable)
        #expect(try chord("ctrl+t").isUsable)
        #expect(throws: KeybindingError.self) {
            try Keybindings(entries: [KeybindingEntry(key: "a", command: "zoom.in")])
        }
    }

    @Test func defaultsHaveNoConflicts() {
        let bindings = Keybindings()
        #expect(bindings.conflicts.isEmpty)
        #expect(bindings.keys(for: "zoom.in").map(\.description) == ["cmd+=", "cmd++", "cmd+;"])
        #expect(bindings.keys(for: "zoom.out").map(\.description) == ["cmd+-"])
        #expect(bindings.keys(for: "zoom.reset").map(\.description) == ["cmd+0"])
        #expect(bindings.keys(for: "window.grow").first?.description == "cmd+opt+=")
        #expect(bindings.keys(for: "text.shrink").map(\.description) == ["cmd+ctrl+-"])
        #expect(bindings.entries.isEmpty)
        #expect(Set(KeyCommand.all.map(\.id)).count == KeyCommand.all.count)
    }

    @Test func fileReplacesOnlyTheCommandsItNames() throws {
        let json = #"""
        [
          { "key": "cmd+j", "command": "zoom.in" },
          { "key": "cmd+l", "command": "zoom.in" },
          { "key": "", "command": "timer.restore" }
        ]
        """#
        let bindings = try Keybindings.decode(Data(json.utf8))
        #expect(bindings.keys(for: "zoom.in").map(\.description) == ["cmd+j", "cmd+l"])
        #expect(bindings.keys(for: "timer.restore").isEmpty)
        #expect(bindings.keys(for: "timer.new").map(\.description) == ["cmd+n"])
        #expect(bindings.conflicts.isEmpty)
    }

    @Test func emptyFileAndMissingFileMeanDefaults() throws {
        #expect(try Keybindings.decode(Data("[]".utf8)) == Keybindings())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("keybindings.json")
        #expect(try KeybindingStore(url: url).load() == Keybindings())
    }

    @Test func badFilesSayWhy() {
        #expect(throws: KeybindingError.self) { try Keybindings.decode(Data("{".utf8)) }
        #expect(throws: KeybindingError.self) { try Keybindings.decode(Data(#"{"key":"cmd+j"}"#.utf8)) }
        #expect(throws: KeybindingError.self) {
            try Keybindings.decode(Data(#"[{"key":"cmd+j","command":"zoom.inn"}]"#.utf8))
        }
    }

    @Test func conflictsListEveryCommandOnTheKey() throws {
        let bindings = try Keybindings(entries: [KeybindingEntry(key: "cmd+n", command: "zoom.in")])
        let conflicts = bindings.conflicts
        #expect(conflicts.count == 1)
        #expect(conflicts.first?.chord.description == "cmd+n")
        #expect(conflicts.first?.commands == ["timer.new", "zoom.in"])
        #expect(bindings.commands(using: try chord("cmd+n"), except: "zoom.in") == ["timer.new"])
    }

    @Test func savedFileHoldsOnlyChangesAndReadsBack() throws {
        var bindings = Keybindings()
        bindings.set([try chord("cmd+;")], for: "zoom.in")
        bindings.set([], for: "app.hide")
        bindings.set([try chord("f6")], for: "timer.pause")
        #expect(bindings.entries == [
            KeybindingEntry(key: "", command: "app.hide"),
            KeybindingEntry(key: "f6", command: "timer.pause"),
            KeybindingEntry(key: "cmd+;", command: "zoom.in")
        ])
        let text = String(decoding: bindings.encoded(), as: UTF8.self)
        #expect(text.contains(#"  { "key": "cmd+;", "command": "zoom.in" }"#))
        #expect(try Keybindings.decode(bindings.encoded()) == bindings)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = KeybindingStore(url: directory.appendingPathComponent("keybindings.json"))
        try store.save(bindings)
        #expect(try store.load() == bindings)
        bindings.reset("zoom.in")
        #expect(bindings.keys(for: "zoom.in") == KeyCommand.named("zoom.in")?.defaults)
        #expect(String(decoding: Keybindings().encoded(), as: UTF8.self) == "[]\n")
    }

    @Test func zoomStepsByTenPercentInsideItsRange() {
        #expect(Zoom.step(1, by: 1) == 1.1)
        #expect(Zoom.step(1, by: -1) == 0.9)
        #expect(Zoom.step(0.5, by: -1) == 0.5)
        #expect(Zoom.step(3, by: 1) == 3)
        #expect(Zoom.step(1.04, by: 1) == 1.1) // back on the 10% grid
        var scale = 1.0
        for _ in 0..<5 { scale = Zoom.step(scale, by: 1) }
        for _ in 0..<5 { scale = Zoom.step(scale, by: -1) }
        #expect(scale == 1)
    }

    @Test func notesWithoutTextScaleStillLoad() throws {
        let note = TimerNote()
        #expect(note.textScale == nil)
        #expect(note.effectiveTextScale == 1)
        var data = try JSONEncoder().encode(note)
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(object["textScale"] == nil)
        object["textScale"] = 1.5
        data = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder().decode(TimerNote.self, from: data).effectiveTextScale == 1.5)
        object["textScale"] = 9.0
        data = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder().decode(TimerNote.self, from: data).effectiveTextScale == Zoom.maximum)
    }

    @Test func compactAndFullWindowsKeepTheirOwnTextScale() {
        var note = TimerNote()
        note.setScale(1.5, compact: false)
        #expect(note.scale(compact: false) == 1.5)
        #expect(note.scale(compact: true) == 1)
        note.setScale(2, compact: true)
        #expect(note.scale(compact: true) == 2)
        #expect(note.scale(compact: false) == 1.5)
        note.setScale(nil, compact: false) // ⌘0 in the full window
        #expect(note.textScale == nil)
        #expect(note.scale(compact: true) == 2)
        note.controlsHidden = true
        #expect(note.effectiveTextScale == 2)
    }

    @Test func oldNotesSplitTheTextScaleOnTheFirstZoom() {
        // Files from before the split have one size for both modes.
        var note = TimerNote()
        note.textScale = 1.5
        #expect(note.scale(compact: true) == 1.5)
        note.setScale(1.6, compact: false)
        #expect(note.scale(compact: true) == 1.5) // stays where it was
        var reset = TimerNote()
        reset.textScale = 1.5
        reset.setScale(nil, compact: true) // ⌘0 in the compact window
        #expect(reset.compactTextScale == 1)
        #expect(reset.scale(compact: false) == 1.5)
    }
}

@Suite struct CommandSearchTests {
    private func ids(_ query: String, _ bindings: Keybindings = Keybindings()) -> [String] {
        KeyCommand.search(query, in: bindings).map(\.id)
    }

    @Test func emptyQueryListsEverything() {
        #expect(ids("") == KeyCommand.all.map(\.id))
        #expect(ids("   ") == KeyCommand.all.map(\.id))
    }

    @Test func findsByTitleMenuJSONNameAndKey() {
        #expect(ids("復元") == ["timer.restore"])
        #expect(ids("zoom.").sorted() == ["zoom.in", "zoom.out", "zoom.reset"])
        #expect(ids("⌘N") == ["timer.new"])
        #expect(ids("cmd+shift+t") == ["timer.restore"])
        #expect(ids("表示 文字").sorted() == ["text.grow", "text.shrink", "zoom.in", "zoom.out"])
        #expect(ids("検索") == ["help.searchCommands"])
        #expect(ids("存在しない操作").isEmpty)
    }

    @Test func titlesStartingWithTheWordComeFirst() {
        // 「窓を大きく」「窓を小さく」 start with 窓; 「拡大（窓と文字）」 only contains it.
        let found = ids("窓")
        #expect(Array(found.prefix(2)) == ["window.grow", "window.shrink"])
        #expect(found.contains("zoom.in"))
    }

    @Test func exactKeyComesFirst() {
        // ⌘- is also inside ⌥⌘- and ⌃⌘-; the action on ⌘- itself leads.
        let found = ids("⌘-")
        #expect(found.first == "zoom.out")
        #expect(Set(found) == ["zoom.out", "window.shrink", "text.shrink"])
    }

    @Test func followsChangedKeys() throws {
        var bindings = Keybindings()
        bindings.set([try KeyChord(parsing: "f6")], for: "timer.pause")
        #expect(ids("f6", bindings) == ["timer.pause"])
        #expect(ids("⌘K") == ["help.searchCommands"])
    }
}
