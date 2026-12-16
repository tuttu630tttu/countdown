import Foundation

/// One section of the usage window, opened by `help <name>` in a timer's input or in ⌘K.
public struct HelpTopic: Equatable, Sendable {
    /// The first name is the one shown in lists; the rest also open this topic (`hourly` opens `every`).
    public let names: [String]
    public let title: String
    /// Plain text. The keyboard topic is written by the app, which knows the current keys.
    public let body: String

    public var name: String { names[0] }

    public init(names: [String], title: String, body: String) {
        self.names = names; self.title = title; self.body = body
    }

    public static let time = HelpTopic(names: ["time"], title: "時間の書き方", body: """
        17:45 / 1745 / 17 / 9:5:3 → 次に来るその時刻まで（過ぎていれば明日）
        3m / 90s / 1h30m → 今からその長さ（h・m・s、最大365日）
        :00 / :30 → 次に来るその分まで
        空欄でEnter → 前回の指定をもう一度
        コロンなしの数字は2桁で時、4桁で時分です。コロンありは左から時・分・秒で、秒を省くと0です。
        """)

    public static let every = HelpTopic(names: ["every", "hourly"], title: "繰り返し（every・hourly）", body: """
        every 30m → 終わるたびに30分をもう一度
        every 12:00 → 毎日12:00
        every :00 / hourly → 毎時ちょうど
        every 30m -c 3 / hourly -c 3 → 3回で終了
        中止するまで続きます。止めるときは右クリックかメニューの「繰り返しタイマーを中止」です。
        """)

    public static let automation = HelpTopic(names: ["automation"], title: "オートメーション", body: """
        保存した名前を入力 → 区間を順番に実行
        名前の途中で出る候補は↑↓で選び、Tabで補完、Enterで開始
        作成と編集は ⌘, の「オートメーションを作成・管理…」から
        「10:30まで講義 → 10m休憩 → 90m講義」のように、時刻と長さを混ぜられます。
        """)

    public static let window = HelpTopic(names: ["window"], title: "窓の操作", body: """
        数字をダブルクリック → 時間を変更（確定するまで元のタイマーが進みます）
        ラベル欄でTab → 時間入力へ
        ラベル欄でEnter → 未開始・終了後は時間入力へ、実行中は編集を終了
        入力中にEsc → 時間の変更を取り消す
        カレンダーボタン → 終了日時を指定
        スライダーボタン → この窓の色・不透明度・最前面表示
        右クリック → 操作UIの表示切り替えなど
        閉じた窓は直近30件まで復元できます。最小化やスリープ中も時間は進みます。
        """)

    public static let keys = HelpTopic(names: ["keys"], title: "キー操作", body: "")

    public static let settings = HelpTopic(names: ["settings"], title: "設定", body: """
        ⌘, で設定画面を開きます。「一般」に窓の色・時間の表示・終了時の音など、「詳細」に一時停止・長い入力などがあります。
        設定は settings.json に入っていて、直接書き換えることもできます（「詳細」の「settings.json を開く」）。
        保存してCountdownに戻ると反映されます。
        """)

    /// Every topic, in the order of the usage window.
    public static let all: [HelpTopic] = [.time, .every, .automation, .window, .keys, .settings]

    public static func named(_ name: some StringProtocol) -> HelpTopic? {
        all.first { $0.names.contains(String(name)) }
    }

    /// `help` alone: what can follow it.
    public static var overview: String {
        "help の後に話題を書くと、その説明に移ります（例: help every）。\n話題: " + all.flatMap(\.names).joined(separator: "・")
    }

    /// The topic asked for by `help`'s object: nil for `help` alone.
    public static func resolve(_ object: String) throws -> HelpTopic? {
        let name = object.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return nil }
        guard let topic = named(name) else { throw HelpError.unknownTopic(name) }
        return topic
    }

    /// `help ev` completes to `help every`, when only one topic name starts that way.
    static func completion(for text: String) -> String? {
        let words = text.split(whereSeparator: { $0.isWhitespace })
        guard words.count == 2, words[0] == InputCommand.help.keyword,
              text.last.map({ !$0.isWhitespace }) == true else { return nil }
        let candidates = all.flatMap(\.names).filter { $0 != words[1] && $0.hasPrefix(words[1]) }
        return candidates.count == 1 ? "\(InputCommand.help.keyword) \(candidates[0])" : nil
    }
}

public enum HelpError: Error, LocalizedError, Equatable {
    case unknownTopic(String)

    public var errorDescription: String? {
        switch self {
        case .unknownTopic(let name):
            return "\(name) という話題はありません。話題: " + HelpTopic.all.flatMap(\.names).joined(separator: "・")
        }
    }
}
