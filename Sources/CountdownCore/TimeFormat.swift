import Foundation

/// A format for the remaining time, written in settings.json as `"timer.format"`, such as `"H:MM:SS"` or
/// `"[H時間]M分"`.
///
/// - `D` `H` `M` `S` are days, hours, minutes and seconds. Repeating a letter pads with zeros to that many digits
///   (`MM` shows 5 as `05`).
/// - Any other character is shown as it is, except other capital letters (A–Z), which are reserved so a typo is
///   caught. Text in `'...'` is always shown as it is; `''` is one `'`.
/// - The largest unit in the format takes everything above it: `M:SS` shows two hours as `120:00`.
/// - The remaining time is rounded up to the smallest unit in the format, as the built-in displays do.
/// - `[...]` is left out while the time it holds, together with every larger unit, is zero: `[H時間]M分` shows
///   `5分` and `1時間5分`.
public struct TimeFormat: Equatable {
    public enum Unit: Int, CaseIterable, Comparable {
        case second = 1, minute = 60, hour = 3600, day = 86400

        var letter: Character {
            switch self {
            case .second: return "S"
            case .minute: return "M"
            case .hour: return "H"
            case .day: return "D"
            }
        }

        init?(letter: Character) {
            guard let unit = Unit.allCases.first(where: { $0.letter == letter }) else { return nil }
            self = unit
        }

        public static func < (lhs: Unit, rhs: Unit) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    enum Part: Equatable {
        case text(String)
        case field(Unit, digits: Int)
        case optional([Part])
    }

    let parts: [Part]
    /// The units that appear in the format, smallest first.
    let units: [Unit]

    public init(_ pattern: String) throws {
        var parts: [Part] = []
        var section: [Part]?
        var characters = Array(pattern)[...]

        func append(_ part: Part) {
            if section != nil { section!.append(part) } else { parts.append(part) }
        }
        func appendText(_ text: String) {
            let current = section ?? parts
            if case .text(let before)? = current.last {
                let merged = Part.text(before + text)
                if section != nil { section![section!.count - 1] = merged } else { parts[parts.count - 1] = merged }
            } else {
                append(.text(text))
            }
        }

        while let character = characters.popFirst() {
            switch character {
            case "'":
                if characters.first == "'" {
                    characters.removeFirst()
                    appendText("'")
                    continue
                }
                guard let end = characters.firstIndex(of: "'") else {
                    throw SettingsError("「'」が閉じていません。そのまま表示したい文字は '...' のように「'」で囲んでください。")
                }
                appendText(String(characters[..<end]))
                characters = characters[characters.index(after: end)...]
            case "[":
                guard section == nil else {
                    throw SettingsError("[ ] の中に [ ] は入れられません。")
                }
                section = []
            case "]":
                guard let finished = section else {
                    throw SettingsError("「]」に対応する「[」がありません。")
                }
                guard finished.contains(where: { if case .field = $0 { return true } else { return false } }) else {
                    throw SettingsError("[ ] の中には D・H・M・S のどれかを入れてください（例: [H時間]）。")
                }
                section = nil
                parts.append(.optional(finished))
            default:
                if let unit = Unit(letter: character) {
                    var digits = 1
                    while characters.first == character {
                        characters.removeFirst()
                        digits += 1
                    }
                    append(.field(unit, digits: digits))
                } else if character.isASCII, character.isUppercase {
                    throw SettingsError("「\(character)」は使えない記号です。使えるのは D（日）・H（時）・M（分）・S（秒）です。文字として出したいときは '\(character)' のように「'」で囲んでください。")
                } else {
                    appendText(String(character))
                }
            }
        }
        if section != nil {
            throw SettingsError("「[」が閉じていません。隠したい部分を [ ] で囲んでください（例: [H時間]M分）。")
        }

        func unitsIn(_ parts: [Part]) -> [Unit] {
            parts.flatMap { part -> [Unit] in
                switch part {
                case .field(let unit, _): return [unit]
                case .optional(let inner): return unitsIn(inner)
                case .text: return []
                }
            }
        }
        let used = Set(unitsIn(parts)).sorted()
        guard !used.isEmpty else {
            throw SettingsError("D（日）・H（時）・M（分）・S（秒）のどれかを入れてください（例: H:MM:SS）。記号は大文字で書きます。")
        }
        self.parts = parts
        self.units = used
    }

    public func text(seconds: TimeInterval) -> String {
        let safe = seconds.isFinite ? max(0, min(seconds, TimeInterval(Int.max / 2))) : 0
        let smallest = units[0].rawValue
        // The time in whole seconds, rounded up to the smallest unit shown.
        let total = Int(ceil(safe / Double(smallest))) * smallest

        func value(of unit: Unit) -> Int {
            let amount = total / unit.rawValue
            guard let larger = units.first(where: { $0 > unit }) else { return amount }
            return amount % (larger.rawValue / unit.rawValue)
        }
        func render(_ parts: [Part]) -> String {
            parts.map { part -> String in
                switch part {
                case .text(let text):
                    return text
                case .field(let unit, let digits):
                    let number = String(value(of: unit))
                    return String(repeating: "0", count: max(0, digits - number.count)) + number
                case .optional(let inner):
                    let smallestInside = inner.compactMap { part -> Unit? in
                        if case .field(let unit, _) = part { return unit } else { return nil }
                    }.min()!
                    return total / smallestInside.rawValue == 0 ? "" : render(inner)
                }
            }.joined()
        }
        return render(parts)
    }
}
