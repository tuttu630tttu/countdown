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
    public init() {}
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

public struct Preferences: Codable {
    public var appearance = Appearance()
    public var showSeconds = false
    public var displayMode: TimeDisplayMode?
    public var effectiveDisplayMode: TimeDisplayMode { displayMode ?? (showSeconds ? .seconds : .minutes) }
    public var compactDoubleClickAction: CompactDoubleClickAction?
    public var effectiveCompactDoubleClickAction: CompactDoubleClickAction { compactDoubleClickAction ?? .clickedArea }
    public var longInputStyle: LongInputStyle?
    public var effectiveLongInputStyle: LongInputStyle { longInputStyle ?? .growWindow }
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
    public var automation: AutomationRun?
    /// Set while the note runs `every` (or `hourly`), and kept after it ends or is stopped.
    public var repeating: RepeatRun?
    /// Set while the note runs a list such as `25m; 5m`, and kept after it ends or is stopped.
    public var list: ListRun?
    // Hourly timers before `every` saved these three fields. `AppState.migrate()` turns them into `repeating`.
    public var hourlyAligned: Bool?
    public var hourlyCount: Int?
    public var hourlyLimit: Int?

    public var isCompact: Bool { controlsHidden == true }
    /// Relative times pause, also while repeating (`every 30m`). Clock-aligned repeats such as `hourly` do not.
    public var canPause: Bool { automation == nil && specification?.canPause == true }
    public var isRepeating: Bool { automation != nil || repeating?.stopped == false || list?.stopped == false }
    /// True after the user stopped an automation, a repeating timer or a list.
    public var isStopped: Bool { automation?.stopped == true || repeating?.stopped == true || list?.stopped == true }
    /// True while an automation or a labelled list sets the label for each step.
    public var labelIsAutomatic: Bool { automation != nil || list?.ownsLabel == true }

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
        list = nil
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
        if list?.stopped == false { return advanceList(at: now, allowEffects: allowEffects, calendar: calendar) }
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
        list = nil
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
        list = nil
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

    /// Runs a list such as `25m -l 集中; 5m -l 休憩`, each element from the end of the one before.
    public mutating func start(list request: ListRequest, now: Date, order: Int, calendar: Calendar = .current) throws {
        var run = ListRun(request)
        let end = try run.start(at: now, calendar: calendar)
        list = run
        automation = nil
        repeating = nil
        input = request.input
        specification = run.current.specification
        if run.ownsLabel { label = run.current.label }
        deadline = end
        pausedRemaining = nil
        completionHandled = false
        inputOrder = order
    }

    /// Moves to the next element once the deadline passes. Elements passed during sleep are skipped without effects.
    private mutating func advanceList(at now: Date, allowEffects: Bool, calendar: Calendar) -> Bool {
        guard var run = list, !completionHandled, isFinished(at: now), let reached = deadline else { return false }
        guard let result = try? run.catchUp(from: reached, now: now, calendar: calendar) else {
            completionHandled = true
            return allowEffects
        }
        list = run
        specification = run.current.specification
        if run.ownsLabel { label = run.current.label }
        deadline = result.deadline
        completionHandled = result.finished
        // Like automations, a list that ran out during sleep is not replayed.
        return allowEffects && (!result.finished || result.passed == 1)
    }

    public mutating func stopAutomation(at now: Date) {
        guard isRepeating else { return }
        automation?.stopped = true
        repeating?.stopped = true
        list?.stopped = true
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
    public var preferences = Preferences()
    public var open: [TimerNote] = []
    public var closed: [TimerNote] = []
    public var sequence = 0
    public init() {}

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
