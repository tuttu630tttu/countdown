import AppKit
import CountdownCore

/// The usage window: `help` in a timer's input or in ⌘K, or ヘルプ → 使い方.
/// Topics are listed on the left; `help every` scrolls to the every section.
/// Opened from a timer's input it stays behind the keyboard focus, so the reader can keep typing.
final class HelpWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    unowned let app: AppController
    private let list = NSTableView()
    private let textScroll = NSTextView.scrollableTextView()
    private var text: NSTextView { textScroll.documentView as! NSTextView }
    /// The heading of each row in `text`: the overview first, then `HelpTopic.all`.
    private var headings: [NSRange] = []
    private var choosingRow = false

    private var topics: [HelpTopic?] { [nil] + HelpTopic.all.map(Optional.some) }

    init(app: AppController) {
        self.app = app
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 700, height: 460),
                            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        panel.title = "使い方"
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 480, height: 260)
        panel.setFrameAutosaveName("Help")
        super.init(window: panel)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("topic"))
        list.addTableColumn(column)
        list.headerView = nil
        list.style = .sourceList
        list.rowHeight = 24
        list.dataSource = self
        list.delegate = self
        list.setAccessibilityLabel("話題")
        let listScroll = NSScrollView()
        listScroll.documentView = list
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.drawsBackground = false

        text.isEditable = false
        text.isSelectable = true
        text.textContainerInset = NSSize(width: 16, height: 14)
        text.setAccessibilityLabel("使い方")
        text.drawsBackground = true
        text.backgroundColor = .textBackgroundColor
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        textScroll.borderType = .noBorder
        textScroll.drawsBackground = true
        textScroll.backgroundColor = .textBackgroundColor

        let divider = NSBox()
        divider.boxType = .separator
        // A separator box hugs its height hard enough to shrink the whole window to its title bar.
        divider.setContentHuggingPriority(.defaultLow, for: .vertical)
        divider.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        let content = panel.contentView!
        for view in [listScroll, divider, textScroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            listScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            listScroll.topAnchor.constraint(equalTo: content.topAnchor),
            listScroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            listScroll.widthAnchor.constraint(equalToConstant: 230),
            divider.leadingAnchor.constraint(equalTo: listScroll.trailingAnchor),
            divider.topAnchor.constraint(equalTo: content.topAnchor),
            divider.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            textScroll.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            textScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            textScroll.topAnchor.constraint(equalTo: content.topAnchor),
            textScroll.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        panel.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Shows the window at `topic`, or at the top for nil. `activate` false leaves the keyboard where it is.
    func present(_ topic: HelpTopic?, activate: Bool) {
        reload()
        if activate { window?.makeKeyAndOrderFront(nil) } else { window?.orderFront(nil) }
        let row = topic.flatMap { topic in HelpTopic.all.firstIndex(of: topic).map { $0 + 1 } } ?? 0
        choosingRow = true
        list.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        choosingRow = false
        scroll(to: row)
    }

    /// Rebuilds the text, so the keyboard topic names the current keys.
    private func reload() {
        let body = NSMutableAttributedString()
        headings = []
        let heading: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 15), .foregroundColor: NSColor.labelColor]
        let command: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                                                      .foregroundColor: NSColor.secondaryLabelColor]
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.paragraphSpacing = 2
        let plain: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor,
                                                    .paragraphStyle: paragraph]
        for topic in topics {
            if body.length > 0 { body.append(NSAttributedString(string: "\n\n", attributes: plain)) }
            let start = body.length
            body.append(NSAttributedString(string: topic?.title ?? "はじめに", attributes: heading))
            headings.append(NSRange(location: start, length: body.length - start))
            let name = topic.map { "help " + $0.names.joined(separator: " / help ") } ?? "help"
            body.append(NSAttributedString(string: "   " + name + "\n", attributes: command))
            body.append(NSAttributedString(string: self.body(of: topic), attributes: plain))
        }
        text.textStorage?.setAttributedString(body)
        list.reloadData()
    }

    private func body(of topic: HelpTopic?) -> String {
        guard let topic else {
            return "タイマーの入力欄に時刻や時間の長さを入れてEnterで開始します。\n"
                + HelpTopic.overview + "\n"
                + "⌘K の操作検索でも help と打つとここを開けます。"
        }
        return topic == .keys ? app.shortcutHelp : topic.body
    }

    private func scroll(to row: Int) {
        guard headings.indices.contains(row), let layout = text.layoutManager, let container = text.textContainer else { return }
        layout.ensureLayout(for: container)
        let glyphs = layout.glyphRange(forCharacterRange: headings[row], actualCharacterRange: nil)
        let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
        let y = row == 0 ? 0 : max(0, rect.minY + text.textContainerOrigin.y - 8)
        let maxY = max(0, text.frame.height - textScroll.contentView.bounds.height)
        textScroll.contentView.scroll(to: NSPoint(x: 0, y: min(y, maxY)))
        textScroll.reflectScrolledClipView(textScroll.contentView)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { topics.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let label = (tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("topic"), owner: self) as? NSTextField)
            ?? {
                let label = NSTextField(labelWithString: "")
                label.identifier = NSUserInterfaceItemIdentifier("topic")
                label.lineBreakMode = .byTruncatingTail
                return label
            }()
        label.stringValue = topics[row]?.title ?? "はじめに"
        return label
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !choosingRow, list.selectedRow >= 0 else { return }
        scroll(to: list.selectedRow)
    }
}
