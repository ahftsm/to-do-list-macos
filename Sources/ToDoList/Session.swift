import AppKit
import OSLog
import ServiceManagement
import SwiftUI

enum PlannerSection: Hashable {
    case today, upcoming, calendar, inbox, list(UUID)
}

enum PlannerTheme: String, CaseIterable, Identifiable {
    case dark, light, system
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var scheme: ColorScheme? { self == .system ? nil : self == .dark ? .dark : .light }
    var appearance: NSAppearance? {
        switch self { case .dark: NSAppearance(named: .darkAqua); case .light: NSAppearance(named: .aqua); case .system: nil }
    }
}

enum EditorKind: Equatable {
    case task(UUID?), recurring(UUID), series(UUID), block(task: UUID, existing: UUID?, start: Date?), event(UUID?, Date?)
    case list(UUID?), reorder, firstRun, confirmation(Confirmation), interval(Date), overlaps([UUID])
}

enum Confirmation: Equatable {
    case task(UUID), event(UUID), list(UUID), series(UUID)
}

struct ActiveEditor: Identifiable {
    let id = UUID()
    let kind: EditorKind
}

@MainActor
final class PlannerSession: ObservableObject {
    @Published var section: PlannerSection = .today
    @Published var taskTab = false
    @Published var selectedDay = DayMath.key(.now)
    @Published var monthAnchor = Date.now
    @Published var queueFilter: UUID?
    @Published var selectedTask: UUID?
    @Published var selectedEntry: UUID?
    @Published var showCompleted = false
    @Published var width: CGFloat = 420
    @Published var expanded = false
    @Published var pinned = false
    @Published var isInteractive = false
    @Published var plannerVisible = false
    @Published var menuOpen = false
    @Published var dragging = false
    @Published var editor: ActiveEditor?
    @Published var dirty = false
    @Published var discardPrompt = false
    @Published var notice: String?
    @Published var now = Date.now
    @Published var newTaskList: UUID?
    @Published var newTaskStart: Date?
    @Published var theme: PlannerTheme
    @Published var edgeEnabled: Bool
    @Published private(set) var loginStatus: SMAppService.Status = .notRegistered
    @Published private(set) var loginIssue: String?
    private(set) var followingToday = true
    private var discardContinuation: (() -> Void)?
    private let defaults: UserDefaults
    private let log = Logger(subsystem: "com.ahftsm.todolist", category: "Login")

    var onWidthChange: (() -> Void)?
    var onEdgeChange: (() -> Void)?
    var onThemeChange: (() -> Void)?
    var onSettings: (() -> Void)?
    var onClose: (() -> Void)?
    var onQuit: (() -> Void)?
    var onEditor: (() -> Void)?

    var today: String { DayMath.key(now) }
    var cutoff: String { max(today, selectedDay) }
    var editorActive: Bool { editor != nil || discardPrompt }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        theme = PlannerTheme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .dark
        edgeEnabled = defaults.object(forKey: "edgeEnabled") as? Bool ?? true
    }

    func updateMinute() {
        let oldDay = today
        now = .now
        if followingToday && oldDay != today { selectedDay = today }
    }

    func refreshCalendar() {
        now = .now
        if followingToday { selectedDay = today }
    }

    func navigate(_ destination: PlannerSection) {
        section = destination; menuOpen = false; showCompleted = false
        selectedTask = nil; selectedEntry = nil
        if destination == .today { jumpToday() }
        if destination == .calendar { monthAnchor = DayMath.date(selectedDay) ?? now }
    }

    func selectDay(_ day: String) {
        guard DayMath.date(day) != nil else { return }
        section = .today; selectedDay = day; followingToday = false; taskTab = false
    }

    func jumpToday() {
        section = .today; selectedDay = today; followingToday = true; taskTab = false
    }

    func advanceMonth(_ amount: Int) {
        monthAnchor = DayMath.calendar().date(byAdding: .month, value: amount, to: monthAnchor) ?? monthAnchor
    }

    func toggleWidth() {
        expanded.toggle()
        onWidthChange?()
    }

    func present(_ kind: EditorKind, markInteractive: Bool = true) {
        if editor == nil || !dirty {
            dirty = false; discardPrompt = false
            editor = ActiveEditor(kind: kind); menuOpen = false
            if markInteractive { onEditor?() }
        }
    }

    func finishEditor() {
        dirty = false; discardPrompt = false; editor = nil; newTaskList = nil; newTaskStart = nil
        discardContinuation = nil
    }

    func askToDiscard(then continuation: (() -> Void)? = nil) {
        discardContinuation = continuation
        discardPrompt = true
    }

    func keepEditing() { discardContinuation = nil; discardPrompt = false }

    func discardChanges() {
        let continuation = discardContinuation
        finishEditor()
        continuation?()
    }

    func cancelEditor() {
        if dirty { askToDiscard() } else { finishEditor() }
    }

    func escape() {
        if discardPrompt { keepEditing() }
        else if editor != nil { cancelEditor() }
        else if menuOpen { menuOpen = false }
        else { onClose?() }
    }

    func setTheme(_ theme: PlannerTheme) {
        self.theme = theme; defaults.set(theme.rawValue, forKey: "theme")
        onThemeChange?()
    }

    func setEdge(_ enabled: Bool) {
        edgeEnabled = enabled; defaults.set(enabled, forKey: "edgeEnabled")
        onEdgeChange?()
    }

    func considerFirstRun() {
        if !defaults.bool(forKey: "askedForLogin"), editor == nil {
            present(.firstRun, markInteractive: false)
        }
    }

    func chooseFirstRun(enable: Bool) {
        defaults.set(true, forKey: "askedForLogin"); finishEditor()
        if enable { setLogin(true) }
        if enable && (loginStatus == .requiresApproval || loginIssue != nil) { onSettings?() }
    }

    func refreshLogin() {
        loginStatus = SMAppService.mainApp.status
    }

    func setLogin(_ enabled: Bool) {
        loginIssue = nil
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            refreshLogin()
            if (enabled && loginStatus != .enabled && loginStatus != .requiresApproval)
                || (!enabled && loginStatus != .notRegistered) {
                log.error("Could not update the login item")
                loginIssue = "Couldn’t update Open at Login. Try again."
            }
            return
        }
        refreshLogin()
    }
}

struct EdgeGate {
    let dwell: TimeInterval = 0.350
    let exit: TimeInterval = 0.550
    private(set) var mustLeave = false
    private var enteredAt: TimeInterval?
    private var display: UInt32?
    private var outsideAt: TimeInterval?

    mutating func reset(requireExit: Bool = false) {
        enteredAt = nil; display = nil; outsideAt = nil; mustLeave = requireExit
    }

    mutating func shouldReveal(display: UInt32?, pressed: Bool, now: TimeInterval) -> Bool {
        guard let display else { reset(); return false }
        guard !mustLeave, !pressed else { enteredAt = nil; return false }
        guard display == self.display, let enteredAt else {
            self.display = display; self.enteredAt = now; return false
        }
        if now - enteredAt >= dwell { reset(); return true }
        return false
    }

    mutating func shouldHide(outside: Bool, protected: Bool, now: TimeInterval) -> Bool {
        guard outside && !protected else { outsideAt = nil; return false }
        if let outsideAt { return now - outsideAt >= exit }
        outsideAt = now; return false
    }

    static func eligible(point: CGPoint, frame: CGRect, visible: CGRect, neighboring: [CGRect]) -> Bool {
        guard point.x >= frame.maxX - 3 && point.x <= frame.maxX,
              point.y >= visible.minY + 24 && point.y < visible.maxY - 24,
              frame.maxX - visible.maxX <= 2 else { return false }
        return !neighboring.contains { rect in
            rect.minX <= frame.maxX + 1 && rect.maxX > frame.maxX + 1 && (rect.minY..<rect.maxY).contains(point.y)
        }
    }
}
