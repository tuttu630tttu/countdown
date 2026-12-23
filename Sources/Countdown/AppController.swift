import AppKit
import UserNotifications
import CountdownCore

final class AppController: NSObject, NSApplicationDelegate, NSMenuItemValidation, UNUserNotificationCenterDelegate {
    var state = AppState()
    /// The ⌘, settings, from settings.json.
    private(set) var preferences = Preferences()
    private(set) var settingsError: String?
    private var settingsData: Data?
    private var lastSettingsErrorShown: String?
    let settingsStore: SettingsStore
    var controllers: [UUID: NoteWindowController] = [:]
    private var settings: SettingsController?
    private var spaceObserver: NSObjectProtocol?
    private var spaceTimeout: DispatchWorkItem?
    private var afterSpaceChange: (() -> Void)?
    private var appearanceWindows: [UUID: SettingsController] = [:]
    private var automationWindow: AutomationSettingsController?
    private var keyboardWindow: KeyboardShortcutsController?
    private var commandSearch: CommandSearchController?
    private(set) var keybindings = Keybindings()
    private(set) var keybindingError: String?
    private var keybindingData: Data?
    private var lastKeybindingProblemShown: String?
    let keybindingStore: KeybindingStore
    private(set) var automations = AutomationLibrary()
    private(set) var automationData: Data?
    private(set) var automationError: String?
    private var lastAutomationErrorShown: String?
    let automationStore: AutomationStore
    private var ticker: Timer?
    private var pendingSave: DispatchWorkItem?
    private var lastTick = Date()
    private var sleeping = false
    private var terminating = false
    private var saveErrorShown = false
    private var canSave = false
    private let store: StateStore

    init(dataDirectory: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = dataDirectory ?? support.appendingPathComponent("Countdown")
        store = StateStore(url: directory.appendingPathComponent("state.json"))
        automationStore = AutomationStore(url: directory.appendingPathComponent("automations.json"))
        keybindingStore = KeybindingStore(url: directory.appendingPathComponent("keybindings.json"))
        settingsStore = SettingsStore(url: directory.appendingPathComponent("settings.json"))
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        reloadKeybindings(force: true)
        UNUserNotificationCenter.current().delegate = self
        do { state = try store.load(); canSave = true }
        catch {
            let alert = NSAlert()
            alert.messageText = "保存したタイマーを読み込めませんでした"
            alert.informativeText = "元のデータは上書きしません。\n\(store.url.path)\n\n\(error.localizedDescription)"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        loadSettingsAtLaunch()
        reloadAutomations()
        let now = Date()
        for index in state.open.indices {
            _ = state.open[index].completeIfNeeded(at: now, allowEffects: false)
        }
        for note in state.open { openWindow(note, focus: false) }
        if state.open.isEmpty && state.closed.isEmpty { newTimer(nil) }
        else if let controller = controllers.values.first {
            controller.window?.makeKeyAndOrderFront(nil)
            if controller.app.note(controller.id)?.deadline == nil || controller.app.note(controller.id)?.isFinished(at: now) == true {
                controller.focusInput()
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(ticker!, forMode: .common)
        saveSoon()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let controller = automationWindow, let window = controller.window,
           !controller.windowShouldClose(window) { return .terminateCancel }
        return .terminateNow
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if canSave { reloadAutomations(); reloadSettings() }
        reloadKeybindings()
    }

    /// Moves the settings out of an old state.json into settings.json the first time, then reads settings.json.
    private func loadSettingsAtLaunch() {
        do {
            let loaded = try settingsStore.loadAtLaunch(moving: &state)
            preferences = loaded.preferences
            settingsData = loaded.data
            settingsError = nil
        } catch {
            // Run with the settings from before until the file is fixed; state.json keeps its old copy meanwhile.
            preferences = state.legacyPreferences ?? Preferences()
            settingsData = try? settingsStore.data()
            settingsError = error.localizedDescription
            showSettingsProblem()
        }
    }

    /// Reads settings.json again when it changed, e.g. after editing it in another app. A broken file keeps the
    /// settings from before and says why, once per mistake.
    func reloadSettings() {
        let data: Data?
        do { data = try settingsStore.data() }
        catch { settingsError = error.localizedDescription; showSettingsProblem(); return }
        guard data != settingsData else { return }
        settingsData = data
        do {
            let updated = try data.map { try SettingsFile.decode($0) } ?? Preferences()
            settingsError = nil
            lastSettingsErrorShown = nil
            if state.legacyPreferences != nil { state.legacyPreferences = nil; saveSoon() }
            apply(updated)
        } catch {
            settingsError = error.localizedDescription
            settings?.reload()
            settings?.showAdvanced() // where the mistake is explained
            showSettingsProblem()
        }
    }

    private func showSettingsProblem() {
        guard let settingsError, settingsError != lastSettingsErrorShown else { return }
        lastSettingsErrorShown = settingsError
        showError("settings.json を読み込めませんでした。\n\(settingsError)\n\n前の設定のまま動きます。\n\(settingsStore.url.path)")
    }

    private func apply(_ updated: Preferences) {
        let askNotifications = updated.notificationsEnabled && !preferences.notificationsEnabled
        preferences = updated
        refresh()
        settings?.reload()
        // Turned on in the file: ask macOS for permission as the checkbox does.
        if askNotifications { requestNotifications(true) }
    }

    /// Writes settings.json after a change in the settings window. While the file has a mistake it is left alone,
    /// so a hand edit is not lost; the change still applies until the app quits.
    private func saveSettings() {
        guard settingsError == nil else {
            settings?.reload()
            showSettingsProblem()
            return
        }
        do { settingsData = try settingsStore.save(preferences) }
        catch { showError("settings.json を保存できませんでした。\n\(error.localizedDescription)") }
    }

    /// Reads keybindings.json again when it changed, e.g. after editing it in another app. A broken file keeps the
    /// keys from before and says why.
    func reloadKeybindings(force: Bool = false) {
        do {
            let data = try keybindingStore.data()
            if !force, data == keybindingData { return }
            keybindingData = data
            keybindings = try data.map { try Keybindings.decode($0) } ?? Keybindings()
            keybindingError = nil
        } catch { keybindingError = error.localizedDescription }
        makeMenus()
        keyboardWindow?.reload()
        let problem = keybindingError.map { "keybindings.json を読み込めませんでした。\n\($0)\n\n前のショートカットのまま動きます。\n\(keybindingStore.url.path)" }
            ?? conflictMessage(keybindings)
        if let problem, problem != lastKeybindingProblemShown, keyboardWindow?.window?.isVisible != true, canSave || force {
            lastKeybindingProblemShown = problem
            showError(problem)
        } else if problem == nil { lastKeybindingProblemShown = nil }
    }

    /// Several commands on one key: only one of them runs, so say which keys clash.
    func conflictMessage(_ bindings: Keybindings) -> String? {
        let conflicts = bindings.conflicts
        guard !conflicts.isEmpty else { return nil }
        let lines = conflicts.map { conflict in
            conflict.chord.symbol + "：" + conflict.commands.compactMap { KeyCommand.named($0)?.title }.map { "「\($0)」" }.joined(separator: "と")
        }
        return "同じキーが複数の操作に割り当てられています。\n" + lines.joined(separator: "\n")
            + "\n\n「キーボードショートカット…」で直せます。"
    }

    func saveKeybindings(_ bindings: Keybindings) throws {
        keybindingData = try keybindingStore.save(bindings)
        keybindings = bindings
        keybindingError = nil
        lastKeybindingProblemShown = conflictMessage(bindings)
        makeMenus()
    }

    @objc func showKeyboardShortcuts(_ sender: Any?) { showKeyboardShortcuts(sender, recording: nil) }

    /// With `recording`, selects that action and waits for its new key.
    func showKeyboardShortcuts(_ sender: Any?, recording id: String?) {
        reloadKeybindings()
        if keyboardWindow == nil { keyboardWindow = KeyboardShortcutsController(app: self) }
        keyboardWindow?.reload()
        keyboardWindow?.showWindow(nil)
        bringForward(keyboardWindow?.window)
        if let id { keyboardWindow?.beginRecording(id) }
    }

    @objc func searchCommands(_ sender: Any?) {
        if commandSearch == nil { commandSearch = CommandSearchController(app: self) }
        commandSearch?.present()
    }

    /// The menu item that runs a command; menus are rebuilt when keys change, so look it up each time.
    private func menuItem(for id: String) -> NSMenuItem? {
        func find(in menu: NSMenu) -> NSMenuItem? {
            for item in menu.items {
                if item.identifier?.rawValue == id { return item }
                if let submenu = item.submenu, let found = find(in: submenu) { return found }
            }
            return nil
        }
        return NSApp.mainMenu.flatMap(find(in:))
    }

    func canPerform(_ id: String) -> Bool {
        guard let item = menuItem(for: id), let menu = item.menu else { return false }
        menu.update()
        return item.isEnabled
    }

    /// Runs a command as if its menu item was chosen. False when it can't run now, e.g. with no timer open.
    @discardableResult func perform(_ id: String) -> Bool {
        guard canPerform(id), let item = menuItem(for: id), let menu = item.menu else { return false }
        menu.performActionForItem(at: menu.index(of: item))
        return true
    }

    func reloadAutomations() {
        do {
            let data = try automationStore.data()
            let library = try data.map { try AutomationLibrary.decode($0) } ?? AutomationLibrary()
            automations = library
            automationData = data
            automationError = nil
            lastAutomationErrorShown = nil
        } catch { automationError = error.localizedDescription }
        automationWindow?.showLoadError(automationError)
        if let message = automationError, message != lastAutomationErrorShown,
           automationWindow?.window?.isVisible != true {
            lastAutomationErrorShown = message
            showError("オートメーションのJSONを読み込めませんでした。\n\(message)\n\n実行中のタイマーは継続します。\n\(automationStore.url.path)")
        }
    }

    func saveAutomations(_ library: AutomationLibrary, replacing expected: Data?) throws {
        automationData = try automationStore.save(library, replacing: expected)
        automations = library
        automationError = nil
        for controller in controllers.values { controller.reloadSuggestions() }
    }

    @objc func showAutomations(_ sender: Any?) {
        reloadAutomations()
        if automationWindow == nil { automationWindow = AutomationSettingsController(app: self) }
        automationWindow?.refreshIfUnedited()
        automationWindow?.showWindow(nil)
        bringForward(automationWindow?.window)
        automationWindow?.showLoadError(automationError)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if controllers.isEmpty { newTimer(nil) }
        else {
            for controller in controllers.values { controller.window?.deminiaturize(nil); controller.window?.orderFront(nil) }
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        terminating = true
        ticker?.invalidate()
        pendingSave?.cancel()
        saveNow()
    }

    func note(_ id: UUID) -> TimerNote? { state.open.first { $0.id == id } }

    func modify(_ id: UUID, _ update: (inout TimerNote) -> Void) {
        guard let index = state.open.firstIndex(where: { $0.id == id }) else { return }
        update(&state.open[index])
        saveSoon()
    }

    private func openWindow(_ note: TimerNote, focus: Bool) {
        let controller = NoteWindowController(note: note, app: self)
        controllers[note.id] = controller
        controller.window?.makeKeyAndOrderFront(nil)
        if let window = controller.window { NSApp.addWindowsItem(window, title: window.title, filename: false) }
        controller.saveFrame()
        if focus { controller.focusInput() }
    }

    /// Whether something may be asked for from a timer over another app's full screen.
    private var hasTimerOverFullScreen: Bool { state.open.contains { $0.appearance.showsOverFullScreen } }

    /// Shows a timer's changed look in its window.
    func appearanceChanged(_ id: UUID) {
        guard let note = note(id) else { return }
        controllers[id]?.applyAppearance(note.appearance)
        recreateWindows()
    }

    /// Showing over full screen is fixed when a window is created, so timers for which it changed get a new
    /// window. The others keep theirs: a new one would open on the current desktop.
    private func recreateWindows() {
        let changed = state.open.filter { note in
            guard let window = controllers[note.id]?.window else { return false }
            return window.styleMask.contains(.nonactivatingPanel) != note.appearance.showsOverFullScreen
        }
        guard !changed.isEmpty else { return }
        let key = NSApp.keyWindow
        var order: [ObjectIdentifier] = []
        NSApp.enumerateWindows(options: .orderedFrontToBack) { window, _ in order.append(ObjectIdentifier(window)) }
        func depth(_ note: TimerNote) -> Int {
            controllers[note.id]?.window.flatMap { order.firstIndex(of: ObjectIdentifier($0)) } ?? order.count
        }
        // From back to front, so overlapping timers keep their order.
        for (note, _) in changed.map({ ($0, depth($0)) }).sorted(by: { $0.1 > $1.1 }) {
            guard let old = controllers[note.id], let oldWindow = old.window else { continue }
            let wasKey = oldWindow === key
            let wasMiniaturized = oldWindow.isMiniaturized
            NSApp.removeWindowsItem(oldWindow)
            old.closeForReplacement()
            // Read again: closing stored the window's latest frame.
            guard let current = self.note(note.id) else { continue }
            let controller = NoteWindowController(note: current, app: self)
            controllers[note.id] = controller
            controller.continueInput(from: old)
            guard let window = controller.window else { continue }
            if wasMiniaturized { window.miniaturize(nil) }
            else if wasKey { window.makeKeyAndOrderFront(nil) }
            else { window.orderFront(nil) }
            NSApp.addWindowsItem(window, title: window.title, filename: false)
        }
        if let key, key.isVisible { key.makeKeyAndOrderFront(nil) }
    }

    /// Opens an ordinary window. A timer over another app's full screen can ask for one while Countdown is not
    /// the active app, and the window would stay hidden on the desktop.
    private func bringForward(_ window: NSWindow?) {
        stopWaitingForSpace()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        guard hasTimerOverFullScreen, let window else { return }
        // Leaving another app's full screen, the timer there keeps the keyboard until the desktop is shown, so
        // ⌘W would close the timer. Ask once more then, but not at some later, unrelated switch.
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self, weak window] _ in
            if let window, window.isVisible { window.makeKeyAndOrderFront(nil) }
            self?.stopWaitingForSpace()
        }
        let timeout = DispatchWorkItem { [weak self] in self?.stopWaitingForSpace() }
        spaceTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: timeout)
    }

    /// A timer that isn't shown over a full screen opens on the desktop, not over the full screen where it was asked for.
    private func leaveFullScreen(for note: TimerNote) {
        guard hasTimerOverFullScreen, !note.appearance.showsOverFullScreen,
              let window = controllers[note.id]?.window else { return }
        // macOS stays on the full screen for a window that is on every desktop, where it can't be seen. Keep it on
        // the desktop until that is shown, then let it follow again.
        window.collectionBehavior = [.managed, .participatesInCycle, .fullScreenAuxiliary]
        bringForward(window)
        afterSpaceChange = { [weak self] in
            guard let self, let current = self.note(note.id) else { return }
            self.controllers[note.id]?.applyAppearance(current.appearance)
        }
    }

    /// Shows a message with only an OK button. Over another app's full screen a separate dialog opens out of sight
    /// but still takes the keyboard; a sheet on the timer in use shows there.
    private func show(_ alert: NSAlert) {
        if let window = NSApp.keyWindow.flatMap({ $0.sheetParent ?? $0 }) as? CountdownWindow,
           window.styleMask.contains(.nonactivatingPanel) {
            alert.beginSheetModal(for: window)
            return
        }
        alert.runModal()
    }

    private func stopWaitingForSpace() {
        spaceTimeout?.cancel()
        spaceTimeout = nil
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        spaceObserver = nil
        let settle = afterSpaceChange
        afterSpaceChange = nil
        settle?()
    }

    @objc func newTimer(_ sender: Any?) {
        let note = TimerNote(appearance: preferences.appearance)
        state.open.append(note)
        openWindow(note, focus: true)
        leaveFullScreen(for: note)
        saveSoon()
    }

    @objc func restoreTimer(_ sender: Any?) {
        guard var note = state.restoreLast() else { return }
        _ = note.completeIfNeeded(at: Date(), allowEffects: false)
        if let index = state.open.firstIndex(where: { $0.id == note.id }) { state.open[index] = note }
        openWindow(note, focus: note.deadline == nil || note.isFinished(at: Date()))
        leaveFullScreen(for: note)
        refresh()
        saveSoon()
    }

    func close(_ id: UUID) {
        guard !terminating else { return }
        controllers[id]?.saveFrame()
        if let window = controllers[id]?.window { NSApp.removeWindowsItem(window) }
        state.archive(id)
        appearanceWindows.removeValue(forKey: id)?.close()
        controllers.removeValue(forKey: id)
        refresh()
        saveSoon()
    }

    func start(_ id: UUID, raw: String) throws {
        reloadAutomations()
        let request = try TimerRequest.resolve(raw, previous: state.previous, library: automations)
        switch request {
        case .timer(let input, let spec): try start(id, input: input, specification: spec)
        case .repeating(let repeatRequest):
            guard let index = state.open.firstIndex(where: { $0.id == id }) else { return }
            let order = state.sequence + 1
            try state.open[index].start(repeating: repeatRequest, now: Date(), order: order)
            state.sequence = order
            saveSoon()
            refresh()
        case .automation(let definition):
            guard let index = state.open.firstIndex(where: { $0.id == id }) else { return }
            let order = state.sequence + 1
            try state.open[index].start(automation: definition, now: Date(), order: order)
            state.sequence = order
            saveSoon()
            refresh()
        }
    }

    private func start(_ id: UUID, input: String, specification: TimeSpecification) throws {
        guard let index = state.open.firstIndex(where: { $0.id == id }) else { return }
        let order = state.sequence + 1
        try state.open[index].start(input: input, specification: specification, now: Date(), order: order)
        state.sequence = order
        saveSoon()
        refresh()
    }

    func togglePause(_ id: UUID) {
        guard let note = note(id) else { return }
        if note.pausedRemaining != nil { modify(id) { $0.resume(at: Date()) } }
        else if preferences.pauseEnabled { modify(id) { $0.pause(at: Date()) } }
        refresh()
    }

    func stopAutomation(_ id: UUID) {
        modify(id) { $0.stopAutomation(at: Date()) }
        refresh()
    }

    private func tick(allowEffects: Bool? = nil) {
        let now = Date()
        let effects = allowEffects ?? (!sleeping && now.timeIntervalSince(lastTick) < 3)
        lastTick = now
        var completed: [(TimerNote, Bool)] = []
        var changed = false
        for index in state.open.indices {
            let old = state.open[index]
            if state.open[index].completeIfNeeded(at: now, allowEffects: effects) {
                // Automations notify with the finished step's label; repeating timers need the updated count.
                let notified = state.open[index].repeating != nil ? state.open[index] : old
                completed.append((notified, state.open[index].isFinished(at: now)))
            }
            if old.completionHandled != state.open[index].completionHandled
                || old.deadline != state.open[index].deadline
                || old.automation?.currentIndex != state.open[index].automation?.currentIndex
                || old.repeating != state.open[index].repeating { changed = true }
        }
        for (note, final) in completed { finish(note, final: final) }
        refresh(at: now)
        if changed { saveSoon() }
    }

    func refresh(at now: Date = Date()) {
        for controller in controllers.values { controller.update(at: now) }
    }

    @objc private func willSleep(_ notification: Notification) { sleeping = true; saveNow() }
    @objc private func didWake(_ notification: Notification) { tick(allowEffects: false); sleeping = false; lastTick = Date() }

    private func finish(_ note: TimerNote, final: Bool) {
        if preferences.soundEnabled { NSSound(named: "Glass")?.play() }
        if preferences.confettiEnabled { controllers[note.id]?.celebrate() }
        if preferences.notificationsEnabled {
            let content = UNMutableNotificationContent()
            content.title = note.label.isEmpty ? (note.automation?.definition.name ?? "タイマー") : note.label
            if let run = note.repeating {
                content.body = run.notificationBody(final: final)
            } else {
                content.body = final ? "終了しました" : "この区間が終了し、次の区間へ進みました"
            }
            // Sound is an independent opt-in and is played above, once.
            let request = UNNotificationRequest(identifier: note.id.uuidString, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request) { error in
                if let error { NSLog("Notification: %@", error.localizedDescription) }
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    func deadlineDescription(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "HH:mm:ss"
        let calendar = Calendar.current
        let day: String
        if calendar.isDateInToday(date) { day = "今日" }
        else if calendar.isDateInTomorrow(date) { day = "明日" }
        else { let f = DateFormatter(); f.dateFormat = "M/d"; day = f.string(from: date) }
        return "\(day) \(formatter.string(from: date))"
    }

    func showDatePicker(for id: UUID) {
        guard let window = controllers[id]?.window else { return }
        let alert = NSAlert()
        alert.messageText = "終了日時を指定"
        alert.informativeText = "開始すると、現在のタイマーをこの日時に置き換えます。"
        alert.addButton(withTitle: "開始")
        alert.addButton(withTitle: "キャンセル")
        let picker = NSDatePicker(frame: NSRect(x: 0, y: 0, width: 300, height: 28))
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.yearMonthDay, .hourMinuteSecond]
        picker.dateValue = note(id)?.deadline.flatMap { $0 > Date() ? $0 : nil } ?? Date().addingTimeInterval(180)
        picker.minDate = Date()
        alert.accessoryView = picker
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            do {
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
                try self.start(id, input: formatter.string(from: picker.dateValue), specification: .date(picker.dateValue))
                self.controllers[id]?.editing = false
                self.controllers[id]?.inputField.stringValue = ""
                self.controllers[id]?.window?.makeFirstResponder(nil)
                self.refresh()
            } catch { self.showError(error.localizedDescription) }
        }
    }

    @objc func showSettings(_ sender: Any?) {
        if canSave { reloadSettings() }
        if settings == nil { settings = SettingsController(app: self, noteID: nil) }
        settings?.reload()
        settings?.showWindow(nil)
        bringForward(settings?.window)
    }

    /// The 一般 tab's button: the look for new timers, given to every open timer too.
    func applyDefaultAppearanceToOpenTimers() {
        let look = preferences.appearance
        for note in state.open {
            modify(note.id) { $0.appearance = look }
            appearanceChanged(note.id)
            appearanceWindows[note.id]?.reload()
        }
    }

    func showAppearance(for id: UUID) {
        if appearanceWindows[id] == nil { appearanceWindows[id] = SettingsController(app: self, noteID: id) }
        appearanceWindows[id]?.reload()
        appearanceWindows[id]?.showWindow(nil)
        bringForward(appearanceWindows[id]?.window)
    }

    func preferencesChanged(_ preferences: Preferences) {
        self.preferences = preferences
        refresh()
        saveSettings()
    }

    func requestNotifications(_ enabled: Bool) {
        guard enabled else { preferences.notificationsEnabled = false; saveSettings(); return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { [weak self] granted, error in
            DispatchQueue.main.async {
                guard let self else { return }
                // Turned on in settings.json, it is already saved; only write when the answer changes it.
                let changed = self.preferences.notificationsEnabled != granted
                self.preferences.notificationsEnabled = granted
                if changed { self.saveSettings() }
                self.settings?.reload()
                if !granted { self.showError(error?.localizedDescription ?? "通知が許可されていません。macOSのシステム設定でCountdownの通知を確認してください。") }
            }
        }
    }

    private func saveSoon() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func saveNow() {
        guard canSave else { return }
        do { try store.save(state) }
        catch {
            guard !saveErrorShown else { return }
            saveErrorShown = true
            showError("タイマーを保存できませんでした。\n\(error.localizedDescription)")
        }
    }

    func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Countdown"
        alert.informativeText = message
        show(alert)
    }

    private var active: NoteWindowController? {
        // The ⌘K panel acts on the timer behind it.
        if let selected = NSApp.keyWindow ?? NSApp.mainWindow, selected !== commandSearch?.window {
            return controllers.values.first { $0.window === selected }
        }
        // A borderless timer can be visible without a key or main window after
        // changing its style mask. Keep menu actions bound to the front timer.
        // `NSApp.orderedWindows` leaves out panels, which timers are.
        var front: NoteWindowController?
        NSApp.enumerateWindows(options: .orderedFrontToBack) { window, stop in
            guard window.isVisible, !window.isMiniaturized,
                  let controller = self.controllers.values.first(where: { $0.window === window }) else { return }
            front = controller
            stop.pointee = true
        }
        return front
    }

    @objc private func editActive(_ sender: Any?) { active?.editTime() }
    @objc private func detailsActive(_ sender: Any?) { active?.showDetails() }
    @objc private func appearanceActive(_ sender: Any?) { active?.showAppearance() }
    @objc private func labelActive(_ sender: Any?) { active?.editLabel() }
    @objc private func controlsActive(_ sender: Any?) { active?.toggleControls() }
    @objc private func pauseActive(_ sender: Any?) { active?.togglePause() }
    @objc private func stopAutomationActive(_ sender: Any?) { if let active { stopAutomation(active.id) } }
    private var commandWindow: NSWindow? { NSApp.keyWindow.flatMap { $0 === commandSearch?.window ? nil : $0 } ?? active?.window }

    @objc private func closeKeyWindow(_ sender: Any?) {
        guard NSApp.modalWindow == nil, let window = commandWindow,
              window.attachedSheet == nil, !window.isSheet else { return }
        // Auxiliary windows also use Cmd-W, including their unsaved-changes prompt.
        window.performClose(nil)
    }
    @objc private func miniaturizeActive(_ sender: Any?) {
        guard NSApp.modalWindow == nil, let window = commandWindow, window.styleMask.contains(.miniaturizable),
              window.attachedSheet == nil, !window.isSheet else { return }
        window.miniaturize(nil)
    }
    @objc private func floatActive(_ sender: Any?) {
        guard let active else { return }
        modify(active.id) { $0.appearance.floating.toggle() }
        appearanceChanged(active.id)
        appearanceWindows[active.id]?.reload()
    }
    @objc private func overFullScreenActive(_ sender: Any?) {
        guard let active else { return }
        modify(active.id) { $0.appearance.overFullScreen.toggle() }
        appearanceChanged(active.id)
        appearanceWindows[active.id]?.reload()
    }
    @objc private func followSpacesActive(_ sender: Any?) {
        guard let active else { return }
        modify(active.id) { $0.appearance.followsSpaces.toggle() }
        appearanceChanged(active.id)
        appearanceWindows[active.id]?.reload()
    }
    @objc private func resizeActive(_ sender: NSMenuItem) {
        guard let active else { return }
        let compact = note(active.id)?.isCompact == true
        let size: NSSize = sender.tag == 0 ? (compact ? NSSize(width: 120, height: 60) : NSSize(width: 220, height: 164))
            : sender.tag == 1 ? NSSize(width: 320, height: 220) : NSSize(width: 480, height: 300)
        // The three sizes are for 100% text and grow with it.
        let scale = active.textScale
        active.setContentSize(NSSize(width: size.width * scale, height: size.height * scale))
    }
    @objc private func zoomIn(_ sender: Any?) { active?.zoom(.all, 1) }
    @objc private func zoomOut(_ sender: Any?) { active?.zoom(.all, -1) }
    @objc private func zoomReset(_ sender: Any?) { active?.zoom(.all, 0) }
    @objc private func growWindow(_ sender: Any?) { active?.zoom(.window, 1) }
    @objc private func shrinkWindow(_ sender: Any?) { active?.zoom(.window, -1) }
    @objc private func growText(_ sender: Any?) { active?.zoom(.text, 1) }
    @objc private func shrinkText(_ sender: Any?) { active?.zoom(.text, -1) }

    @objc private func showHelp(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "時間の付箋を置く"
        alert.informativeText = "17:45 / 1745 / 17 / 9:5:3 → 次に来るその時刻\n3m / 1h30m / 90s → 今からその長さ\n:00 / :30 → 次に来るその分\nevery 30m / every 12:00 → 終わるたびに繰り返す（-c 3 で3回）\nhourly → 毎時ちょうど（every :00 と同じ）\n保存したオートメーション名 → 区間を順番に実行\n名前の候補は↑↓とEnterで選択\n⌘, の「オートメーションを作成・管理…」で編集\n\n空欄でEnter → 前回の指定を再利用\nラベル欄でTab → 時間入力へ切り替え\nラベル欄でEnter → 未開始・終了後は時間入力／実行中は編集終了\n数字をダブルクリック → 時間を変更\nカレンダーボタン → 終了日時を指定\nスライダーボタン → この窓の外観\n\n\(shortcutHelp)\n\n設定で表示を分・時:分:秒・自動から選べます。\n詳細タブの「残り時間の書式」で自由な形にもできます（D=日 H=時 M=分 S=秒、HH で0埋め、M/30 は30分刻み、#30M は30分が何個分、[ ] は0なら隠す、'...' はそのまま。例: [H:]MM:SS）。\n小窓でもラベルがあれば表示します。\n小窓のダブルクリック動作は設定で選べます。\n最小化やスリープでも時間は進みます。\n\n閉じた窓は直近30件まで復元できます。\n閉じた窓は通知せず、復元時に元の締切から表示します。"
        alert.addButton(withTitle: "OK")
        show(alert)
    }

    private var shortcutHelp: String {
        func key(_ id: String) -> String { keybindings.keys(for: id).first?.symbol ?? "なし" }
        return "\(key("timer.new")) 新規　\(key("window.close")) 閉じる　\(key("timer.restore")) 復元\n"
            + "\(key("view.toggleControls")) 操作UIの表示切り替え\n"
            + "\(key("zoom.in")) / \(key("zoom.out")) 拡大・縮小（窓と文字）　\(key("zoom.reset")) 元のサイズ\n"
            + "\(key("window.grow")) / \(key("window.shrink")) 窓だけ　\(key("text.grow")) / \(key("text.shrink")) 文字だけ\n"
            + "\(key("window.minimize")) 最小化　\(key("app.hide")) アプリを隠す\n"
            + "\(key("app.settings")) 設定　\(key("app.quit")) 保存して終了\n"
            + "\(key("help.searchCommands")) 操作を検索して実行\n"
            + "キーは「キーボードショートカット…」で変更できます。"
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(closeKeyWindow(_:)):
            guard NSApp.modalWindow == nil, let window = commandWindow else { return false }
            return window.attachedSheet == nil && !window.isSheet
        case #selector(miniaturizeActive(_:)):
            guard NSApp.modalWindow == nil, let window = commandWindow, window.styleMask.contains(.miniaturizable) else { return false }
            return window.attachedSheet == nil && !window.isSheet
        case #selector(restoreTimer(_:)): return !state.closed.isEmpty
        case #selector(editActive(_:)), #selector(detailsActive(_:)), #selector(appearanceActive(_:)), #selector(labelActive(_:)), #selector(resizeActive(_:)),
             #selector(zoomIn(_:)), #selector(zoomOut(_:)), #selector(zoomReset(_:)), #selector(growWindow(_:)), #selector(shrinkWindow(_:)),
             #selector(growText(_:)), #selector(shrinkText(_:)):
            return active != nil
        case #selector(floatActive(_:)):
            item.state = active.flatMap { note($0.id)?.appearance.floating } == true ? .on : .off
            return active != nil
        case #selector(followSpacesActive(_:)):
            item.state = active.flatMap { note($0.id)?.appearance.followsSpaces } == true ? .on : .off
            return active != nil
        case #selector(overFullScreenActive(_:)):
            let look = active.flatMap { note($0.id)?.appearance }
            item.state = look?.overFullScreen == true ? .on : .off
            return look.map { $0.floating && $0.followsSpaces } ?? false
        case #selector(controlsActive(_:)):
            item.title = active.flatMap { note($0.id)?.isCompact } == true ? "操作UIを表示" : "操作UIを隠す"
            return active != nil
        case #selector(pauseActive(_:)):
            guard let active, let note = note(active.id) else { return false }
            item.title = note.pausedRemaining == nil ? "一時停止" : "再開"
            return note.pausedRemaining != nil || (preferences.pauseEnabled && note.canPause && (note.remaining(at: Date()) ?? 0) > 0)
        case #selector(stopAutomationActive(_:)):
            return active.flatMap { note($0.id) }.map { $0.isRepeating && !$0.isFinished(at: Date()) } ?? false
        default: return true
        }
    }

    /// Builds the menu bar with the keys from keybindings.json. Built again whenever the keys change.
    private func makeMenus() {
        let main = NSMenu()
        func section(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            item.submenu = menu
            main.addItem(item)
            return menu
        }
        @discardableResult func add(_ menu: NSMenu, _ id: String, _ action: Selector, target: AnyObject? = nil, title: String? = nil) -> NSMenuItem {
            let keys = KeyCommand.named(id) == nil ? [] : keybindings.keys(for: id)
            let item = NSMenuItem(title: title ?? KeyCommand.named(id)?.title ?? id, action: action, keyEquivalent: "")
            item.target = target
            if !id.isEmpty { item.identifier = NSUserInterfaceItemIdentifier(id) }
            if let first = keys.first { first.apply(to: item) }
            menu.addItem(item)
            // Other keys for the same command (⌘= and ⌘; for ⌘+) are hidden items that still answer their key.
            for chord in keys.dropFirst() {
                let alternate = NSMenuItem(title: item.title, action: action, keyEquivalent: "")
                alternate.target = target
                chord.apply(to: alternate)
                alternate.isHidden = true
                // Newer macOS ignores the key of a hidden item unless told otherwise; older ones always answer it.
                if alternate.responds(to: NSSelectorFromString("setAllowsKeyEquivalentWhenHidden:")) {
                    alternate.setValue(true, forKey: "allowsKeyEquivalentWhenHidden")
                }
                menu.addItem(alternate)
            }
            return item
        }
        let app = section("Countdown")
        add(app, "", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), target: NSApp, title: "Countdownについて")
        app.addItem(.separator())
        add(app, "app.settings", #selector(showSettings(_:)), target: self)
        add(app, "app.keyboardShortcuts", #selector(showKeyboardShortcuts(_:)), target: self)
        add(app, "app.automations", #selector(showAutomations(_:)), target: self)
        app.addItem(.separator())
        add(app, "app.hide", #selector(NSApplication.hide(_:)), target: NSApp)
        add(app, "", #selector(NSApplication.unhideAllApplications(_:)), target: NSApp, title: "すべてを表示")
        app.addItem(.separator())
        add(app, "app.quit", #selector(NSApplication.terminate(_:)), target: NSApp)
        let file = section("ファイル")
        add(file, "timer.new", #selector(newTimer(_:)), target: self)
        add(file, "window.close", #selector(closeKeyWindow(_:)), target: self)
        add(file, "timer.restore", #selector(restoreTimer(_:)), target: self)
        let edit = section("編集")
        add(edit, "edit.undo", Selector(("undo:")))
        add(edit, "edit.redo", Selector(("redo:")))
        edit.addItem(.separator())
        add(edit, "edit.cut", #selector(NSText.cut(_:)))
        add(edit, "edit.copy", #selector(NSText.copy(_:)))
        add(edit, "edit.paste", #selector(NSText.paste(_:)))
        add(edit, "edit.selectAll", #selector(NSText.selectAll(_:)))
        let timer = section("タイマー")
        add(timer, "timer.edit", #selector(editActive(_:)), target: self)
        add(timer, "timer.endDate", #selector(detailsActive(_:)), target: self)
        add(timer, "timer.label", #selector(labelActive(_:)), target: self)
        add(timer, "timer.pause", #selector(pauseActive(_:)), target: self, title: "一時停止")
        add(timer, "timer.stopRepeating", #selector(stopAutomationActive(_:)), target: self)
        let view = section("表示")
        add(view, "view.toggleControls", #selector(controlsActive(_:)), target: self, title: "操作UIを隠す")
        add(view, "view.float", #selector(floatActive(_:)), target: self)
        add(view, "view.followSpaces", #selector(followSpacesActive(_:)), target: self)
        add(view, "view.overFullScreen", #selector(overFullScreenActive(_:)), target: self)
        add(view, "view.appearance", #selector(appearanceActive(_:)), target: self)
        view.addItem(.separator())
        add(view, "zoom.in", #selector(zoomIn(_:)), target: self)
        add(view, "zoom.out", #selector(zoomOut(_:)), target: self)
        add(view, "zoom.reset", #selector(zoomReset(_:)), target: self)
        add(view, "window.grow", #selector(growWindow(_:)), target: self)
        add(view, "window.shrink", #selector(shrinkWindow(_:)), target: self)
        add(view, "text.grow", #selector(growText(_:)), target: self)
        add(view, "text.shrink", #selector(shrinkText(_:)), target: self)
        view.addItem(.separator())
        for (index, id) in ["view.small", "view.standard", "view.large"].enumerated() {
            add(view, id, #selector(resizeActive(_:)), target: self).tag = index
        }
        let windows = section("ウィンドウ")
        add(windows, "window.minimize", #selector(miniaturizeActive(_:)), target: self)
        add(windows, "window.bringAllToFront", #selector(NSApplication.arrangeInFront(_:)), target: NSApp)
        let help = section("ヘルプ")
        add(help, "help.searchCommands", #selector(searchCommands(_:)), target: self)
        add(help, "help.usage", #selector(showHelp(_:)), target: self)
        NSApp.mainMenu = main
        NSApp.windowsMenu = windows
        NSApp.helpMenu = help
    }
}

extension KeyChord {
    /// The key as a menu item's key equivalent.
    var keyEquivalent: String {
        func function(_ value: Int) -> String { String(Character(UnicodeScalar(UInt32(value))!)) }
        switch key {
        case "space": return " "
        case "tab": return "\t"
        case "return": return "\r"
        case "escape": return "\u{1b}"
        case "delete": return "\u{8}"
        case "up": return function(NSUpArrowFunctionKey)
        case "down": return function(NSDownArrowFunctionKey)
        case "left": return function(NSLeftArrowFunctionKey)
        case "right": return function(NSRightArrowFunctionKey)
        default:
            if key.count > 1, key.hasPrefix("f"), let number = Int(key.dropFirst()) { return function(NSF1FunctionKey + number - 1) }
            return key
        }
    }

    var modifierMask: NSEvent.ModifierFlags {
        var mask: NSEvent.ModifierFlags = []
        if command { mask.insert(.command) }
        if control { mask.insert(.control) }
        if option { mask.insert(.option) }
        if shift { mask.insert(.shift) }
        return mask
    }

    func apply(to item: NSMenuItem) {
        item.keyEquivalent = keyEquivalent
        item.keyEquivalentModifierMask = modifierMask
        // Keep ⌘; and ⌘= as written; macOS would otherwise move them around for other keyboard layouts.
        if #available(macOS 12.0, *) { item.allowsAutomaticKeyEquivalentLocalization = false }
    }

    /// The key pressed in a key-down event, or nil for a key that can't be a shortcut.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard let characters = event.charactersIgnoringModifiers, let scalar = characters.unicodeScalars.first else { return nil }
        let named: [Int: String] = [
            NSUpArrowFunctionKey: "up", NSDownArrowFunctionKey: "down",
            NSLeftArrowFunctionKey: "left", NSRightArrowFunctionKey: "right"
        ]
        let value = Int(scalar.value)
        let key: String
        if let name = named[value] { key = name }
        else if value >= NSF1FunctionKey, value < NSF1FunctionKey + 12 { key = "f\(value - NSF1FunctionKey + 1)" }
        else if characters == " " { key = "space" }
        else if characters == "\t" { key = "tab" }
        else if characters == "\r" { key = "return" }
        else if characters == "\u{1b}" { key = "escape" }
        else if characters == "\u{7f}" || characters == "\u{8}" { key = "delete" }
        else if characters.count == 1, value >= 0x20, value < 0xF700 { key = characters.lowercased() }
        else { return nil }
        self.init(key: key, command: flags.contains(.command), control: flags.contains(.control),
                  option: flags.contains(.option), shift: flags.contains(.shift))
    }
}
