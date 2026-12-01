import AppKit
import SwiftUI

@main
struct ToDoListMain {
    @MainActor static func main() {
        #if PLANNER_STANDALONE_TESTS
        do {
            print("Checking civil time…"); fflush(stdout)
            try PlannerScenarios.civilTime()
            print("Checking edge states…"); fflush(stdout)
            try PlannerScenarios.edge()
            print("Checking Core Data and scheduling…"); fflush(stdout)
            try PlannerScenarios.scheduling()
            print("Checking recurrence and store reopen…"); fflush(stdout)
            try PlannerScenarios.recurrenceAndPersistence()
            print("Checking timeline overlap…"); fflush(stdout)
            try PlannerScenarios.overlap()
            print("5 scenario suites passed: civil time, edge state, scheduling, recurrence and persistence, overlap.")
            return
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
        #else
        let app = NSApplication.shared
        let delegate = PlannerApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
        #endif
    }
}

final class PlannerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    var onInteraction: (() -> Void)?
    var onEscape: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            if !isKeyWindow { makeKey() }
            onInteraction?()
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

final class FirstClickHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class PlannerApp: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let session: PlannerSession
    private let store: PlannerStore
    private var item: NSStatusItem?
    private var panel: PlannerPanel?
    private var settingsWindow: NSWindow?
    private var polling: Timer?
    private var minuteTimer: Timer?
    private var edge = EdgeGate()
    private var screenID: UInt32?
    private var suspended = false
    private var statusMenu: NSMenu?
    private var appKeys: Any?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var dragReleasedAt: TimeInterval?
    private let uiTest: Bool

    override init() {
        let args = ProcessInfo.processInfo.arguments
        uiTest = args.contains("--ui-test")
        if uiTest {
            session = PlannerSession(defaults: UserDefaults(suiteName: "com.ahftsm.todolist.ui-tests") ?? .standard)
            store = PlannerStore(inMemory: true)
        } else {
            session = PlannerSession()
            store = PlannerStore()
        }
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        session.onWidthChange = { [weak self] in self?.position() }
        session.onThemeChange = { [weak self] in self?.applyTheme() }
        session.onEdgeChange = { [weak self] in self?.applyEdge() }
        session.onSettings = { [weak self] in self?.openSettings() }
        session.onClose = { [weak self] in self?.hide() }
        session.onQuit = { [weak self] in self?.quit() }
        session.onEditor = { [weak self] in
            NSApp.activate()
            self?.makeInteractive()
        }
        setupStatusItem()
        setupNotifications()
        startMinuteTimer()
        updatePolling()
        store.continueRecurrence(through: session.selectedDay)
        appKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.key(event) ?? event
        }
        if uiTest {
            show(passive: false)
            session.pinned = true
            if ProcessInfo.processInfo.arguments.contains("--show-settings") { openSettings() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show(passive: false)
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if session.dirty {
            session.askToDiscard { [weak self] in self?.quit() }
            show(passive: false)
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        polling?.invalidate(); minuteTimer?.invalidate()
        if let appKeys { NSEvent.removeMonitor(appKeys) }
        if let item { NSStatusBar.system.removeStatusItem(item) }
        for (center, observer) in observers { center.removeObserver(observer) }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "To-Do List")
            image?.isTemplate = true
            button.image = image
            button.target = self; button.action = #selector(statusAction(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "To-Do List"
            button.setAccessibilityLabel("To-Do List")
            button.setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "Show To-Do List commands") { [weak self] in
                self?.openStatusMenu()
                return self != nil
            }])
        }
        self.item = item
    }

    @objc private func statusAction(_ sender: Any?) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true { openStatusMenu(); return }
        if session.plannerVisible { hide() }
        else { show(passive: false, preferred: item?.button?.window?.screen) }
    }

    private func openStatusMenu() {
        guard let item, let button = item.button else { return }
        let menu = NSMenu()
        menu.delegate = self
        for (title, action, key) in [
            ("Open Planner", #selector(openFromMenu), ""), ("New Task", #selector(newFromMenu), "n"),
            ("Settings…", #selector(settingsFromMenu), ","), ("Quit To-Do List", #selector(quitFromMenu), "q")
        ] {
            if title.hasPrefix("Quit") { menu.addItem(.separator()) }
            let row = NSMenuItem(title: title, action: action, keyEquivalent: key)
            row.target = self; menu.addItem(row)
        }
        statusMenu = menu; item.menu = menu
        button.performClick(nil)
    }

    func menuWillOpen(_ menu: NSMenu) { session.menuOpen = true }
    func menuDidClose(_ menu: NSMenu) { item?.menu = nil; statusMenu = nil; session.menuOpen = false }
    @objc private func openFromMenu() { show(passive: false, preferred: item?.button?.window?.screen) }
    @objc private func newFromMenu() { createTask() }
    @objc private func settingsFromMenu() { openSettings() }
    @objc private func quitFromMenu() { quit() }

    private func makePanel() -> PlannerPanel {
        let panel = PlannerPanel(contentRect: CGRect(x: 0, y: 0, width: 420, height: 650),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "To-Do List"
        panel.setAccessibilityLabel("To-Do List planner")
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.isFloatingPanel = true; panel.level = .floating; panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false; panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.onInteraction = { [weak self] in self?.session.isInteractive = true }
        panel.onEscape = { [weak self] in self?.session.escape() }
        panel.contentView = FirstClickHost(rootView: PlannerRoot(session: session, store: store))
        panel.appearance = session.theme.appearance
        self.panel = panel
        return panel
    }

    private func show(passive: Bool, preferred: NSScreen? = nil) {
        let panel = panel ?? makePanel()
        let wasVisible = session.plannerVisible
        let display = preferred ?? screen(at: NSEvent.mouseLocation) ?? NSScreen.main ?? NSScreen.screens.first
        screenID = display.map(Self.id)
        position()
        session.plannerVisible = true
        if !passive { makeInteractive() }
        else { session.isInteractive = false; panel.orderFrontRegardless() }
        if !wasVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let view = panel.contentView {
            view.wantsLayer = true
            let slide = CABasicAnimation(keyPath: "transform.translation.x")
            slide.fromValue = 22; slide.toValue = 0; slide.duration = 0.16
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.5; fade.toValue = 1; fade.duration = 0.16
            view.layer?.add(slide, forKey: "edgeReveal"); view.layer?.add(fade, forKey: "fade")
        }
        if !wasVisible && !uiTest && store.openIssue == nil { session.considerFirstRun() }
        updatePolling()
    }

    private func makeInteractive() {
        guard let panel, session.plannerVisible else { return }
        session.isInteractive = true
        panel.makeKeyAndOrderFront(nil)
    }

    private func hide(explicit: Bool = true) {
        if explicit && session.dirty {
            session.askToDiscard { [weak self] in self?.hide() }
            makeInteractive(); return
        }
        if explicit { session.finishEditor() }
        panel?.orderOut(nil)
        session.plannerVisible = false; session.isInteractive = false; session.pinned = false
        session.menuOpen = false; session.dragging = false
        edge.reset(requireExit: explicit && eligibleScreen(at: NSEvent.mouseLocation) != nil)
        updatePolling()
    }

    private func position() {
        guard let panel, let screen = NSScreen.screens.first(where: { Self.id($0) == screenID })
            ?? screen(at: NSEvent.mouseLocation) ?? NSScreen.main else { return }
        screenID = Self.id(screen)
        let area = screen.visibleFrame
        let width = min(session.expanded ? 1096 : 420, area.width)
        session.width = width
        panel.setFrame(CGRect(x: area.maxX - width, y: area.minY + 8, width: width, height: max(1, area.height - 16)), display: true)
    }

    private static func id(_ screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    private func screen(at point: CGPoint) -> NSScreen? { NSScreen.screens.first { $0.frame.contains(point) } }

    private func eligibleScreen(at point: CGPoint) -> NSScreen? {
        let screens = NSScreen.screens
        return screens.first { screen in
            EdgeGate.eligible(point: point, frame: screen.frame, visible: screen.visibleFrame,
                              neighboring: screens.filter { $0 != screen }.map(\.frame))
        }
    }

    private func applyEdge() {
        edge.reset(requireExit: eligibleScreen(at: NSEvent.mouseLocation) != nil)
        if !session.edgeEnabled, session.plannerVisible, !session.isInteractive, !session.pinned { hide(explicit: false) }
        updatePolling()
    }

    private func updatePolling() {
        let needed = (session.edgeEnabled || session.plannerVisible) && !suspended
        guard needed else { polling?.invalidate(); polling = nil; return }
        guard polling == nil else { return }
        let timer = Timer(timeInterval: 1 / 15, target: self, selector: #selector(poll), userInfo: nil, repeats: true)
        timer.tolerance = 0.012
        RunLoop.main.add(timer, forMode: .common)
        polling = timer
    }

    @objc private func poll() {
        let point = NSEvent.mouseLocation
        let now = ProcessInfo.processInfo.systemUptime
        let pressed = NSEvent.pressedMouseButtons != 0
        if session.dragging && !pressed {
            if let released = dragReleasedAt, now - released > 0.22 { session.dragging = false; dragReleasedAt = nil }
            else if dragReleasedAt == nil { dragReleasedAt = now }
        } else { dragReleasedAt = nil }
        if session.plannerVisible, let panel {
            let outside = !panel.frame.insetBy(dx: -1, dy: -1).contains(point)
                && (session.isInteractive || eligibleScreen(at: point).map(Self.id) != screenID)
            let protected = session.pinned || session.editorActive || session.dragging || session.menuOpen
                || (session.isInteractive && panel.isKeyWindow)
            if edge.shouldHide(outside: outside, protected: protected, now: now) { hide(explicit: false) }
        } else if session.edgeEnabled {
            let screen = eligibleScreen(at: point)
            if edge.shouldReveal(display: screen.map(Self.id), pressed: pressed, now: now) { show(passive: true, preferred: screen) }
        }
    }

    private func startMinuteTimer() {
        let timer = Timer(timeInterval: 10, target: self, selector: #selector(refreshTime), userInfo: nil, repeats: true)
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common); minuteTimer = timer
    }

    @objc private func refreshTime() {
        let oldDay = session.today
        if Int(session.now.timeIntervalSince1970 / 60) != Int(Date.now.timeIntervalSince1970 / 60) { session.updateMinute() }
        if oldDay != session.today { store.continueRecurrence(through: session.selectedDay) }
    }

    private func setupNotifications() {
        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        observe(center, NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.screenChanged() }
        observe(center, NSMenu.didBeginTrackingNotification) { [weak self] in self?.session.menuOpen = true }
        observe(center, NSMenu.didEndTrackingNotification) { [weak self] in self?.session.menuOpen = false }
        observe(center, NSApplication.didBecomeActiveNotification) { [weak self] in self?.session.refreshLogin() }
        observe(center, .NSSystemTimeZoneDidChange) { [weak self] in
            guard let self else { return }
            session.refreshCalendar()
            store.continueRecurrence(through: session.selectedDay)
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observe(workspace, name) { [weak self] in self?.suspend() }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observe(workspace, name) { [weak self] in self?.resume() }
        }
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { [weak self] in
            guard let self else { return }
            if session.plannerVisible && !session.pinned && !session.editorActive { hide(explicit: false) }
            resetEdge()
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor () -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { action() }
        }
        observers.append((center, token))
    }

    private func screenChanged() {
        if session.plannerVisible {
            let screenGone = !NSScreen.screens.contains { Self.id($0) == screenID }
            if screenGone && !session.isInteractive && !session.pinned { hide(explicit: false) }
            else { position() }
        }
        resetEdge()
    }

    private func suspend() {
        suspended = true
        if session.plannerVisible && !session.pinned && !session.editorActive { hide(explicit: false) }
        resetEdge(); updatePolling()
    }

    private func resume() { suspended = false; resetEdge(); updatePolling(); refreshTime() }
    private func resetEdge() { edge.reset(requireExit: eligibleScreen(at: NSEvent.mouseLocation) != nil) }

    private func openSettings() {
        session.refreshLogin()
        if settingsWindow == nil {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 325), styleMask: [.titled, .closable],
                                  backing: .buffered, defer: false)
            window.title = "To-Do List Settings"; window.isReleasedWhenClosed = false
            window.delegate = self; window.center()
            window.contentView = NSHostingView(rootView: SettingsPane(session: session, store: store))
            settingsWindow = window
        }
        settingsWindow?.appearance = session.theme.appearance
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.orderFrontRegardless()
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === settingsWindow, session.plannerVisible { makeInteractive() }
    }

    private func applyTheme() {
        panel?.appearance = session.theme.appearance; settingsWindow?.appearance = session.theme.appearance
    }

    private func createTask() {
        if !session.plannerVisible { show(passive: false, preferred: item?.button?.window?.screen) }
        session.present(.task(nil))
    }

    private func quit() { NSApp.terminate(nil) }

    private func key(_ event: NSEvent) -> NSEvent? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 53, NSApp.keyWindow === panel {
            if session.dragging { return event }
            session.escape(); return nil
        }
        if [51, 117].contains(event.keyCode), NSApp.keyWindow === panel, !session.editorActive,
           !(panel?.firstResponder is NSText) {
            if let task = session.selectedTask, store.task(task) != nil {
                session.present(.confirmation(.task(task))); return nil
            }
            if let id = session.selectedEntry, let entry = store.entry(id) {
                if entry.isEvent { session.present(.confirmation(.event(id))) }
                else { session.run { try store.deleteEntry(id) } }
                return nil
            }
        }
        guard flags.contains(.command) else { return event }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "n" where flags.contains(.shift):
            if !session.plannerVisible { show(passive: false) }
            session.present(.event(nil, nil)); return nil
        case "n": createTask(); return nil
        case ",": openSettings(); return nil
        case "q": quit(); return nil
        default: return event
        }
    }
}
