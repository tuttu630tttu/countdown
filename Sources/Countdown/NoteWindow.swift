import AppKit
import CountdownCore

/// A panel, because macOS shows a Dock app's window over another app's full-screen window only when it is a
/// nonactivating panel. Without `.nonactivatingPanel` it behaves like an ordinary window.
final class CountdownWindow: NSPanel {
    var compactMode = false
    var compactDoubleClick: ((NSPoint) -> Void)?
    private var dragStart: NSPoint?
    private var dragOrigin = NSPoint.zero

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// Esc closes a panel; a timer stays open.
    override func cancelOperation(_ sender: Any?) {}

    func setCompactMode(_ compact: Bool) {
        compactMode = compact
        let savedFrame = frame
        // A hidden title bar still carries the system's titled-window movement
        // restrictions. Remove the title bar itself in the compact mode.
        let overFullScreen = styleMask.intersection(.nonactivatingPanel)
        let style: NSWindow.StyleMask = compact ? [.borderless, .closable, .miniaturizable, .resizable]
            : [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        styleMask = style.union(overFullScreen)
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isMovable = !compact
        isMovableByWindowBackground = !compact
        isExcludedFromWindowsMenu = false
        setFrame(savedFrame, display: true)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        guard compactMode else { return super.constrainFrameRect(frameRect, to: screen) }
        // Compact notes may occupy the unused space beside the Dock.
        guard let screen else { return frameRect }
        var result = frameRect
        result.origin.x = max(screen.frame.minX, min(result.minX, screen.frame.maxX - result.width))
        result.origin.y = max(screen.frame.minY, min(result.minY, screen.visibleFrame.maxY - result.height))
        return result
    }

    override func performClose(_ sender: Any?) {
        if compactMode { close() }
        else { super.performClose(sender) }
    }

    private func startNoteDrag(with event: NSEvent) {
        dragStart = convertPoint(toScreen: event.locationInWindow)
        dragOrigin = frame.origin
    }

    private func dragNote(with event: NSEvent) {
        guard let dragStart else { return }
        let mouse = convertPoint(toScreen: event.locationInWindow)
        let proposed = NSRect(x: dragOrigin.x + mouse.x - dragStart.x,
                              y: dragOrigin.y + mouse.y - dragStart.y, width: frame.width, height: frame.height)
        let target = NSScreen.screens.first { $0.frame.contains(mouse) } ?? screen
        setFrameOrigin(constrainFrameRect(proposed, to: target).origin)
    }

    override func sendEvent(_ event: NSEvent) {
        guard compactMode else { super.sendEvent(event); return }
        switch event.type {
        case .leftMouseDown where event.clickCount == 2:
            // Route double-clicks here even after a first click has started a drag.
            // Pass window coordinates so label clicks retain their own behavior.
            if let compactDoubleClick {
                dragStart = nil
                compactDoubleClick(event.locationInWindow)
                return
            }
            super.sendEvent(event)
        case .leftMouseDown where event.clickCount == 1:
            // Keep the outer edge available for the native resize interaction.
            let interior = NSRect(origin: .zero, size: frame.size).insetBy(dx: 6, dy: 6)
            if interior.contains(event.locationInWindow) {
                makeKeyAndOrderFront(nil)
                startNoteDrag(with: event)
            } else { super.sendEvent(event) }
        case .leftMouseDragged where dragStart != nil: dragNote(with: event)
        case .leftMouseUp where dragStart != nil: dragStart = nil
        default: super.sendEvent(event)
        }
    }
}

extension NoteColor {
    var nsColor: NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let rgb: (CGFloat, CGFloat, CGFloat)
            switch self {
            case .yellow: rgb = (0.99, 0.91, 0.57)
            case .mint: rgb = (0.66, 0.89, 0.74)
            case .blue: rgb = (0.66, 0.83, 0.98)
            case .pink: rgb = (0.98, 0.74, 0.79)
            case .purple: rgb = (0.82, 0.74, 0.98)
            case .neutral: rgb = (0.91, 0.91, 0.91)
            }
            let color = NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
            return dark ? color.blended(withFraction: 0.72, of: .black)! : color
        }
    }
}

final class NoteView: NSView {
    var background: NSColor = .windowBackgroundColor { didSet { needsDisplay = true } }
    var relayout: (() -> Void)?
    var doubleClick: (() -> Void)?
    var rounded = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        background.setFill()
        if rounded { NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14).fill() }
        else { bounds.fill() }
    }
    override func layout() { super.layout(); relayout?() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { doubleClick?() }
        else { super.mouseDown(with: event) }
    }
}

final class CountdownLabel: NSTextField {
    var doubleClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { doubleClick?() }
        else { super.mouseDown(with: event) }
    }
}

private final class NoteLabelField: NSTextField {
    var didFocus: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        didFocus?()
        super.mouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { didFocus?() }
        return accepted
    }
}

/// Insets the text like the rounded bezel did, since the input draws its own box.
final class InputFieldCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect { textRect(rect) }
    override func titleRect(forBounds rect: NSRect) -> NSRect { textRect(rect) }
    // Typing starts in the same place as the drawn text, not over the whole box.
    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?,
                         start selStart: Int, length selLength: Int) {
        super.select(withFrame: textRect(rect), in: controlView, editor: textObj, delegate: delegate,
                     start: selStart, length: selLength)
    }
    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?,
                       event: NSEvent?) {
        super.edit(withFrame: textRect(rect), in: controlView, editor: textObj, delegate: delegate, event: event)
    }
    private func textRect(_ rect: NSRect) -> NSRect {
        rect.insetBy(dx: InputField.textInset.width, dy: InputField.textInset.height)
    }
}

/// The input draws its own white box and focus ring with one fixed corner radius. The rounded bezel stretched its
/// corners into a capsule as a long command wrapped, and drew its focus ring as a one-line capsule in the middle.
final class InputField: NSTextField {
    static let cornerRadius: CGFloat = 6
    static let textInset = NSSize(width: 9, height: 4)
    override class var cellClass: AnyClass? { get { InputFieldCell.self } set {} }

    private var box: NSBezierPath {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        return NSBezierPath(roundedRect: rect, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        box.fill()
        NSColor.separatorColor.setStroke()
        box.stroke()
        super.draw(dirtyRect)
    }

    /// While typing, AppKit keeps the text's clip view at its old height and only re-centres it when the field grows,
    /// so a long command showed one or two lines. Keep it filling the box, inside the text inset.
    func fitEditor() {
        guard let editor = currentEditor() as? NSTextView, let clip = editor.superview as? NSClipView else { return }
        let wanted = bounds.insetBy(dx: Self.textInset.width, dy: Self.textInset.height)
        guard clip.frame != wanted else { return }
        clip.frame = wanted
        editor.scrollRangeToVisible(editor.selectedRange())
    }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius).fill()
    }
}

final class NoteWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {
    let id: UUID
    unowned let app: AppController
    let surface = NoteView()
    private let labelField = NoteLabelField()
    let compactLabel = CountdownLabel(labelWithString: "")
    let inputField = InputField()
    let value = CountdownLabel(labelWithString: "")
    let hint = NSTextField(wrappingLabelWithString: "")
    let start = NSButton(title: "開始", target: nil, action: nil)
    let details = NSButton(title: "", target: nil, action: nil)
    let look = NSButton(title: "", target: nil, action: nil)
    let pause = NSButton(title: "一時停止", target: nil, action: nil)
    var editing = false
    private var editingLabel = false
    private var error: String?
    private var compactMenuItem: NSMenuItem?
    private var stopMenuItem: NSMenuItem?
    private let suggestions = AutomationSuggestions()
    /// Height the window was stretched by so a wrapped (3-line) input fits; given back when the input closes.
    private var inputGrowth: CGFloat = 0

    init(note: TimerNote, app: AppController) {
        self.id = note.id
        self.app = app
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        // AppKit only fully honours this flag at creation, so changing the setting recreates the window.
        if note.appearance.showsOverFullScreen { style.insert(.nonactivatingPanel) }
        let window = CountdownWindow(contentRect: NSRect(x: 0, y: 0, width: 286, height: 196),
            styleMask: style, backing: .buffered, defer: false)
        super.init(window: window)
        window.hidesOnDeactivate = false
        window.animationBehavior = .documentWindow
        window.delegate = self
        window.setCompactMode(note.isCompact)
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 1
        window.isMovableByWindowBackground = !note.isCompact
        window.contentView = surface
        window.compactDoubleClick = { [weak self] location in
            guard let self else { return }
            let labelPoint = self.compactLabel.convert(location, from: nil)
            let clickedLabel = !self.compactLabel.isHidden && self.compactLabel.bounds.contains(labelPoint)
            if self.app.preferences.effectiveCompactDoubleClickAction.editsLabel(clickedLabel: clickedLabel) {
                self.editLabel()
            } else { self.editTime() }
        }
        surface.relayout = { [weak self] in self?.layoutContents() }
        surface.doubleClick = { [weak self] in self?.editTime() }
        value.doubleClick = { [weak self] in self?.editTime() }
        compactLabel.doubleClick = { [weak self] in self?.editLabel() }
        compactLabel.font = .systemFont(ofSize: 11, weight: .medium)
        compactLabel.textColor = .secondaryLabelColor
        compactLabel.alignment = .center
        compactLabel.lineBreakMode = .byTruncatingTail
        compactLabel.maximumNumberOfLines = 1
        compactLabel.setAccessibilityLabel("タイマーのラベル")
        value.maximumNumberOfLines = 1
        value.lineBreakMode = .byClipping
        makeContextMenu()
        labelField.isBordered = false
        labelField.drawsBackground = false
        labelField.placeholderString = "ラベル（任意）"
        labelField.font = .systemFont(ofSize: 13, weight: .medium)
        labelField.delegate = self
        labelField.target = self
        labelField.action = #selector(commitLabel)
        labelField.stringValue = note.label
        labelField.setAccessibilityLabel("タイマーのラベル")
        labelField.didFocus = { [weak self] in self?.beginLabelEditing() }
        inputField.placeholderString = "17:45 / 3m / hourly / 名前"
        inputField.font = .monospacedSystemFont(ofSize: 17, weight: .regular)
        inputField.isBezeled = false
        inputField.isBordered = false
        inputField.drawsBackground = false
        // Long input wraps and the field grows (see layoutContents); Enter still starts the timer.
        inputField.usesSingleLineMode = false
        inputField.cell?.wraps = true
        inputField.cell?.isScrollable = false
        inputField.lineBreakMode = .byWordWrapping
        inputField.delegate = self
        inputField.target = self
        inputField.action = #selector(beginTimer)
        inputField.setAccessibilityLabel("時刻・時間の長さ・オートメーション名")
        suggestions.choose = { [weak self] name in
            self?.inputField.stringValue = name
            self?.suggestions.hide()
            self?.beginTimer()
        }
        value.alignment = .center
        value.setAccessibilityLabel("残り時間")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.maximumNumberOfLines = 2
        for (button, action) in [(start, #selector(beginTimer)),
            (details, #selector(showDetails)), (look, #selector(showAppearance)), (pause, #selector(togglePause))] {
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = .systemFont(ofSize: 11)
            button.target = self
            button.action = action
        }
        setIcon(details, symbol: "calendar", label: "終了日時を指定")
        setIcon(look, symbol: "slider.horizontal.3", label: "色・不透明度・最前面表示・デスクトップへの追従・フルスクリーンへの重ね表示")
        // The input comes last so, in the overlay style, a long command lies over the hint and buttons below it.
        for view in [labelField, compactLabel, value, hint, start, details, look, pause, inputField] { surface.addSubview(view) }
        if !note.isCompact, note.pausedRemaining == nil, note.deadline == nil || note.isFinished(at: Date()) {
            window.initialFirstResponder = inputField
        }
        if let frame = note.frame {
            let saved = NSRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
            if NSScreen.screens.contains(where: {
                let bounds = note.isCompact ? $0.frame : $0.visibleFrame
                return bounds.intersection(saved).width >= 80 && bounds.intersection(saved).height >= 60
            }) {
                window.setFrame(saved, display: false)
            } else { positionNewWindow() }
        } else { positionNewWindow() }
        applyAppearance(note.appearance)
        applyTextScale()
        update(at: Date())
        if let editor = window.fieldEditor(true, for: inputField) as? NSTextView { editor.allowsUndo = true }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func positionNewWindow() {
        guard let screen = NSScreen.main, let window else { return }
        let step = CGFloat(app.controllers.count % 8) * 28
        let bounds = screen.visibleFrame
        window.setFrameTopLeftPoint(NSPoint(x: bounds.maxX - window.frame.width - 24 - step, y: bounds.maxY - 24 - step))
    }

    /// Text size of this window in its current mode (full or compact): 1 is 100%.
    var textScale: CGFloat { CGFloat(app.note(id)?.effectiveTextScale ?? 1) }

    static func minimumContentSize(compact: Bool, scale: CGFloat) -> NSSize {
        let base = compact ? NSSize(width: 120, height: 60) : NSSize(width: 220, height: 164)
        return NSSize(width: ceil(base.width * scale), height: ceil(base.height * scale + (compact ? 0 : titleBarRoom(scale))))
    }

    /// The close, minimize and zoom buttons don't shrink with the text, so below 100% the content keeps
    /// clear of them by moving down this much.
    static func titleBarRoom(_ scale: CGFloat) -> CGFloat { max(0, 32 - 32 * scale) }

    /// Fonts and the smallest window follow the text size; the layout reads `textScale` itself.
    func applyTextScale() {
        guard let window else { return }
        let s = textScale
        compactLabel.font = .systemFont(ofSize: 11 * s, weight: .medium)
        labelField.font = .systemFont(ofSize: 13 * s, weight: .medium)
        inputField.font = .monospacedSystemFont(ofSize: 17 * s, weight: .regular)
        hint.font = .systemFont(ofSize: 11 * s)
        let size: NSControl.ControlSize = s < 0.85 ? .mini : s < 1.15 ? .small : s < 1.6 ? .regular : .large
        for button in [start, details, look, pause] {
            button.controlSize = size
            button.font = .systemFont(ofSize: 11 * s)
            button.image = button.image.map { image in
                image.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11 * s, weight: .regular)) ?? image
            }
        }
        window.contentMinSize = Self.minimumContentSize(compact: app.note(id)?.isCompact == true, scale: s)
        window.contentMaxSize = NSSize(width: 900 * max(1, s), height: 600 * max(1, s))
        surface.needsLayout = true
    }

    enum ZoomKind { case all, window, text }

    /// ⌘+ / ⌘− change window and text together, ⌥⌘ the window only, ⌃⌘ the text only. `.all` with `direction` 0 is ⌘0.
    func zoom(_ kind: ZoomKind, _ direction: Int) {
        guard let window, app.note(id) != nil else { return }
        let old = app.note(id)?.effectiveTextScale ?? 1
        switch kind {
        case .window:
            resizeContent(by: direction > 0 ? 1.1 : 1 / 1.1)
        case .all where direction == 0:
            // ⌘0: 100% text and the size a new window has, also after resizing with the mouse.
            app.modify(id) { $0.setScale(nil, compact: $0.isCompact) }
            applyTextScale()
            let compact = app.note(id)?.isCompact == true
            setContentSize(compact ? NSSize(width: 176, height: 64) : NSSize(width: 286, height: 196))
            update(at: Date())
        case .text, .all:
            let new = Zoom.step(old, by: direction)
            guard new != old else { NSSound.beep(); return } // already at 50% or 300%
            app.modify(id) { $0.setScale(new, compact: $0.isCompact) }
            applyTextScale()
            if kind == .all { resizeContent(by: CGFloat(new / old)) }
            else {
                // The window grows if the bigger text no longer fits its smallest size.
                let content = window.contentRect(forFrameRect: window.frame).size
                let minimum = window.contentMinSize
                if content.width < minimum.width || content.height < minimum.height {
                    setContentSize(NSSize(width: max(content.width, minimum.width), height: max(content.height, minimum.height)))
                }
            }
            update(at: Date())
        }
    }

    private func resizeContent(by factor: CGFloat) {
        guard let window else { return }
        let content = window.contentRect(forFrameRect: window.frame).size
        // Scale the window's own size, not the stretch for a long input.
        let base = NSSize(width: content.width, height: content.height - inputGrowth)
        setContentSize(NSSize(width: (base.width * factor).rounded(), height: (base.height * factor).rounded()))
    }

    /// Resizes with the top-left corner fixed, between the window's limits and inside the screen.
    func setContentSize(_ wanted: NSSize) {
        guard let window else { return }
        var size = wanted
        size.width = max(window.contentMinSize.width, min(window.contentMaxSize.width, size.width))
        size.height = max(window.contentMinSize.height, min(window.contentMaxSize.height, size.height))
        let compact = app.note(id)?.isCompact == true
        if let screen = window.screen ?? NSScreen.main {
            let room = window.contentRect(forFrameRect: compact ? screen.frame : screen.visibleFrame).size
            size.width = min(size.width, room.width)
            size.height = min(size.height, room.height)
        }
        inputGrowth = 0
        let top = window.frame.maxY
        window.setContentSize(size)
        window.setFrameTopLeftPoint(NSPoint(x: window.frame.minX, y: top))
        if let screen = window.screen {
            var frame = window.constrainFrameRect(window.frame, to: screen)
            let bounds = compact ? screen.frame : screen.visibleFrame
            frame.origin.x = max(bounds.minX, min(frame.minX, bounds.maxX - frame.width))
            frame.origin.y = max(bounds.minY, min(frame.minY, bounds.maxY - frame.height))
            window.setFrame(frame, display: true)
        }
        saveFrame()
        fitWindowToInput()
    }

    func applyAppearance(_ appearance: Appearance) {
        window?.level = appearance.floating ? .floating : .normal
        // `.managed` keeps a floating window on one desktop, and Mission Control can move it to another.
        window?.collectionBehavior = appearance.followsSpaces ? [.canJoinAllSpaces, .fullScreenAuxiliary]
            : [.managed, .participatesInCycle, .fullScreenAuxiliary]
        surface.background = appearance.color.nsColor.withAlphaComponent(appearance.opacity)
        window?.invalidateShadow()
    }

    func update(at now: Date, focusTimeOnCompletion: Bool = true) {
        guard let note = app.note(id) else { return }
        let title = note.label.isEmpty ? "タイマー" : note.label
        if let window, window.title != title {
            window.title = title
            NSApp.changeWindowsItem(window, title: title, filename: false)
        }
        let running = note.deadline != nil && !note.isFinished(at: now) || note.pausedRemaining != nil
        // Automations rename the label per step; repeating timers keep the user's label editable.
        labelField.isEditable = note.automation == nil || !running
        if note.automation != nil { labelField.stringValue = note.label }
        stopMenuItem?.isHidden = !note.isRepeating || !running
        let compact = note.isCompact
        surface.rounded = compact
        let inputMode = !compact && !editingLabel && (editing || !running)
        let justFinished = inputField.isHidden && inputMode && note.isFinished(at: now)
        labelField.isHidden = compact
        compactLabel.isHidden = !compact || note.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        compactLabel.stringValue = note.label
        let clickAction = app.preferences.effectiveCompactDoubleClickAction
        let labelHelp = clickAction.editsLabel(clickedLabel: true) && labelField.isEditable
            ? "ダブルクリックでラベルを編集" : "ダブルクリックで時間を設定"
        compactLabel.toolTip = note.label + "\n" + labelHelp
        compactLabel.setAccessibilityHelp(labelHelp)
        hint.isHidden = compact
        details.isHidden = compact
        let menuTitle = compact ? "操作UIを表示" : "操作UIを隠す"
        if compactMenuItem?.title != menuTitle { compactMenuItem?.title = menuTitle }
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window?.standardWindowButton(kind)?.isHidden = compact
        }
        inputField.isHidden = !inputMode
        start.isHidden = !inputMode
        value.isHidden = !compact && inputMode
        pause.isHidden = compact || !running || editing || (!app.preferences.pauseEnabled && note.pausedRemaining == nil)
            || !note.canPause
        setIcon(pause, symbol: note.pausedRemaining == nil ? "pause.fill" : "play.fill",
                label: note.pausedRemaining == nil ? "一時停止" : "再開")
        if let seconds = note.remaining(at: now) {
            value.stringValue = app.preferences.remainingText(seconds: seconds)
        }
        if compact || editingLabel {
            if note.isStopped { value.stringValue = "中止しました" }
            else if note.isFinished(at: now) { value.stringValue = "終了しました" }
            else if note.remaining(at: now) == nil { value.stringValue = "時間を設定" }
            else if note.pausedRemaining != nil { value.stringValue += " ⏸" }
        }
        if compact || !inputMode { suggestions.hide() }
        let valueHelp = compact && clickAction.editsLabel(clickedLabel: false) && labelField.isEditable
            ? "ダブルクリックでラベルを編集" : "ダブルクリックで時間を設定"
        value.setAccessibilityHelp(valueHelp + "。右クリックで操作UIを表示できます。")
        value.toolTip = [note.label, note.deadline.map { app.deadlineDescription($0) + " に終了" } ?? "",
            valueHelp + " · 右クリックで操作UIを表示"].filter { !$0.isEmpty }.joined(separator: "\n")
        if inputMode { updatePreview(at: now) }
        else if note.pausedRemaining != nil {
            hint.stringValue = editingLabel ? "一時停止中" : "一時停止中 · 再開するまで時間は進みません"
        }
        else if let deadline = note.deadline {
            let progress = note.repeating.map { "\($0.title) · \($0.progress)\n" }
                ?? note.automation.map { "\($0.definition.name) · \($0.currentIndex + 1)/\($0.deadlines.count)\n" } ?? ""
            hint.stringValue = progress + app.deadlineDescription(deadline) + " に終了"
        } else { hint.stringValue = "" }
        if editingLabel { hint.stringValue = [hint.stringValue, "Tabで時間入力"].filter { !$0.isEmpty }.joined(separator: "\n") }
        hint.textColor = error == nil ? .secondaryLabelColor : .systemRed
        layoutContents()
        if focusTimeOnCompletion, justFinished, NSApp.isActive, window?.isKeyWindow == true,
           !(window?.firstResponder is NSTextView) { focusInput() }
    }

    private func updatePreview(at now: Date) {
        if let error { hint.stringValue = error; return }
        let finished = app.note(id)?.isFinished(at: now) == true && !editing
        let prefix = finished ? (app.note(id)?.isStopped == true ? "中止しました\n" : "終了しました\n") : ""
        let raw = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if raw.isEmpty, app.state.previous == nil {
                hint.stringValue = prefix + "17:45・3m・every 30m・hourly・オートメーション名 · Enterで開始"
                return
            }
            switch try TimerRequest.resolve(raw, previous: app.state.previous, library: app.automations) {
            case .timer(let input, let spec):
                let deadline = try spec.deadline(from: now)
                hint.stringValue = prefix + (raw.isEmpty ? "Enterで \(input) · " : "")
                    + app.deadlineDescription(deadline) + " に終了 · あと " + RemainingTime.text(seconds: deadline.timeIntervalSince(now), showSeconds: true)
            case .automation(let definition):
                let run = try AutomationRun(definition: definition, now: now)
                if run.deadlines.last! <= now { hint.stringValue = prefix + "\(definition.name) · 今日の予定は終了しました" }
                else {
                    let label = definition.steps[run.currentIndex].label
                    hint.stringValue = prefix + "\(definition.name) · \(run.currentIndex + 1)/\(run.deadlines.count) \(label)\n"
                        + app.deadlineDescription(run.deadlines[run.currentIndex]) + " に終了 · Enterで開始"
                }
            case .repeating(let request):
                let run = RepeatRun(object: request.object, specification: request.specification, limit: request.limit)
                let end = try run.lastBoundary(from: now)
                hint.stringValue = prefix + (raw.isEmpty ? "Enterで \(request.input) · " : "") + run.title
                    + (request.limit.map { " · \($0)回" } ?? "") + " · " + app.deadlineDescription(end) + " に終了"
                    + (raw.isEmpty ? "" : " · Enterで開始")
            }
        } catch {
            if !app.automations.matching(raw).isEmpty {
                hint.stringValue = prefix + "↑↓でオートメーションを選択 · Tabで補完 · Enterで開始"
            } else if let keyword = CommandInput.completion(for: raw) {
                hint.stringValue = prefix + "Tabで \(keyword) に補完"
            } else { hint.stringValue = prefix + error.localizedDescription }
        }
    }

    private func layoutContents() {
        let w = surface.bounds.width, h = surface.bounds.height
        guard w > 0 else { return }
        // Every length below is for 100% text and grows with the text size.
        let s = textScale
        if app.note(id)?.isCompact == true {
            look.isHidden = true
            // The label takes `compact.labelRatio` of the height, above or below the time, and the two are centred
            // together, so a wide window's spare height goes to the outer edges, not between label and time.
            let prefs = app.preferences
            // `compact.labelScale` makes the usual label (11pt text in a 16pt row) smaller.
            let k = CGFloat(prefs.labelScale)
            let margin = 4 * s, gap = 2 * s, rowMinimum = 16 * s * k
            compactLabel.alignment = Self.alignment(prefs.effectiveCompactLabelAlignment)
            value.alignment = Self.alignment(prefs.effectiveCompactTimeAlignment)
            var labelHeight: CGFloat = 0
            if !compactLabel.isHidden {
                let ratio = CGFloat(prefs.labelRatio)
                labelHeight = Self.labelHeight(available: h - 2 * margin - gap, ratio: ratio, minimum: rowMinimum)
                let cap = max(rowMinimum, h - 2 * margin - gap - rowMinimum * 1.5)
                labelHeight = fitCompactLabel(base: 11 * s * k, height: labelHeight, minimum: rowMinimum, width: w - 16 * s,
                                              maxHeight: cap, wrap: prefs.effectiveLongLabelStyle == .wrap)
            }
            let labelRoom = labelHeight > 0 ? labelHeight + gap : 0
            let availableHeight = h - 2 * margin - labelRoom
            let reference = NSFont.monospacedDigitSystemFont(ofSize: 36, weight: .medium)
            let measured = (value.stringValue as NSString).size(withAttributes: [.font: reference])
            let scale = min((w - 16 * s) / max(1, measured.width), (availableHeight - 2) / max(1, measured.height))
            value.font = .monospacedDigitSystemFont(ofSize: min(82 * s, max(12, floor(36 * scale))), weight: .medium)
            let height = (value.stringValue as NSString).size(withAttributes: [.font: value.font!]).height + 2
            let groupTop = max(margin, (h - labelRoom - height) / 2)
            if prefs.effectiveCompactLabelPosition == .top {
                compactLabel.frame = NSRect(x: 8 * s, y: groupTop, width: w - 16 * s, height: labelHeight)
                value.frame = NSRect(x: 8 * s, y: groupTop + labelRoom, width: w - 16 * s, height: height)
            } else {
                value.frame = NSRect(x: 8 * s, y: groupTop, width: w - 16 * s, height: height)
                compactLabel.frame = NSRect(x: 8 * s, y: groupTop + height + gap, width: w - 16 * s, height: labelHeight)
            }
            return
        }
        let titleBar = Self.titleBarRoom(s)
        value.alignment = .center
        labelField.frame = NSRect(x: 16 * s, y: 32 * s + titleBar, width: w - 32 * s, height: 22 * s)
        let inputTop = 65 * s + titleBar, below = 70 * s
        let oneLine = Self.inputHeight(for: inputField, width: 0, scale: s)
        let neededHeight = inputField.isHidden ? oneLine : Self.inputHeight(for: inputField, width: w - 86 * s, scale: s)
        // Overlay: grow down to just above the window's bottom edge. Grow window: stay above the hint; the window
        // stretches right after (see growthNeeded) and the next layout shows more. Past either limit the input scrolls.
        let room = app.preferences.effectiveLongInputStyle == .overlay ? h - inputTop - 8 * s : h - inputTop - 4 * s - below
        let inputHeight = max(oneLine, min(neededHeight, room))
        let oldInputFrame = inputField.frame
        inputField.frame = NSRect(x: 16 * s, y: inputTop, width: w - 86 * s, height: inputHeight)
        if inputField.frame != oldInputFrame { inputField.noteFocusRingMaskChanged() }
        inputField.fitEditor()
        start.frame = NSRect(x: w - 66 * s, y: inputTop, width: 52 * s, height: oneLine)
        value.frame = NSRect(x: 12 * s, y: 56 * s + titleBar, width: w - 24 * s, height: max(32 * s, h - 128 * s - titleBar))
        let reference = NSFont.monospacedDigitSystemFont(ofSize: 36, weight: .medium)
        let measured = (value.stringValue as NSString).size(withAttributes: [.font: reference])
        let scale = min((w - 28 * s) / max(1, measured.width), (value.frame.height - 2) / max(1, measured.height))
        value.font = .monospacedDigitSystemFont(ofSize: max(12, min(82 * s, floor(36 * scale))), weight: .medium)
        hint.frame = NSRect(x: 16 * s, y: h - below, width: w - 32 * s, height: 28 * s)
        details.frame = NSRect(x: 12 * s, y: h - 34 * s, width: 30 * s, height: 24 * s)
        pause.frame = NSRect(x: 48 * s, y: h - 34 * s, width: 30 * s, height: 24 * s)
        look.frame = NSRect(x: w - 42 * s, y: h - 34 * s, width: 30 * s, height: 24 * s)
        look.isHidden = false
        if growthNeeded(inputHeight: neededHeight) != inputGrowth {
            // Resizing the window inside a layout pass re-enters layout; do it right after.
            DispatchQueue.main.async { [weak self] in self?.fitWindowToInput() }
        }
    }

    /// Label row height for `compact.labelRatio`, leaving the time at least 1.5 times the usual label row.
    private static func labelHeight(available: CGFloat, ratio: CGFloat, minimum: CGFloat) -> CGFloat {
        CGFloat(LabelLayout.labelHeight(available: Double(available), ratio: Double(ratio),
                                        minimum: Double(minimum), timeMinimum: Double(minimum) * 1.5))
    }

    private static func alignment(_ align: TextAlign) -> NSTextAlignment {
        switch align {
        case .left: return .left
        case .center: return .center
        case .right: return .right
        }
    }

    /// Sets the label's font, which grows with its row, and returns the row's height. With `wrap`, a label too
    /// wide for one line wraps onto as many lines as the row holds (at least two, taking height from the time up to
    /// `maxHeight`); only when that is not enough does the text get smaller, down to 7pt, past which the end is cut.
    private func fitCompactLabel(base: CGFloat, height: CGFloat, minimum: CGFloat, width: CGFloat,
                                 maxHeight: CGFloat, wrap: Bool) -> CGFloat {
        // At the usual height the font is exactly the text-size font, so the defaults look as before.
        let rowSize = height <= minimum ? base
            : floor(CGFloat(LabelLayout.fontSize(baseSize: Double(base), height: Double(height), minimum: Double(minimum))))
        // The label's own text may be one this method cut short; always start from the whole label.
        let fullText = app.note(id)?.label ?? compactLabel.stringValue
        guard wrap else {
            if compactLabel.stringValue != fullText { compactLabel.stringValue = fullText }
            setCompactLabelStyle(size: rowSize, lines: 1)
            return height
        }
        // Measure with a separate cell set up like the label, so the test wraps where the label will, and the label
        // itself changes once, at the end: changing it while measuring left half-drawn lines behind.
        let measuring = NSTextFieldCell(textCell: fullText)
        measuring.alignment = compactLabel.alignment
        measuring.wraps = true
        measuring.lineBreakMode = .byWordWrapping
        measuring.truncatesLastVisibleLine = false
        // The label draws its text about 4pt narrower than a cell measures it at the same width.
        let bounds = NSRect(x: 0, y: 0, width: width - 4, height: .greatestFiniteMagnitude)
        var size = rowSize, textHeight: CGFloat = 0, lines = 1, room: CGFloat = 0
        while true {
            let font = NSFont.systemFont(ofSize: size, weight: .medium)
            measuring.font = font
            // The height `n` lines take in the same kind of cell, insets included.
            func linesHeight(_ n: Int) -> CGFloat {
                let probe = NSTextFieldCell(textCell: Array(repeating: "あ", count: n).joined(separator: "\n"))
                probe.font = font
                probe.wraps = true
                return ceil(probe.cellSize(forBounds: bounds).height)
            }
            // As many lines as the row holds, at least two, but never more than fit in `maxHeight`, so no line is
            // drawn half outside the label.
            let lineHeight = ceil(NSLayoutManager().defaultLineHeight(for: font))
            lines = max(2, Int(min(height, maxHeight) / lineHeight))
            while lines > 1 && linesHeight(lines) > maxHeight - 2 { lines -= 1 }
            room = linesHeight(lines)
            textHeight = ceil(measuring.cellSize(forBounds: bounds).height)
            if textHeight <= room + 1 || size <= 7 { break }
            size = max(7, size - 0.5)
        }
        // Too long even at 7pt: cut it here. Inside this window the label does not keep to its line limit or put
        // "…" on its last line by itself, so it gets the longest start of the text that fits with "…".
        var shown = fullText
        if textHeight > room + 1 {
            let characters = Array(fullText)
            var low = 0, high = characters.count
            while low < high {
                let middle = (low + high + 1) / 2
                measuring.stringValue = String(characters[..<middle]) + "…"
                if ceil(measuring.cellSize(forBounds: bounds).height) <= room + 1 { low = middle } else { high = middle - 1 }
            }
            shown = String(characters[..<low]) + "…"
            textHeight = room
        }
        if compactLabel.stringValue != shown { compactLabel.stringValue = shown }
        setCompactLabelStyle(size: size, lines: lines)
        // A wrapped label takes the lines it needs; a smaller one gives the rest of its row back to the time.
        let needed = textHeight + 2
        return max(minimum, min(maxHeight, size < rowSize ? needed : max(height, needed)))
    }

    /// One line cut with "…", or up to `lines` wrapped lines with "…" on the last.
    private func setCompactLabelStyle(size: CGFloat, lines: Int) {
        let wraps = lines > 1
        guard compactLabel.font?.pointSize != size || compactLabel.maximumNumberOfLines != lines
            || compactLabel.cell?.wraps != wraps else { return }
        compactLabel.font = .systemFont(ofSize: size, weight: .medium)
        compactLabel.maximumNumberOfLines = lines
        compactLabel.cell?.wraps = wraps
        compactLabel.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        compactLabel.cell?.truncatesLastVisibleLine = wraps
        compactLabel.needsDisplay = true
    }

    /// Field height for its text: one line is the usual 28pt, and it grows a line at a time to show all of it.
    /// `width` 0 gives the one-line height.
    static func inputHeight(for field: NSTextField, width: CGFloat, scale: CGFloat = 1, maxLines: Int = 1000) -> CGFloat {
        guard let font = field.font else { return 28 * scale }
        let lineHeight = ceil(NSLayoutManager().defaultLineHeight(for: font))
        // 28pt at 100%; when small, at least one line plus the fixed text inset, so the text isn't cut.
        let oneLine = max(28 * scale, lineHeight + 2 * InputField.textInset.height)
        guard width > 0 else { return oneLine }
        let textHeight: CGFloat
        if let editor = field.currentEditor() as? NSTextView, let manager = editor.layoutManager,
           let container = editor.textContainer {
            // While typing the text lives in the field editor, which has already wrapped it.
            manager.ensureLayout(for: container)
            textHeight = manager.usedRect(for: container).height
        } else {
            let textWidth = max(1, width - 2 * InputField.textInset.width)
            textHeight = (field.stringValue as NSString).boundingRect(
                with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height
        }
        let lines = min(maxLines, max(1, Int((textHeight / lineHeight).rounded())))
        return oneLine + CGFloat(lines - 1) * lineHeight
    }

    /// How much taller than its own size the window must be so the input doesn't run into the hint below it.
    /// Two lines fit the default window; from the third line on it stretches, as far as the screen allows
    /// (past that the input scrolls inside).
    private func growthNeeded(inputHeight: CGFloat) -> CGFloat {
        guard let window, app.note(id)?.isCompact != true, !inputField.isHidden, !window.inLiveResize,
              app.preferences.effectiveLongInputStyle == .growWindow else { return 0 }
        let baseHeight = surface.bounds.height - inputGrowth
        // input top (65) + input + gap (4) + hint and buttons below (70), at 100% text
        let s = textScale
        let wanted = max(0, 65 * s + Self.titleBarRoom(s) + inputHeight + 4 * s + 70 * s - baseHeight)
        guard let screen = window.screen?.visibleFrame else { return wanted }
        return min(wanted, max(0, screen.height - (window.frame.height - inputGrowth)))
    }

    private func fitWindowToInput() {
        guard let window, window.inLiveResize == false else { return }
        let s = textScale
        let height = inputField.isHidden ? Self.inputHeight(for: inputField, width: 0, scale: s) : Self.inputHeight(for: inputField, width: surface.bounds.width - 86 * s, scale: s)
        let wanted = growthNeeded(inputHeight: height)
        let delta = wanted - inputGrowth
        guard delta != 0 else { return }
        inputGrowth = wanted
        var frame = window.frame
        frame.origin.y -= delta // keep the top edge where it is
        frame.size.height += delta
        if let bounds = window.screen?.visibleFrame, frame.minY < bounds.minY {
            frame.origin.y = min(bounds.minY, bounds.maxY - frame.height)
        }
        window.setFrame(frame, display: true)
    }

    private func setIcon(_ button: NSButton, symbol: String, label: String) {
        guard button.toolTip != label else { return }
        button.title = ""
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.image = image?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11 * textScale, weight: .regular)) ?? image
        button.imagePosition = .imageOnly
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    @objc private func commitLabel() {
        guard let note = app.note(id) else { window?.makeFirstResponder(nil); return }
        let awaitingTime = note.pausedRemaining == nil && (note.deadline == nil || note.isFinished(at: Date()))
        if awaitingTime { beginTimeEditing(clearInput: false) }
        else { window?.makeFirstResponder(nil) }
    }

    func focusInput() {
        guard app.note(id)?.isCompact != true else { return }
        if inputField.isHidden {
            editingLabel = false
            editing = true
            update(at: Date())
        }
        window?.makeFirstResponder(inputField)
        inputField.selectText(nil)
    }

    @objc func beginTimer() {
        if suggestions.isVisible, let selected = suggestions.selectedName { inputField.stringValue = selected }
        suggestions.hide()
        do {
            try app.start(id, raw: inputField.stringValue)
            inputField.stringValue = ""
            editing = false
            editingLabel = false
            error = nil
            window?.makeFirstResponder(nil)
            update(at: Date())
            if app.note(id)?.isFinished(at: Date()) == true { focusInput() }
        } catch {
            self.error = error.localizedDescription
            update(at: Date())
            focusInput()
        }
    }

    @objc func editTime() {
        beginTimeEditing(clearInput: true)
    }

    private func beginTimeEditing(clearInput: Bool) {
        editingLabel = false
        editing = true
        error = nil
        if app.note(id)?.isCompact == true { toggleControls() }
        if clearInput { inputField.stringValue = "" }
        update(at: Date())
        focusInput()
    }

    @objc func showDetails() { app.showDatePicker(for: id) }
    @objc func showAppearance() { app.showAppearance(for: id) }
    @objc func togglePause() { app.togglePause(id) }

    private func beginLabelEditing() {
        guard labelField.isEditable, !editingLabel else { return }
        editingLabel = true
        editing = false
        error = nil
        suggestions.hide()
        update(at: Date())
    }

    @objc func editLabel() {
        // A running automation owns its label; open the editable time field instead.
        guard labelField.isEditable else { editTime(); return }
        beginLabelEditing()
        if app.note(id)?.isCompact == true { toggleControls() }
        window?.makeFirstResponder(labelField)
        labelField.currentEditor()?.selectAll(nil)
    }

    /// Back to the window's own size, without the stretch for a long input.
    private func removeInputGrowth() {
        guard let window, inputGrowth > 0 else { return }
        var frame = window.frame
        frame.origin.y += inputGrowth
        frame.size.height -= inputGrowth
        inputGrowth = 0
        window.setFrame(frame, display: false)
    }

    /// Closes the window but keeps its timer, to be shown again in a new window.
    func closeForReplacement() {
        suggestions.hide()
        removeInputGrowth()
        saveFrame()
        window?.delegate = nil
        window?.close()
    }

    /// Takes over a time still being typed in the window this one replaces.
    func continueInput(from old: NoteWindowController) {
        editing = old.editing
        inputField.stringValue = old.inputField.stringValue
        update(at: Date())
    }

    @objc func toggleControls() {
        suggestions.hide()
        guard let window, let note = app.note(id) else { return }
        window.makeFirstResponder(nil)
        let compact = !note.isCompact
        if compact { removeInputGrowth() }
        let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        saveFrame()
        // Each mode remembers its own window size, also one changed with ⌥⌘ / ⌃⌘ or the mouse.
        app.modify(id) {
            if compact { $0.expandedFrame = $0.frame } else { $0.compactFrame = $0.frame }
            $0.controlsHidden = compact
        }
        (window as? CountdownWindow)?.setCompactMode(compact)
        // Each mode has its own text size: fonts and the smallest window switch to the new mode's.
        applyTextScale()
        update(at: Date())
        var size: NSSize
        if compact, let frame = note.compactFrame {
            size = window.contentRect(forFrameRect: NSRect(x: 0, y: 0, width: frame.width, height: frame.height)).size
        } else if compact { size = NSSize(width: (176 * textScale).rounded(), height: (64 * textScale).rounded()) }
        else if let frame = note.expandedFrame {
            // Stored frame is an outer-window frame; convert back to content size.
            size = window.contentRect(forFrameRect: NSRect(x: 0, y: 0, width: frame.width, height: frame.height)).size
        } else { size = NSSize(width: (286 * textScale).rounded(), height: (196 * textScale).rounded()) }
        // A frame saved before the sizes were split may be too small for the text; never go below the minimum.
        size.width = max(size.width, window.contentMinSize.width)
        size.height = max(size.height, window.contentMinSize.height)
        window.setContentSize(size)
        window.setFrameTopLeftPoint(topLeft)
        if let screen = window.screen {
            var frame = window.constrainFrameRect(window.frame, to: screen)
            if !compact {
                let bounds = screen.visibleFrame
                frame.origin.x = max(bounds.minX, min(frame.minX, bounds.maxX - frame.width))
                frame.origin.y = max(bounds.minY, min(frame.minY, bounds.maxY - frame.height))
            }
            window.setFrame(frame, display: true)
        }
        saveFrame()
        window.makeKeyAndOrderFront(nil)
        if !compact, !editingLabel, note.deadline == nil || note.isFinished(at: Date()) { focusInput() }
    }

    private func makeContextMenu() {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
            return item
        }
        compactMenuItem = add("操作UIを隠す", #selector(contextToggle(_:)))
        menu.addItem(.separator())
        _ = add("時間を設定…", #selector(contextEdit(_:)))
        _ = add("ラベルを編集…", #selector(contextLabel(_:)))
        _ = add("外観…", #selector(contextAppearance(_:)))
        stopMenuItem = add("繰り返しタイマーを中止", #selector(contextStop(_:)))
        let close = NSMenuItem(title: "閉じる", action: #selector(contextClose(_:)), keyEquivalent: "")
        close.target = self
        menu.addItem(.separator())
        menu.addItem(close)
        surface.menu = menu
        value.menu = menu
        compactLabel.menu = menu
    }

    @objc private func contextToggle(_ sender: NSMenuItem) { toggleControls() }
    @objc private func contextEdit(_ sender: NSMenuItem) { editTime() }
    @objc private func contextLabel(_ sender: NSMenuItem) { editLabel() }
    @objc private func contextAppearance(_ sender: NSMenuItem) { showAppearance() }
    @objc private func contextClose(_ sender: NSMenuItem) { window?.close() }
    @objc private func contextStop(_ sender: NSMenuItem) { app.stopAutomation(id) }

    func reloadSuggestions() {
        guard !inputField.isHidden, window?.firstResponder === inputField.currentEditor(),
              let editor = inputField.currentEditor() as? NSTextView, !editor.hasMarkedText() else { suggestions.hide(); return }
        suggestions.show(app.automations.matching(inputField.stringValue).map(\.name), for: inputField)
    }

    /// Shell-style Tab: the selected automation name, or a command keyword. Does not start the timer.
    private func complete(in textView: NSTextView) {
        let completion = suggestions.isVisible ? suggestions.selectedName : CommandInput.completion(for: inputField.stringValue)
        guard let completion else { return }
        inputField.stringValue = completion
        textView.setSelectedRange(NSRange(location: (completion as NSString).length, length: 0))
        suggestions.hide()
        error = nil
        updatePreview(at: Date())
        layoutContents()
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        if notification.object as? NSTextField === inputField { reloadSuggestions() }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === inputField { suggestions.hide() }
        if field === labelField, editingLabel {
            editingLabel = false
            // AppKit is already moving focus to the next responder.
            update(at: Date(), focusTimeOnCompletion: false)
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === labelField {
            app.modify(id) { $0.label = String(field.stringValue.prefix(100)) }
            window?.title = field.stringValue.isEmpty ? "タイマー" : field.stringValue
            if let window { NSApp.changeWindowsItem(window, title: window.title, filename: false) }
        } else { error = nil; updatePreview(at: Date()); layoutContents(); reloadSuggestions() }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if control === inputField, suggestions.isVisible, !textView.hasMarkedText() {
            if commandSelector == #selector(NSResponder.moveDown(_:)) { suggestions.move(1); return true }
            if commandSelector == #selector(NSResponder.moveUp(_:)) { suggestions.move(-1); return true }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) { beginTimer(); return true }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) { suggestions.hide(); return true }
        }
        if control === inputField, commandSelector == #selector(NSResponder.insertTab(_:)), !textView.hasMarkedText(),
           suggestions.isVisible || CommandInput.completion(for: inputField.stringValue) != nil {
            complete(in: textView)
            return true
        }
        // Option-Return would put a line break into the command; the input stays one logical line.
        if control === inputField, commandSelector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
            return true
        }
        if control === labelField, !textView.hasMarkedText() {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                commitLabel()
                return true
            }
            if commandSelector == #selector(NSResponder.insertTab(_:)) {
                beginTimeEditing(clearInput: false)
                return true
            }
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)), control === inputField, editing {
            editing = false
            error = nil
            inputField.stringValue = ""
            window?.makeFirstResponder(nil)
            update(at: Date())
            return true
        }
        return false
    }

    func windowWillClose(_ notification: Notification) { suggestions.hide(); app.close(id) }
    func windowDidResignKey(_ notification: Notification) { suggestions.hide() }
    func windowDidMove(_ notification: Notification) { saveFrame(); reloadSuggestions() }
    func windowDidResize(_ notification: Notification) { saveFrame(); reloadSuggestions() }
    func windowDidEndLiveResize(_ notification: Notification) {
        // The size the user chose becomes the window's own size; stretch again only if the input still needs it.
        inputGrowth = 0
        fitWindowToInput()
    }

    func saveFrame() {
        guard let frame = window?.frame, app.note(id) != nil else { return }
        app.modify(id) { $0.frame = WindowFrame(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height) }
    }

    func celebrate() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let layer = CALayer()
        layer.frame = surface.bounds
        surface.wantsLayer = true
        surface.layer?.addSublayer(layer)
        let palette: [NSColor] = [.systemPink, .systemYellow, .systemBlue, .systemGreen, .systemPurple]
        for i in 0..<36 {
            let piece = CALayer()
            piece.bounds = CGRect(x: 0, y: 0, width: 5, height: 9)
            piece.backgroundColor = palette[i % palette.count].cgColor
            let x = CGFloat.random(in: 0...surface.bounds.width)
            piece.position = CGPoint(x: x, y: 0)
            layer.addSublayer(piece)
            let animation = CABasicAnimation(keyPath: "position")
            animation.fromValue = NSValue(point: NSPoint(x: x, y: -10))
            animation.toValue = NSValue(point: NSPoint(x: x + CGFloat.random(in: -65...65), y: surface.bounds.height + 20))
            animation.duration = Double.random(in: 1.0...1.8)
            animation.isRemovedOnCompletion = false
            animation.fillMode = .forwards
            piece.add(animation, forKey: "fall")
            let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
            rotation.toValue = Double.random(in: -8...8)
            rotation.duration = animation.duration
            piece.add(rotation, forKey: "turn")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { layer.removeFromSuperlayer() }
    }
}
