import Foundation
import CoreData
import SwiftUI

enum Priority: String, CaseIterable, Identifiable {
    case high, medium, low
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self { case .high: "chevron.up"; case .medium: "minus"; case .low: "chevron.down" }
    }
}

enum Category: String, CaseIterable, Identifiable {
    case blue, green, amber, violet, pink, cyan
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    func color(_ scheme: ColorScheme) -> Color {
        let light = scheme == .light
        return switch self {
        case .blue: Color(rgb: light ? 0x335EC3 : 0x87A9FF)
        case .green: Color(rgb: light ? 0x257654 : 0x80C7A7)
        case .amber: Color(rgb: light ? 0x885900 : 0xE6B869)
        case .violet: Color(rgb: light ? 0x754AB3 : 0xC3A0FF)
        case .pink: Color(rgb: light ? 0xA23D67 : 0xEDA5C2)
        case .cyan: Color(rgb: light ? 0x176C7B : 0x7CC8D6)
        }
    }
}

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

enum RepeatFrequency: String, CaseIterable, Identifiable {
    case never, daily, weekly
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var dayMultiplier: Int { self == .weekly ? 7 : 1 }
}

struct PlannerList: Identifiable {
    let id: UUID
    let name: String
    let category: Category
    let position: Int

    init(_ record: ListRecord) {
        id = record.id; name = record.name; category = record.category; position = record.position
    }
}

struct PlannerTask: Identifiable {
    let id: UUID
    let listID: UUID?
    let title: String
    let notes: String
    let priority: Priority
    let estimateMinutes: Int?
    let dueDay: String?
    let completedAt: Date?
    let seriesID: UUID?
    let occurrenceDay: String?
    let occurrenceKey: String?
    let createdAt: Date

    init(_ record: TaskRecord) {
        id = record.id; listID = record.listID; title = record.title; notes = record.notes
        priority = record.priority; estimateMinutes = record.estimateMinutes; dueDay = record.dueDay
        completedAt = record.completedAt; seriesID = record.seriesID; occurrenceDay = record.occurrenceDay
        occurrenceKey = record.occurrenceKey; createdAt = record.createdAt
    }
}

struct PlannerEntry: Identifiable {
    let id: UUID
    let taskID: UUID?
    let listID: UUID?
    let title: String?
    let notes: String?
    let startAt: Date
    let endAt: Date
    var isEvent: Bool { taskID == nil }

    init(_ record: EntryRecord) {
        id = record.id; taskID = record.taskID; listID = record.listID; title = record.title; notes = record.notes
        startAt = record.startAt; endAt = record.endAt
    }

    init(_ draft: EntryDraft, start: Date, end: Date) {
        id = UUID(); taskID = draft.taskID; listID = draft.listID; title = draft.title; notes = draft.notes
        startAt = start; endAt = end
    }
}

struct PlannerSeries: Identifiable {
    let id: UUID
    let title: String
    let frequency: RepeatFrequency
    let template: TaskDraft

    init(_ record: SeriesRecord) {
        id = record.id; title = record.title; frequency = record.frequency; template = record.template
    }
}

@objc(ListRecord)
final class ListRecord: NSManagedObject {
    @NSManaged var id: UUID
    @NSManaged var name: String
    @NSManaged var colorName: String
    @NSManaged var position: Int
    @NSManaged var createdAt: Date
    @NSManaged var updatedAt: Date
    var category: Category { Category(rawValue: colorName) ?? .blue }

    convenience init(name: String, category: Category, position: Int) {
        self.init(entity: PlannerSchema.entity("ListRecord"), insertInto: nil)
        id = UUID(); self.name = name; colorName = category.rawValue; self.position = position
        createdAt = .now; updatedAt = .now
    }
}

@objc(TaskRecord)
final class TaskRecord: NSManagedObject {
    @NSManaged var id: UUID
    @NSManaged var listID: UUID?
    @NSManaged var title: String
    @NSManaged var notes: String
    @NSManaged var priorityName: String
    @NSManaged private var estimate: NSNumber?
    @NSManaged var dueDay: String?
    @NSManaged var completedAt: Date?
    @NSManaged var seriesID: UUID?
    @NSManaged var occurrenceDay: String?
    @NSManaged var occurrenceKey: String?
    @NSManaged var createdAt: Date
    @NSManaged var updatedAt: Date
    var priority: Priority { Priority(rawValue: priorityName) ?? .medium }
    var estimateMinutes: Int? {
        get { estimate?.intValue }
        set { estimate = newValue.map(NSNumber.init(value:)) }
    }

    convenience init(_ draft: TaskDraft, seriesID: UUID? = nil, occurrenceDay: String? = nil) {
        self.init(entity: PlannerSchema.entity("TaskRecord"), insertInto: nil)
        id = UUID(); listID = draft.listID; title = draft.title; notes = draft.notes
        priorityName = draft.priority.rawValue; estimateMinutes = draft.estimate; dueDay = occurrenceDay ?? draft.dueDay
        self.seriesID = seriesID; self.occurrenceDay = occurrenceDay
        occurrenceKey = seriesID.flatMap { id in occurrenceDay.map { id.uuidString + "/" + $0 } }
        createdAt = .now; updatedAt = .now
    }

    func apply(_ draft: TaskDraft) {
        title = draft.title; notes = draft.notes; listID = draft.listID; priorityName = draft.priority.rawValue
        estimateMinutes = draft.estimate; dueDay = draft.dueDay; updatedAt = .now
    }
}

@objc(EntryRecord)
final class EntryRecord: NSManagedObject {
    @NSManaged var id: UUID
    @NSManaged var kind: String
    @NSManaged var taskID: UUID?
    @NSManaged var listID: UUID?
    @NSManaged var title: String?
    @NSManaged var notes: String?
    @NSManaged var startAt: Date
    @NSManaged var endAt: Date
    @NSManaged var createdAt: Date
    @NSManaged var updatedAt: Date
    var isEvent: Bool { kind == "event" }

    convenience init(_ draft: EntryDraft, start: Date, end: Date) {
        self.init(entity: PlannerSchema.entity("EntryRecord"), insertInto: nil)
        id = UUID(); kind = draft.taskID == nil ? "event" : "taskBlock"; taskID = draft.taskID
        startAt = start; endAt = end; createdAt = .now; updatedAt = .now
        apply(draft, start: start, end: end)
    }

    func apply(_ draft: EntryDraft, start: Date, end: Date) {
        listID = isEvent ? draft.listID : nil; title = isEvent ? draft.title : nil
        notes = isEvent ? draft.notes : nil; startAt = start; endAt = end; updatedAt = .now
    }
}

@objc(SeriesRecord)
final class SeriesRecord: NSManagedObject {
    @NSManaged var id: UUID
    @NSManaged var title: String
    @NSManaged var notes: String
    @NSManaged var listID: UUID?
    @NSManaged var priorityName: String
    @NSManaged private var estimate: NSNumber?
    @NSManaged var startDay: String
    @NSManaged var endDay: String?
    @NSManaged var frequencyName: String
    @NSManaged var interval: Int
    @NSManaged var generatedThroughDay: String?
    @NSManaged var createdAt: Date
    @NSManaged var updatedAt: Date
    var frequency: RepeatFrequency { RepeatFrequency(rawValue: frequencyName) ?? .weekly }
    var estimateMinutes: Int? {
        get { estimate?.intValue }
        set { estimate = newValue.map(NSNumber.init(value:)) }
    }

    convenience init(_ draft: TaskDraft) {
        self.init(entity: PlannerSchema.entity("SeriesRecord"), insertInto: nil)
        id = UUID(); title = draft.title; notes = draft.notes; listID = draft.listID
        priorityName = draft.priority.rawValue; estimateMinutes = draft.estimate
        startDay = draft.repeatStart; endDay = draft.repeatEnd; interval = draft.repeatInterval
        frequencyName = draft.frequency.rawValue; createdAt = .now; updatedAt = .now
    }

    var template: TaskDraft {
        var draft = TaskDraft()
        draft.title = title; draft.notes = notes; draft.listID = listID
        draft.priority = Priority(rawValue: priorityName) ?? .medium; draft.estimate = estimateMinutes
        return draft
    }

    func apply(_ draft: TaskDraft) {
        title = draft.title; notes = draft.notes; listID = draft.listID
        priorityName = draft.priority.rawValue; estimateMinutes = draft.estimate; updatedAt = .now
    }
}

enum PlannerSchema {
    typealias Field = (String, NSAttributeType, Bool)

    static let model: NSManagedObjectModel = {
        let id: Field = ("id", .UUIDAttributeType, false)
        let title: Field = ("title", .stringAttributeType, false)
        let notes: Field = ("notes", .stringAttributeType, false)
        let list: Field = ("listID", .UUIDAttributeType, true)
        let priority: Field = ("priorityName", .stringAttributeType, false)
        let estimate: Field = ("estimate", .integer32AttributeType, true)
        let dates: [Field] = [("createdAt", .dateAttributeType, false), ("updatedAt", .dateAttributeType, false)]
        let model = NSManagedObjectModel()
        model.versionIdentifiers = ["1.0.0"]
        model.entities = [
            make("ListRecord", ListRecord.self, [id, ("name", .stringAttributeType, false),
                ("colorName", .stringAttributeType, false), ("position", .integer64AttributeType, false)] + dates),
            make("TaskRecord", TaskRecord.self, [id, title, notes, list, priority, estimate,
                ("dueDay", .stringAttributeType, true), ("completedAt", .dateAttributeType, true),
                ("seriesID", .UUIDAttributeType, true), ("occurrenceDay", .stringAttributeType, true),
                ("occurrenceKey", .stringAttributeType, true)] + dates, occurrenceConstraint: true),
            make("EntryRecord", EntryRecord.self, [id, ("kind", .stringAttributeType, false),
                ("taskID", .UUIDAttributeType, true), list, ("title", .stringAttributeType, true),
                ("notes", .stringAttributeType, true), ("startAt", .dateAttributeType, false), ("endAt", .dateAttributeType, false)] + dates),
            make("SeriesRecord", SeriesRecord.self, [id, title, notes, list, priority, estimate,
                ("startDay", .stringAttributeType, false), ("endDay", .stringAttributeType, true),
                ("frequencyName", .stringAttributeType, false), ("interval", .integer64AttributeType, false),
                ("generatedThroughDay", .stringAttributeType, true)] + dates)
        ]
        return model
    }()

    private static func make(_ name: String, _ record: NSManagedObject.Type, _ fields: [Field],
                             occurrenceConstraint: Bool = false) -> NSEntityDescription {
        let entity = NSEntityDescription()
        entity.name = name
        entity.managedObjectClassName = NSStringFromClass(record)
        entity.properties = fields.map { name, type, optional in
            let value = NSAttributeDescription()
            value.name = name; value.attributeType = type; value.isOptional = optional
            return value
        }
        // Core Data permits a single uniqueness constraint per SQLite entity reliably.
        // The repository checks recurrence keys before insertion, in the same write context.
        entity.uniquenessConstraints = [["id"]]
        if occurrenceConstraint {
            let index = NSFetchIndexDescription(name: "OccurrenceKey",
                elements: [NSFetchIndexElementDescription(property: entity.propertiesByName["occurrenceKey"]!, collationType: .binary)])
            entity.indexes = [index]
        }
        return entity
    }

    static func entity(_ name: String) -> NSEntityDescription {
        guard let entity = model.entitiesByName[name] else { preconditionFailure("Unknown planner entity") }
        return entity
    }
}

struct TaskDraft: Equatable {
    var title = ""
    var notes = ""
    var listID: UUID?
    var priority: Priority = .medium
    var estimate: Int?
    var dueDay: String?
    var frequency: RepeatFrequency = .never
    var repeatInterval = 1
    var repeatStart = DayMath.key(.now)
    var repeatEnd: String?

    init() {}
    init(_ task: PlannerTask) {
        title = task.title; notes = task.notes; listID = task.listID; priority = task.priority
        estimate = task.estimateMinutes; dueDay = task.dueDay
    }
}

struct EntryDraft: Equatable {
    var taskID: UUID?
    var listID: UUID?
    var title = ""
    var notes = ""
    var day: String
    var wallTime: String
    var duration: Int
    var secondOccurrence = false

    init(day: String, time: String = "09:00", duration: Int = 30, taskID: UUID? = nil) {
        self.day = day; wallTime = time; self.duration = duration; self.taskID = taskID
    }

    init(_ entry: PlannerEntry) {
        taskID = entry.taskID; listID = entry.listID; title = entry.title ?? ""; notes = entry.notes ?? ""
        day = DayMath.key(entry.startAt); wallTime = DayMath.inputTime(entry.startAt)
        duration = Int((entry.endAt.timeIntervalSince(entry.startAt) / 60).rounded())
        secondOccurrence = DayMath.wallTimes(day: day, input: wallTime).last == entry.startAt
            && DayMath.wallTimes(day: day, input: wallTime).count == 2
    }
}

enum FieldIssue: LocalizedError, Equatable {
    case field(String, String)
    case persistence(String)

    var errorDescription: String? {
        switch self { case .field(_, let message), .persistence(let message): message }
    }

    var fieldName: String? {
        if case .field(let field, _) = self { return field }
        return nil
    }
}

enum DayMath {
    static func calendar(zone: TimeZone = .autoupdatingCurrent) -> Calendar {
        var gregorian = Calendar(identifier: .gregorian); gregorian.timeZone = zone
        gregorian.locale = .autoupdatingCurrent; gregorian.firstWeekday = Calendar.autoupdatingCurrent.firstWeekday
        return gregorian
    }

    static func key(_ date: Date, calendar: Calendar = DayMath.calendar()) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 1, components.month ?? 1, components.day ?? 1)
    }

    static func date(_ key: String, calendar: Calendar = DayMath.calendar()) -> Date? {
        let chunks = key.split(separator: "-", omittingEmptySubsequences: false)
        guard chunks.map(\.count) == [4, 2, 2], let year = Int(chunks[0]), let month = Int(chunks[1]), let day = Int(chunks[2]),
              (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
              let result = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)),
              self.key(result, calendar: calendar) == key else { return nil }
        return result
    }

    static func advancing(_ key: String, by days: Int, calendar: Calendar = DayMath.calendar()) -> String {
        guard let date = date(key, calendar: calendar), let next = calendar.date(byAdding: .day, value: days, to: date) else { return key }
        return self.key(next, calendar: calendar)
    }

    static func dayInterval(_ key: String, calendar: Calendar = DayMath.calendar()) -> DateInterval? {
        date(key, calendar: calendar).flatMap { calendar.dateInterval(of: .day, for: $0) }
    }

    static func inputTime(_ date: Date, calendar: Calendar = DayMath.calendar()) -> String {
        let p = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", p.hour ?? 0, p.minute ?? 0)
    }

    static func wallTimes(day: String, input: String, calendar: Calendar = DayMath.calendar()) -> [Date] {
        let compact = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = compact.split(separator: ":", omittingEmptySubsequences: false)
        let time: (Int, Int)?
        if parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
           (0...23).contains(hour), (0...59).contains(minute) {
            time = (hour, minute)
        } else {
            let formatter = DateFormatter()
            formatter.locale = .autoupdatingCurrent; formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateStyle = .none; formatter.timeStyle = .short
            if let parsed = formatter.date(from: compact), let utc = formatter.timeZone {
                let components = self.calendar(zone: utc).dateComponents([.hour, .minute], from: parsed)
                time = (components.hour ?? 0, components.minute ?? 0)
            } else { time = nil }
        }
        guard let (hour, minute) = time, let day = dayInterval(day, calendar: calendar) else { return [] }
        let components = DateComponents(hour: hour, minute: minute, second: 0)
        let baseline = day.start.addingTimeInterval(-1)
        let first = calendar.nextDate(after: baseline, matching: components, matchingPolicy: .strict, repeatedTimePolicy: .first)
        let last = calendar.nextDate(after: baseline, matching: components, matchingPolicy: .strict, repeatedTimePolicy: .last)
        return Set([first, last].compactMap { $0 }.filter { $0 >= day.start && $0 < day.end }).sorted()
    }

    static func plannedWindow(_ key: String) -> DateInterval? {
        guard let start = wallTimes(day: key, input: "07:00").first,
              let end = wallTimes(day: key, input: "20:00").last, end > start else { return nil }
        return .init(start: start, end: end)
    }

    static func intersect(_ a: DateInterval, _ b: DateInterval) -> DateInterval? {
        let start = max(a.start, b.start); let end = min(a.end, b.end)
        return start < end ? DateInterval(start: start, end: end) : nil
    }

    static func union(_ intervals: [DateInterval]) -> [DateInterval] {
        var result: [DateInterval] = []
        for item in intervals.sorted(by: { $0.start < $1.start }) {
            if let last = result.last, last.end >= item.start {
                result[result.count - 1] = .init(start: last.start, end: max(item.end, last.end))
            } else { result.append(item) }
        }
        return result
    }

    static func gaps(_ busy: [DateInterval], within window: DateInterval) -> [DateInterval] {
        var cursor = window.start
        var gaps: [DateInterval] = []
        for slot in union(busy.compactMap { intersect($0, window) }) {
            if slot.start.timeIntervalSince(cursor) >= 900 { gaps.append(.init(start: cursor, end: slot.start)) }
            cursor = slot.end
        }
        if window.end.timeIntervalSince(cursor) >= 900 { gaps.append(.init(start: cursor, end: window.end)) }
        return gaps
    }

    static func snapped(_ seconds: TimeInterval) -> TimeInterval { (seconds / 300).rounded() * 300 }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
    static func dateLabel(_ key: String) -> String {
        date(key)?.formatted(.dateTime.weekday(.wide).month(.wide).day()) ?? key
    }

    static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60; let rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}
