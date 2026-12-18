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
/// - `/N` after the smallest unit rounds it up in steps of N: `[H時間]M/30分` shows 1時間23分 as `1時間30分`.
/// - `#N` and a letter counts how many blocks of that length are left, rounded up: `#30M` is the number of
///   30-minute blocks (`3` for 1時間23分). `##` is one `#`. `.00` right after it shows that many decimals,
///   cut off: `#30M.00` is `2.76`.
/// - `[...]` is left out while the time it holds, together with every larger unit, is zero: `[H時間]M分` shows
///   `5分` and `1時間5分`. A part with only a `#` count is left out while the count is zero.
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
        case field(Unit, digits: Int, step: Int)
        /// How many blocks of `span` seconds are left.
        case count(span: Int, digits: Int, decimals: Int)
        case optional([Part])
    }

    let parts: [Part]
    /// The units that appear in the format, smallest first.
    let units: [Unit]
    /// The step of the smallest unit (`M/30` → 30), 1 without one.
    let step: Int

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

        func number() -> Int? {
            let digits = characters.prefix(while: { $0.isASCII && $0.isNumber })
            guard !digits.isEmpty else { return nil }
            characters = characters.dropFirst(digits.count)
            return Int(String(digits)) ?? Int.max
        }
        func repeats(of letter: Character) -> Int {
            var count = 1
            while characters.first == letter {
                characters.removeFirst()
                count += 1
            }
            return count
        }
        func isPart(_ part: Part) -> Bool {
            switch part {
            case .field, .count: return true
            default: return false
            }
        }

        while let character = characters.popFirst() {
            switch character {
            case "#":
                if characters.first == "#" {
                    characters.removeFirst()
                    appendText("#")
                    continue
                }
                guard let size = number() else { appendText("#"); continue }
                guard let letter = characters.first, let unit = Unit(letter: letter) else {
                    throw SettingsError("「#」の後ろは #30M のように、数と D・H・M・S のどれかを続けてください（30分が何個分残っているか）。「#」そのものは ## と書きます。")
                }
                characters.removeFirst()
                guard size > 0, size <= 1_000_000 else {
                    throw SettingsError("「#\(size)\(letter)」の数は 1 以上にしてください。")
                }
                let digits = repeats(of: letter)
                // `.00` right after the count: that many decimals, cut off rather than rounded up.
                var decimals = 0
                if characters.first == ".", characters.dropFirst().first == "0" {
                    characters.removeFirst()
                    while characters.first == "0" {
                        characters.removeFirst()
                        decimals += 1
                    }
                    guard decimals <= 6 else { throw SettingsError("小数は6桁までにしてください。") }
                }
                append(.count(span: size * unit.rawValue, digits: digits, decimals: decimals))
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
                guard finished.contains(where: isPart) else {
                    throw SettingsError("[ ] の中には D・H・M・S のどれかを入れてください（例: [H時間]）。")
                }
                section = nil
                parts.append(.optional(finished))
            default:
                if let unit = Unit(letter: character) {
                    let digits = repeats(of: character)
                    var step = 1
                    if characters.first == "/" {
                        characters.removeFirst()
                        guard let size = number() else {
                            throw SettingsError("「\(character)/」の後ろには M/30 のように数を書いてください（30分刻み）。「/」を文字として出すときは '/' と書きます。")
                        }
                        guard size > 0, size <= 1_000_000 else {
                            throw SettingsError("「\(character)/\(size)」の数は 1 以上にしてください。")
                        }
                        step = size
                    }
                    append(.field(unit, digits: digits, step: step))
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

        func fieldsIn(_ parts: [Part]) -> [(unit: Unit, step: Int)] {
            parts.flatMap { part -> [(unit: Unit, step: Int)] in
                switch part {
                case .field(let unit, _, let step): return [(unit, step)]
                case .optional(let inner): return fieldsIn(inner)
                case .text, .count: return []
                }
            }
        }
        func hasCount(_ parts: [Part]) -> Bool {
            parts.contains { part in
                switch part {
                case .count: return true
                case .optional(let inner): return hasCount(inner)
                default: return false
                }
            }
        }
        let fields = fieldsIn(parts)
        let used = Set(fields.map(\.unit)).sorted()
        guard !used.isEmpty || hasCount(parts) else {
            throw SettingsError("D（日）・H（時）・M（分）・S（秒）のどれかを入れてください（例: H:MM:SS）。記号は大文字で書きます。")
        }
        var step = 1
        for field in fields where field.step != 1 {
            guard field.unit == used[0] else {
                throw SettingsError("「/」の刻みは、書式の一番小さい単位にだけ付けられます（例: [H時間]M/30分）。")
            }
            guard step == 1 || step == field.step else {
                throw SettingsError("「\(field.unit.letter)/」の刻みが2通り書かれています。1つにそろえてください。")
            }
            step = field.step
        }
        self.parts = parts
        self.units = used
        self.step = step
    }

    public func text(seconds: TimeInterval) -> String {
        let safe = seconds.isFinite ? max(0, min(seconds, TimeInterval(Int.max / 2))) : 0
        // The time in whole seconds, rounded up to the smallest unit shown (and its step).
        let grain = (units.first?.rawValue ?? 1) * step
        let total = Int(ceil(safe / Double(grain))) * grain
        /// Whole blocks are rounded up, so the last block reads 1 until the end. With decimals the count is cut off
        /// instead, so it never shows more than is left. Returned scaled: 2.76 with two decimals is 276.
        func count(span: Int, decimals: Int) -> Int {
            guard decimals > 0 else { return Int(ceil(safe / Double(span))) }
            let scaled = (safe * pow(10, Double(decimals)) / Double(span)).rounded(.down)
            return scaled < 9e18 ? Int(scaled) : Int.max / 2
        }
        func decimal(_ scaled: Int, digits: Int, decimals: Int) -> String {
            guard decimals > 0 else { return padded(scaled, digits) }
            var unit = 1
            for _ in 0..<decimals { unit *= 10 }
            return padded(scaled / unit, digits) + "." + padded(scaled % unit, decimals)
        }
        func padded(_ value: Int, _ digits: Int) -> String {
            let number = String(value)
            return String(repeating: "0", count: max(0, digits - number.count)) + number
        }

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
                case .field(let unit, let digits, _):
                    return padded(value(of: unit), digits)
                case .count(let span, let digits, let decimals):
                    return decimal(count(span: span, decimals: decimals), digits: digits, decimals: decimals)
                case .optional(let inner):
                    let smallestInside = inner.compactMap { part -> Unit? in
                        if case .field(let unit, _, _) = part { return unit } else { return nil }
                    }.min()
                    if let smallestInside { return total / smallestInside.rawValue == 0 ? "" : render(inner) }
                    let counts = inner.compactMap { part -> Int? in
                        if case .count(let span, _, let decimals) = part { return count(span: span, decimals: decimals) } else { return nil }
                    }
                    return counts.allSatisfy { $0 == 0 } ? "" : render(inner)
                }
            }.joined()
        }
        return render(parts)
    }
}
