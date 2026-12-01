import Foundation

#if !PLANNER_STANDALONE_TESTS
import XCTest
@testable import ToDoList
#endif

enum PlannerScenarios {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func expect(_ condition: @autoclosure () -> Bool, _ description: String) throws {
        if !condition() { throw Failure(message: description) }
    }

    static func civilTime() throws {
        let calendar = DayMath.calendar(zone: TimeZone(identifier: "America/Los_Angeles")!)
        try expect(DayMath.date("2026-02-30", calendar: calendar) == nil, "Impossible dates must fail")
        try expect(DayMath.advancing("2026-12-31", by: 1, calendar: calendar) == "2027-01-01", "Year rollover")
        try expect(DayMath.dayInterval("2026-03-08", calendar: calendar)?.duration == 23 * 3600, "Spring day is 23 hours")
        try expect(DayMath.dayInterval("2026-11-01", calendar: calendar)?.duration == 25 * 3600, "Fall day is 25 hours")
        try expect(DayMath.wallTimes(day: "2026-03-08", input: "02:30", calendar: calendar).isEmpty, "Skipped clock hour fails")
        let repeated = DayMath.wallTimes(day: "2026-11-01", input: "01:30", calendar: calendar)
        try expect(repeated.count == 2, "Two repeated wall times")
        try expect(repeated[1].timeIntervalSince(repeated[0]) == 3600, "Repeated hours differ by one hour")
    }

    static func edge() throws {
        let frame = CGRect(x: -1920, y: -400, width: 1920, height: 1080)
        let area = frame.insetBy(dx: 0, dy: 20)
        let edge = CGPoint(x: -1, y: 200)
        let adjacent = CGRect(x: 0, y: 150, width: 800, height: 500)
        try expect(EdgeGate.eligible(point: edge, frame: frame, visible: area, neighboring: []), "Eligible external edge")
        try expect(!EdgeGate.eligible(point: edge, frame: frame, visible: area, neighboring: [adjacent]), "Shared seam")
        let dock = CGRect(x: area.minX, y: area.minY, width: area.width - 50, height: area.height)
        try expect(!EdgeGate.eligible(point: edge, frame: frame, visible: dock, neighboring: []), "Right-side Dock reservation")
        var gate = EdgeGate()
        let first = gate.shouldReveal(display: 1, pressed: false, now: 1)
        let fast = gate.shouldReveal(display: 1, pressed: false, now: 1.2)
        let held = gate.shouldReveal(display: 1, pressed: true, now: 1.4)
        let restart = gate.shouldReveal(display: 1, pressed: false, now: 1.5)
        let reveal = gate.shouldReveal(display: 1, pressed: false, now: 1.86)
        try expect(!first && !fast && !held && !restart && reveal, "Edge dwell timing, drag suppression and reentry")
        gate.reset(requireExit: true)
        let suppressed = gate.shouldReveal(display: 1, pressed: false, now: 2)
        let leave = gate.shouldReveal(display: nil, pressed: false, now: 2.1)
        let allow = gate.shouldReveal(display: 1, pressed: false, now: 2.2)
        let returnReveal = gate.shouldReveal(display: 1, pressed: false, now: 2.6)
        try expect(!suppressed && !leave && !allow && returnReveal, "Explicit dismissal suppresses retrigger")
        let leaving = gate.shouldHide(outside: true, protected: false, now: 3)
        let pinned = gate.shouldHide(outside: true, protected: true, now: 3.8)
        let reset = gate.shouldHide(outside: true, protected: false, now: 3.9)
        let hides = gate.shouldHide(outside: true, protected: false, now: 4.5)
        try expect(!leaving && !pinned && !reset && hides, "Protected state pauses exit timer")
    }

    @MainActor static func scheduling() throws {
        let store = PlannerStore(inMemory: true)
        try expect(store.openIssue == nil, "Core Data store opens")
        let day = DayMath.key(.now)
        try expect(store.tasks.isEmpty && store.lists.isEmpty && store.entries.isEmpty, "New store is empty")
        try store.saveList(name: " Work ", category: .blue)
        let list = try require(store.lists.first, "List created")
        do {
            try store.saveList(name: "wórk", category: .green)
            throw Failure(message: "Duplicate list name accepted")
        } catch FieldIssue.field("Name", _) {}
        var draft = TaskDraft(); draft.title = " Draft notes "; draft.listID = list.id; draft.estimate = 45
        try store.saveTask(draft, through: day)
        draft.title = "Second task"; draft.listID = nil
        try store.saveTask(draft, through: day)
        try expect(store.tasks.count == 2, "Ordinary tasks keep independent IDs")
        let task = try require(store.tasks.first { $0.title == "Draft notes" }, "Task title trims")
        let blocks = DayMath.wallTimes(day: day, input: "09:00")
        let start = try require(blocks.first, "A valid fixture start")
        try store.addBlock(taskID: task.id, at: start)
        try store.addBlock(taskID: task.id, at: start.addingTimeInterval(7200))
        try expect(store.queue(asOf: day).count == 1, "Scheduled task leaves queue")
        let first = try require(store.blocks(for: task.id).first, "Scheduled block exists")
        try store.updateEntry(first.id, start: start.addingTimeInterval(300), end: start.addingTimeInterval(3000))
        let moved = try require(store.entry(first.id), "Moved block exists")
        try expect(moved.startAt == start.addingTimeInterval(300), "Move changes start")
        try store.toggle(task.id)
        try expect(store.task(task.id)?.completedAt != nil && store.blocks(for: task.id).count == 2, "Completion retains sessions")
        try store.toggle(task.id)
        try store.deleteEntry(first.id)
        try expect(store.queue(asOf: day).count == 1, "Removing a single block preserves scheduled state")
        try store.deleteEntry(try require(store.blocks(for: task.id).first?.id, "Second time block exists"))
        try expect(store.queue(asOf: day).count == 2, "Removing final block restores queue")
        var event = EntryDraft(day: day, time: "23:30", duration: 60)
        event.title = "Airport pickup"; event.listID = list.id
        try store.saveEntry(event)
        try expect(store.visibleEntries(day: DayMath.advancing(day, by: 1)).count == 1, "Cross-midnight event appears on both days")
        try store.deleteList(list.id)
        try expect(store.task(task.id)?.listID == nil && store.entries.first?.listID == nil, "List deletion preserves uncategorized tasks and events")
        let taskID = task.id
        try store.addBlock(taskID: taskID, at: start)
        try store.deleteTask(taskID)
        try expect(store.task(taskID) == nil && store.blocks(for: taskID).isEmpty, "Task deletion cascades to its blocks")
    }

    @MainActor static func recurrenceAndPersistence() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("Planner-Test-\(UUID())")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let folder = temporary.appendingPathComponent("Live")
        let backup = temporary.appendingPathComponent("Backup")
        let today = DayMath.key(.now)
        var keptID: UUID?
        var deletedKey: String?
        do {
            let store = PlannerStore(folder: folder)
            try expect(store.openIssue == nil, "Disk store opens")
            var draft = TaskDraft(); draft.title = "Weekly review"; draft.frequency = .weekly; draft.repeatStart = today
            try store.saveTask(draft, through: today)
            try expect(store.tasks.count == 5, "Initial weekly horizon")
            let first = try require(store.tasks.first { $0.dueDay == today }, "Today occurrence")
            let future = try require(store.tasks.first { $0.dueDay == DayMath.advancing(today, by: 7) }, "Next occurrence")
            keptID = first.id; deletedKey = future.occurrenceKey
            try store.toggle(first.id)
            try store.deleteTask(future.id)
            let rule = try require(store.series.first, "Stored series")
            var details = rule.template; details.title = "Updated review"
            try store.saveSeries(details, id: rule.id)
            try expect(store.task(first.id)?.title == "Weekly review", "Today occurrence preserved")
            try expect(store.tasks.filter { $0.id != first.id }.allSatisfy { $0.title == "Updated review" }, "Future occurrences updated")
            let count = store.tasks.count
            var invalid = TaskDraft()
            invalid.title = "Invalid task"; invalid.estimate = 3
            do {
                try store.saveTask(invalid, through: today)
                throw Failure(message: "Invalid duration was saved")
            } catch FieldIssue.field("Estimate", _) {}
            try expect(store.tasks.count == count, "Failed validation leaves model unchanged")
        }
        try FileManager.default.copyItem(at: folder, to: backup)
        do {
            let reopened = PlannerStore(folder: backup)
            try expect(reopened.openIssue == nil, "Backup opens")
            try expect(reopened.task(keptID)?.completedAt != nil, "Completion survives reopen")
            try expect(reopened.tasks.count == 4 && !reopened.tasks.contains { $0.occurrenceKey == deletedKey }, "Deleted occurrence stays deleted")
            let series = try require(reopened.series.first, "Series survives reopen")
            try reopened.endSeries(series.id)
            try expect(reopened.tasks.count == 1 && reopened.task(keptID) != nil, "Ending recurrence preserves today")
        }
    }

    @MainActor static func overlap() throws {
        let start = Date(timeIntervalSince1970: 0)
        let day = DateInterval(start: start, duration: 86400)
        let draft = EntryDraft(day: "1970-01-01")
        let entries = (0..<4).map { index in
            PlannerEntry(draft, start: start.addingTimeInterval(Double(index * 300)), end: start.addingTimeInterval(1800))
        }
        let layout = TimelineLayout.clusters(for: entries, within: day)
        try expect(layout.count == 1 && layout.first?.overflow.count == 1, "Fourth intersecting event remains in overlap list")
        let times = entries.map { DateInterval(start: $0.startAt, end: $0.endAt) }
        try expect(DayMath.union(times).first?.duration == 1800, "Busy time is unioned")
        let gaps = DayMath.gaps(times, within: DateInterval(start: start, duration: 3600))
        try expect(gaps.count == 1 && gaps.first?.duration == 1800, "Free time is complement of busy time")
    }

    static func require<T>(_ value: T?, _ description: String) throws -> T {
        guard let value else { throw Failure(message: description) }
        return value
    }
}

#if !PLANNER_STANDALONE_TESTS
final class PlannerTests: XCTestCase {
    func testCivilTime() throws { try PlannerScenarios.civilTime() }
    func testEdge() throws { try PlannerScenarios.edge() }
    @MainActor func testScheduling() async throws { try PlannerScenarios.scheduling() }
    @MainActor func testRecurrenceAndPersistence() async throws { try PlannerScenarios.recurrenceAndPersistence() }
    @MainActor func testOverlap() async throws { try PlannerScenarios.overlap() }
}
#endif
