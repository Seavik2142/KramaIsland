import EventKit
import SwiftUI

/// Next calendar event (within 24 h) and its meeting link, via EventKit.
final class CalendarModule: ObservableObject {
    struct AgendaEvent: Identifiable, Equatable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let location: String?
        let joinURL: URL?
        let color: Color
        let isAllDay: Bool
    }

    struct NextEvent: Equatable {
        let title: String
        let start: Date
        let end: Date
        let location: String?
        let joinURL: URL?
        let color: Color

        var isNow: Bool { start <= Date() && end > Date() }
        var relative: String {
            let now = Date()
            if isNow { return "Now · ends \(Self.clock(end))" }
            let minutes = Int(start.timeIntervalSince(now) / 60)
            if minutes < 1 { return "Starting now" }
            if minutes < 60 { return "in \(minutes) min · \(Self.clock(start))" }
            if minutes < 24 * 60 { return "\(Self.clock(start))" + (Calendar.current.isDateInToday(start) ? "" : " tomorrow") }
            return Self.clock(start)
        }
        private static let clockFormatter: DateFormatter = {
            let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none
            return f
        }()
        static func clock(_ d: Date) -> String { clockFormatter.string(from: d) }
        static func == (a: NextEvent, b: NextEvent) -> Bool {
            a.title == b.title && a.start == b.start && a.end == b.end && a.joinURL == b.joinURL
        }
    }

    @Published private(set) var next: NextEvent?
    @Published private(set) var monthEvents: [AgendaEvent] = []
    @Published private(set) var status = EKEventStore.authorizationStatus(for: .event)

    private let store = EKEventStore()
    private var timer: Timer?
    private var observer: Any?
    private var resetObserver: Any?
    private var loadedMonth: Date?
    private var isDemoMode: Bool { ProcessInfo.processInfo.environment["KRAMAISLAND_DEMO"] == "1" }

    init() {
        // After `tccutil reset` the status goes back to "not determined" and the shade shows Allow again.
        resetObserver = NotificationCenter.default.addObserver(forName: .notchPermissionsReset, object: nil, queue: .main) { [weak self] _ in
            self?.status = EKEventStore.authorizationStatus(for: .event)
        }
    }

    var isAuthorized: Bool {
        if #available(macOS 14, *) { return status == .fullAccess }
        return status == .authorized
    }
    var canAsk: Bool { status == .notDetermined }

    func start() {
        guard !isDemoMode else { return }
        status = EKEventStore.authorizationStatus(for: .event)
        guard isAuthorized else { return }
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.refresh() }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            self?.refresh()
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    func requestAccess() {
        guard !isDemoMode else { return }
        let finish: (Bool) -> Void = { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                self.status = EKEventStore.authorizationStatus(for: .event)
                if granted { self.start() }
            }
        }
        if #available(macOS 14, *) {
            store.requestFullAccessToEvents { granted, _ in finish(granted) }
        } else {
            store.requestAccess(to: .event) { granted, _ in finish(granted) }
        }
    }

    /// Demo mode: show a sample event without touching EventKit.
    func seed(_ event: NextEvent) {
        stop()
        next = event
    }

    func seedAgenda(_ events: [AgendaEvent]) {
        monthEvents = events
    }

    func refresh() {
        guard !isDemoMode else { return }
        if let loadedMonth { loadMonth(containing: loadedMonth) }
        let now = Date()
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-15 * 60),
                                                 end: now.addingTimeInterval(24 * 3600), calendars: nil)
        let events = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
        guard let e = events.first else {
            if next != nil { next = nil }
            return
        }
        let join = Self.joinLink(in: [e.url?.absoluteString, e.location, e.notes])
        let color = e.calendar.cgColor.map { Color(cgColor: $0) } ?? Theme.accent
        let candidate = NextEvent(title: e.title ?? "Event", start: e.startDate, end: e.endDate,
                                  location: e.location, joinURL: join, color: color)
        if candidate != next { next = candidate }
    }

    /// Loads the selected calendar month on demand. The app asks for Calendar permission only
    /// when the user opens the Calendar page; events remain in EventKit and are never copied to disk.
    func loadMonth(containing date: Date) {
        guard !isDemoMode else { return }
        status = EKEventStore.authorizationStatus(for: .event)
        guard isAuthorized,
              let interval = Calendar.current.dateInterval(of: .month, for: date) else {
            monthEvents = []
            loadedMonth = nil
            return
        }
        loadedMonth = interval.start
        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)
        monthEvents = store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .map { event in
                AgendaEvent(
                    id: event.eventIdentifier ?? "\(event.startDate.timeIntervalSince1970)-\(event.title ?? "")",
                    title: event.title ?? "Event",
                    start: event.startDate,
                    end: event.endDate,
                    location: event.location,
                    joinURL: Self.joinLink(in: [event.url?.absoluteString, event.location, event.notes]),
                    color: event.calendar.cgColor.map { Color(cgColor: $0) } ?? Theme.accent,
                    isAllDay: event.isAllDay
                )
            }
    }

    func events(on date: Date) -> [AgendaEvent] {
        monthEvents.filter { Calendar.current.isDate($0.start, inSameDayAs: date) }
    }

    private static let linkPattern = try! NSRegularExpression(
        pattern: #"https?://[^\s<>"')\]]+"#, options: [])
    private static let meetingHosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com",
                                       "webex.com", "whereby.com", "gotomeeting.com", "facetime.apple.com",
                                       "around.co", "meet.jit.si", "slack.com/huddle"]

    static func joinLink(in texts: [String?]) -> URL? {
        for text in texts.compactMap({ $0 }) {
            let ns = text as NSString
            for m in linkPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let s = ns.substring(with: m.range)
                if meetingHosts.contains(where: { s.contains($0) }), let url = URL(string: s) { return url }
            }
        }
        return nil
    }
}

/// Compact macOS Calendar-style monochrome date badge: subtle graphite header over day numeral.
struct CalendarDateBadge: View {
    let date: Date
    let tint: Color
    var size: CGFloat = 32

    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMM"; return f
    }()

    private var month: String { Self.monthFormatter.string(from: date).uppercased() }
    private var day: String {
        String(Calendar.current.component(.day, from: date))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        VStack(spacing: 0) {
            Text(month)
                .font(.system(size: max(6, size * 0.23), weight: .bold))
                .tracking(0.25)
                .foregroundStyle(UI.onActiveSurface)
                .frame(maxWidth: .infinity)
                .frame(height: size * 0.34)
                .background(UI.activeSurface)
            Text(day)
                .font(.system(size: max(10, size * 0.42), weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(UI.primaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(UI.tileFill)
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(UI.tileStroke, lineWidth: 0.7))
    }
}

/// Row for the shade / hover island.
struct CalendarRow: View {
    @ObservedObject var calendar: CalendarModule

    var body: some View {
        if let e = calendar.next {
            HStack(spacing: 8) {
                CalendarDateBadge(date: e.start, tint: e.color, size: 26)
                VStack(alignment: .leading, spacing: 0.5) {
                    Text(e.title)
                        .font(UI.title(11))
                        .foregroundStyle(UI.primaryText)
                        .lineLimit(1)
                        .help(e.title)
                    HStack(spacing: 4) {
                        if e.isNow {
                            Circle().fill(UI.semanticPositive).frame(width: 5, height: 5)
                        }
                        Text(e.relative)
                            .font(UI.body(9.5))
                            .foregroundStyle(e.isNow ? UI.semanticPositive : UI.secondaryText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let url = e.joinURL {
                    PillButton(title: "Join", symbol: "video.fill", prominent: true, small: true, help: url.host ?? "Join call") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            .foregroundStyle(UI.primaryText)
            .islandCard(padding: UI.cardPadding)
        } else if calendar.canAsk {
            HStack(spacing: 8) {
                IconBadge(symbol: "calendar.badge.plus", tint: UI.primaryText, size: 26)
                VStack(alignment: .leading, spacing: 0.5) {
                    Text("Next event").font(UI.title(11))
                    Text("Upcoming events & meeting links")
                        .font(UI.body(9.5))
                        .foregroundStyle(UI.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                PillButton(title: "Allow", small: true, help: "Allow calendar access") { calendar.requestAccess() }
            }
            .foregroundStyle(UI.primaryText)
            .islandCard(padding: UI.cardPadding)
        }
    }
}

/// Wide, date-led calendar page for the Dynamic Island shade. The month grid and agenda are both
/// backed by EventKit; selecting a date never fabricates or copies event data.
struct CalendarWorkspace: View {
    @ObservedObject var module: CalendarModule
    let isHorizontal: Bool
    @Namespace private var daySelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayedMonth = Calendar.current.startOfDay(for: Date())
    @State private var selectedDate = Calendar.current.startOfDay(for: Date())
    @State private var showsWeek = true

    @Environment(\.christmasAccent) private var christmasAccent
    private var blue: Color { christmasAccent ?? Color(red: 0.08, green: 0.52, blue: 1.0) }
    private let weekdays = Array(Calendar.current.shortStandaloneWeekdaySymbols
        .rotated(startingAt: Calendar.current.firstWeekday - 1))

    private var monthTitle: String { displayedMonth.formatted(.dateTime.month(.wide).year()) }
    private var selectedTitle: String { selectedDate.formatted(.dateTime.weekday(.wide).month(.wide).day()) }
    private var selectedEvents: [CalendarModule.AgendaEvent] { module.events(on: selectedDate) }
    private var isDemoMode: Bool { ProcessInfo.processInfo.environment["KRAMAISLAND_DEMO"] == "1" }

    private var monthDays: [Date?] {
        let calendar = Calendar.current
        guard let range = calendar.range(of: .day, in: .month, for: displayedMonth),
              let interval = calendar.dateInterval(of: .month, for: displayedMonth) else { return [] }
        let leading = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        let start = calendar.startOfDay(for: interval.start)
        let dates = range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: start) }
        return Array(repeating: nil, count: leading) + dates.map(Optional.some)
    }

    private var visibleDays: [Date?] {
        guard showsWeek else { return monthDays }
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: selectedDate)
        let offset = (calendar.component(.weekday, from: day) - calendar.firstWeekday + 7) % 7
        guard let weekStart = calendar.date(byAdding: .day, value: -offset, to: day) else { return [day] }
        return (0..<7).map { calendar.date(byAdding: .day, value: $0, to: weekStart) }
    }

    private var dayColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 18), spacing: 2), count: 7)
    }

    var body: some View {
        VStack(spacing: 12) {
            toolbar
            let columns = isHorizontal ? AnyLayout(HStackLayout(alignment: .center, spacing: 20))
                                       : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            columns {
                datePanel
                    .frame(width: isHorizontal ? 252 : nil)
                Group {
                    if !module.isAuthorized && !isDemoMode {
                        permissionCard
                    } else {
                        agendaPanel.id(selectedDate)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 6)
        .onAppear {
            if !isDemoMode {
                module.loadMonth(containing: displayedMonth)
            }
        }
        .onChange(of: module.status) { _ in
            if !isDemoMode {
                module.loadMonth(containing: displayedMonth)
            }
        }
        .animation(reduceMotion ? nil : Motion.spring, value: selectedDate)
        .animation(Motion.spring, value: displayedMonth)
        .animation(Motion.quick, value: showsWeek)
    }

    private var toolbar: some View {
        HStack(spacing: 7) {
            if isHorizontal {
                Text("Calendar")
                    .font(.system(size: 17, weight: .semibold))
                    .fixedSize()
            }
            Text(isHorizontal ? monthTitle : displayedMonth.formatted(.dateTime.month(.abbreviated).year()))
                .font(.system(size: isHorizontal ? 12 : 14, weight: isHorizontal ? .medium : .semibold))
                .foregroundStyle(isHorizontal ? UI.secondaryText : UI.primaryText)
                .lineLimit(1)
            Button(action: jumpToToday) { Text("Today").fixedSize() }
                .font(.system(size: 11, weight: .semibold))
                .buttonStyle(.plain)
                .foregroundStyle(UI.primaryText)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(Color.white.opacity(0.10), in: Capsule())
                .help("Go to today")
            Spacer(minLength: 4)
            toolButton(showsWeek ? "calendar" : "calendar.day.timeline.left",
                       help: showsWeek ? "Show full month" : "Show week") { showsWeek.toggle() }
            toolButton("chevron.left", help: showsWeek ? "Previous week" : "Previous month") { move(by: -1) }
            toolButton("chevron.right", help: showsWeek ? "Next week" : "Next month") { move(by: 1) }
            toolButton("arrow.up.forward.app", help: "Open Calendar", action: openCalendar)
                .contextMenu {
                    Button("Calendar permissions") { PrivacyPane.open(PrivacyPane.calendars) }
                }

        }
    }

    private var datePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: dayColumns, spacing: 3) {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { _, day in
                    Text(day.uppercased())
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(UI.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 16)
                }
                ForEach(Array(visibleDays.enumerated()), id: \.offset) { _, date in
                    if let date {
                        dayCell(date)
                    } else {
                        Color.clear.frame(height: 28)
                    }
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func dayCell(_ date: Date) -> some View {
        let calendar = Calendar.current
        let selected = calendar.isDate(date, inSameDayAs: selectedDate)
        let today = calendar.isDateInToday(date)
        let hasEvents = module.monthEvents.contains { calendar.isDate($0.start, inSameDayAs: date) }
        let inMonth = calendar.isDate(date, equalTo: displayedMonth, toGranularity: .month)

        return Button {
            selectedDate = date
            if !inMonth {
                displayedMonth = date
                module.loadMonth(containing: date)
            }
        } label: {
            VStack(spacing: 1) {
                Text(date.formatted(.dateTime.day()))
                    .font(.system(size: showsWeek ? 21 : 13, weight: selected || today ? .semibold : .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(selected ? blue : (inMonth ? UI.primaryText : UI.tertiaryText))
                    .frame(maxWidth: .infinity, minHeight: 19)
                Circle()
                    .fill(hasEvents ? blue : .clear)
                    .frame(width: 3.5, height: 3.5)
            }
            .frame(maxWidth: .infinity, minHeight: 28)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(blue.opacity(0.14))
                        .matchedGeometryEffect(id: "day", in: daySelection)
                } else if today {
                    RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .animation(Motion.quick, value: selected)
        }
        .buttonStyle(MonoPressableButtonStyle())
        .help(date.formatted(date: .complete, time: .omitted) + (hasEvents ? ", events scheduled" : ""))
        .accessibilityLabel(date.formatted(date: .complete, time: .omitted) + (hasEvents ? ", events scheduled" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var agendaPanel: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(selectedTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(UI.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 3)
                Text(selectedEvents.isEmpty ? "" : "\(selectedEvents.count)")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(UI.secondaryText)
            }
            if selectedEvents.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nothing scheduled")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(UI.secondaryText)
                    Button("Open Calendar", action: openCalendar)
                        .font(.system(size: 9, weight: .semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(blue)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(selectedEvents) { event in
                        eventRow(event)
                    }
                }

            }
        }
        .padding(.top, 4)
    }

    private func eventRow(_ event: CalendarModule.AgendaEvent) -> some View {
        HStack(alignment: .top, spacing: 7) {
            VStack(alignment: .leading, spacing: 1) {
                Text(event.isAllDay ? "ALL DAY" : event.start.formatted(.dateTime.hour().minute()))
                    .foregroundStyle(blue)
                if !event.isAllDay {
                    Text(event.end.formatted(.dateTime.hour().minute()))
                        .foregroundStyle(UI.tertiaryText)
                }
            }
            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .frame(width: 43, alignment: .leading)
            RoundedRectangle(cornerRadius: 2)
                .fill(event.color)
                .frame(width: 2.5, height: 24)
                .padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(UI.title(12))
                    .foregroundStyle(UI.primaryText)
                    .lineLimit(1)
                    .help(event.title)
                if let location = event.location, !location.isEmpty {
                    Label(location, systemImage: "mappin.and.ellipse")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(UI.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let url = event.joinURL {
                Button { NSWorkspace.shared.open(url) } label: {
                    Image(systemName: "video.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(UI.primaryText)
                        .frame(width: 21, height: 21)
                        .background(Color.white.opacity(0.09), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Join meeting")
                .accessibilityLabel("Join \(event.title)")
            }

        }
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) { Rectangle().fill(UI.divider).frame(height: 0.6) }
    }

    private func toolButton(_ symbol: String, help: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(active ? blue : UI.secondaryText)
                .frame(width: 28, height: 28)
                .background(active ? blue.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    @ViewBuilder
    private var permissionCard: some View {
        HStack(spacing: 9) {
            Image(systemName: "calendar.badge.clock")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(blue)
            VStack(alignment: .leading, spacing: 2) {
                Text(module.canAsk ? "Allow Calendar access" : "Calendar access is off")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(UI.primaryText)
                Text("Show your events here.")
                    .font(.system(size: 9))
                    .foregroundStyle(UI.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            PillButton(title: module.canAsk ? "Allow" : "Settings", prominent: true, small: true) {
                if module.canAsk { module.requestAccess() }
                else { PrivacyPane.open(PrivacyPane.calendars) }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func move(by amount: Int) {
        let component: Calendar.Component = showsWeek ? .weekOfYear : .month
        guard let next = Calendar.current.date(byAdding: component, value: amount, to: selectedDate) else { return }
        selectedDate = next
        displayedMonth = next
        module.loadMonth(containing: next)
    }

    private func jumpToToday() {
        let today = Calendar.current.startOfDay(for: Date())
        selectedDate = today
        displayedMonth = today
        module.loadMonth(containing: today)
    }

    private func openCalendar() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
    }
}

private extension Array where Element == String {
    func rotated(startingAt index: Int) -> [String] {
        guard !isEmpty else { return self }
        let pivot = ((index % count) + count) % count
        return Array(self[pivot...]) + Array(self[..<pivot])
    }
}
