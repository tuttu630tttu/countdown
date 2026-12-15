import AppKit
import CountdownCore

/// A simple editor for keybindings.json: pick an action, press its new key. Changes are saved at once, and a key
/// that another action already uses is reported before it is given away.
final class KeyboardShortcutsController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    unowned let app: AppController
    private var bindings = Keybindings()
    private let table = NSTableView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let record = NSButton(title: "キーを変更…", target: nil, action: nil)
    private let clear = NSButton(title: "なしにする", target: nil, action: nil)
    private let reset = NSButton(title: "標準に戻す", target: nil, action: nil)
    private var recordingID: String?
    private var monitor: Any?
    private var selectedCommand: KeyCommand? {
        KeyCommand.all.indices.contains(table.selectedRow) ? KeyCommand.all[table.selectedRow] : nil
    }

    init(app: AppController) {
        self.app = app
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 560),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "キーボードショートカット"
        window.contentMinSize = NSSize(width: 520, height: 400)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        window.center()
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.translatesAutoresizingMaskIntoConstraints = false
        window.contentView!.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 20),
            root.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -20),
            root.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 20),
            root.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor, constant: -20)
        ])
        let introduction = NSTextField(wrappingLabelWithString: "操作を選んで「キーを変更…」（またはダブルクリック）を押し、新しいキーを押します。変更はすぐに keybindings.json に保存されます。")
        introduction.font = .systemFont(ofSize: 12)
        introduction.textColor = .secondaryLabelColor
        root.addArrangedSubview(introduction)

        for (id, title, width) in [("title", "操作", 265.0), ("keys", "キー", 130.0), ("command", "JSONでの名前", 195.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.allowsEmptySelection = true
        table.target = self
        table.doubleAction = #selector(startRecording)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        let resetAll = NSButton(title: "すべて標準に戻す", target: self, action: #selector(resetAll))
        let openFile = NSButton(title: "JSONを開く", target: self, action: #selector(openJSON))
        record.target = self; record.action = #selector(startRecording)
        clear.target = self; clear.action = #selector(clearKeys)
        reset.target = self; reset.action = #selector(resetKeys)
        for button in [record, clear, reset, resetAll, openFile] { button.bezelStyle = .rounded }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [record, clear, reset, spacer, resetAll, openFile])
        buttons.spacing = 8
        root.addArrangedSubview(buttons)
        buttons.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        status.font = .systemFont(ofSize: 12)
        status.preferredMaxLayoutWidth = 560
        root.addArrangedSubview(status)
        reload()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func reload() {
        bindings = app.keybindings
        let row = table.selectedRow
        table.reloadData()
        if row >= 0 { table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        showStatus()
        updateButtons()
    }

    private func showStatus(_ message: String? = nil, warning: Bool = false) {
        if let message {
            status.stringValue = message
            status.textColor = warning ? .systemRed : .secondaryLabelColor
        } else if let error = app.keybindingError {
            status.stringValue = "keybindings.json を読み込めませんでした。前のキーのまま動いています。\n" + error
            status.textColor = .systemRed
        } else if let conflicts = app.conflictMessage(bindings) {
            status.stringValue = conflicts.replacingOccurrences(of: "\n\n「キーボードショートカット…」で直せます。", with: "")
            status.textColor = .systemRed
        } else {
            status.stringValue = "キーの重なりはありません。保存先: " + app.keybindingStore.url.path
            status.textColor = .secondaryLabelColor
        }
    }

    private func updateButtons() {
        let command = selectedCommand
        record.isEnabled = command != nil
        clear.isEnabled = command.map { !bindings.keys(for: $0.id).isEmpty } ?? false
        reset.isEnabled = command.map { bindings.keys(for: $0.id) != $0.defaults } ?? false
    }

    func numberOfRows(in tableView: NSTableView) -> Int { KeyCommand.all.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let command = KeyCommand.all[row]
        let id = tableColumn?.identifier.rawValue ?? ""
        let field = (tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier(id), owner: self) as? NSTextField)
            ?? {
                let label = NSTextField(labelWithString: "")
                label.identifier = NSUserInterfaceItemIdentifier(id)
                label.lineBreakMode = .byTruncatingTail
                return label
            }()
        let keys = bindings.keys(for: command.id)
        let conflicted = keys.contains { bindings.commands(using: $0).count > 1 }
        field.textColor = .labelColor
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        switch id {
        case "title":
            field.stringValue = command.group + " › " + command.title
        case "keys":
            if recordingID == command.id {
                field.stringValue = "入力待ち…"
                field.textColor = .labelColor
                field.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            }
            else {
                field.stringValue = keys.isEmpty ? "—" : keys.map(\.symbol).joined(separator: "  ")
                if conflicted { field.stringValue += "  ⚠︎重複"; field.textColor = .systemRed }
                else if keys != command.defaults { field.textColor = .controlAccentColor }
            }
        default:
            field.stringValue = command.id
            field.textColor = .secondaryLabelColor
        }
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if recordingID != nil { stopRecording() }
        updateButtons()
    }

    func beginRecording(_ id: String) {
        guard let row = KeyCommand.all.firstIndex(where: { $0.id == id }) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        startRecording()
        // A window that has just opened isn't laid out yet; scroll once it is, so the whole row shows.
        DispatchQueue.main.async { [weak self] in
            self?.window?.layoutIfNeeded()
            self?.table.scrollRowToVisible(row)
        }
    }

    @objc private func startRecording() {
        guard let command = selectedCommand else { return }
        stopRecording()
        recordingID = command.id
        table.reloadData(forRowIndexes: IndexSet(integer: table.selectedRow), columnIndexes: IndexSet(integer: 1))
        showStatus("「\(command.title)」の新しいキーを押してください。⌘・⌃・⌥ のどれかと一緒に押します（F1〜F12 は単独でも可）。Escでやめます。")
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.recordingID != nil else { return event }
            self.recorded(event)
            return nil // the key is being recorded, not run
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recordingID != nil else { return }
        recordingID = nil
        table.reloadData()
    }

    private func recorded(_ event: NSEvent) {
        guard let id = recordingID, let command = KeyCommand.named(id) else { stopRecording(); return }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.keyCode == 53, flags.isEmpty { stopRecording(); showStatus(); return } // Esc
        guard let chord = KeyChord(event: event), chord.isUsable else {
            showStatus("そのキーは文字の入力に使われるため、⌘・⌃・⌥ のどれかと一緒に押してください。Escでやめます。", warning: true)
            return
        }
        stopRecording()
        var updated = bindings
        let others = updated.commands(using: chord, except: id)
        if !others.isEmpty {
            let names = others.compactMap { KeyCommand.named($0)?.title }.map { "「\($0)」" }.joined(separator: "と")
            let alert = NSAlert()
            alert.messageText = "\(chord.symbol) は \(names) で使われています"
            alert.informativeText = "置き換えると、\(names) からこのキーを外します。両方に残すと、どちらか一方しか動きません。"
            alert.addButton(withTitle: "置き換える")
            alert.addButton(withTitle: "両方に残す")
            alert.addButton(withTitle: "キャンセル")
            let answer = alert.runModal()
            if answer == .alertThirdButtonReturn { showStatus(); return }
            if answer == .alertFirstButtonReturn {
                for other in others { updated.set(updated.keys(for: other).filter { $0 != chord }, for: other) }
            }
        }
        updated.set([chord], for: command.id)
        save(updated)
    }

    @objc private func clearKeys() {
        guard let command = selectedCommand else { return }
        var updated = bindings
        updated.set([], for: command.id)
        save(updated)
    }

    @objc private func resetKeys() {
        guard let command = selectedCommand else { return }
        var updated = bindings
        updated.reset(command.id)
        save(updated)
    }

    @objc private func resetAll() {
        let alert = NSAlert()
        alert.messageText = "すべてのキーを標準に戻しますか？"
        alert.informativeText = "keybindings.json の中身が空になります。"
        alert.addButton(withTitle: "標準に戻す")
        alert.addButton(withTitle: "キャンセル")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        save(Keybindings())
    }

    private func save(_ updated: Keybindings) {
        do {
            try app.saveKeybindings(updated)
            bindings = updated
            table.reloadData()
            showStatus()
            updateButtons()
        } catch { app.showError("keybindings.json を保存できませんでした。\n\(error.localizedDescription)") }
    }

    @objc private func openJSON() {
        let url = app.keybindingStore.url
        if !FileManager.default.fileExists(atPath: url.path) {
            do { try app.saveKeybindings(bindings) }
            catch { app.showError("keybindings.json を作れませんでした。\n\(error.localizedDescription)"); return }
        }
        // A JSON file may have no app to open it; fall back to TextEdit.
        if !NSWorkspace.shared.open(url) {
            NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                    configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func windowWillClose(_ notification: Notification) { stopRecording() }
    func windowDidResignKey(_ notification: Notification) { stopRecording() }
}
