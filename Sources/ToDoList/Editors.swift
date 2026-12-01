import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct EditorOverlay: View {
    @ObservedObject var session: PlannerSession
    @ObservedObject var store: PlannerStore
    let kind: EditorKind
    let newTaskList: UUID?

    var body: some View {
        switch kind {
        case .task(let id):
            TaskEditor(session: session, store: store, entity: id.map(TaskEditor.Entity.task),
                       initial: id.flatMap(store.task).map(TaskDraft.init) ?? initialTask)
        case .series(let id):
            if let series = store.repeatSeries(id) {
                TaskEditor(session: session, store: store, entity: .series(id), initial: series.template)
            }
        case .recurring(let id):
            if let task = store.task(id), let series = store.repeatSeries(task.seriesID) { repeatOptions(task, series: series) }
        case .block(let taskID, let id, let start):
            if let task = store.task(taskID) {
                EntryEditor(session: session, store: store, id: id, linkedTask: task,
                            initial: id.flatMap(store.entry).map(EntryDraft.init) ?? initialEntry(start, task: task),
                            addingAnother: id == nil && !store.blocks(for: taskID).isEmpty)
            }
        case .event(let id, let start):
            EntryEditor(session: session, store: store, id: id, linkedTask: nil,
                        initial: id.flatMap(store.entry).map(EntryDraft.init) ?? initialEntry(start, task: nil))
        case .list(let id):
            ListEditor(session: session, store: store, existing: store.list(id))
        case .reorder:
            ReorderEditor(session: session, store: store)
        case .firstRun: firstRun
        case .confirmation(let confirmation):
            ConfirmEditor(session: session, store: store, item: confirmation)
        case .interval(let date): interval(date)
        case .overlaps(let ids): overlapItems(ids)
        }
    }

    private var initialTask: TaskDraft {
        var result = TaskDraft(); result.listID = newTaskList
        result.repeatStart = session.selectedDay
        return result
    }

    private func initialEntry(_ start: Date?, task: PlannerTask?) -> EntryDraft {
        let defaultTime: String
        if let start { defaultTime = DayMath.inputTime(start) }
        else { defaultTime = "09:00" }
        var draft = EntryDraft(day: start.map { DayMath.key($0) } ?? session.selectedDay, time: defaultTime,
                               duration: task?.estimateMinutes ?? 30, taskID: task?.id)
        if let start {
            let possibilities = DayMath.wallTimes(day: draft.day, input: draft.wallTime)
            draft.secondOccurrence = possibilities.count > 1 && possibilities.last == start
        }
        return draft
    }

    private var firstRun: some View {
        EditorShell(title: "Open at Login", cancel: "Later", primary: "Enable",
                    onCancel: { session.chooseFirstRun(enable: false) }, onPrimary: { session.chooseFirstRun(enable: true) }) {
            Text("Start To-Do List quietly when you sign in to this Mac. You can change this in Settings.")
                .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func repeatOptions(_ task: PlannerTask, series: PlannerSeries) -> some View {
        EditorShell(title: "Edit Repeating Task", cancel: nil, primary: "Done", onCancel: session.finishEditor,
                    onPrimary: session.finishEditor) {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(task.title) repeats \(series.frequency.rawValue).").font(.system(size: 13))
                PlannerAction(label: "Edit this task") { session.present(.task(task.id)) }
                PlannerAction(label: "Edit series details") { session.present(.series(series.id)) }
                PlannerAction(label: "End repeat…") { session.present(.confirmation(.series(series.id))) }
            }
        }
    }

    private func interval(_ date: Date) -> some View {
        EditorShell(title: DayMath.time(date), cancel: nil, primary: nil, onCancel: session.finishEditor, onPrimary: {}) {
            HStack {
                PlannerAction(label: "New Task", symbol: "plus") {
                    session.newTaskStart = date; session.newTaskList = nil; session.present(.task(nil))
                }
                PlannerAction(label: "New Event", symbol: "calendar", prominent: true) { session.present(.event(nil, date)) }
            }
        }
    }

    private func overlapItems(_ ids: [UUID]) -> some View {
        EditorShell(title: "Overlapping Items", cancel: nil, primary: "Done", onCancel: session.finishEditor, onPrimary: session.finishEditor) {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(ids.compactMap(store.entry), id: \.id) { entry in
                    Button {
                        if let taskID = entry.taskID { session.present(.block(task: taskID, existing: entry.id, start: nil)) }
                        else { session.present(.event(entry.id, nil)) }
                    } label: {
                        HStack {
                            Image(systemName: entry.isEvent ? "calendar" : "clock")
                            VStack(alignment: .leading, spacing: 4) {
                                Text(store.title(entry)).font(.system(size: 13, weight: .semibold))
                                Text("\(DayMath.time(entry.startAt))–\(DayMath.time(entry.endAt))\(store.category(entry).map { " · " + $0.name } ?? "")")
                                    .font(.system(size: 11)).monospacedDigit()
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                        }.padding(8).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

@MainActor
struct EditorShell<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    var cancel: String? = "Cancel"
    var primary: String? = "Save"
    let onCancel: () -> Void
    let onPrimary: () -> Void
    @ViewBuilder let content: () -> Content
    private var p: PlannerPalette { .init(light: scheme == .light) }

    var body: some View {
        ViewThatFits(in: .vertical) {
            contents(scrolling: false)
            contents(scrolling: true)
        }
        .frame(maxWidth: 392)
        .foregroundStyle(p.primary)
        .background(p.card, in: RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(p.strongLine) }
        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func contents(scrolling: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                IconAction(symbol: "xmark", label: "Close Editor", action: onCancel)
            }.padding(.horizontal, 17).padding(.vertical, 11)
            Rectangle().fill(p.line).frame(height: 1)
            if scrolling { ScrollView { fields } } else { fields.fixedSize(horizontal: false, vertical: true) }
            if primary != nil || cancel != nil {
                Rectangle().fill(p.line).frame(height: 1)
                HStack(spacing: 8) {
                    Spacer()
                    if let cancel { PlannerAction(label: cancel, action: onCancel) }
                    if let primary { PlannerAction(label: primary, prominent: true, action: onPrimary).keyboardShortcut(.defaultAction) }
                }.padding(.horizontal, 17).frame(height: 59)
            }
        }
    }

    private var fields: some View {
        content().frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 17).padding(.top, 14).padding(.bottom, 16)
    }
}

private struct Field<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    let name: String
    var issue: FieldIssue?
    @ViewBuilder let content: () -> Content

    var body: some View {
        let p = PlannerPalette(light: scheme == .light)
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.system(size: 11, weight: .semibold))
            content().frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel(name)
            if issue?.fieldName == name, let issue {
                Label(issue.localizedDescription, systemImage: "info.circle")
                    .font(.system(size: 11)).foregroundStyle(p.primary).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PlannerTextInput: View {
    @Environment(\.colorScheme) private var scheme
    @FocusState private var localFocus: Bool
    let placeholder: String
    @Binding var text: String
    var externalFocus: FocusState<Bool>.Binding?

    var body: some View {
        let p = PlannerPalette(light: scheme == .light)
        let focus = externalFocus ?? $localFocus
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .focused(focus)
            .font(.system(size: 13))
            .padding(.horizontal, 8).frame(height: 34)
            .background(p.bar, in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(focus.wrappedValue ? p.primary : p.strongLine, lineWidth: focus.wrappedValue ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
    }
}

private struct FormNotice: View {
    @Environment(\.colorScheme) private var scheme
    let text: String
    var body: some View {
        let p = PlannerPalette(light: scheme == .light)
        Label(text, systemImage: "info.circle").font(.system(size: 12))
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .padding(9).background(p.bar, in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(p.strongLine) }
    }
}

private struct OptionalDate: View {
    let label: String
    let defaultDay: String
    @Binding var day: String?

    var body: some View {
        HStack(spacing: 6) {
            if day != nil {
                DatePicker(label, selection: Binding(get: { DayMath.date(day ?? defaultDay) ?? .now },
                    set: { day = DayMath.key($0) }), displayedComponents: .date).labelsHidden()
                IconAction(symbol: "xmark.circle", label: "Clear \(label)") { day = nil }
            } else {
                PlannerAction(label: label == "Ends" ? "Never" : "None", symbol: "calendar") { day = defaultDay }
            }
        }
    }
}

private struct DateField: View {
    let label: String
    @Binding var day: String
    var body: some View {
        DatePicker(label, selection: Binding(get: { DayMath.date(day) ?? .now }, set: { day = DayMath.key($0) }),
                   displayedComponents: .date).labelsHidden()
    }
}

private struct ListChoice: View {
    let lists: [PlannerList]
    let emptyLabel: String
    @Binding var selection: UUID?
    var body: some View {
        Picker("List", selection: $selection) {
            Text(emptyLabel).tag(Optional<UUID>.none)
            ForEach(lists, id: \.id) { list in Text(list.name).tag(Optional(list.id)) }
        }.labelsHidden()
    }
}

private struct NotesControl: View {
    @Binding var text: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let palette = PlannerPalette(light: scheme == .light)
        TextEditor(text: $text).font(.system(size: 13)).scrollContentBackground(.hidden)
            .frame(height: 57).padding(3)
            .background(palette.bar, in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(palette.strongLine) }
    }
}

@MainActor
private struct TaskEditor: View {
    enum Entity { case task(UUID), series(UUID) }
    @ObservedObject var session: PlannerSession
    @ObservedObject var store: PlannerStore
    let entity: Entity?
    let initial: TaskDraft
    @State private var draft: TaskDraft
    @State private var estimateText: String
    @State private var issue: FieldIssue?
    @FocusState private var focusTitle: Bool

    init(session: PlannerSession, store: PlannerStore, entity: Entity?, initial: TaskDraft) {
        self.session = session; self.store = store; self.entity = entity; self.initial = initial
        _draft = State(initialValue: initial)
        _estimateText = State(initialValue: initial.estimate.map(String.init) ?? "")
    }

    private var name: String {
        switch entity { case .task: "Edit Task"; case .series: "Edit Series Details"; case nil: "New Task" }
    }

    var body: some View {
        EditorShell(title: name, primary: issue?.fieldName == nil && issue != nil ? "Retry" : "Save",
                    onCancel: session.cancelEditor, onPrimary: save) {
            VStack(spacing: 11) {
                if let issue, issue.fieldName == nil { FormNotice(text: issue.localizedDescription) }
                if case .series = entity { FormNotice(text: "Applies to incomplete occurrences after \(DayMath.dateLabel(session.today)).") }
                Field(name: "Title", issue: issue) {
                    PlannerTextInput(placeholder: "Task name", text: $draft.title, externalFocus: $focusTitle)
                }
                HStack(alignment: .top, spacing: 10) {
                    Field(name: "List", issue: issue) { ListChoice(lists: store.lists, emptyLabel: "Inbox", selection: $draft.listID) }
                    Field(name: "Priority", issue: issue) {
                        Picker("Priority", selection: $draft.priority) {
                            ForEach(Priority.allCases) { Text($0.title).tag($0) }
                        }.labelsHidden()
                    }
                }
                HStack(alignment: .top, spacing: 10) {
                    Field(name: "Estimate", issue: issue) { PlannerTextInput(placeholder: "Minutes (optional)", text: $estimateText) }
                    if case .series = entity { EmptyView().frame(maxWidth: .infinity) }
                    else if draft.frequency == .never {
                        Field(name: "Due date", issue: issue) {
                            OptionalDate(label: "Due date", defaultDay: session.selectedDay, day: $draft.dueDay)
                        }
                    } else { repeatPicker }
                }
                Field(name: "Notes", issue: issue) { NotesControl(text: $draft.notes) }
                if entity == nil && draft.frequency == .never { repeatPicker }
                if entity == nil && draft.frequency != .never {
                    Divider()
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Repeat schedule").font(.system(size: 12, weight: .semibold))
                        HStack(alignment: .top, spacing: 10) {
                            Field(name: "Every", issue: issue) {
                                Stepper("\(draft.repeatInterval) \(draft.frequency == .weekly ? "week" : "day")\(draft.repeatInterval == 1 ? "" : "s")",
                                        value: $draft.repeatInterval, in: 1...30)
                            }
                            Field(name: "Starts", issue: issue) { DateField(label: "Starts", day: $draft.repeatStart) }
                        }
                        Field(name: "Ends", issue: issue) { OptionalDate(label: "Ends", defaultDay: draft.repeatStart, day: $draft.repeatEnd) }
                    }
                }
            }.controlSize(.regular)
        }
        .onChange(of: draft) { _, changed in session.dirty = changed != initial || estimateText != (initial.estimate.map(String.init) ?? "") }
        .onChange(of: estimateText) { _, changed in session.dirty = draft != initial || changed != (initial.estimate.map(String.init) ?? "") }
        .onAppear { DispatchQueue.main.async { focusTitle = true } }
    }

    private var repeatPicker: some View {
        Field(name: "Repeats", issue: issue) {
            Picker("Repeats", selection: $draft.frequency) {
                ForEach(RepeatFrequency.allCases) { Text($0.title).tag($0) }
            }.labelsHidden()
        }
    }

    private func save() {
        do {
            let trimmed = estimateText.trimmingCharacters(in: .whitespacesAndNewlines)
            var value = draft
            if trimmed.isEmpty { value.estimate = nil }
            else if let estimate = Int(trimmed) { value.estimate = estimate }
            else { throw FieldIssue.field("Estimate", "Enter 5 minutes to 24 hours in 5-minute steps.") }
            if value.frequency != .never { value.dueDay = nil }
            switch entity {
            case .task(let id): try store.saveTask(value, editing: id, through: session.selectedDay)
            case .series(let id): try store.saveSeries(value, id: id)
            case nil:
                if let interval = session.newTaskStart, value.frequency == .never {
                    try store.createScheduledTask(value, at: interval)
                } else { try store.saveTask(value, through: session.selectedDay) }
            }
            session.newTaskStart = nil; session.newTaskList = nil
            session.finishEditor()
        } catch {
            issue = (error as? FieldIssue) ?? .persistence(error.localizedDescription)
            if issue?.fieldName == "Title" { focusTitle = true }
        }
    }
}

@MainActor
private struct EntryEditor: View {
    @ObservedObject var session: PlannerSession
    @ObservedObject var store: PlannerStore
    @Environment(\.colorScheme) private var scheme
    let id: UUID?
    let linkedTask: PlannerTask?
    let initial: EntryDraft
    let addingAnother: Bool
    @State private var draft: EntryDraft
    @State private var durationText: String
    @State private var issue: FieldIssue?
    @FocusState private var focusTitle: Bool
    @FocusState private var focusTime: Bool
    private var p: PlannerPalette { .init(light: scheme == .light) }

    init(session: PlannerSession, store: PlannerStore, id: UUID?, linkedTask: PlannerTask?, initial: EntryDraft, addingAnother: Bool = false) {
        self.session = session; self.store = store; self.id = id; self.linkedTask = linkedTask; self.initial = initial
        self.addingAnother = addingAnother
        var display = initial
        if let date = DayMath.wallTimes(day: initial.day, input: initial.wallTime).first { display.wallTime = DayMath.time(date) }
        self.initialText = display.wallTime
        _draft = State(initialValue: display)
        _durationText = State(initialValue: String(initial.duration))
    }

    let initialText: String

    private var name: String {
        if linkedTask == nil { return id == nil ? "New Event" : "Edit Event" }
        if id != nil { return "Edit Time Block" }
        return addingAnother ? "Add Another Block" : "Schedule Task"
    }

    var body: some View {
        EditorShell(title: name, primary: issue?.fieldName == nil && issue != nil ? "Retry" : linkedTask != nil && id == nil ? "Schedule" : "Save",
                    onCancel: session.cancelEditor, onPrimary: save) {
            VStack(spacing: 11) {
                if let issue, issue.fieldName == nil { FormNotice(text: issue.localizedDescription) }
                if let task = linkedTask {
                    summary(task)
                    date
                    HStack(alignment: .top, spacing: 11) { time; duration }
                    offsets
                    if let (_, start, end) = try? prepared() { preview(start: start, end: end) }
                } else {
                    Field(name: "Title", issue: issue) {
                        PlannerTextInput(placeholder: "Event name", text: $draft.title, externalFocus: $focusTitle)
                    }
                    HStack(alignment: .top, spacing: 11) { date; time }
                    offsets
                    HStack(alignment: .top, spacing: 11) {
                        duration
                        Field(name: "List", issue: issue) { ListChoice(lists: store.lists, emptyLabel: "None", selection: $draft.listID) }
                    }
                    Field(name: "Notes", issue: issue) { NotesControl(text: $draft.notes) }
                }
            }
        }
        .onChange(of: draft) { _, _ in setDirty() }
        .onChange(of: durationText) { _, _ in setDirty() }
        .onAppear {
            DispatchQueue.main.async {
                if linkedTask == nil { focusTitle = true } else { focusTime = true }
            }
        }
    }

    private var date: some View {
        Field(name: "Date", issue: issue) { DateField(label: "Date", day: $draft.day) }
    }

    private var time: some View {
        Field(name: "Start time", issue: issue) {
            PlannerTextInput(placeholder: DayMath.time(.now), text: $draft.wallTime, externalFocus: $focusTime)
        }
    }

    private var duration: some View {
        Field(name: "Duration", issue: issue) {
            HStack(spacing: 5) {
                PlannerTextInput(placeholder: "Minutes", text: $durationText).monospacedDigit()
                Text("min").font(.system(size: 11)).foregroundStyle(p.secondary)
            }
        }
    }

    @ViewBuilder private var offsets: some View {
        let choices = DayMath.wallTimes(day: draft.day, input: draft.wallTime)
        if choices.count == 2 {
            let zone = DayMath.calendar().timeZone
            Field(name: "Occurrence", issue: issue) {
                Picker("Occurrence", selection: $draft.secondOccurrence) {
                    Text("First \(DayMath.time(choices[0])) · \(zone.abbreviation(for: choices[0]) ?? "")").tag(false)
                    Text("Second \(DayMath.time(choices[1])) · \(zone.abbreviation(for: choices[1]) ?? "")").tag(true)
                }.labelsHidden()
            }
        }
    }

    private func summary(_ task: PlannerTask) -> some View {
        let list = store.list(task.listID)
        let details = [list?.name ?? "Inbox", task.estimateMinutes.map { DayMath.duration($0) + " estimate" }]
            .compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 10) {
            Image(systemName: "checklist").frame(width: 21)
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                HStack(spacing: 5) {
                    if let list { Circle().fill(list.category.color(scheme)).frame(width: 6, height: 6) }
                    Text(details).font(.system(size: 11)).foregroundStyle(p.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(10).background(p.bar, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(p.strongLine) }
    }

    private func preview(start: Date, end: Date) -> some View {
        let conflicts = store.conflicts(start: start, end: end, except: id)
        let text = conflicts.first.map { "Overlaps \(store.title($0))" + (conflicts.count > 1 ? " and \(conflicts.count - 1) more" : "") }
            ?? "Available on this day"
        return HStack(spacing: 9) {
            Image(systemName: "calendar").foregroundStyle(p.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(DayMath.time(start))–\(DayMath.time(end))").font(.system(size: 13, weight: .semibold)).monospacedDigit()
                Text(text).font(.system(size: 11)).foregroundStyle(p.secondary).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(10).background(p.bar, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(p.line) }
    }

    private func setDirty() {
        var original = initial; original.wallTime = initialText
        session.dirty = draft != original || durationText != String(initial.duration)
    }

    private func prepared() throws -> (EntryDraft, Date, Date) {
        guard let duration = Int(durationText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw FieldIssue.field("Duration", "Enter 5 minutes to 24 hours in 5-minute steps.")
        }
        var prepared = draft; prepared.duration = duration
        return try store.validated(prepared)
    }

    private func save() {
        do {
            let (accepted, _, _) = try prepared()
            try store.saveEntry(accepted, editing: id)
            session.finishEditor()
        } catch {
            issue = (error as? FieldIssue) ?? .persistence(error.localizedDescription)
            if issue?.fieldName == "Title" { focusTitle = true }
            if issue?.fieldName == "Start time" { focusTime = true }
        }
    }
}

@MainActor
private struct ListEditor: View {
    @ObservedObject var session: PlannerSession
    @ObservedObject var store: PlannerStore
    @Environment(\.colorScheme) private var scheme
    let existing: PlannerList?
    @State private var name: String
    @State private var category: Category
    @State private var issue: FieldIssue?
    @FocusState private var focused: Bool

    init(session: PlannerSession, store: PlannerStore, existing: PlannerList?) {
        self.session = session; self.store = store; self.existing = existing
        _name = State(initialValue: existing?.name ?? "")
        _category = State(initialValue: existing?.category ?? .blue)
    }

    var body: some View {
        EditorShell(title: existing == nil ? "New List" : "Edit List",
                    primary: issue?.fieldName == nil && issue != nil ? "Retry" : "Save",
                    onCancel: session.cancelEditor, onPrimary: save) {
            VStack(spacing: 11) {
                if let issue, issue.fieldName == nil { FormNotice(text: issue.localizedDescription) }
                Field(name: "Name", issue: issue) {
                    PlannerTextInput(placeholder: "List name", text: $name, externalFocus: $focused)
                }
                Field(name: "Color", issue: issue) {
                    HStack(spacing: 7) {
                        ForEach(Category.allCases) { swatch in
                            Button { category = swatch } label: {
                                Circle().fill(swatch.color(scheme)).frame(width: 13, height: 13)
                                    .frame(width: 32, height: 32).contentShape(Rectangle())
                                    .background(PlannerPalette(light: scheme == .light).bar, in: RoundedRectangle(cornerRadius: 7))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 7)
                                            .strokeBorder(.primary.opacity(swatch == category ? 0.90 : 0.2))
                                    }
                            }.buttonStyle(.plain).accessibilityLabel(swatch.title)
                                .accessibilityAddTraits(swatch == category ? .isSelected : [])
                        }
                    }.accessibilityElement(children: .contain)
                }
            }
        }.onChange(of: name) { _, _ in setDirty() }
            .onChange(of: category) { _, _ in setDirty() }
            .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private func setDirty() { session.dirty = name != (existing?.name ?? "") || category != (existing?.category ?? .blue) }

    private func save() {
        do {
            try store.saveList(name: name, category: category, editing: existing?.id)
            session.finishEditor()
        } catch {
            issue = (error as? FieldIssue) ?? .persistence(error.localizedDescription)
        }
    }
}

@MainActor
private struct ReorderEditor: View {
    @ObservedObject var session: PlannerSession
    @ObservedObject var store: PlannerStore
    @Environment(\.colorScheme) private var scheme
    @State private var order: [UUID]
    @State private var hovered: UUID?
    @State private var dragged: UUID?
    @State private var issue: String?

    init(session: PlannerSession, store: PlannerStore) {
        self.session = session; self.store = store; _order = State(initialValue: store.lists.map(\.id))
    }

    var body: some View {
        EditorShell(title: "Reorder Lists", primary: issue == nil ? "Done" : "Retry",
                    onCancel: session.cancelEditor, onPrimary: save) {
            VStack(alignment: .leading, spacing: 6) {
                if let issue { FormNotice(text: issue) }
                Text("Drag lists or use the arrow buttons to change their order.").font(.system(size: 12)).foregroundStyle(.secondary)
                ForEach(Array(order.enumerated()), id: \.element) { index, id in
                    if let list = store.list(id) { row(list, at: index); Divider() }
                }
            }
        }
    }

    private func row(_ list: PlannerList, at index: Int) -> some View {
        let id = list.id
        let target = Binding<Bool>(get: { hovered == id }, set: { active in
            if active { hovered = id } else if hovered == id { hovered = nil }
        })
        return HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.secondary).accessibilityHidden(true)
            Circle().fill(list.category.color(scheme)).frame(width: 7, height: 7)
            Text(list.name).font(.system(size: 13))
            Spacer()
            IconAction(symbol: "chevron.up", label: "Move \(list.name) up") { move(from: index, to: index - 1) }.disabled(index == 0)
            IconAction(symbol: "chevron.down", label: "Move \(list.name) down") { move(from: index, to: index + 1) }.disabled(index == order.count - 1)
        }
        .frame(minHeight: 34).padding(.horizontal, 4).contentShape(Rectangle())
        .background(hovered == id ? Color.primary.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .onDrag { dragged = id; return TimelineDrag.provider(id: id) }
        .onDrop(of: [TimelineDrag.type], isTargeted: target) { (_: [NSItemProvider]) in
            acceptDrop(onto: id)
        }
    }

    private func acceptDrop(onto id: UUID) -> Bool {
        guard let dragged, let from = order.firstIndex(of: dragged), let to = order.firstIndex(of: id) else { return false }
        move(from: from, to: to)
        self.dragged = nil
        hovered = nil
        return true
    }

    private func move(from: Int, to: Int) {
        guard order.indices.contains(to), from != to else { return }
        let item = order.remove(at: from); order.insert(item, at: to)
        session.dirty = store.lists.map(\.id) != order
    }

    private func save() {
        do { try store.reorder(order); session.finishEditor() } catch { issue = error.localizedDescription }
    }
}

@MainActor
private struct ConfirmEditor: View {
    @ObservedObject var session: PlannerSession
    @ObservedObject var store: PlannerStore
    let item: Confirmation
    @State private var issue: String?

    var body: some View {
        EditorShell(title: name, primary: issue == nil ? action : "Retry", onCancel: session.finishEditor, onPrimary: perform) {
            VStack(alignment: .leading, spacing: 8) {
                if let issue { FormNotice(text: issue) }
                Text(detail).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var name: String {
        switch item { case .task: "Delete Task?"; case .event: "Delete Event?"; case .list: "Delete List?"; case .series: "End Repeat?" }
    }

    private var action: String {
        switch item { case .list: "Delete List"; case .series: "End Repeat"; default: "Delete" }
    }

    private var detail: String {
        switch item {
        case .task(let id): "“\(store.task(id)?.title ?? "This task")” and any of its time blocks will be deleted."
        case .event(let id): "“\(store.entry(id).map(store.title) ?? "This event")” will be removed from the calendar."
        case .list(let id):
            "Tasks and repeating tasks in “\(store.list(id)?.name ?? "this list")” will move to Inbox. Its events will become uncategorized."
        case .series(let id):
            "This removes future incomplete occurrences of “\(store.repeatSeries(id)?.title ?? "this task")” and their time blocks."
        }
    }

    private func perform() {
        do {
            switch item {
            case .task(let id): try store.deleteTask(id)
            case .event(let id): try store.deleteEntry(id)
            case .list(let id): try store.deleteList(id); session.navigate(.inbox)
            case .series(let id): try store.endSeries(id)
            }
            session.finishEditor()
        } catch { issue = error.localizedDescription }
    }
}

@MainActor
struct SettingsPane: View {
    @ObservedObject var session: PlannerSession
    @ObservedObject var store: PlannerStore
    @Environment(\.colorScheme) private var scheme
    private var p: PlannerPalette { .init(light: scheme == .light) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let issue = session.loginIssue { FormNotice(text: issue).padding(.bottom, 9) }
            setting("Theme", detail: "Applies to the planner and Settings.") {
                Picker("Theme", selection: Binding(get: { session.theme }, set: { session.setTheme($0) })) {
                    ForEach(PlannerTheme.allCases) { theme in Text(theme.label).tag(theme) }
                }.labelsHidden().frame(width: 105)
            }
            rule
            setting("Reveal at right edge", detail: "Open the planner when the pointer rests at the right edge.") {
                Toggle("Reveal at right edge", isOn: Binding(get: { session.edgeEnabled }, set: { session.setEdge($0) }))
                    .toggleStyle(.switch).labelsHidden()
            }
            rule
            setting("Open at Login", detail: "Start quietly when you sign in to macOS.") { login }
            rule
            setting("Planner data", detail: "Tasks and events are stored on this Mac.") {
                PlannerAction(label: "Reveal Data Folder") { store.revealFolder() }
            }
            Spacer(minLength: 0)
        }.padding(20).foregroundStyle(p.primary).tint(p.secondary).background(p.panel)
            .onAppear { session.refreshLogin() }
    }

    private var rule: some View { Rectangle().fill(p.line).frame(height: 1) }

    private func setting<Content: View>(_ title: String, detail: String, @ViewBuilder control: () -> Content) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(p.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            control()
        }.padding(.vertical, 12)
    }

    @ViewBuilder private var login: some View {
        switch session.loginStatus {
        case .enabled, .notRegistered:
            Toggle("Open at Login", isOn: Binding(get: { session.loginStatus == .enabled }, set: { session.setLogin($0) }))
                .toggleStyle(.switch).labelsHidden()
        case .requiresApproval:
            VStack(alignment: .trailing, spacing: 5) {
                Text("Approval required").font(.system(size: 11)).foregroundStyle(p.secondary)
                PlannerAction(label: "Open Login Items Settings") { SMAppService.openSystemSettingsLoginItems() }
                PlannerAction(label: "Turn Off") { session.setLogin(false) }
            }
        default:
            VStack(alignment: .trailing, spacing: 5) {
                Text("Unavailable").font(.system(size: 11)).foregroundStyle(p.secondary)
                HStack(spacing: 5) {
                    PlannerAction(label: "Retry") { session.refreshLogin() }
                    PlannerAction(label: "Try to Enable") { session.setLogin(true) }
                }
            }
        }
    }
}
