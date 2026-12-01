import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum TimelineDrag {
    static let type = UTType(exportedAs: "com.ahftsm.todolist.local-task")

    static func provider(id: UUID) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { completion in
            completion(Data(id.uuidString.utf8), nil)
            return nil
        }
        return provider
    }
}

struct TimelineLayout {
    struct Card: Identifiable {
        let id: UUID
        let clip: DateInterval
        let lane: Int
        let lanes: Int
    }

    struct Cluster: Identifiable {
        let id: Date
        let cards: [Card]
        var overflow: [Card] { cards.filter { $0.lane >= 3 } }
    }

    static func clusters(for entries: [PlannerEntry], within day: DateInterval) -> [Cluster] {
        let intervals = entries.compactMap { entry -> (UUID, DateInterval)? in
            DayMath.intersect(DateInterval(start: entry.startAt, end: entry.endAt), day).map { (entry.id, $0) }
        }.sorted { ($0.1.start, $0.1.end, $0.0.uuidString) < ($1.1.start, $1.1.end, $1.0.uuidString) }
        var result: [Cluster] = []
        var lanes: [Date] = []
        var pending: [(UUID, DateInterval, Int)] = []
        var clusterEnd = Date.distantPast

        func finish() {
            guard let first = pending.first else { return }
            result.append(.init(id: first.1.start, cards: pending.map {
                .init(id: $0.0, clip: $0.1, lane: $0.2, lanes: min(3, lanes.count))
            }))
            pending.removeAll(); lanes.removeAll()
        }

        for (id, interval) in intervals {
            if interval.start >= clusterEnd { finish() }
            if pending.isEmpty { clusterEnd = interval.end }
            else { clusterEnd = max(clusterEnd, interval.end) }
            let lane = lanes.firstIndex { $0 <= interval.start } ?? lanes.count
            if lane == lanes.count { lanes.append(interval.end) } else { lanes[lane] = interval.end }
            pending.append((id, interval, lane))
        }
        finish()
        return result
    }
}

@MainActor
struct TimelineView: View {
    @ObservedObject var store: PlannerStore
    @ObservedObject var session: PlannerSession
    let day: String
    @Binding var draggingTask: UUID?
    @Environment(\.colorScheme) private var scheme
    @State private var dropAt: Date?
    @State private var tweak: Tweak?
    private let scale = 56.0
    private let gutter: CGFloat = 54
    private let top: CGFloat = 11
    private var p: PlannerPalette { .init(light: scheme == .light) }
    private var dayEntries: [PlannerEntry] { store.visibleEntries(day: day) }

    enum ChangeKind { case move, leading, trailing }
    struct Tweak {
        let id: UUID
        let start: Date
        let end: Date
        let kind: ChangeKind
    }

    var body: some View {
        if let range = DayMath.dayInterval(day) {
            GeometryReader { geo in
                ScrollViewReader { reader in
                    ScrollView {
                        axis(range, width: geo.size.width)
                    }
                    .onAppear { scrollToStart(reader, range: range) }

                }
            }
        }
    }

    private func scrollToStart(_ reader: ScrollViewProxy, range: DateInterval) {
        let hour: Int
        if day == session.today {
            hour = max(0, Int(session.now.timeIntervalSince(range.start) / 3600) - 2)
        } else {
            let first = dayEntries.first.map { max(0, Int($0.startAt.timeIntervalSince(range.start) / 3600)) } ?? 7
            hour = min(first, 7)
        }
        reader.scrollTo("hour-\(hour)", anchor: .top)
    }

    private func position(_ date: Date, _ range: DateInterval) -> CGFloat {
        top + date.timeIntervalSince(range.start) * scale / 3600
    }

    private func slot(for y: CGFloat, range: DateInterval) -> Date {
        let delta = DayMath.snapped((y - top) * 3600 / scale)
        return range.start.addingTimeInterval(max(0, min(range.duration - 300, delta)))
    }

    private func axis(_ range: DateInterval, width: CGFloat) -> some View {
        let total = top + range.duration * scale / 3600 + 15
        let count = Int((range.duration / 3600).rounded(.up))
        let hours = (0...count).map { range.start.addingTimeInterval(Double($0) * 3600) }
        let repeats = Dictionary(grouping: hours.dropLast(), by: { DayMath.inputTime($0) }).filter { $0.value.count > 1 }.keys
        let zone = DayMath.calendar().timeZone
        let columns = TimelineLayout.clusters(for: dayEntries, within: range)

        return ZStack(alignment: .topLeading) {
            Rectangle().fill(p.canvas).contentShape(Rectangle())
                .onTapGesture(count: 2, coordinateSpace: .local) { point in
                    session.present(.interval(slot(for: point.y, range: range)))
                }
            ForEach(Array(hours.enumerated()), id: \.offset) { index, date in
                let label = DayMath.time(date)
                let suffix = repeats.contains(DayMath.inputTime(date)) && index < count ? " \(zone.abbreviation(for: date) ?? "")" : ""
                HStack(alignment: .top, spacing: 3) {
                    Text(label + suffix).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                        .font(.system(size: 10)).foregroundStyle(p.secondary)
                        .frame(width: gutter - 3, alignment: .leading).offset(y: -6)
                    Rectangle().fill(p.line).frame(height: 1)
                }.frame(width: width, height: 1).offset(y: position(date, range))
                    .id("hour-\(index)").allowsHitTesting(false)
            }
            ForEach(columns) { cluster in
                ForEach(cluster.cards.filter { $0.lane < 3 }) { card in
                    if let entry = store.entry(card.id) {
                        let laneWidth = max(50, (width - gutter - 1) / CGFloat(card.lanes))
                        let adjustment = tweak?.id == entry.id ? tweak : nil
                        let display = adjustment.flatMap { DayMath.intersect(.init(start: $0.start, end: $0.end), range) } ?? card.clip
                        timelineCard(entry, height: max(18, display.duration * scale / 3600 - 1), adjustment: adjustment)
                            .frame(width: max(45, laneWidth - 3))
                            .offset(x: gutter + CGFloat(card.lane) * laneWidth, y: position(display.start, range))
                    }
                }
                if !cluster.overflow.isEmpty {
                    let all = cluster.cards.map(\.id)
                    Button("+\(cluster.overflow.count) overlapping \(cluster.overflow.count == 1 ? "item" : "items")") {
                        session.present(.overlaps(all))
                    }.buttonStyle(.bordered).controlSize(.mini)
                        .help("Show overlapping items")
                        .offset(x: max(gutter, width - 147), y: max(top, position(cluster.id, range) - 18))
                        .zIndex(5)
                }
            }
            if let dropAt, let id = draggingTask, let task = store.task(id) {
                let duration = task.estimateMinutes ?? 30
                let end = dropAt.addingTimeInterval(Double(duration) * 60)
                let color = store.list(task.listID)?.category.color(scheme) ?? p.neutral
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text("\(DayMath.time(dropAt))–\(DayMath.time(end))").font(.system(size: 11)).monospacedDigit()
                }.padding(.horizontal, 10).frame(width: max(65, width - gutter - 4),
                    height: max(24, min(end, range.end).timeIntervalSince(dropAt) * scale / 3600), alignment: .leading)
                    .background(p.card, in: RoundedRectangle(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(color, style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
                    .offset(x: gutter, y: position(dropAt, range)).allowsHitTesting(false).zIndex(6)
            }
            if day == session.today && range.contains(session.now) {
                HStack(spacing: 0) {
                    Text(DayMath.time(session.now)).font(.system(size: 10, weight: .bold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(width: gutter - 4, alignment: .leading)
                    Circle().fill(p.primary).frame(width: 7, height: 7)
                    Rectangle().fill(p.primary.opacity(0.85)).frame(height: 1)
                }.frame(width: width).offset(y: position(session.now, range) - 6)
                    .allowsHitTesting(false).accessibilityLabel("Current time, \(DayMath.time(session.now))").zIndex(4)
            }
            if dayEntries.isEmpty && dropAt == nil {
                VStack(spacing: 8) {
                    Image(systemName: "calendar").font(.system(size: 22))
                    Text("No time blocks").font(.system(size: 15, weight: .semibold))
                    Text("Schedule a task or add an event to plan your day.").font(.system(size: 11)).multilineTextAlignment(.center)
                    PlannerAction(label: "New Event", symbol: "plus", prominent: true) { session.present(.event(nil, nil)) }
                }.foregroundStyle(p.secondary).padding(13)
                    .background(p.canvas.opacity(0.95), in: RoundedRectangle(cornerRadius: 8))
                    .frame(width: max(100, width - gutter))
                    .offset(x: gutter, y: position(day == session.today ? session.now : range.start.addingTimeInterval(8 * 3600), range) + 32)
            }
        }
        .frame(width: width, height: total, alignment: .topLeading)
        .accessibilityAction(named: "Add event") { session.present(.event(nil, nil)) }
        .onDrop(of: [TimelineDrag.type], delegate: PlannerDrop(
            task: { draggingTask },
            changed: { point in dropAt = point.map { slot(for: $0.y, range: range) } },
            dropped: { task, point in
                session.run { try store.addBlock(taskID: task, at: slot(for: point.y, range: range)) }
                dropAt = nil; draggingTask = nil; session.dragging = false
            }))
        .onChange(of: session.dragging) { _, active in
            if !active { dropAt = nil; tweak = nil }
        }
    }

    private func timelineCard(_ entry: PlannerEntry, height: CGFloat, adjustment: Tweak?) -> some View {
        let color = store.category(entry)?.category.color(scheme) ?? p.neutral
        let selected = session.selectedEntry == entry.id
        let controls = height > 31
        let task = store.task(entry.taskID)
        let start = adjustment?.start ?? entry.startAt
        let end = adjustment?.end ?? entry.endAt
        let title = store.title(entry)
        let carry = DayMath.key(start) != day || DayMath.key(end.addingTimeInterval(-1)) != day
        let time = "\(DayMath.time(start))–\(DayMath.time(end))"
        let detail = time + (controls ? " · " + (store.category(entry)?.name ?? (entry.isEvent ? "Event" : "Task")) : "")
            + (carry ? (DayMath.key(start) != day ? " · Continued" : " · Continues tomorrow") : "")
        return HStack(spacing: 4) {
            if controls {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(detail).font(.system(size: 10)).foregroundStyle(p.secondary).monospacedDigit().lineLimit(1)
                }
            } else {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).layoutPriority(1)
                    Text(detail).font(.system(size: 10)).foregroundStyle(p.secondary).monospacedDigit().lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let task { CompletionControl(completed: task.completedAt != nil, task: task.title) { session.run { try store.toggle(task.id) } } }
            else { Image(systemName: "calendar").font(.system(size: 11)).accessibilityHidden(true).padding(5) }
        }
        .padding(.leading, 10).padding(.trailing, 6).frame(height: height)
        .background {
            RoundedRectangle(cornerRadius: 8).fill(p.card)
                .overlay { RoundedRectangle(cornerRadius: 8).fill(color.opacity(0.07)) }
        }
        .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 3) }
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? p.secondary : color.opacity(0.26))
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { edit(entry) }
        .onTapGesture { session.selectedEntry = entry.id; session.selectedTask = nil }
        .gesture(gesture(entry, kind: .move))
        .overlay(alignment: .top) {
            if selected || adjustment != nil { handle(entry, kind: .leading) }
        }
        .overlay(alignment: .bottom) {
            if selected || adjustment != nil { handle(entry, kind: .trailing) }
        }
        .contextMenu { menu(entry) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title), \(detail)")
        .accessibilityAction(named: "Edit") { edit(entry) }
        .zIndex(adjustment != nil ? 3 : 0)
    }

    private func handle(_ entry: PlannerEntry, kind: ChangeKind) -> some View {
        Capsule().fill(p.secondary).frame(width: 32, height: 3)
            .frame(width: 56, height: 12).contentShape(Rectangle())
            .gesture(gesture(entry, kind: kind))
            .accessibilityHidden(true)
    }

    private func gesture(_ entry: PlannerEntry, kind: ChangeKind) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .onChanged { value in
                session.dragging = true; session.selectedEntry = entry.id
                let delta = DayMath.snapped(value.translation.height * 3600 / scale)
                let earliest = DayMath.dayInterval(day)?.start ?? entry.startAt
                let latest = (DayMath.dayInterval(day)?.end ?? entry.endAt).addingTimeInterval(-300)
                let start: Date
                let end: Date
                switch kind {
                case .move:
                    start = min(latest, max(earliest, entry.startAt.addingTimeInterval(delta)))
                    end = start.addingTimeInterval(entry.endAt.timeIntervalSince(entry.startAt))
                case .leading:
                    start = max(entry.endAt.addingTimeInterval(-86400), min(entry.endAt.addingTimeInterval(-300), entry.startAt.addingTimeInterval(delta)))
                    end = entry.endAt
                case .trailing:
                    start = entry.startAt
                    end = max(start.addingTimeInterval(300), min(start.addingTimeInterval(86400), entry.endAt.addingTimeInterval(delta)))
                }
                tweak = Tweak(id: entry.id, start: start, end: end, kind: kind)
            }
            .onEnded { _ in
                if let tweak { session.run { try store.updateEntry(tweak.id, start: tweak.start, end: tweak.end) } }
                tweak = nil; session.dragging = false
            }
    }

    private func edit(_ entry: PlannerEntry) {
        if let task = entry.taskID { session.present(.block(task: task, existing: entry.id, start: nil)) }
        else { session.present(.event(entry.id, nil)) }
    }

    @ViewBuilder private func menu(_ entry: PlannerEntry) -> some View {
        Button(entry.isEvent ? "Edit Event…" : "Edit Time Block…") { edit(entry) }
        if let task = store.task(entry.taskID) {
            if task.completedAt == nil {
                Button("Add Another Block…") { session.present(.block(task: task.id, existing: nil, start: nil)) }
            }
            Button("Unschedule Block") { session.run { try store.deleteEntry(entry.id) } }
            Button("Edit Task…") { session.present(task.seriesID == nil ? .task(task.id) : .recurring(task.id)) }
            Divider()
            Button("Delete Task…", role: .destructive) { session.present(.confirmation(.task(task.id))) }
        } else {
            Divider()
            Button("Delete Event…", role: .destructive) { session.present(.confirmation(.event(entry.id))) }
        }
    }
}

struct PlannerDrop: DropDelegate {
    let task: @MainActor () -> UUID?
    let changed: @MainActor (CGPoint?) -> Void
    let dropped: @MainActor (UUID, CGPoint) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        MainActor.assumeIsolated { task() != nil && info.hasItemsConforming(to: [TimelineDrag.type]) }
    }

    func dropEntered(info: DropInfo) { MainActor.assumeIsolated { changed(info.location) } }
    func dropExited(info: DropInfo) { MainActor.assumeIsolated { changed(nil) } }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        MainActor.assumeIsolated { changed(info.location); return DropProposal(operation: .move) }
    }
    func performDrop(info: DropInfo) -> Bool {
        MainActor.assumeIsolated {
            guard let id = task() else { return false }
            dropped(id, info.location); return true
        }
    }
}
