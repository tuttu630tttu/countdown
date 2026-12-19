import AppKit
import CountdownCore

final class SettingsController: NSWindowController, NSTextFieldDelegate {
    unowned let app: AppController
    let noteID: UUID?
    private let colors = NSPopUpButton()
    private let opacity = NSSlider(value: 0.7, minValue: Appearance.opacityRange.lowerBound,
                                   maxValue: Appearance.opacityRange.upperBound, target: nil, action: nil)
    private let opacityLabel = NSTextField(labelWithString: "")
    private let floating = NSButton(checkboxWithTitle: "最前面に表示", target: nil, action: nil)
    private let displayMode = NSPopUpButton()
    private let labelRatio = NSSlider(value: 0, minValue: Preferences.labelRatioRange.lowerBound,
                                      maxValue: Preferences.labelRatioRange.upperBound, target: nil, action: nil)
    private let labelRatioLabel = NSTextField(labelWithString: "")
    private let labelScale = NSSlider(value: 1, minValue: Preferences.labelScaleRange.lowerBound,
                                      maxValue: Preferences.labelScaleRange.upperBound, target: nil, action: nil)
    private let labelScaleLabel = NSTextField(labelWithString: "")
    private let labelPosition = NSPopUpButton()
    private let labelAlign = NSPopUpButton()
    private let timeAlign = NSPopUpButton()
    private let longLabel = NSPopUpButton()
    private let doubleClickAction = NSPopUpButton()
    private let longInput = NSPopUpButton()
    private let pause = NSButton(checkboxWithTitle: "相対時間の一時停止を有効にする", target: nil, action: nil)
    private let sound = NSButton(checkboxWithTitle: "終了時に短い音を鳴らす", target: nil, action: nil)
    private let notifications = NSButton(checkboxWithTitle: "終了時にシステム通知を出す", target: nil, action: nil)
    private let confetti = NSButton(checkboxWithTitle: "終了時に窓の中へ紙吹雪を出す", target: nil, action: nil)
    private let fileStatus = NSTextField(wrappingLabelWithString: "")
    private let timeFormat = NSTextField()
    private let timeFormatStatus = NSTextField(wrappingLabelWithString: "")
    private let tabs = NSSegmentedControl()
    private weak var general: NSStackView?
    private let advanced = NSStackView()

    init(app: AppController, noteID: UUID?) {
        self.app = app
        self.noteID = noteID
        let height: CGFloat = noteID == nil ? 520 : 206
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 370, height: height),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = noteID == nil ? "設定" : "このタイマーの外観"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.center()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        let title = NSTextField(labelWithString: noteID == nil ? "新しいタイマーの初期設定" : "この窓だけに適用")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        stack.addArrangedSubview(title)
        colors.addItems(withTitles: NoteColor.allCases.map(\.title))
        let colorRow = NSStackView(views: [NSTextField(labelWithString: "色"), colors])
        colorRow.spacing = 16
        stack.addArrangedSubview(colorRow)
        let opacityRow = NSStackView(views: [opacityLabel, opacity])
        opacityRow.spacing = 12
        opacity.widthAnchor.constraint(equalToConstant: 156).isActive = true
        opacityLabel.widthAnchor.constraint(equalToConstant: 145).isActive = true
        stack.addArrangedSubview(opacityRow)
        stack.addArrangedSubview(floating)
        if noteID == nil {
            let applyToOpen = NSButton(title: "開いているタイマーにも適用", target: self, action: #selector(applyToOpenTimers))
            applyToOpen.bezelStyle = .rounded
            applyToOpen.toolTip = "上の色・不透明度・最前面表示を、いま開いているタイマーすべてに反映します。"
            stack.addArrangedSubview(applyToOpen)
            // 一般: what most people change. 詳細: behaviour left to taste, and the settings file.
            let heading = NSTextField(labelWithString: "すべてのタイマーに適用")
            heading.font = .systemFont(ofSize: 13, weight: .semibold)
            stack.addArrangedSubview(heading)
            displayMode.addItems(withTitles: TimeDisplayMode.allCases.map(\.title))
            displayMode.setAccessibilityLabel("残り時間の表示")
            let displayRow = NSStackView(views: [NSTextField(labelWithString: "残り時間の表示"), displayMode])
            displayRow.spacing = 16
            stack.addArrangedSubview(displayRow)
            for control in [sound, notifications, confetti] { stack.addArrangedSubview(control) }
            let footer = NSTextField(wrappingLabelWithString: "音・通知・紙吹雪は初期OFFです。\nスリープ中に終了した場合は、復帰後の終了表示のみ。")
            footer.font = .systemFont(ofSize: 11)
            footer.textColor = .secondaryLabelColor
            stack.addArrangedSubview(footer)
            let automations = NSButton(title: "オートメーションを作成・管理…", target: app, action: #selector(AppController.showAutomations(_:)))
            automations.bezelStyle = .rounded
            let keyboard = NSButton(title: "キーボードショートカット…", target: app, action: #selector(AppController.showKeyboardShortcuts(_:)))
            keyboard.bezelStyle = .rounded
            stack.addArrangedSubview(automations)
            stack.addArrangedSubview(keyboard)

            advanced.orientation = .vertical
            advanced.alignment = .leading
            advanced.spacing = 14
            let advancedHeading = NSTextField(labelWithString: "好みで変える細かい設定")
            advancedHeading.font = .systemFont(ofSize: 13, weight: .semibold)
            advanced.addArrangedSubview(advancedHeading)
            advanced.addArrangedSubview(pause)
            doubleClickAction.addItems(withTitles: CompactDoubleClickAction.allCases.map(\.title))
            doubleClickAction.setAccessibilityLabel("小窓のダブルクリック動作")
            doubleClickAction.toolTip = "オートメーションの実行中はラベルが自動更新されるため、時間の編集を開きます。"
            let clickRow = NSStackView(views: [NSTextField(labelWithString: "小窓の操作"), doubleClickAction])
            clickRow.spacing = 12
            advanced.addArrangedSubview(clickRow)
            // The compact window (⇧⌘U) only: the full window keeps its fixed layout for typing.
            let compactHeading = NSTextField(labelWithString: "小窓（操作UIを隠したとき）の表示")
            compactHeading.font = .systemFont(ofSize: 13, weight: .semibold)
            advanced.addArrangedSubview(compactHeading)
            labelRatio.setAccessibilityLabel("ラベルの大きさ")
            labelRatio.toolTip = "小窓の高さのうちラベルが使う割合。左端はいつもの小さいラベルで、右に動かすほどラベルが大きく、時間が小さくなります。"
            labelRatio.isContinuous = true
            let labelRatioRow = NSStackView(views: [labelRatioLabel, labelRatio])
            labelRatioRow.spacing = 12
            labelRatio.widthAnchor.constraint(equalToConstant: 156).isActive = true
            labelRatioLabel.widthAnchor.constraint(equalToConstant: 145).isActive = true
            advanced.addArrangedSubview(labelRatioRow)
            labelScale.setAccessibilityLabel("ラベルの文字の小ささ")
            labelScale.toolTip = "いつものラベル（11pt）をどこまで小さくするか。右端が標準で、左へ動かすほど小さくなります（60%まで）。"
            labelScale.isContinuous = true
            let labelScaleRow = NSStackView(views: [labelScaleLabel, labelScale])
            labelScaleRow.spacing = 12
            labelScale.widthAnchor.constraint(equalToConstant: 156).isActive = true
            labelScaleLabel.widthAnchor.constraint(equalToConstant: 145).isActive = true
            advanced.addArrangedSubview(labelScaleRow)
            for (popUp, title, items) in [
                (labelPosition, "ラベルの位置", CompactLabelPosition.allCases.map(\.title)),
                (labelAlign, "ラベルの揃え", TextAlign.allCases.map(\.title)),
                (timeAlign, "時間の揃え", TextAlign.allCases.map(\.title)),
                (longLabel, "長いラベル", LongLabelStyle.allCases.map(\.title))
            ] {
                popUp.addItems(withTitles: items)
                popUp.setAccessibilityLabel(title)
                let name = NSTextField(labelWithString: title)
                // One width for every name, so the pop-ups line up in a column.
                name.widthAnchor.constraint(equalToConstant: 90).isActive = true
                let row = NSStackView(views: [name, popUp])
                row.spacing = 12
                advanced.addArrangedSubview(row)
            }
            longLabel.toolTip = "ラベルが小窓の幅に入りきらないとき、1行で末尾を「…」で省略するか、折り返して表示するか（入りきらなければ文字を小さくします）。"
            longInput.addItems(withTitles: LongInputStyle.allCases.map(\.title))
            longInput.setAccessibilityLabel("長い入力の表示")
            longInput.toolTip = "入力が1行に入りきらないとき、窓を下に伸ばすか、窓の大きさはそのままで下のヒントやボタンの上に重ねるか。"
            let longInputRow = NSStackView(views: [NSTextField(labelWithString: "長い入力"), longInput])
            longInputRow.spacing = 12
            advanced.addArrangedSubview(longInputRow)
            timeFormat.placeholderString = "例: H:MM:SS　[H時間]M分"
            timeFormat.setAccessibilityLabel("残り時間の書式")
            timeFormat.toolTip = "D=日 H=時 M=分 S=秒。HH のように重ねると0で桁をそろえます。M/30 で30分刻みに切り上げ、#30M で30分が何個分残っているかを出します（#30M.00 で小数2桁）。[ ] で囲んだ部分は0のとき隠します。記号の文字そのものは '...' で囲みます。空にすると一般タブの「残り時間の表示」に従います。"
            timeFormat.delegate = self
            timeFormat.widthAnchor.constraint(equalToConstant: 200).isActive = true
            let formatRow = NSStackView(views: [NSTextField(labelWithString: "残り時間の書式"), timeFormat])
            formatRow.spacing = 12
            advanced.addArrangedSubview(formatRow)
            timeFormatStatus.font = .systemFont(ofSize: 11)
            timeFormatStatus.preferredMaxLayoutWidth = 322
            advanced.addArrangedSubview(timeFormatStatus)
            let fileHeading = NSTextField(labelWithString: "設定ファイル")
            fileHeading.font = .systemFont(ofSize: 13, weight: .semibold)
            advanced.addArrangedSubview(fileHeading)
            let openFile = NSButton(title: "settings.json を開く", target: self, action: #selector(openJSON))
            openFile.bezelStyle = .rounded
            openFile.toolTip = "ファイルを直接編集できます。保存してCountdownに戻ると反映されます。"
            advanced.addArrangedSubview(openFile)
            fileStatus.font = .systemFont(ofSize: 11)
            fileStatus.preferredMaxLayoutWidth = 322
            advanced.addArrangedSubview(fileStatus)

            tabs.segmentCount = 2
            tabs.setLabel("一般", forSegment: 0)
            tabs.setLabel("詳細", forSegment: 1)
            tabs.trackingMode = .selectOne
            tabs.selectedSegment = 0
            tabs.target = self
            tabs.action = #selector(switchTab)
            tabs.setAccessibilityLabel("設定の種類")
            let root = NSStackView(views: [tabs, stack, advanced])
            root.orientation = .vertical
            root.alignment = .centerX
            root.spacing = 18
            root.translatesAutoresizingMaskIntoConstraints = false
            window.contentView!.addSubview(root)
            // The window takes the height of the shown tab, so a long path in the last line still fits.
            NSLayoutConstraint.activate([
                window.contentView!.widthAnchor.constraint(equalToConstant: 370),
                root.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 24),
                root.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -24),
                root.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 16),
                root.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor, constant: -24),
                stack.widthAnchor.constraint(equalTo: root.widthAnchor),
                advanced.widthAnchor.constraint(equalTo: root.widthAnchor)
            ])
            general = stack
            advanced.isHidden = true
        } else {
            window.contentView!.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 24),
                stack.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -24),
                stack.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 24)
            ])
        }
        for control in [colors, opacity, floating, displayMode, labelRatio, labelScale, labelPosition, labelAlign, timeAlign, longLabel, doubleClickAction, longInput, pause, sound, notifications, confetti] as [NSControl] {
            control.target = self
            control.action = #selector(changed(_:))
        }
        opacity.isContinuous = true
        opacity.setAccessibilityLabel("背景の不透明度")
        colors.setAccessibilityLabel("背景色")
        reload()
        if noteID == nil { window.center() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func reload() {
        let prefs = app.preferences
        let look = noteID.flatMap { app.note($0)?.appearance } ?? prefs.appearance
        colors.selectItem(at: NoteColor.allCases.firstIndex(of: look.color) ?? 0)
        opacity.doubleValue = look.opacity
        opacityLabel.stringValue = String(format: "背景の不透明度 %.2f", look.opacity)
        floating.state = look.floating ? .on : .off
        if noteID == nil {
            displayMode.selectItem(at: TimeDisplayMode.allCases.firstIndex(of: prefs.effectiveDisplayMode) ?? 0)
            labelRatio.doubleValue = prefs.labelRatio
            labelRatioLabel.stringValue = Self.labelRatioTitle(prefs.labelRatio)
            labelScale.doubleValue = prefs.labelScale
            labelScaleLabel.stringValue = Self.labelScaleTitle(prefs.labelScale)
            labelPosition.selectItem(at: CompactLabelPosition.allCases.firstIndex(of: prefs.effectiveCompactLabelPosition) ?? 0)
            labelAlign.selectItem(at: TextAlign.allCases.firstIndex(of: prefs.effectiveCompactLabelAlignment) ?? 0)
            timeAlign.selectItem(at: TextAlign.allCases.firstIndex(of: prefs.effectiveCompactTimeAlignment) ?? 0)
            longLabel.selectItem(at: LongLabelStyle.allCases.firstIndex(of: prefs.effectiveLongLabelStyle) ?? 0)
            doubleClickAction.selectItem(at: CompactDoubleClickAction.allCases.firstIndex(of: prefs.effectiveCompactDoubleClickAction) ?? 0)
            longInput.selectItem(at: LongInputStyle.allCases.firstIndex(of: prefs.effectiveLongInputStyle) ?? 0)
            // Typing in the field saves as it goes; reloading then must not move the caret.
            if timeFormat.currentEditor() == nil { timeFormat.stringValue = prefs.timeFormat ?? "" }
            showTimeFormat(timeFormat.stringValue)
            if let error = app.settingsError {
                fileStatus.stringValue = "settings.json を読み込めませんでした。直すまで、この画面の変更はファイルに書きません。\n" + error
                fileStatus.textColor = .systemRed
            } else {
                fileStatus.stringValue = "変更は settings.json にすぐ保存されます。\n" + app.settingsStore.url.path
                fileStatus.textColor = .secondaryLabelColor
            }
            fitToContents()
        }
        pause.state = prefs.pauseEnabled ? .on : .off
        sound.state = prefs.soundEnabled ? .on : .off
        notifications.state = prefs.notificationsEnabled ? .on : .off
        confetti.state = prefs.confettiEnabled ? .on : .off
    }

    private static func labelScaleTitle(_ scale: Double) -> String {
        scale >= 1 ? "最小の文字 標準" : "最小の文字 \(Int((scale * 100).rounded()))%"
    }

    private static func labelRatioTitle(_ ratio: Double) -> String {
        ratio == 0 ? "ラベルの大きさ 標準" : "ラベルの大きさ \(Int((ratio * 100).rounded()))%"
    }

    /// The preview of the format in the field, or what is wrong with it. A format also overrides 残り時間の表示.
    private func showTimeFormat(_ pattern: String) {
        let usesFormat = !pattern.isEmpty && (try? TimeFormat(pattern)) != nil
        displayMode.isEnabled = !usesFormat
        displayMode.toolTip = usesFormat ? "詳細タブの「残り時間の書式」が優先されています。" : nil
        if pattern.isEmpty {
            timeFormatStatus.stringValue = "空のときは一般タブの「残り時間の表示」に従います。D=日 H=時 M=分 S=秒（例: H:MM:SS）"
            timeFormatStatus.textColor = .secondaryLabelColor
            return
        }
        do {
            let format = try TimeFormat(pattern)
            let samples: [(String, TimeInterval)] = [("1時間5分9秒", 3909), ("2分30秒", 150), ("1日2時間", 93600)]
            // One sample per line, so a line never breaks inside a time.
            timeFormatStatus.stringValue = "見え方:\n" + samples.map { "　\($0.0) → \(format.text(seconds: $0.1))" }.joined(separator: "\n")
            timeFormatStatus.textColor = .secondaryLabelColor
        } catch {
            timeFormatStatus.stringValue = ((error as? SettingsError)?.message ?? "\(error)") + "\n直すまで、今までの表示のままです。"
            timeFormatStatus.textColor = .systemRed
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard (notification.object as? NSTextField) === timeFormat else { return }
        let pattern = timeFormat.stringValue
        showTimeFormat(pattern)
        fitToContents()
        guard pattern.isEmpty || (try? TimeFormat(pattern)) != nil else { return }
        var prefs = app.preferences
        prefs.timeFormat = pattern.isEmpty ? nil : pattern
        if prefs != app.preferences { app.preferencesChanged(prefs) }
    }

    /// The status line changes length (a path, or an error from settings.json), so the window follows its height,
    /// keeping its top edge where it is.
    private func fitToContents() {
        guard let window, let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        guard size.height != content.frame.height else { return }
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true)
    }

    /// Shows 一般 or 詳細, and fits the window to it.
    @objc private func switchTab() {
        let showsAdvanced = tabs.selectedSegment == 1
        general?.isHidden = showsAdvanced
        advanced.isHidden = !showsAdvanced
        fitToContents()
    }

    /// Opens the 詳細 tab, e.g. to show a mistake in settings.json.
    func showAdvanced() {
        tabs.selectedSegment = 1
        switchTab()
    }

    @objc private func applyToOpenTimers() {
        let count = app.state.open.count
        guard count > 0 else { return }
        let alert = NSAlert()
        alert.messageText = "開いている\(count)個のタイマーに適用しますか？"
        alert.informativeText = "色・不透明度・最前面表示が、ここで選んだものに変わります。窓ごとに変えていた外観は元に戻せません。"
        alert.addButton(withTitle: "適用")
        alert.addButton(withTitle: "キャンセル")
        guard let window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.app.applyDefaultAppearanceToOpenTimers()
        }
    }

    @objc private func openJSON() {
        let url = app.settingsStore.url
        if !FileManager.default.fileExists(atPath: url.path) { app.preferencesChanged(app.preferences) }
        // A JSON file may have no app to open it; fall back to TextEdit.
        if !NSWorkspace.shared.open(url) {
            NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                    configuration: NSWorkspace.OpenConfiguration())
        }
    }

    @objc private func changed(_ sender: NSControl) {
        var look = Appearance()
        look.color = NoteColor.allCases[max(0, colors.indexOfSelectedItem)]
        look.opacity = opacity.doubleValue
        look.floating = floating.state == .on
        opacityLabel.stringValue = String(format: "背景の不透明度 %.2f", look.opacity)
        if let noteID {
            app.modify(noteID) { $0.appearance = look }
            app.controllers[noteID]?.applyAppearance(look)
        } else {
            var prefs = app.preferences
            prefs.appearance = look
            prefs.displayMode = TimeDisplayMode.allCases[max(0, displayMode.indexOfSelectedItem)]
            prefs.showSeconds = prefs.displayMode == .seconds
            // Two decimals, as settings.json keeps it; a slider near the left end snaps to the usual label.
            let ratio = (labelRatio.doubleValue * 100).rounded() / 100
            prefs.labelRatio = ratio < 0.03 ? 0 : ratio
            labelRatioLabel.stringValue = Self.labelRatioTitle(prefs.labelRatio)
            let scale = (labelScale.doubleValue * 100).rounded() / 100
            prefs.labelScale = scale > 0.97 ? 1 : scale
            labelScaleLabel.stringValue = Self.labelScaleTitle(prefs.labelScale)
            prefs.compactLabelPosition = CompactLabelPosition.allCases[max(0, labelPosition.indexOfSelectedItem)]
            prefs.compactLabelAlignment = TextAlign.allCases[max(0, labelAlign.indexOfSelectedItem)]
            prefs.compactTimeAlignment = TextAlign.allCases[max(0, timeAlign.indexOfSelectedItem)]
            prefs.longLabelStyle = LongLabelStyle.allCases[max(0, longLabel.indexOfSelectedItem)]
            prefs.compactDoubleClickAction = CompactDoubleClickAction.allCases[max(0, doubleClickAction.indexOfSelectedItem)]
            prefs.longInputStyle = LongInputStyle.allCases[max(0, longInput.indexOfSelectedItem)]
            prefs.pauseEnabled = pause.state == .on
            prefs.soundEnabled = sound.state == .on
            prefs.confettiEnabled = confetti.state == .on
            app.preferencesChanged(prefs)
            if sender === notifications { app.requestNotifications(notifications.state == .on) }
        }
    }
}
