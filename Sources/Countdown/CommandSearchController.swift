import AppKit
import CountdownCore

/// ⌘K: type part of an action's name, its menu, its key (⌘N, cmd+n) or its JSON name to find it with its key.
/// Enter runs the selected action; ⌘Enter opens it in Keyboard Shortcuts to change its key.
/// `help` or `help every` adds a first row that opens the usage window, as in a timer's input.
final class CommandSearchController: NSWindowController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    unowned let app: AppController
    private let field = NSSearchField()
    private let table = NSTableView()
    private let footer = NSTextField(labelWithString: "")
    private var results: [KeyCommand] = KeyCommand.all
    /// `help` or `help every` typed in the search: the first row opens the usage window there.
    private var helpRow: HelpTopic?? = nil
    private var helpRows: Int { helpRow == nil ? 0 : 1 }
    private var keyMonitor: Any?

    init(app: AppController) {
        self.app = app
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 360),
                            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "操作を検索"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .modalPanel
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        super.init(window: panel)
        panel.delegate = self

        field.placeholderString = "操作の名前・キー（⌘N、cmd+n）・JSONでの名前"
        field.font = .systemFont(ofSize: 15)
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.setAccessibilityLabel("操作を検索")

        for (id, width) in [("title", 270.0), ("keys", 150.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.width = width
            table.addTableColumn(column)
        }
        table.headerView = nil
        table.rowHeight = 22
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(runSelected)
        table.refusesFirstResponder = true
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder

        footer.font = .systemFont(ofSize: 11)
        footer.textColor = .secondaryLabelColor
        footer.stringValue = "キーを押すとそのキーで検索 · Enterで実行 · ⌘Enterでキー変更 · Escで閉じる"

        let stack = NSStackView(views: [field, scroll, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView!.addSubview(stack)
        // ⌘Enter reaches the field editor only as noop:, so catch it as a key equivalent first.
        let changeKeyButton = NSButton(title: "", target: self, action: #selector(changeKey))
        changeKeyButton.keyEquivalent = "\r"
        changeKeyButton.keyEquivalentModifierMask = .command
        changeKeyButton.frame = .zero // not isHidden: hidden buttons ignore their key equivalent
        changeKeyButton.setAccessibilityElement(false)
        panel.contentView!.addSubview(changeKeyButton)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: panel.contentView!.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: panel.contentView!.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: panel.contentView!.topAnchor, constant: 30),
            stack.bottomAnchor.constraint(equalTo: panel.contentView!.bottomAnchor, constant: -10),
            field.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Opens with an empty search, over the timer it acts on.
    func present() {
        field.stringValue = ""
        filter()
        if let window, !window.isVisible {
            let screen = (NSApp.keyWindow ?? NSApp.mainWindow)?.screen ?? NSScreen.main
            if let bounds = screen?.visibleFrame {
                window.setFrameTopLeftPoint(NSPoint(x: bounds.midX - window.frame.width / 2, y: bounds.maxY - bounds.height * 0.18))
            }
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(field)
        watchKeys()
    }

    /// While the panel is open, a shortcut pressed here is written into the search (⌘N) instead of running;
    /// Enter then runs what it found. Return, ⌘Return and Esc keep their own meaning, and ⌘K closes the panel.
    private func watchKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = self.window, window.isKeyWindow, event.window === window else { return event }
            if [36, 76, 53].contains(event.keyCode) { return event } // Return, keypad Enter, Esc
            guard let chord = KeyChord(event: event), chord.command || chord.control || chord.option || chord.isFunctionKey
            else { return event }
            // The key that opened the search (⌘K) closes it again; every other key, ⌘W too, is searched for.
            if self.app.keybindings.keys(for: "help.searchCommands").contains(chord) {
                self.close()
                return nil
            }
            self.field.stringValue = chord.symbol
            (self.field.currentEditor() as? NSTextView)?.setSelectedRange(NSRange(location: (chord.symbol as NSString).length, length: 0))
            self.filter()
            return nil
        }
    }

    private func stopWatchingKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    func windowWillClose(_ notification: Notification) { stopWatchingKeys() }

    private func filter() {
        results = KeyCommand.search(field.stringValue, in: app.keybindings)
        var helpError: String?
        helpRow = nil
        if let line = try? CommandInput.parse(field.stringValue), line.command == .help {
            do { helpRow = .some(try HelpTopic.resolve(line.object)) } catch { helpError = error.localizedDescription }
        }
        table.reloadData()
        if helpRows + results.count > 0 {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            table.scrollRowToVisible(0)
        }
        footer.stringValue = helpError ?? (helpRows + results.count == 0 ? "見つかりません"
            : "キーを押すとそのキーで検索 · Enterで実行 · ⌘Enterでキー変更 · Escで閉じる")
    }

    func controlTextDidChange(_ notification: Notification) { filter() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): move(1); return true
        case #selector(NSResponder.moveUp(_:)): move(-1); return true
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.command) == true { changeKey() } else { runSelected() }
            return true
        case #selector(NSResponder.cancelOperation(_:)): close(); return true
        default: return false
        }
    }

    private func move(_ step: Int) {
        let count = helpRows + results.count
        guard count > 0 else { return }
        let row = max(0, min(count - 1, table.selectedRow + step))
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    private var selected: KeyCommand? {
        let index = table.selectedRow - helpRows
        return results.indices.contains(index) ? results[index] : nil
    }

    private var helpSelected: Bool { helpRow != nil && table.selectedRow == 0 }

    @objc private func runSelected() {
        if helpSelected, let topic = helpRow {
            close()
            app.showUsage(topic, activate: true)
            return
        }
        guard let command = selected else { NSSound.beep(); return }
        close()
        // Let the timer window become key again first, so the action reaches it.
        DispatchQueue.main.async { [weak app] in
            guard let app else { return }
            if !app.perform(command.id) { NSSound.beep() }
        }
    }

    @objc private func changeKey() {
        guard let command = selected else { NSSound.beep(); return }
        close()
        app.showKeyboardShortcuts(nil, recording: command.id)
    }

    func windowDidResignKey(_ notification: Notification) { stopWatchingKeys(); close() }

    func numberOfRows(in tableView: NSTableView) -> Int { helpRows + results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = tableColumn?.identifier.rawValue ?? ""
        let label = (tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier(id), owner: self) as? NSTextField)
            ?? {
                let label = NSTextField(labelWithString: "")
                label.identifier = NSUserInterfaceItemIdentifier(id)
                label.lineBreakMode = .byTruncatingTail
                return label
            }()
        if let topic = helpRow, row == 0 {
            label.stringValue = id == "title" ? "使い方を開く" + (topic.map { "：" + $0.title } ?? "") + "  —  help" : ""
            label.textColor = .labelColor
            label.alignment = .left
            return label
        }
        let command = results[row - helpRows]
        if id == "title" {
            label.stringValue = command.title + "  —  " + command.group
            label.textColor = app.canPerform(command.id) ? .labelColor : .tertiaryLabelColor
            label.alignment = .left
        } else {
            let keys = app.keybindings.keys(for: command.id)
            label.stringValue = keys.isEmpty ? "" : keys.map(\.symbol).joined(separator: "  ")
            label.textColor = .secondaryLabelColor
            label.alignment = .right
        }
        return label
    }
}
