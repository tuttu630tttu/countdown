import Foundation

public struct KeybindingError: Error, LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// One key with its modifiers, written in keybindings.json as `cmd+shift+t`.
/// A key is one character (`t`, `=`, `;`, `+`) or a name (`space`, `up`, `f5`, …).
public struct KeyChord: Hashable, Codable, CustomStringConvertible {
    public var command = false
    public var control = false
    public var option = false
    public var shift = false
    public var key: String

    public static let namedKeys = ["space", "tab", "return", "escape", "delete", "up", "down", "left", "right"]
        + (1...12).map { "f\($0)" }

    public init(key: String, command: Bool = false, control: Bool = false, option: Bool = false, shift: Bool = false) {
        self.key = key
        self.command = command
        self.control = control
        self.option = option
        self.shift = shift
        normalize(typed: true)
    }

    public init(parsing text: String) throws {
        let raw = text.trimmingCharacters(in: .whitespaces).lowercased()
        var parts = raw.components(separatedBy: "+")
        // `cmd++` is ⌘ and the + key: splitting leaves two empty parts at the end.
        if raw.hasSuffix("++") { parts.removeLast(2); parts.append("+") }
        guard let last = parts.popLast(), !last.isEmpty else {
            throw KeybindingError("「\(text)」の最後にキーを書いてください（例: cmd+shift+t）。")
        }
        key = last == "plus" ? "+" : last
        for part in parts {
            switch part.trimmingCharacters(in: .whitespaces) {
            case "cmd", "command", "⌘": command = true
            case "ctrl", "control", "⌃": control = true
            case "opt", "option", "alt", "⌥": option = true
            case "shift", "⇧": shift = true
            default: throw KeybindingError("「\(text)」の「\(part)」は修飾キーではありません。cmd / ctrl / opt / shift を使えます。")
            }
        }
        guard key.count == 1 || Self.namedKeys.contains(key) else {
            throw KeybindingError("「\(text)」の「\(key)」はキーとして使えません。1文字か、space・up・f5 などの名前で書いてください。")
        }
        normalize(typed: false)
    }

    /// Shift with a symbol is the shifted symbol itself (⌘⇧= is ⌘+), as macOS menus expect. A typed key is
    /// already the symbol that the keyboard's layout gives with Shift; a written one assumes a US layout.
    private mutating func normalize(typed: Bool) {
        key = key.lowercased()
        guard shift, key.count == 1, !key.unicodeScalars.allSatisfy(CharacterSet.letters.contains) else { return }
        if typed {
            shift = false
        } else if let shifted = Self.usShifted[key] {
            key = shifted
            shift = false
        } else if Self.usShifted.values.contains(key) {
            shift = false // `cmd+shift++` is the same as `cmd++`
        }
    }

    private static let usShifted: [String: String] = [
        "=": "+", "1": "!", "2": "@", "3": "#", "4": "$", "5": "%", "6": "^", "7": "&", "8": "*", "9": "(", "0": ")",
        "-": "_", "/": "?", ";": ":", "'": "\"", ",": "<", ".": ">", "[": "{", "]": "}", "\\": "|", "`": "~"
    ]

    /// A key that can't be typed into a text field, so it may stand alone without ⌘, ⌃ or ⌥.
    public var isFunctionKey: Bool { key.count > 1 && key.hasPrefix("f") }
    /// Shortcuts must not take keys away from typing.
    public var isUsable: Bool { command || control || option || isFunctionKey }

    public var description: String {
        var parts: [String] = []
        if command { parts.append("cmd") }
        if control { parts.append("ctrl") }
        if option { parts.append("opt") }
        if shift { parts.append("shift") }
        parts.append(key)
        return parts.joined(separator: "+")
    }

    /// The way macOS menus show it: ⌃⌥⇧⌘T.
    public var symbol: String {
        var text = ""
        if control { text += "⌃" }
        if option { text += "⌥" }
        if shift { text += "⇧" }
        if command { text += "⌘" }
        switch key {
        case "space": return text + "Space"
        case "tab": return text + "⇥"
        case "return": return text + "↩"
        case "escape": return text + "⎋"
        case "delete": return text + "⌫"
        case "up": return text + "↑"
        case "down": return text + "↓"
        case "left": return text + "←"
        case "right": return text + "→"
        default: return text + key.uppercased()
        }
    }

    public init(from decoder: Decoder) throws { try self.init(parsing: decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// An action that a shortcut can run. `id` is what keybindings.json names.
public struct KeyCommand: Equatable {
    public let id: String
    public let title: String
    public let group: String
    public let defaults: [KeyChord]

    init(_ id: String, _ title: String, _ group: String, _ defaults: [String] = []) {
        self.id = id
        self.title = title
        self.group = group
        self.defaults = defaults.map { try! KeyChord(parsing: $0) }
    }

    /// Every command, in menu order. ⌘+ has three spellings so it works with and without Shift
    /// and on a JIS keyboard, whose + key types `;`.
    public static let all: [KeyCommand] = [
        KeyCommand("app.settings", "設定…", "Countdown", ["cmd+,"]),
        KeyCommand("app.keyboardShortcuts", "キーボードショートカット…", "Countdown"),
        KeyCommand("app.automations", "オートメーション…", "Countdown"),
        KeyCommand("app.hide", "Countdownを隠す", "Countdown", ["cmd+h"]),
        KeyCommand("app.quit", "Countdownを終了", "Countdown", ["cmd+q"]),
        KeyCommand("timer.new", "新規タイマー", "ファイル", ["cmd+n"]),
        KeyCommand("window.close", "ウィンドウを閉じる", "ファイル", ["cmd+w"]),
        KeyCommand("timer.restore", "最後に閉じたタイマーを復元", "ファイル", ["cmd+shift+t"]),
        KeyCommand("edit.undo", "取り消す", "編集", ["cmd+z"]),
        KeyCommand("edit.redo", "やり直す", "編集", ["cmd+shift+z"]),
        KeyCommand("edit.cut", "カット", "編集", ["cmd+x"]),
        KeyCommand("edit.copy", "コピー", "編集", ["cmd+c"]),
        KeyCommand("edit.paste", "ペースト", "編集", ["cmd+v"]),
        KeyCommand("edit.selectAll", "すべてを選択", "編集", ["cmd+a"]),
        KeyCommand("timer.edit", "時間を設定…", "タイマー"),
        KeyCommand("timer.endDate", "終了日時を指定…", "タイマー"),
        KeyCommand("timer.label", "ラベルを編集…", "タイマー"),
        KeyCommand("timer.pause", "一時停止／再開", "タイマー"),
        KeyCommand("timer.stopRepeating", "繰り返しタイマーを中止", "タイマー"),
        KeyCommand("view.toggleControls", "操作UIの表示切り替え", "表示", ["cmd+shift+u"]),
        KeyCommand("view.float", "最前面に表示", "表示"),
        KeyCommand("view.followSpaces", "デスクトップを切り替えてもついてくる", "表示"),
        KeyCommand("view.overFullScreen", "ほかのアプリのフルスクリーンにも重ねる", "表示"),
        KeyCommand("view.appearance", "このタイマーの外観…", "表示"),
        KeyCommand("zoom.in", "拡大（窓と文字）", "表示", ["cmd+=", "cmd++", "cmd+;"]),
        KeyCommand("zoom.out", "縮小（窓と文字）", "表示", ["cmd+-"]),
        KeyCommand("zoom.reset", "実際のサイズ", "表示", ["cmd+0"]),
        KeyCommand("window.grow", "窓を大きく", "表示", ["opt+cmd+=", "opt+cmd++", "opt+cmd+;"]),
        KeyCommand("window.shrink", "窓を小さく", "表示", ["opt+cmd+-"]),
        KeyCommand("text.grow", "文字を大きく", "表示", ["ctrl+cmd+=", "ctrl+cmd++", "ctrl+cmd+;"]),
        KeyCommand("text.shrink", "文字を小さく", "表示", ["ctrl+cmd+-"]),
        KeyCommand("view.small", "小さく", "表示"),
        KeyCommand("view.standard", "標準サイズ", "表示"),
        KeyCommand("view.large", "大きく", "表示"),
        KeyCommand("window.minimize", "最小化", "ウィンドウ", ["cmd+m"]),
        KeyCommand("window.bringAllToFront", "すべてを手前に移動", "ウィンドウ"),
        KeyCommand("help.searchCommands", "操作を検索…", "ヘルプ", ["cmd+k"]),
        KeyCommand("help.usage", "使い方", "ヘルプ")
    ]

    public static func named(_ id: String) -> KeyCommand? { all.first { $0.id == id } }

    /// Commands whose title, menu, JSON name or key contain every word of `query` (any case). Commands whose key
    /// is exactly the query (⌘N) come first, then titles that start with the first word. An empty query lists
    /// everything in menu order.
    public static func search(_ query: String, in bindings: Keybindings) -> [KeyCommand] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return all }
        let matches = all.filter { command in
            let keys = bindings.keys(for: command.id).flatMap { [$0.description, $0.symbol.lowercased()] }
            let haystack = ([command.title, command.group, command.id] + keys).map { $0.lowercased() }
            return words.allSatisfy { word in haystack.contains { $0.contains(word) } }
        }
        let whole = query.trimmingCharacters(in: .whitespaces).lowercased()
        func rank(_ command: KeyCommand) -> Int {
            if bindings.keys(for: command.id).contains(where: { $0.symbol.lowercased() == whole || $0.description == whole }) { return 0 }
            return command.title.lowercased().hasPrefix(first) ? 1 : 2
        }
        // Sorting by rank alone keeps menu order inside each rank.
        return matches.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }
}

/// keybindings.json: a list of `{ "key": "cmd+;", "command": "zoom.in" }`, like VS Code.
/// The keys listed for a command replace its default keys; `"key": ""` leaves it without one.
public struct KeybindingEntry: Codable, Equatable {
    public var key: String
    public var command: String
    public init(key: String, command: String) { self.key = key; self.command = command }
}

/// Which keys run which command: the defaults with keybindings.json on top.
public struct Keybindings: Equatable {
    public private(set) var keys: [String: [KeyChord]]

    public init() { keys = Dictionary(uniqueKeysWithValues: KeyCommand.all.map { ($0.id, $0.defaults) }) }

    public init(entries: [KeybindingEntry]) throws {
        self.init()
        var replaced: [String: [KeyChord]] = [:]
        for entry in entries {
            guard KeyCommand.named(entry.command) != nil else {
                throw KeybindingError("「\(entry.command)」というコマンドはありません。キーボードショートカットの画面でコマンド名を確認できます。")
            }
            var list = replaced[entry.command] ?? []
            if !entry.key.trimmingCharacters(in: .whitespaces).isEmpty {
                let chord = try KeyChord(parsing: entry.key)
                guard chord.isUsable else {
                    throw KeybindingError("「\(entry.key)」は文字の入力と区別できません。cmd・ctrl・opt のどれかと組み合わせてください（f1〜f12 は単独でも使えます）。")
                }
                if !list.contains(chord) { list.append(chord) }
            }
            replaced[entry.command] = list
        }
        for (id, list) in replaced { keys[id] = list }
    }

    public static func decode(_ data: Data) throws -> Keybindings {
        let entries: [KeybindingEntry]
        do { entries = try JSONDecoder().decode([KeybindingEntry].self, from: data) }
        catch { throw KeybindingError("JSONの形が正しくありません。[ { \"key\": \"cmd+;\", \"command\": \"zoom.in\" } ] のような一覧にしてください。") }
        return try Keybindings(entries: entries)
    }

    public func keys(for id: String) -> [KeyChord] { keys[id] ?? [] }

    public mutating func set(_ chords: [KeyChord], for id: String) { keys[id] = chords }

    public mutating func reset(_ id: String) { keys[id] = KeyCommand.named(id)?.defaults ?? [] }

    /// The other commands that already use `chord`.
    public func commands(using chord: KeyChord, except id: String? = nil) -> [String] {
        KeyCommand.all.map(\.id).filter { $0 != id && keys(for: $0).contains(chord) }
    }

    /// Keys given to more than one command, with those commands in menu order.
    public var conflicts: [(chord: KeyChord, commands: [String])] {
        var seen: [KeyChord] = []
        var result: [(KeyChord, [String])] = []
        for command in KeyCommand.all {
            for chord in keys(for: command.id) where !seen.contains(chord) {
                seen.append(chord)
                let users = commands(using: chord)
                if users.count > 1 { result.append((chord, users)) }
            }
        }
        return result
    }

    /// Only what differs from the defaults, so new defaults in later versions still apply.
    public var entries: [KeybindingEntry] {
        KeyCommand.all.flatMap { command -> [KeybindingEntry] in
            let list = keys(for: command.id)
            guard list != command.defaults else { return [] }
            if list.isEmpty { return [KeybindingEntry(key: "", command: command.id)] }
            return list.map { KeybindingEntry(key: $0.description, command: command.id) }
        }
    }

    /// One entry per line, `key` first, as in VS Code.
    public func encoded() -> Data {
        func quoted(_ text: String) -> String {
            let data = try! JSONEncoder().encode(text)
            return String(decoding: data, as: UTF8.self)
        }
        let lines = entries.map { "  { \"key\": \(quoted($0.key)), \"command\": \(quoted($0.command)) }" }
        let body = lines.isEmpty ? "[]\n" : "[\n" + lines.joined(separator: ",\n") + "\n]\n"
        return Data(body.utf8)
    }
}

public struct KeybindingStore {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func data() throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    public func load() throws -> Keybindings {
        try data().map { try Keybindings.decode($0) } ?? Keybindings()
    }

    @discardableResult public func save(_ bindings: Keybindings) throws -> Data {
        let data = bindings.encoded()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return data
    }
}

/// Text size of a timer window: 50% to 300% in 10% steps.
public enum Zoom {
    public static let minimum = 0.5
    public static let maximum = 3.0

    /// One step up (`direction` 1) or down (-1), kept on the 10% grid and inside the range.
    public static func step(_ scale: Double, by direction: Int) -> Double {
        let tenths = (scale * 10).rounded() + Double(direction)
        return min(maximum * 10, max(minimum * 10, tenths)) / 10
    }
}
