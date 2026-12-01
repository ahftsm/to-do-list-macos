import AppKit
import Foundation
import OSLog
import CoreData
import Combine

@MainActor
final class PlannerStore: ObservableObject {
    @Published private(set) var lists: [PlannerList] = []
    @Published private(set) var tasks: [PlannerTask] = []
    @Published private(set) var entries: [PlannerEntry] = []
    @Published private(set) var series: [PlannerSeries] = []
    @Published private(set) var openIssue: String?
    private let log = Logger(subsystem: "com.ahftsm.todolist", category: "Storage")
    private let inMemory: Bool
    let folder: URL
    private var coordinator: NSPersistentStoreCoordinator?
    private var context: NSManagedObjectContext?
    private var tasksByID: [UUID: PlannerTask] = [:]
    private var listsByID: [UUID: PlannerList] = [:]
    private var entriesByID: [UUID: PlannerEntry] = [:]
    private var scheduledIDs: Set<UUID> = []
    private var listRecords: [UUID: ListRecord] = [:]
    private var taskRecords: [UUID: TaskRecord] = [:]
    private var entryRecords: [UUID: EntryRecord] = [:]
    private var seriesRecords: [UUID: SeriesRecord] = [:]

    init(folder: URL? = nil, inMemory: Bool = false) {
        self.inMemory = inMemory
        let support = URL.applicationSupportDirectory
        self.folder = folder ?? support.appendingPathComponent("To-Do List", isDirectory: true)
        open()
    }

    func open() {
        do {
            let coordinator = NSPersistentStoreCoordinator(managedObjectModel: PlannerSchema.model)
            let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
            if inMemory {
                try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil)
            } else {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil,
                    at: folder.appendingPathComponent("Planner.store"),
                    options: [NSMigratePersistentStoresAutomaticallyOption: true, NSInferMappingModelAutomaticallyOption: true])
            }
            self.coordinator = coordinator
            context.persistentStoreCoordinator = coordinator
            self.context = context
            try reload(context)
            openIssue = nil
        } catch {
            context = nil; coordinator = nil
            openIssue = "The local planner data couldn’t be opened. Retry or open its folder in Finder."
            log.error("Failed to open the planner store")
        }
    }

    func revealFolder() {
        NSWorkspace.shared.open(folder)
    }

    private func reload(_ context: NSManagedObjectContext) throws {
        let listRequest = NSFetchRequest<ListRecord>(entityName: "ListRecord")
        listRequest.sortDescriptors = [NSSortDescriptor(key: "position", ascending: true), NSSortDescriptor(key: "createdAt", ascending: true)]
        let entryRequest = NSFetchRequest<EntryRecord>(entityName: "EntryRecord")
        entryRequest.sortDescriptors = [NSSortDescriptor(key: "startAt", ascending: true), NSSortDescriptor(key: "endAt", ascending: true)]
        let rawLists = try context.fetch(listRequest)
        let rawTasks = try context.fetch(NSFetchRequest<TaskRecord>(entityName: "TaskRecord"))
        let rawEntries = try context.fetch(entryRequest)
        let rawSeries = try context.fetch(NSFetchRequest<SeriesRecord>(entityName: "SeriesRecord"))
        listRecords = Dictionary(uniqueKeysWithValues: rawLists.map { ($0.id, $0) })
        taskRecords = Dictionary(uniqueKeysWithValues: rawTasks.map { ($0.id, $0) })
        entryRecords = Dictionary(uniqueKeysWithValues: rawEntries.map { ($0.id, $0) })
        seriesRecords = Dictionary(uniqueKeysWithValues: rawSeries.map { ($0.id, $0) })
        let lists = rawLists.map(PlannerList.init)
        let tasks = rawTasks.map(PlannerTask.init)
        let entries = rawEntries.map(PlannerEntry.init)
        let series = rawSeries.map(PlannerSeries.init)
        tasksByID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        listsByID = Dictionary(uniqueKeysWithValues: lists.map { ($0.id, $0) })
        entriesByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        scheduledIDs = Set(entries.compactMap(\.taskID))
        self.lists = lists; self.tasks = tasks; self.entries = entries; self.series = series
    }

    private func write(_ changes: (NSManagedObjectContext) throws -> Void) throws {
        guard let context else { throw FieldIssue.persistence("Open the planner data and try again.") }
        do {
            try changes(context)
            try context.save()
        } catch {
            context.rollback()
            if let issue = error as? FieldIssue { throw issue }
            log.error("Failed to save a planner change")
            throw FieldIssue.persistence("Couldn’t save this change. Try again.")
        }
        do { try reload(context) }
        catch {
            log.error("Failed to reload planner data after save")
            openIssue = "The local planner data couldn’t be read. Retry or open its folder in Finder."
        }
    }

    func task(_ id: UUID?) -> PlannerTask? { id.flatMap { tasksByID[$0] } }
    func list(_ id: UUID?) -> PlannerList? { id.flatMap { listsByID[$0] } }
    func entry(_ id: UUID) -> PlannerEntry? { entriesByID[id] }
    func repeatSeries(_ id: UUID?) -> PlannerSeries? { series.first { $0.id == id } }
    func title(_ entry: PlannerEntry) -> String { task(entry.taskID)?.title ?? entry.title ?? "Untitled" }
    func category(_ entry: PlannerEntry) -> PlannerList? { list(task(entry.taskID)?.listID ?? entry.listID) }
    func blocks(for taskID: UUID) -> [PlannerEntry] { entries.filter { $0.taskID == taskID } }

    func visibleEntries(day: String) -> [PlannerEntry] {
        guard let range = DayMath.dayInterval(day) else { return [] }
        return entries.filter { $0.startAt < range.end && $0.endAt > range.start }
            .sorted { ($0.startAt, $0.endAt, $0.id.uuidString) < ($1.startAt, $1.endAt, $1.id.uuidString) }
    }

    func conflicts(start: Date, end: Date, except id: UUID?) -> [PlannerEntry] {
        entries.filter { $0.id != id && $0.startAt < end && $0.endAt > start }
    }

    func openTasks(asOf day: String) -> [PlannerTask] {
        tasks.filter { $0.completedAt == nil && ($0.occurrenceDay.map { $0 <= day } ?? true) }
            .sorted(by: Self.sortTasks)
    }

    func queue(asOf day: String) -> [PlannerTask] { openTasks(asOf: day).filter { !scheduledIDs.contains($0.id) } }

    static func sortTasks(_ lhs: PlannerTask, _ rhs: PlannerTask) -> Bool {
        let order: [Priority: Int] = [.high: 0, .medium: 1, .low: 2]
        return (order[lhs.priority] ?? 1, lhs.dueDay ?? "~", lhs.createdAt, lhs.id.uuidString)
            < (order[rhs.priority] ?? 1, rhs.dueDay ?? "~", rhs.createdAt, rhs.id.uuidString)
    }

    private func checkedTitle(_ text: String, field: String, limit: Int, subject: String) throws -> String {
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw FieldIssue.field(field, "Enter \(subject).") }
        guard title.count <= limit else { throw FieldIssue.field(field, "Use \(limit) characters or fewer.") }
        return title
    }

    private func checkedList(_ id: UUID?) throws {
        if id != nil && list(id) == nil { throw FieldIssue.field("List", "Choose a list that still exists.") }
    }

    private func checkDuration(_ value: Int, field: String) throws {
        guard (5...1440).contains(value), value.isMultiple(of: 5) else {
            throw FieldIssue.field(field, "Enter 5 minutes to 24 hours in 5-minute steps.")
        }
    }

    private func checkNotes(_ notes: String) throws {
        guard notes.count <= 10_000 else { throw FieldIssue.field("Notes", "Use 10,000 characters or fewer.") }
    }

    func validated(_ input: TaskDraft) throws -> TaskDraft {
        var draft = input
        draft.title = try checkedTitle(draft.title, field: "Title", limit: 120, subject: "a task title")
        try checkNotes(draft.notes)
        try checkedList(draft.listID)
        if let estimate = draft.estimate { try checkDuration(estimate, field: "Estimate") }
        if let day = draft.dueDay, DayMath.date(day) == nil { throw FieldIssue.field("Due date", "Choose a valid due date.") }
        if draft.frequency != .never {
            guard (1...30).contains(draft.repeatInterval) else { throw FieldIssue.field("Every", "Choose an interval from 1 to 30.") }
            guard DayMath.date(draft.repeatStart) != nil else { throw FieldIssue.field("Starts", "Choose a valid start date.") }
            if let end = draft.repeatEnd, end < draft.repeatStart || DayMath.date(end) == nil {
                throw FieldIssue.field("Ends", "Choose a date on or after the start date.")
            }
        }
        return draft
    }

    func saveTask(_ input: TaskDraft, editing id: UUID? = nil, through day: String) throws {
        let draft = try validated(input)
        if let id {
            guard let task = taskRecords[id] else { throw FieldIssue.persistence("This task no longer exists.") }
            try write { _ in task.apply(draft) }
        } else if draft.frequency != .never {
            try write { context in
                let rule = SeriesRecord(draft)
                context.insert(rule)
                generate(rule, context: context, through: recurrenceHorizon(rule, day), existing: [])
            }
            continueRecurrence(through: day)
        } else {
            try write { $0.insert(TaskRecord(draft)) }
        }
    }

    func saveSeries(_ input: TaskDraft, id: UUID) throws {
        let draft = try validated(input)
        guard let rule = seriesRecords[id] else { throw FieldIssue.persistence("This repeat no longer exists.") }
        let today = DayMath.key(.now)
        try write { _ in
            rule.apply(draft)
            for task in taskRecords.values where task.seriesID == id && task.completedAt == nil && (task.occurrenceDay ?? "") > today {
                var updated = draft; updated.dueDay = task.dueDay
                task.apply(updated)
            }
        }
    }

    func endSeries(_ id: UUID) throws {
        guard let rule = seriesRecords[id] else { return }
        let today = DayMath.key(.now)
        try write { context in
            rule.endDay = min(rule.endDay ?? today, today); rule.updatedAt = .now
            for task in taskRecords.values where task.seriesID == id && task.completedAt == nil && (task.occurrenceDay ?? "") > today {
                remove(task, from: context)
            }
        }
    }

    private func recurrenceHorizon(_ rule: SeriesRecord, _ day: String) -> String {
        let future = max(rule.startDay, DayMath.advancing(max(day, DayMath.key(.now)), by: 30))
        return min(future, rule.endDay ?? future)
    }

    private func generate(_ rule: SeriesRecord, context: NSManagedObjectContext, through horizon: String, existing: Set<String>) {
        let first = rule.generatedThroughDay.map { DayMath.advancing($0, by: 1) } ?? rule.startDay
        guard first <= horizon, let origin = DayMath.date(rule.startDay) else { return }
        let batchEnd = min(horizon, DayMath.advancing(first, by: 365))
        let calendar = DayMath.calendar()
        let step = rule.frequency.dayMultiplier * max(1, rule.interval)
        var cursor = first
        let draft = rule.template
        while cursor <= batchEnd {
            if let date = DayMath.date(cursor), let offset = calendar.dateComponents([.day], from: origin, to: date).day,
               offset >= 0 && offset.isMultiple(of: step), !existing.contains(rule.id.uuidString + "/" + cursor) {
                context.insert(TaskRecord(draft, seriesID: rule.id, occurrenceDay: cursor))
            }
            let next = DayMath.advancing(cursor, by: 1)
            if next == cursor { break }
            cursor = next
        }
        rule.generatedThroughDay = batchEnd
    }

    private var recurrenceTask: Task<Void, Never>?
    func continueRecurrence(through day: String) {
        recurrenceTask?.cancel()
        recurrenceTask = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self {
                let work = self.seriesRecords.values.filter { rule in
                    self.recurrenceHorizon(rule, day) >= rule.startDay
                    && (rule.generatedThroughDay ?? "") < self.recurrenceHorizon(rule, day)
                }
                guard !work.isEmpty else { break }
                let existing = Set(self.tasks.compactMap(\.occurrenceKey))
                do {
                    try self.write { context in
                        for rule in work {
                            self.generate(rule, context: context, through: self.recurrenceHorizon(rule, day), existing: existing)
                        }
                    }
                    if self.openIssue != nil { break }
                } catch { break }
                await Task.yield()
            }
        }
    }

    func toggle(_ id: UUID) throws {
        guard let task = taskRecords[id] else { return }
        try write { _ in task.completedAt = task.completedAt == nil ? .now : nil; task.updatedAt = .now }
    }

    private func remove(_ task: TaskRecord, from context: NSManagedObjectContext) {
        for entry in entryRecords.values where entry.taskID == task.id { context.delete(entry) }
        context.delete(task)
    }

    func deleteTask(_ id: UUID) throws {
        guard let task = taskRecords[id] else { return }
        try write { remove(task, from: $0) }
    }

    func validated(_ draft: EntryDraft) throws -> (EntryDraft, Date, Date) {
        var draft = draft
        if let id = draft.taskID {
            guard task(id) != nil else { throw FieldIssue.persistence("This task no longer exists.") }
        } else {
            draft.title = try checkedTitle(draft.title, field: "Title", limit: 120, subject: "an event title")
            try checkedList(draft.listID)
            try checkNotes(draft.notes)
        }
        guard DayMath.date(draft.day) != nil else { throw FieldIssue.field("Date", "Choose a valid date.") }
        let times = DayMath.wallTimes(day: draft.day, input: draft.wallTime)
        guard let start = draft.secondOccurrence ? times.last : times.first else {
            throw FieldIssue.field("Start time", "This time doesn’t exist on this date. Choose a valid time.")
        }
        try checkDuration(draft.duration, field: "Duration")
        return (draft, start, start.addingTimeInterval(TimeInterval(draft.duration * 60)))
    }

    func saveEntry(_ input: EntryDraft, editing id: UUID? = nil) throws {
        let (draft, start, end) = try validated(input)
        try write { context in
            if let id {
                guard let entry = entryRecords[id], entry.taskID == draft.taskID else { throw FieldIssue.persistence("This calendar item no longer exists.") }
                entry.apply(draft, start: start, end: end)
            } else { context.insert(EntryRecord(draft, start: start, end: end)) }
        }
    }

    func createScheduledTask(_ input: TaskDraft, at start: Date) throws {
        let draft = try validated(input)
        try write { context in
            let task = TaskRecord(draft)
            context.insert(task)
            let block = EntryDraft(day: DayMath.key(start), duration: task.estimateMinutes ?? 30, taskID: task.id)
            context.insert(EntryRecord(block, start: start, end: start.addingTimeInterval(TimeInterval(block.duration * 60))))
        }
    }

    func addBlock(taskID: UUID, at start: Date) throws {
        guard let task = task(taskID), task.completedAt == nil else { throw FieldIssue.persistence("Choose an open task.") }
        try write { context in
            let draft = EntryDraft(day: DayMath.key(start), duration: task.estimateMinutes ?? 30, taskID: taskID)
            context.insert(EntryRecord(draft, start: start, end: start.addingTimeInterval(TimeInterval(draft.duration * 60))))
        }
    }

    func updateEntry(_ id: UUID, start: Date, end: Date) throws {
        guard let entry = entryRecords[id] else { return }
        try checkDuration(Int(end.timeIntervalSince(start) / 60), field: "Duration")
        try write { _ in entry.startAt = start; entry.endAt = end; entry.updatedAt = .now }
    }

    func deleteEntry(_ id: UUID) throws {
        guard let entry = entryRecords[id] else { return }
        try write { $0.delete(entry) }
    }

    func saveList(name input: String, category: Category, editing id: UUID? = nil) throws {
        let name = try checkedTitle(input, field: "Name", limit: 48, subject: "a list name")
        let compare: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        if let duplicate = lists.first(where: { $0.id != id && $0.name.compare(name, options: compare) == .orderedSame }) {
            throw FieldIssue.field("Name", "A list named \(duplicate.name) already exists.")
        }
        try write { context in
            if let id {
                guard let list = listRecords[id] else { throw FieldIssue.persistence("This list no longer exists.") }
                list.name = name; list.colorName = category.rawValue; list.updatedAt = .now
            } else { context.insert(ListRecord(name: name, category: category, position: (lists.map(\.position).max() ?? -1) + 1)) }
        }
    }

    func reorder(_ order: [UUID]) throws {
        guard order.count == lists.count, Set(order) == Set(lists.map(\.id)) else {
            throw FieldIssue.persistence("The lists changed. Reopen the editor and try again.")
        }
        try write { _ in
            for (index, id) in order.enumerated() { listRecords[id]?.position = index }
        }
    }

    func deleteList(_ id: UUID) throws {
        guard let list = listRecords[id] else { return }
        try write { context in
            for task in taskRecords.values where task.listID == id { task.listID = nil; task.updatedAt = .now }
            for rule in seriesRecords.values where rule.listID == id { rule.listID = nil; rule.updatedAt = .now }
            for entry in entryRecords.values where entry.listID == id { entry.listID = nil; entry.updatedAt = .now }
            context.delete(list)
        }
    }
}
