import Foundation

public enum NoteColor: String, Codable, CaseIterable {
    case yellow, mint, blue, pink, purple, neutral

    public var title: String {
        switch self {
        case .yellow: return "イエロー"
        case .mint: return "ミント"
        case .blue: return "ブルー"
        case .pink: return "ピンク"
        case .purple: return "パープル"
        case .neutral: return "ニュートラル"
        }
    }
}

public struct Appearance: Codable, Equatable {
    public var color: NoteColor = .yellow
    public var opacity = 0.7
    public var floating = true
    /// Shown on every desktop. When false the timer stays on the desktop where it is.
    public var followsSpaces = true
    /// Also shown over another app's full screen; see `showsOverFullScreen`.
    public var overFullScreen = false
    /// Only a timer in front of other windows on every desktop can also be over a full-screen one.
    public var showsOverFullScreen: Bool { overFullScreen && floating && followsSpaces }
    public static let opacityRange = 0.15...1.0
    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        color = try container.decode(NoteColor.self, forKey: .color)
        opacity = try container.decode(Double.self, forKey: .opacity)
        floating = try container.decode(Bool.self, forKey: .floating)
        // Missing in files from versions where every timer followed and none was over a full screen.
        followsSpaces = try container.decodeIfPresent(Bool.self, forKey: .followsSpaces) ?? true
        overFullScreen = try container.decodeIfPresent(Bool.self, forKey: .overFullScreen) ?? false
    }
}

public enum CompactDoubleClickAction: String, Codable, CaseIterable {
    case clickedArea, time, label

    public var title: String {
        switch self {
        case .clickedArea: return "クリックした場所に合わせる"
        case .time: return "常に時間を編集"
        case .label: return "常にラベルを編集"
        }
    }

    public func editsLabel(clickedLabel: Bool) -> Bool {
        self == .label || (self == .clickedArea && clickedLabel)
    }
}

/// How a command too long for one line is shown while typing.
public enum LongInputStyle: String, Codable, CaseIterable {
    /// The input wraps and the window stretches downward to show all of it, then shrinks back.
    case growWindow
    /// The input wraps over the hint and buttons below it; the window keeps its size.
    case overlay

    public var title: String {
        switch self {
        case .growWindow: return "窓ごと伸ばす"
        case .overlay: return "窓の中で重ねて伸ばす"
        }
    }
}

/// Where a compact window puts the label, relative to the time.
public enum CompactLabelPosition: String, Codable, CaseIterable {
    case top, bottom

    public var title: String {
        switch self {
        case .top: return "時間の上"
        case .bottom: return "時間の下"
        }
    }
}

/// Horizontal alignment of a line of text.
public enum TextAlign: String, Codable, CaseIterable {
    case left, center, right

    public var title: String {
        switch self {
        case .left: return "左"
        case .center: return "中央"
        case .right: return "右"
        }
    }
}

/// What a compact window does with a label too long for its width.
public enum LongLabelStyle: String, Codable, CaseIterable {
    /// Cut the end and show "…".
    case truncate
    /// Wrap onto more lines, and make the text smaller only when that is not enough.
    case wrap

    public var title: String {
        switch self {
        case .truncate: return "…で省略"
        case .wrap: return "折り返して縮小"
        }
    }
}

/// The ⌘, settings. Kept in settings.json (`SettingsFile`); older versions kept them in state.json.
public struct Preferences: Codable, Equatable {
    public var appearance = Appearance()
    public var showSeconds = false
    public var displayMode: TimeDisplayMode?
    public var effectiveDisplayMode: TimeDisplayMode { displayMode ?? (showSeconds ? .seconds : .minutes) }
    /// settings.json `"timer.format"`, such as `"H:MM:SS"`. Empty or missing means `displayMode` decides.
    public var timeFormat: String?
    /// The remaining time as the settings say: the format when one is set and valid, otherwise `displayMode`.
    public func remainingText(seconds: TimeInterval) -> String {
        if let pattern = timeFormat, !pattern.isEmpty, let format = try? TimeFormat(pattern) {
            return format.text(seconds: seconds)
        }
        return RemainingTime.text(seconds: seconds, mode: effectiveDisplayMode)
    }
    public var compactDoubleClickAction: CompactDoubleClickAction?
    public var effectiveCompactDoubleClickAction: CompactDoubleClickAction { compactDoubleClickAction ?? .clickedArea }
    public var longInputStyle: LongInputStyle?
    public var effectiveLongInputStyle: LongInputStyle { longInputStyle ?? .growWindow }
    /// How much of a compact window's height the label may take, within `labelRatioRange`. 0 keeps the label at
    /// its usual small size; the label never shrinks below that size.
    public var labelRatioSetting: Double?
    public var labelRatio: Double {
        get { labelRatioSetting ?? 0 }
        set { labelRatioSetting = newValue }
    }
    public static let labelRatioRange: ClosedRange<Double> = 0...0.6
    /// The compact label's smallest text, as a share of the usual 11pt: below 1 the label can be smaller than usual.
    public var labelScaleSetting: Double?
    public var labelScale: Double {
        get { labelScaleSetting ?? 1 }
        set { labelScaleSetting = newValue }
    }
    public static let labelScaleRange: ClosedRange<Double> = 0.6...1
    public var compactLabelPosition: CompactLabelPosition?
    public var effectiveCompactLabelPosition: CompactLabelPosition { compactLabelPosition ?? .top }
    public var compactLabelAlignment: TextAlign?
    public var effectiveCompactLabelAlignment: TextAlign { compactLabelAlignment ?? .center }
    public var compactTimeAlignment: TextAlign?
    public var effectiveCompactTimeAlignment: TextAlign { compactTimeAlignment ?? .center }
    public var longLabelStyle: LongLabelStyle?
    public var effectiveLongLabelStyle: LongLabelStyle { longLabelStyle ?? .truncate }
    public var pauseEnabled = false
    public var soundEnabled = false
    public var notificationsEnabled = false
    public var confettiEnabled = false
    public init() {}
}

public struct WindowFrame: Codable {
    public var x, y, width, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

public struct TimerNote: Codable, Identifiable {
    public var id = UUID()
    public var label = ""
    public var input: String?
    public var specification: TimeSpecification?
    public var deadline: Date?
    public var pausedRemaining: TimeInterval?
    public var completionHandled = false
    public var inputOrder = 0
    public var appearance: Appearance
    public var frame: WindowFrame?
    // Optional fields keep state files created by 0.1 readable.
    public var controlsHidden: Bool?
    public var expandedFrame: WindowFrame?
    /// The compact window's frame, saved when it goes back to the full window, so it comes back the same size.
    public var compactFrame: WindowFrame?
    /// Text size of the full window (1 = 100%), changed with ⌘+ / ⌘− and ⌃⌘+ / ⌃⌘−.
    public var textScale: Double?
    /// Text size of the compact window (⇧⌘U), kept apart from `textScale` so each mode keeps its own size.
    /// nil in files from before the split: the compact window then still uses `textScale`, and it is written
    /// out (also as 1.0) the first time either size changes, so the two never move together again.
    public var compactTextScale: Double?
    public var automation: AutomationRun?
    /// Set while the note runs `every` (or `hourly`), and kept after it ends or is stopped.
    public var repeating: RepeatRun?
    // Hourly timers before `every` saved these three fields. `AppState.migrate()` turns them into `repeating`.
    public var hourlyAligned: Bool?
    public var hourlyCount: Int?
    public var hourlyLimit: Int?

    public var isCompact: Bool { controlsHidden == true }
    public var effectiveTextScale: Double { scale(compact: isCompact) }
    /// Text size of the full (`compact` false) or the compact window, inside the zoom range.
    public func scale(compact: Bool) -> Double {
        let raw = compact ? compactTextScale ?? textScale : textScale
        return min(Zoom.maximum, max(Zoom.minimum, raw ?? 1))
    }
    /// Sets the text size of the full or the compact window and leaves the other one as it is.
    public mutating func setScale(_ scale: Double?, compact: Bool) {
        if compactTextScale == nil { compactTextScale = self.scale(compact: true) }
        if compact { compactTextScale = scale ?? 1 }
        else { textScale = scale == 1 ? nil : scale }
    }
    /// Relative times pause, also while repeating (`every 30m`). Clock-aligned repeats such as `hourly` do not.
    public var canPause: Bool { automation == nil && specification?.canPause == true }
    public var isRepeating: Bool { automation != nil || repeating?.stopped == false }
    /// True after the user stopped an automation or a repeating timer.
    public var isStopped: Bool { automation?.stopped == true || repeating?.stopped == true }

    /// The next top of the hour strictly after `date`.
    public static func nextHour(after date: Date, calendar: Calendar = .current) -> Date {
        calendar.nextDate(after: date, matching: DateComponents(minute: 0, second: 0), matchingPolicy: .nextTime)
            ?? calendar.dateInterval(of: .hour, for: date)?.end
            ?? date.addingTimeInterval(3600)
    }

    public init(appearance: Appearance = Appearance()) { self.appearance = appearance }

    public func remaining(at now: Date) -> TimeInterval? {
        if let pausedRemaining { return pausedRemaining }
        return deadline.map { max(0, $0.timeIntervalSince(now)) }
    }

    public func isFinished(at now: Date) -> Bool {
        pausedRemaining == nil && deadline.map { $0 <= now } == true
    }

    public mutating func start(input: String, specification: TimeSpecification, now: Date, order: Int) throws {
        let end = try specification.deadline(from: now)
        self.input = input
        self.specification = specification
        automation = nil
        repeating = nil
        deadline = end
        pausedRemaining = nil
        completionHandled = false
        inputOrder = order
    }

    public mutating func pause(at now: Date) {
        guard canPause, pausedRemaining == nil,
              let deadline, deadline > now else { return }
        pausedRemaining = deadline.timeIntervalSince(now)
        self.deadline = nil
    }

    public mutating func resume(at now: Date) {
        guard let pausedRemaining else { return }
        deadline = now.addingTimeInterval(pausedRemaining)
        self.pausedRemaining = nil
    }

    /// Returns true once per eligible completion, including automation boundaries and repeated rounds.
    public mutating func completeIfNeeded(at now: Date, allowEffects: Bool, calendar: Calendar = .current) -> Bool {
        if repeating?.stopped == false { return advanceRepeat(at: now, allowEffects: allowEffects, calendar: calendar) }
        if automation != nil { return advanceAutomation(at: now, allowEffects: allowEffects) }
        guard isFinished(at: now), !completionHandled else { return false }
        completionHandled = true
        return allowEffects
    }

    /// Starts the next round from the end of the last one, so `every 30m` keeps its rhythm and `every 12:00` moves to the next day.
    private mutating func advanceRepeat(at now: Date, allowEffects: Bool, calendar: Calendar) -> Bool {
        guard var run = repeating, !completionHandled, isFinished(at: now), let reached = deadline else { return false }
        // Counts every round that ended before now, including ones passed during sleep.
        var passed = 1
        var last = reached
        var next = (try? run.nextBoundary(after: reached, calendar: calendar)) ?? reached.addingTimeInterval(3600)
        let remaining = run.limit.map { $0 - run.count } ?? Int.max
        if case .duration(let seconds) = run.specification, next <= now {
            let skipped = min(Int(now.timeIntervalSince(reached) / seconds), remaining - 1)
            passed += skipped
            last = reached.addingTimeInterval(seconds * Double(skipped))
            next = last.addingTimeInterval(seconds)
        }
        while next <= now, passed < remaining {
            passed += 1
            last = next
            next = (try? run.nextBoundary(after: next, calendar: calendar)) ?? next.addingTimeInterval(3600)
        }
        run.count += passed
        repeating = run
        if passed >= remaining {
            // Finish on the last counted round. Like automations, a limit reached during sleep is not replayed.
            deadline = last
            completionHandled = true
            return allowEffects && next > now
        }
        deadline = next
        completionHandled = false
        return allowEffects
    }

    public mutating func start(automation definition: AutomationDefinition, now: Date, order: Int,
                               calendar: Calendar = .current) throws {
        let run = try AutomationRun(definition: definition, now: now, calendar: calendar)
        automation = run
        repeating = nil
        input = definition.name
        specification = .date(run.deadlines.last!)
        pausedRemaining = nil
        completionHandled = false
        inputOrder = order
        _ = advanceAutomation(at: now, allowEffects: false)
    }

    public mutating func start(repeating request: RepeatRequest, now: Date, order: Int, calendar: Calendar = .current) throws {
        let run = RepeatRun(object: request.object, specification: request.specification, limit: request.limit)
        let end = try run.nextBoundary(after: now, calendar: calendar)
        repeating = run
        automation = nil
        input = request.input
        specification = request.specification
        if label.isEmpty { label = run.title }
        deadline = end
        pausedRemaining = nil
        completionHandled = false
        inputOrder = order
    }

    /// `hourly` (`every :00`), optionally limited with `-c`.
    public mutating func startHourly(now: Date, order: Int, limit: Int? = nil, calendar: Calendar = .current) {
        try! start(repeating: .hourly(limit: limit), now: now, order: order, calendar: calendar)
    }

    public mutating func stopAutomation(at now: Date) {
        guard isRepeating else { return }
        automation?.stopped = true
        repeating?.stopped = true
        deadline = now
        pausedRemaining = nil
        completionHandled = true
    }

    /// Converts an hourly timer saved before `every` existed. Old `hourly 3` input becomes `hourly -c 3`.
    mutating func migrateLegacyHourly() {
        defer { hourlyAligned = nil; hourlyCount = nil; hourlyLimit = nil }
        guard repeating == nil, let aligned = hourlyAligned else { return }
        let words = (input ?? "").split(whereSeparator: { $0.isWhitespace })
        let wasHourly = words.first == "hourly" && words.count <= 2
        guard aligned || wasHourly else { return }
        let limit = hourlyLimit ?? (words.count == 2 ? Int(words[1]) : nil)
        let request = RepeatRequest.hourly(limit: limit)
        repeating = RepeatRun(object: request.object, specification: request.specification,
                              count: hourlyCount ?? 0, limit: limit, stopped: !aligned)
        input = request.input
        specification = request.specification
    }

    private mutating func advanceAutomation(at now: Date, allowEffects: Bool) -> Bool {
        guard var run = automation, !run.stopped else { return false }
        let target = run.deadlines.firstIndex { $0 > now } ?? (run.deadlines.count - 1)
        let finished = now >= run.deadlines.last!
        let boundary = target > run.currentIndex || (finished && !completionHandled)
        run.currentIndex = target
        label = run.definition.steps[target].label
        deadline = run.deadlines[target]
        completionHandled = finished
        automation = run
        return boundary && allowEffects && (run.definition.completionEffect == .each
            || (run.definition.completionEffect == .last && finished))
    }
}

public struct AppState: Codable {
    public var version = 1
    /// The settings that state.json held before settings.json. Read only to move them there at launch
    /// (`SettingsStore.loadAtLaunch`); once moved it is nil, and state.json no longer has them.
    public var legacyPreferences: Preferences?
    public var open: [TimerNote] = []
    public var closed: [TimerNote] = []
    public var sequence = 0
    public init() {}

    enum CodingKeys: String, CodingKey {
        case version, legacyPreferences = "preferences", open, closed, sequence
    }

    public var previous: TimerNote? {
        open.filter { $0.specification != nil }.max { $0.inputOrder < $1.inputOrder }
            ?? closed.last { $0.specification != nil }
    }

    /// Brings notes saved by older versions to the current fields.
    public mutating func migrate() {
        for index in open.indices { open[index].migrateLegacyHourly() }
        for index in closed.indices { closed[index].migrateLegacyHourly() }
    }

    public mutating func archive(_ id: UUID) {
        guard let index = open.firstIndex(where: { $0.id == id }) else { return }
        closed.append(open.remove(at: index))
        if closed.count > 30 { closed.removeFirst(closed.count - 30) }
    }

    public mutating func restoreLast() -> TimerNote? {
        guard let note = closed.popLast() else { return nil }
        open.append(note)
        return note
    }
}

public struct StateStore {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func load() throws -> AppState {
        guard FileManager.default.fileExists(atPath: url.path) else { return AppState() }
        var state = try JSONDecoder().decode(AppState.self, from: Data(contentsOf: url))
        guard state.version == 1 else { throw CocoaError(.coderReadCorrupt) }
        state.migrate()
        for note in state.open + state.closed { try note.automation?.validate() }
        return state
    }

    public func save(_ state: AppState) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(state).write(to: url, options: .atomic)
    }
}
