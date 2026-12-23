import Foundation

public struct SettingsError: Error, LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// settings.json: the ⌘, settings as one flat object with VS Code style names, such as
/// `{ "timer.display": "seconds", "finish.sound": true }`. The app writes every setting so the file shows what
/// can be changed; a name left out of a hand-written file keeps its default.
public enum SettingsFile {
    private enum Kind {
        case bool(WritableKeyPath<Preferences, Bool>)
        case choice([(value: String, title: String)])
        case number(WritableKeyPath<Preferences, Double>, ClosedRange<Double>, example: String)
        /// Free text, checked by `TimeFormat` when it is not empty.
        case timeFormat
    }

    private struct Entry {
        let name: String
        let kind: Kind
    }

    private static func choices<T: RawRepresentable & CaseIterable>(_ type: T.Type, _ title: (T) -> String) -> Kind
        where T.RawValue == String {
        .choice(T.allCases.map { ($0.rawValue, title($0)) })
    }

    private static let entries: [Entry] = [
        Entry(name: "newTimer.color", kind: choices(NoteColor.self, \.title)),
        Entry(name: "newTimer.opacity", kind: .number(\.appearance.opacity, Appearance.opacityRange, example: "0.7")),
        Entry(name: "newTimer.floating", kind: .bool(\.appearance.floating)),
        Entry(name: "newTimer.followSpaces", kind: .bool(\.appearance.followsSpaces)),
        Entry(name: "window.overFullScreen", kind: .bool(\.overFullScreen)),
        Entry(name: "timer.display", kind: choices(TimeDisplayMode.self, \.title)),
        Entry(name: "timer.format", kind: .timeFormat),
        Entry(name: "timer.pause", kind: .bool(\.pauseEnabled)),
        Entry(name: "compact.doubleClick", kind: choices(CompactDoubleClickAction.self, \.title)),
        Entry(name: "compact.labelRatio", kind: .number(\.labelRatio, Preferences.labelRatioRange, example: "0.3")),
        Entry(name: "compact.labelScale", kind: .number(\.labelScale, Preferences.labelScaleRange, example: "0.8")),
        Entry(name: "compact.labelPosition", kind: choices(CompactLabelPosition.self, \.title)),
        Entry(name: "compact.labelAlign", kind: choices(TextAlign.self, \.title)),
        Entry(name: "compact.timeAlign", kind: choices(TextAlign.self, \.title)),
        Entry(name: "compact.longLabel", kind: choices(LongLabelStyle.self, \.title)),
        Entry(name: "input.longInput", kind: choices(LongInputStyle.self, \.title)),
        Entry(name: "finish.sound", kind: .bool(\.soundEnabled)),
        Entry(name: "finish.notification", kind: .bool(\.notificationsEnabled)),
        Entry(name: "finish.confetti", kind: .bool(\.confettiEnabled))
    ]

    /// Every setting name, in the order the file lists them.
    public static var names: [String] { entries.map(\.name) }

    private static func text(of name: String, in preferences: Preferences) -> String {
        switch name {
        case "newTimer.color": return preferences.appearance.color.rawValue
        case "timer.display": return preferences.effectiveDisplayMode.rawValue
        case "compact.doubleClick": return preferences.effectiveCompactDoubleClickAction.rawValue
        case "input.longInput": return preferences.effectiveLongInputStyle.rawValue
        case "compact.labelPosition": return preferences.effectiveCompactLabelPosition.rawValue
        case "compact.labelAlign": return preferences.effectiveCompactLabelAlignment.rawValue
        case "compact.timeAlign": return preferences.effectiveCompactTimeAlignment.rawValue
        case "compact.longLabel": return preferences.effectiveLongLabelStyle.rawValue
        default: return ""
        }
    }

    private static func set(_ value: String, of name: String, in preferences: inout Preferences) {
        switch name {
        case "newTimer.color": preferences.appearance.color = NoteColor(rawValue: value)!
        case "timer.display":
            preferences.displayMode = TimeDisplayMode(rawValue: value)!
            preferences.showSeconds = preferences.displayMode == .seconds
        case "compact.doubleClick": preferences.compactDoubleClickAction = CompactDoubleClickAction(rawValue: value)!
        case "input.longInput": preferences.longInputStyle = LongInputStyle(rawValue: value)!
        case "compact.labelPosition": preferences.compactLabelPosition = CompactLabelPosition(rawValue: value)!
        case "compact.labelAlign": preferences.compactLabelAlignment = TextAlign(rawValue: value)!
        case "compact.timeAlign": preferences.compactTimeAlignment = TextAlign(rawValue: value)!
        case "compact.longLabel": preferences.longLabelStyle = LongLabelStyle(rawValue: value)!
        default: break
        }
    }

    /// One setting per line, in a fixed order, so the file reads like a list.
    public static func encode(_ preferences: Preferences) -> Data {
        func quoted(_ text: String) -> String { String(decoding: try! JSONEncoder().encode(text), as: UTF8.self) }
        let lines = entries.map { entry -> String in
            let value: String
            switch entry.kind {
            case .bool(let path): value = preferences[keyPath: path] ? "true" : "false"
            case .choice: value = quoted(text(of: entry.name, in: preferences))
            case .number(let path, _, _):
                // The slider gives long fractions; two decimals are what the settings window shows.
                let rounded = (preferences[keyPath: path] * 100).rounded() / 100
                value = String(format: "%.2f", rounded)
            case .timeFormat: value = quoted(preferences.timeFormat ?? "")
            }
            return "  \(quoted(entry.name)): \(value)"
        }
        return Data(("{\n" + lines.joined(separator: ",\n") + "\n}\n").utf8)
    }

    /// Reads settings.json on top of the defaults. Comments and a comma after the last line are accepted, as in
    /// VS Code; a misspelt name or a wrong value is an error that names it, so a typo does not go unnoticed.
    public static func decode(_ data: Data) throws -> Preferences {
        let object: [String: SettingValue]
        do {
            let decoder = JSONDecoder()
            decoder.allowsJSON5 = true
            object = try decoder.decode([String: SettingValue].self, from: data)
        } catch {
            throw SettingsError("JSONの形が正しくありません。{ \"timer.display\": \"seconds\" } のように、{ } の中に「\"名前\": 値」をカンマで区切って並べてください。文字の値は \" \" で囲みます。")
        }
        var preferences = Preferences()
        // A file without these lines means the defaults, not the old fallbacks of state.json.
        preferences.displayMode = preferences.effectiveDisplayMode
        preferences.compactDoubleClickAction = preferences.effectiveCompactDoubleClickAction
        preferences.longInputStyle = preferences.effectiveLongInputStyle
        preferences.overFullScreen = preferences.overFullScreen
        preferences.labelRatio = preferences.labelRatio
        preferences.labelScale = preferences.labelScale
        preferences.compactLabelPosition = preferences.effectiveCompactLabelPosition
        preferences.compactLabelAlignment = preferences.effectiveCompactLabelAlignment
        preferences.compactTimeAlignment = preferences.effectiveCompactTimeAlignment
        preferences.longLabelStyle = preferences.effectiveLongLabelStyle
        for (name, value) in object.sorted(by: { $0.key < $1.key }) {
            guard let entry = entries.first(where: { $0.name == name }) else {
                throw SettingsError("「\(name)」という設定はありません。使える名前: " + names.joined(separator: "、"))
            }
            switch (entry.kind, value) {
            case (.bool(let path), .bool(let flag)):
                preferences[keyPath: path] = flag
            case (.bool, _):
                throw SettingsError("「\(name)」は true か false で書いてください（\" \" で囲みません）。")
            case (.choice(let options), .string(let text)) where options.contains(where: { $0.value == text }):
                set(text, of: name, in: &preferences)
            case (.choice(let options), _):
                let list = options.map { "\"\($0.value)\"（\($0.title)）" }.joined(separator: "・")
                throw SettingsError("「\(name)」は \(list) のどれかで書いてください。")
            case (.number(let path, let range, _), .number(let number)) where range.contains(number):
                preferences[keyPath: path] = number
            case (.number(_, let range, let example), _):
                throw SettingsError("「\(name)」は \(range.lowerBound) から \(range.upperBound) までの数で書いてください（例: \(example)）。")
            case (.timeFormat, .string(let text)):
                if !text.isEmpty {
                    do { _ = try TimeFormat(text) } catch let error as SettingsError {
                        throw SettingsError("「\(name)」: " + error.message)
                    }
                }
                preferences.timeFormat = text.isEmpty ? nil : text
            case (.timeFormat, _):
                throw SettingsError("「\(name)」は \"H:MM:SS\" のように \" \" で囲んで書いてください。使わないときは \"\" です。")
            }
        }
        return preferences
    }
}

/// One value of settings.json, before it is checked against the setting it belongs to.
enum SettingValue: Decodable, Equatable {
    case bool(Bool), number(Double), string(String), other

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let flag = try? container.decode(Bool.self) { self = .bool(flag) }
        else if let number = try? container.decode(Double.self) { self = .number(number) }
        else if let text = try? container.decode(String.self) { self = .string(text) }
        else { self = .other }
    }
}

public struct SettingsStore {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func data() throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    public func load() throws -> Preferences {
        try data().map { try SettingsFile.decode($0) } ?? Preferences()
    }

    @discardableResult public func save(_ preferences: Preferences) throws -> Data {
        let data = SettingsFile.encode(preferences)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return data
    }

    /// The settings at launch. settings.json wins when it is there. Without it, the settings that older versions
    /// kept in state.json move into a new settings.json (the defaults when there were none, so the file is there
    /// to edit), and `state` forgets them so the next save of state.json leaves them out. A broken settings.json
    /// throws and leaves `state` as it was, so the old settings are not lost before the file is fixed.
    public func loadAtLaunch(moving state: inout AppState) throws -> (preferences: Preferences, data: Data) {
        if let data = try data() {
            let preferences = try SettingsFile.decode(data)
            state.legacyPreferences = nil
            return (preferences, data)
        }
        let data = try save(state.legacyPreferences ?? Preferences())
        state.legacyPreferences = nil
        // Read back, so the settings in use are exactly what the file says.
        return (try SettingsFile.decode(data), data)
    }
}
