import SwiftUI

struct PlannerPalette {
    let light: Bool
    var canvas: Color { Color(rgb: light ? 0xffffff : 0x090909) }
    var panel: Color { Color(rgb: light ? 0xffffff : 0x080808) }
    var rail: Color { Color(rgb: light ? 0xf2f2f2 : 0x101010) }
    var column: Color { Color(rgb: light ? 0xfafafa : 0x0d0d0d) }
    var bar: Color { Color(rgb: light ? 0xf3f3f3 : 0x0e0e0e) }
    var card: Color { Color(rgb: light ? 0xf3f3f3 : 0x171717) }
    var primary: Color { Color(rgb: light ? 0x111111 : 0xf5f5f5) }
    var secondary: Color { Color(rgb: light ? 0x535353 : 0xa3a3a3) }
    var line: Color { Color(rgb: light ? 0xdddddd : 0x252525) }
    var strongLine: Color { Color(rgb: light ? 0xc9c9c9 : 0x333333) }
    var selected: Color { Color(rgb: light ? 0x262626 : 0xededed) }
    var onSelected: Color { Color(rgb: light ? 0xffffff : 0x121212) }
    var action: Color { Color(rgb: light ? 0x151515 : 0xf4f4f4) }
    var onAction: Color { Color(rgb: light ? 0xffffff : 0x0b0b0b) }
    var neutral: Color { Color(rgb: light ? 0x747474 : 0xa3a3a3) }
}

extension View {
    func plannerIcon(_ label: String) -> some View {
        frame(width: 28, height: 28).contentShape(Rectangle()).help(label).accessibilityLabel(label)
    }
}

struct PlannerAction: View {
    @Environment(\.colorScheme) private var scheme
    let label: String
    var symbol: String?
    var prominent = false
    let action: () -> Void

    var body: some View {
        let colors = PlannerPalette(light: scheme == .light)
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)) }
                Text(label).lineLimit(1).font(.system(size: 12, weight: prominent ? .semibold : .medium))
            }
            .padding(.horizontal, 10).frame(minHeight: 32)
            .foregroundStyle(prominent ? colors.onAction : colors.primary)
            .background(prominent ? colors.action : .clear, in: RoundedRectangle(cornerRadius: 7))
            .overlay { if !prominent { RoundedRectangle(cornerRadius: 7).strokeBorder(colors.strongLine) } }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct IconAction: View {
    @Environment(\.colorScheme) private var scheme
    let symbol: String
    let label: String
    var outline = false
    var selected = false
    let action: () -> Void

    var body: some View {
        let colors = PlannerPalette(light: scheme == .light)
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .plannerIcon(label)
                .background(selected ? colors.card : .clear, in: RoundedRectangle(cornerRadius: 7))
                .overlay { if outline { RoundedRectangle(cornerRadius: 7).strokeBorder(colors.strongLine) } }
        }
        .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct CompletionControl: View {
    @Environment(\.colorScheme) private var scheme
    var completed: Bool
    var task: String
    var action: () -> Void
    var body: some View {
        let colors = PlannerPalette(light: scheme == .light)
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(colors.secondary, lineWidth: 1).frame(width: 16, height: 16)
                if completed {
                    Circle().fill(colors.action).frame(width: 16, height: 16)
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(colors.onAction)
                }
            }.frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(completed ? "Reopen \(task)" : "Complete \(task)")
        .accessibilityValue(completed ? "Completed" : "Incomplete")
    }
}

@MainActor
struct PlannerRoot: View {
    @ObservedObject var session: PlannerSession
    @ObservedObject var store: PlannerStore
    @Environment(\.colorScheme) private var scheme
    @State private var dragTask: UUID?
    private var p: PlannerPalette { .init(light: scheme == .light) }
    private var wide: Bool { session.width >= 720 }
    private var hasSidebar: Bool { session.width >= 960 }

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            rule
            if store.openIssue != nil {
                recovery
            } else {
                HStack(spacing: 0) {
                    if hasSidebar {
                        sidebar.frame(width: 175)
                        Rectangle().fill(p.line).frame(width: 1)
                    }
                    if session.section == .today && wide {
                        expandedDay.frame(minWidth: 0, maxWidth: .infinity)
                        Rectangle().fill(p.line).frame(width: 1)
                        queue(expanded: true)
                            .frame(width: taskColumnWidth)
                    } else if session.section == .today { compactDay }
                    else { destination }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(p.primary)
        .tint(p.secondary)
        .background(p.panel)
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(p.strongLine).allowsHitTesting(false) }
        .overlay(alignment: .bottom) {
            if let message = session.notice {
                HStack {
                    Label(message, systemImage: "info.circle").font(.system(size: 12))
                    IconAction(symbol: "xmark", label: "Dismiss message") { session.notice = nil }
                }
                .padding(.horizontal, 10).background(p.bar, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(p.strongLine) }
                .padding(14)
            }
        }
        .overlay {
            if let editor = session.editor {
                Rectangle().fill(.black.opacity(0.54))
                    .clipShape(RoundedRectangle(cornerRadius: 13)).accessibilityHidden(true)
                EditorOverlay(session: session, store: store, kind: editor.kind, newTaskList: session.newTaskList)
                    .id(editor.id)
                    .padding(12)
            }
        }
        .alert("Discard Changes?", isPresented: $session.discardPrompt) {
            Button("Keep Editing", role: .cancel) { session.keepEditing() }
            Button("Discard", role: .destructive) { session.discardChanges() }
        } message: { Text("Your unsaved changes will be lost.") }
        .onChange(of: session.selectedDay) { _, day in store.continueRecurrence(through: day) }
        .onChange(of: session.section) { _, section in
            if section == .upcoming { store.continueRecurrence(through: DayMath.advancing(session.today, by: 13)) }
        }
        .onChange(of: session.monthAnchor) { _, date in
            let end = DayMath.calendar().dateInterval(of: .month, for: date)?.end ?? date
            store.continueRecurrence(through: DayMath.key(end))
        }
        .onChange(of: session.dragging) { _, active in if !active { dragTask = nil } }
        .onChange(of: store.lists.map(\.id)) { _, ids in
            if let filter = session.queueFilter, !ids.contains(filter) { session.queueFilter = nil }
            if case .list(let id) = session.section, !ids.contains(id) { session.navigate(.inbox) }
        }
    }

    private var taskColumnWidth: CGFloat {
        if session.width < 960 { return 310 }
        return max(280, min(310, 280 + (session.width - 960) * 30 / 136))
    }

    private var rule: some View { Rectangle().fill(p.line).frame(height: 1).accessibilityHidden(true) }

    private var titleBar: some View {
        HStack(spacing: 3) {
            Text("To-Do List").font(.system(size: 13, weight: .semibold))
            Spacer()
            IconAction(symbol: session.pinned ? "pin.fill" : "pin", label: "Keep Open", selected: session.pinned) { session.pinned.toggle() }
            IconAction(symbol: session.expanded ? "rectangle.compress.vertical" : "rectangle.expand.vertical",
                       label: session.expanded ? "Collapse Planner" : "Expand Planner") { session.toggleWidth() }
            Menu {
                Button("New Task") { newTask() }
                Button("New Event") { session.present(.event(nil, nil)) }
                if !hasSidebar {
                    Divider()
                    ForEach(baseDestinations, id: \.section) { target in
                        Button(target.name) { session.navigate(target.section) }
                    }
                    Divider()
                    ForEach(store.lists, id: \.id) { list in Button(list.name) { session.navigate(.list(list.id)) } }
                }
                Button("New List…") { session.present(.list(nil)) }
                Button("Reorder Lists…") { session.present(.reorder) }.disabled(store.lists.count < 2)
                Divider()
                Button("Settings…") { session.onSettings?() }
                Button("Quit To-Do List") { session.onQuit?() }
            } label: { Image(systemName: "ellipsis").plannerIcon("Planner Options") }
                .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
            IconAction(symbol: "xmark", label: "Close Planner") { session.onClose?() }
        }
        .padding(.leading, 17).padding(.trailing, 12)
        .frame(height: wide ? 44 : 41).background(p.bar)
    }

    private var baseDestinations: [(section: PlannerSection, name: String, icon: String)] {
        [(.today, "Today", "calendar"), (.upcoming, "Upcoming", "clock"), (.calendar, "Calendar", "calendar.day.timeline.left"),
         (.inbox, "Inbox", "tray")]
    }

    private func count(for section: PlannerSection) -> Int? {
        let open = store.openTasks(asOf: session.cutoff)
        switch section {
        case .today: return store.visibleEntries(day: session.today).count
        case .inbox: return open.filter { $0.listID == nil }.count
        case .list(let id): return open.filter { $0.listID == id }.count
        default: return nil
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(baseDestinations, id: \.section) { target in
                sidebarRow(target.name, icon: target.icon, section: target.section)
            }
            rule.padding(.vertical, 8)
            HStack {
                Text("LISTS").font(.system(size: 10, weight: .semibold)).tracking(1.05).foregroundStyle(p.secondary)
                Spacer()
                IconAction(symbol: "plus", label: "New List") { session.present(.list(nil)) }
            }.padding(.leading, 8)
            ScrollView {
                VStack(spacing: 3) {
                    ForEach(store.lists, id: \.id) { list in
                        sidebarRow(list.name, category: list.category, section: .list(list.id))
                    }
                }
            }
            rule
            Button { session.onSettings?() } label: {
                Label("Settings", systemImage: "slider.horizontal.3").font(.system(size: 13))
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).padding(.horizontal, 7)
            }.buttonStyle(.plain)
        }.padding(.horizontal, 11).padding(.vertical, 12).background(p.rail)
    }

    private func sidebarRow(_ title: String, icon: String? = nil, category: Category? = nil, section: PlannerSection) -> some View {
        Button { session.navigate(section) } label: {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).frame(width: 15) }
                if let category { Circle().fill(category.color(scheme)).frame(width: 7, height: 7).frame(width: 15) }
                Text(title).lineLimit(1)
                Spacer()
                if let count = count(for: section) {
                    Text(count.formatted()).font(.system(size: 11)).foregroundStyle(p.secondary)
                }
            }.font(.system(size: 13, weight: session.section == section ? .semibold : .regular))
                .frame(height: 33).padding(.horizontal, 8).contentShape(Rectangle())
                .background(session.section == section ? p.card : .clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).accessibilityAddTraits(session.section == section ? .isSelected : [])
    }

    private var dayItems: [PlannerEntry] { store.visibleEntries(day: session.selectedDay) }

    private var planned: Int {
        guard let window = DayMath.plannedWindow(session.selectedDay) else { return 0 }
        let intervals = dayItems.compactMap { DayMath.intersect(.init(start: $0.startAt, end: $0.endAt), window) }
        return Int(DayMath.union(intervals).map(\.duration).reduce(0, +) / 60)
    }

    private func heading(_ name: String, detail: String? = nil, size: CGFloat = 27) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.system(size: size, weight: .semibold)).tracking(-0.65)
                .accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(p.secondary).monospacedDigit() }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dayHeading(expanded: Bool) -> some View {
        HStack(alignment: .top, spacing: 5) {
            heading(session.selectedDay == session.today ? "Today" : DayMath.dateLabel(session.selectedDay),
                    detail: session.selectedDay == session.today ? "\(DayMath.dateLabel(session.selectedDay)) · \(DayMath.duration(planned)) planned"
                        : "\(DayMath.duration(planned)) planned", size: expanded ? 29 : 27)
            if expanded || session.selectedDay != session.today {
                PlannerAction(label: "Today") { session.jumpToday() }
            }
            IconAction(symbol: "chevron.left", label: "Previous Day", outline: true) { shiftDay(-1) }
            IconAction(symbol: "chevron.right", label: "Next Day", outline: true) { shiftDay(1) }
        }
    }

    private var week: some View {
        let calendar = DayMath.calendar()
        let anchor = DayMath.date(session.selectedDay) ?? session.now
        let first = calendar.dateInterval(of: .weekOfYear, for: anchor)?.start ?? anchor
        return HStack(spacing: 5) {
            ForEach(0..<7) { index in
                let date = calendar.date(byAdding: .day, value: index, to: first) ?? anchor
                let key = DayMath.key(date)
                let selected = key == session.selectedDay
                Button { session.selectDay(key) } label: {
                    VStack(spacing: 4) {
                        Text(date.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.system(size: 10)).opacity(0.82)
                        Text(date.formatted(.dateTime.day())).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                    }.frame(maxWidth: .infinity).frame(height: wide ? 54 : 43)
                        .foregroundStyle(selected ? p.onSelected : p.primary)
                        .background(selected ? p.selected : p.bar, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func shiftDay(_ offset: Int) { session.selectDay(DayMath.advancing(session.selectedDay, by: offset)) }

    private var compactDay: some View {
        VStack(spacing: 0) {
            VStack(spacing: 11) {
                dayHeading(expanded: false)
                week
            }.padding(.bottom, 6)
            HStack(spacing: 15) {
                compactTab("Today", active: !session.taskTab) { session.taskTab = false }
                compactTab("Tasks · \(store.queue(asOf: session.cutoff).count)", active: session.taskTab) { session.taskTab = true }
                Spacer(minLength: 3)
                PlannerAction(label: "New Task", symbol: "plus", prominent: true) { newTask() }
            }
            rule.padding(.bottom, 9)
            if session.taskTab { queue(expanded: false) }
            else { agenda }
        }.padding(.horizontal, 16).padding(.top, 16).frame(maxWidth: .infinity, maxHeight: .infinity).background(p.panel)
    }

    private func compactTab(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(title).font(.system(size: 12, weight: .semibold)).frame(height: 31)
                Rectangle().fill(active ? p.primary : .clear).frame(height: 2).frame(idealWidth: 0)
            }
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(active ? p.primary : p.secondary).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private var expandedDay: some View {
        VStack(spacing: 12) {
            dayHeading(expanded: true)
            week
            TimelineView(store: store, session: session, day: session.selectedDay, draggingTask: $dragTask)
                .id(session.selectedDay)
        }.padding(.horizontal, 21).padding(.top, 22).background(p.canvas)
    }

    private func newTask(listID: UUID? = nil) {
        session.newTaskList = listID; session.newTaskStart = nil
        session.present(.task(nil))
    }

    private var agenda: some View {
        ScrollView {
            VStack(spacing: 0) {
                if dayItems.isEmpty {
                    empty("No time blocks", detail: session.selectedDay == session.today
                          ? "Schedule a task or add an event to plan your day." : "The day is free.",
                          symbol: "calendar", action: "New Event") { session.present(.event(nil, nil)) }
                } else if let range = DayMath.dayInterval(session.selectedDay) {
                    ForEach(agendaRows(range), id: \.key) { row in
                        if let entry = row.entry {
                            agendaCard(entry, day: range)
                        } else {
                            if row.now != nil || row.gap != nil { gapRow(row.gap, now: row.now) }
                        }
                    }
                }
            }.padding(.bottom, 10)
        }
    }

    private struct AgendaRow {
        let key: String
        let time: Date
        var entry: PlannerEntry?
        var gap: DateInterval?
        var now: Date?
    }

    private func agendaRows(_ range: DateInterval) -> [AgendaRow] {
        let items = dayItems
        let slots = items.map { DateInterval(start: $0.startAt, end: $0.endAt) }
        let now = session.selectedDay == session.today ? session.now : nil
        let free = DayMath.plannedWindow(session.selectedDay).map { DayMath.gaps(slots, within: $0) } ?? []
        var rows = items.map { AgendaRow(key: $0.id.uuidString, time: max($0.startAt, range.start), entry: $0) }
        rows += free.map { gap in
            AgendaRow(key: "gap-\(gap.start.timeIntervalSince1970)", time: gap.start, gap: gap,
                      now: now.flatMap { gap.start <= $0 && $0 < gap.end ? $0 : nil })
        }
        if let now, !rows.contains(where: { $0.now != nil }) {
            rows.append(.init(key: "now", time: now, now: now))
        }
        return rows.sorted { ($0.time, $0.key) < ($1.time, $1.key) }
    }

    private func gapRow(_ gap: DateInterval?, now: Date?) -> some View {
        HStack(spacing: 7) {
            if let now {
                Text(DayMath.time(now)).monospacedDigit().fontWeight(.semibold).foregroundStyle(p.primary)
            } else { rule.frame(width: 43) }
            if let gap { Text("\(DayMath.duration(Int(gap.duration / 60))) free") }
            Rectangle().fill(now != nil ? p.secondary : p.line).frame(height: 1)
        }.font(.system(size: 10)).foregroundStyle(p.secondary).frame(height: 19)
    }

    private func agendaCard(_ entry: PlannerEntry, day: DateInterval) -> some View {
        let task = store.task(entry.taskID)
        let list = store.category(entry)
        let overlap = !store.conflicts(start: entry.startAt, end: entry.endAt, except: entry.id).isEmpty
        let carry = entry.startAt < day.start || entry.endAt > day.end
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(DayMath.time(entry.startAt)).font(.system(size: 12, weight: .semibold))
                Text(DayMath.time(entry.endAt)).font(.system(size: 10)).foregroundStyle(p.secondary)
            }.monospacedDigit().frame(minWidth: 49, alignment: .leading)
            RoundedRectangle(cornerRadius: 1).fill(list?.category.color(scheme) ?? p.neutral).frame(width: 2, height: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(store.title(entry)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(metadata(entry: entry, list: list, overlap: overlap, carry: carry))
                    .font(.system(size: 11)).foregroundStyle(p.secondary).lineLimit(2)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let task { CompletionControl(completed: task.completedAt != nil, task: task.title) { toggle(task.id) } }
            else {
                IconAction(symbol: "calendar", label: "Event Actions") { openEntry(entry) }
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 5).frame(minHeight: 50)
        .background(p.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(p.line) }
        .padding(.bottom, 3)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { openEntry(entry) }
        .contextMenu { entryMenu(entry) }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Edit time") { openEntry(entry) }
    }

    private func metadata(entry: PlannerEntry, list: PlannerList?, overlap: Bool, carry: Bool) -> String {
        var parts = [DayMath.duration(Int(entry.endAt.timeIntervalSince(entry.startAt) / 60))]
        if let list { parts.append(list.name) } else if entry.isEvent { parts.append("Event") }
        if overlap { parts.append("Overlaps") }
        if carry { parts.append(entry.startAt < (DayMath.dayInterval(session.selectedDay)?.start ?? entry.startAt) ? "Continued" : "Continues tomorrow") }
        return parts.joined(separator: " · ")
    }

    private func queue(expanded: Bool) -> some View {
        let all = store.queue(asOf: session.cutoff)
        let visible = session.queueFilter.map { id in all.filter { $0.listID == id } } ?? all
        return VStack(alignment: .leading, spacing: 11) {
            if expanded {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Tasks").font(.system(size: 21, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        Text("\(visible.count) without a time").font(.system(size: 12)).foregroundStyle(p.secondary)
                    }
                    Spacer()
                    PlannerAction(label: "New Task", symbol: "plus", prominent: true) { newTask() }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    filter("All", count: all.count, id: nil)
                    ForEach(store.lists, id: \.id) { list in
                        filter(list.name, count: all.count { $0.listID == list.id }, id: list.id)
                    }
                }
            }.frame(height: 27)
            ScrollView {
                if visible.isEmpty {
                    empty("No untimed tasks", detail: session.queueFilter == nil ? "Add a task to plan it later." : "This list has no untimed tasks.",
                          symbol: "checklist", action: "New Task") { newTask(listID: session.queueFilter) }
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(Priority.allCases) { priority in
                            let tasks = visible.filter { $0.priority == priority }
                            if !tasks.isEmpty {
                                Label("\(priority.title) priority".uppercased(), systemImage: priority.symbol)
                                    .font(.system(size: 10, weight: .semibold)).tracking(1.05)
                                    .foregroundStyle(p.secondary).padding(.top, 8).accessibilityAddTraits(.isHeader)
                                ForEach(tasks, id: \.id) { task in taskRow(task, allowDrag: expanded) }
                            }
                        }
                    }.padding(.bottom, 12)
                }
            }
        }.padding(.horizontal, expanded ? 15 : 0).padding(.top, expanded ? 22 : 2)
            .frame(maxHeight: .infinity, alignment: .top).background(expanded ? p.column : p.panel)
    }

    private func filter(_ title: String, count: Int, id: UUID?) -> some View {
        let active = session.queueFilter == id
        return Button { session.queueFilter = id } label: {
            Text("\(title) \(count)").font(.system(size: 11, weight: active ? .semibold : .medium)).lineLimit(1)
                .padding(.horizontal, 8).frame(height: 26)
                .foregroundStyle(active ? p.onSelected : p.primary)
                .background(active ? p.selected : .clear, in: RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(active ? p.selected : p.line) }
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private func taskRow(_ task: PlannerTask, allowDrag: Bool = false, detail: String? = nil, showBlocks: Bool = false) -> some View {
        let list = store.list(task.listID)
        let selected = session.selectedTask == task.id
        let row = HStack(alignment: .top, spacing: 4) {
            CompletionControl(completed: task.completedAt != nil, task: task.title) { toggle(task.id) }
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                HStack(spacing: 4) {
                    if let list { Circle().fill(list.category.color(scheme)).frame(width: 5, height: 5) }
                    Text(detail ?? taskDetail(task, list: list)).lineLimit(2)
                }.font(.system(size: 11)).foregroundStyle(p.secondary)
                if showBlocks {
                    ForEach(store.blocks(for: task.id), id: \.id) { entry in
                        Button { openEntry(entry) } label: {
                            Label("\(DayMath.key(entry.startAt) == session.today ? "Today" : DayMath.dateLabel(DayMath.key(entry.startAt))) · \(DayMath.time(entry.startAt))–\(DayMath.time(entry.endAt))", systemImage: "clock")
                                .font(.system(size: 10)).monospacedDigit().lineLimit(1).padding(3)
                                .background(p.bar, in: RoundedRectangle(cornerRadius: 4))
                        }.buttonStyle(.plain).accessibilityLabel("Edit time block")
                    }
                }
            }.padding(.top, 4).frame(maxWidth: .infinity, alignment: .leading)
            Menu { taskMenu(task) } label: { Image(systemName: "ellipsis").plannerIcon("Task Options") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
            .padding(.horizontal, 6).padding(.vertical, 6).frame(minHeight: 53, alignment: .topLeading)
            .background(p.card, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? p.secondary : p.line) }
            .contentShape(Rectangle()).onTapGesture { session.selectedTask = task.id; session.selectedEntry = nil }
            .onTapGesture(count: 2) { editTask(task) }
            .contextMenu { taskMenu(task) }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: "Edit task") { editTask(task) }
            .accessibilityAction(named: "Schedule") { session.present(.block(task: task.id, existing: nil, start: nil)) }
        return Group {
            if allowDrag && task.completedAt == nil {
                row.onDrag {
                    dragTask = task.id; session.dragging = true
                    return TimelineDrag.provider(id: task.id)
                }
            } else { row }
        }
    }

    private func taskDetail(_ task: PlannerTask, list: PlannerList?) -> String {
        var fields: [String] = []
        if let minutes = task.estimateMinutes { fields.append(DayMath.duration(minutes)) }
        if let list { fields.append(list.name) }
        if let due = task.dueDay {
            fields.append(task.completedAt == nil && due < session.today ? "Overdue" : "Due \(DayMath.dateLabel(due))")
        }
        if task.seriesID != nil { fields.append("Repeats") }
        return fields.isEmpty ? "Inbox" : fields.joined(separator: " · ")
    }

    private var destination: some View {
        Group {
            switch session.section {
            case .upcoming: upcoming
            case .calendar: month
            case .inbox: listPage(nil)
            case .list(let id): listPage(store.list(id))
            case .today: EmptyView()
            }
        }.padding(.horizontal, 16).padding(.top, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func listPage(_ list: PlannerList?) -> some View {
        let open = store.openTasks(asOf: session.cutoff).filter { $0.listID == list?.id }
        let completed = store.tasks.filter { $0.listID == list?.id && $0.completedAt != nil }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        return VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top, spacing: 5) {
                heading(list?.name ?? "Inbox", detail: "\(open.count) open tasks")
                PlannerAction(label: "New Task", symbol: "plus", prominent: true) { newTask(listID: list?.id) }
                if let list {
                    Menu {
                        Button("Edit List…") { session.present(.list(list.id)) }
                        Button("Reorder Lists…") { session.present(.reorder) }.disabled(store.lists.count < 2)
                        Divider()
                        Button("Delete List…", role: .destructive) { session.present(.confirmation(.list(list.id))) }
                    } label: { Image(systemName: "ellipsis").plannerIcon("List Options") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    if open.isEmpty {
                        empty(list == nil ? "Inbox is empty" : "No open tasks",
                              detail: list == nil ? "Tasks without a list appear here." : "New tasks in this list appear here.",
                              symbol: list == nil ? "tray" : "checklist")
                    } else {
                        ForEach(open, id: \.id) { task in taskRow(task, showBlocks: true) }
                    }
                    if !completed.isEmpty {
                        PlannerAction(label: session.showCompleted ? "Hide Completed" : "Show Completed") { session.showCompleted.toggle() }
                            .padding(.top, 9)
                        if session.showCompleted {
                            ForEach(completed, id: \.id) { task in taskRow(task, showBlocks: true) }
                        }
                    }
                }.padding(.bottom, 10)
            }
        }
    }

    private var upcoming: some View {
        let dates = (0..<14).map { DayMath.advancing(session.today, by: $0) }
        let last = dates.last ?? session.today
        let groups = dates.map { day -> (String, [PlannerEntry], [PlannerTask]) in
            let entries = store.visibleEntries(day: day)
            let linked = Set(entries.compactMap(\.taskID))
            let due = store.tasks.filter { $0.dueDay == day && $0.completedAt == nil && !linked.contains($0.id) }
                .sorted(by: PlannerStore.sortTasks)
            return (day, entries, due)
        }.filter { !$0.1.isEmpty || !$0.2.isEmpty }
        return VStack(alignment: .leading, spacing: 13) {
            heading("Upcoming", detail: "\(shortDate(session.today)) – \(shortDate(last))")
            ScrollView {
                if groups.isEmpty {
                    empty("Nothing upcoming", detail: "No scheduled items or due tasks in the next 14 days.", symbol: "calendar")
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(groups, id: \.0) { day, entries, tasks in
                            Button { session.selectDay(day) } label: {
                                Text(day == session.today ? "Today · \(DayMath.dateLabel(day))" : DayMath.dateLabel(day))
                                    .font(.system(size: 12, weight: .semibold)).padding(.vertical, 5)
                            }.buttonStyle(.plain).accessibilityAddTraits(.isHeader)
                            ForEach(entries, id: \.id) { entry in
                                if let task = store.task(entry.taskID) {
                                    let due = task.dueDay == day && task.completedAt == nil ? " · Due \(day == session.today ? "today" : shortDate(day))" : ""
                                    let category = store.category(entry).map { " · \($0.name)" } ?? ""
                                    taskRow(task, detail: "\(DayMath.time(entry.startAt))–\(DayMath.time(entry.endAt))\(category)\(due)")
                                } else if let range = DayMath.dayInterval(day) { agendaCard(entry, day: range) }
                            }
                            ForEach(tasks, id: \.id) { task in taskRow(task) }
                        }
                    }.padding(.bottom, 12)
                }
            }
        }
    }

    private func shortDate(_ day: String) -> String {
        DayMath.date(day)?.formatted(.dateTime.month(.abbreviated).day()) ?? day
    }

    private var month: some View {
        let calendar = DayMath.calendar()
        let monthStart = calendar.dateInterval(of: .month, for: session.monthAnchor)?.start ?? session.monthAnchor
        let start = calendar.dateInterval(of: .weekOfYear, for: monthStart)?.start ?? monthStart
        let indices = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 }
        let days = calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 31
        let offset = max(0, calendar.dateComponents([.day], from: start, to: monthStart).day ?? 0)
        let weeks = (days + offset + 6) / 7
        return VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 5) {
                heading("Calendar", detail: monthStart.formatted(.dateTime.month(.wide).year()))
                PlannerAction(label: "Today") { session.jumpToday() }
                IconAction(symbol: "chevron.left", label: "Previous Month", outline: true) { session.advanceMonth(-1) }
                IconAction(symbol: "chevron.right", label: "Next Month", outline: true) { session.advanceMonth(1) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(indices, id: \.self) { index in
                    Text(calendar.shortStandaloneWeekdaySymbols[index]).foregroundStyle(p.secondary).font(.system(size: 10))
                }
                ForEach(0..<(weeks * 7), id: \.self) { index in
                    let date = calendar.date(byAdding: .day, value: index, to: start) ?? start
                    let day = DayMath.key(date)
                    let inside = calendar.isDate(date, equalTo: monthStart, toGranularity: .month)
                    let selected = day == session.selectedDay
                    let hasEntries = !store.visibleEntries(day: day).isEmpty
                    Button { session.selectDay(day) } label: {
                        VStack(spacing: 3) {
                            Text(date.formatted(.dateTime.day())).font(.system(size: 13)).monospacedDigit()
                            Circle().fill(hasEntries ? (selected ? p.onSelected : p.primary) : .clear).frame(width: 4, height: 4)
                        }.frame(maxWidth: .infinity).frame(height: 45)
                            .foregroundStyle(selected ? p.onSelected : inside ? p.primary : p.secondary)
                            .background(selected ? p.selected : inside ? p.bar : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(date.formatted(date: .complete, time: .omitted) + (hasEntries ? ", scheduled items" : ""))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func empty(_ name: String, detail: String, symbol: String, action: String? = nil, onAction: (() -> Void)? = nil) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 24))
            Text(name).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 12)).multilineTextAlignment(.center)
            if let action, let onAction { PlannerAction(label: action, symbol: "plus", prominent: true, action: onAction).padding(.top, 4) }
        }.foregroundStyle(p.secondary).frame(maxWidth: .infinity).padding(.vertical, 62).padding(.horizontal, 8)
    }

    private var recovery: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Couldn’t Open Planner").font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(store.openIssue ?? "").font(.system(size: 13)).foregroundStyle(p.secondary)
            HStack {
                Spacer()
                PlannerAction(label: "Reveal Data Folder") { store.revealFolder() }
                PlannerAction(label: "Retry", prominent: true) { store.open(); store.continueRecurrence(through: session.selectedDay) }
            }
        }.padding(17).background(p.card, in: RoundedRectangle(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(p.strongLine) }
            .frame(maxWidth: 392).padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func editTask(_ task: PlannerTask) {
        session.present(task.seriesID == nil ? .task(task.id) : .recurring(task.id))
    }

    private func toggle(_ id: UUID) { session.run { try store.toggle(id) } }

    private func openEntry(_ entry: PlannerEntry) {
        if let task = entry.taskID { session.present(.block(task: task, existing: entry.id, start: nil)) }
        else { session.present(.event(entry.id, nil)) }
    }

    @ViewBuilder private func taskMenu(_ task: PlannerTask) -> some View {
        Button("Edit Task…") { editTask(task) }
        let blocks = store.blocks(for: task.id)
        if blocks.isEmpty && task.completedAt == nil {
            Button("Schedule…") { session.present(.block(task: task.id, existing: nil, start: nil)) }
        } else if !blocks.isEmpty {
            if blocks.count == 1, let entry = blocks.first {
                Button("Edit Time Block…") { openEntry(entry) }
                Button("Unschedule Block") { session.run { try store.deleteEntry(entry.id) } }
            }
            if task.completedAt == nil {
                Button("Add Another Block…") { session.present(.block(task: task.id, existing: nil, start: nil)) }
            }
        }
        Button(task.completedAt == nil ? "Complete" : "Reopen") { toggle(task.id) }
        Divider()
        Button("Delete Task…", role: .destructive) { session.present(.confirmation(.task(task.id))) }
    }

    @ViewBuilder private func entryMenu(_ entry: PlannerEntry) -> some View {
        Button(entry.isEvent ? "Edit Event…" : "Edit Time Block…") { openEntry(entry) }
        if let task = store.task(entry.taskID) {
            if task.completedAt == nil {
                Button("Add Another Block…") { session.present(.block(task: task.id, existing: nil, start: nil)) }
            }
            Button("Unschedule Block") { session.run { try store.deleteEntry(entry.id) } }
            Button("Edit Task…") { editTask(task) }
            Divider()
            Button("Delete Task…", role: .destructive) { session.present(.confirmation(.task(task.id))) }
        } else {
            Divider()
            Button("Delete Event…", role: .destructive) { session.present(.confirmation(.event(entry.id))) }
        }
    }
}

extension PlannerSession {
    func run(_ operation: () throws -> Void) {
        do { try operation() } catch { notice = error.localizedDescription }
    }
}
