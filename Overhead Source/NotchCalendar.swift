import AppKit
import SwiftUI
import EventKit

/// An event for the notch, copied out of EventKit (or made up for previews).
struct UpcomingEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let color: Color
    let location: String?
    let joinURL: URL?

    /// A video call link in the event's URL, location or notes (Zoom, Google Meet, Teams, Webex, FaceTime).
    static func joinLink(url: URL?,location: String?,notes: String?) -> URL? {
        if let url,isCallLink(url) {return url}
        let text = [location,notes].compactMap {$0}.joined(separator:" ")
        guard !text.isEmpty,let detector = try? NSDataDetector(types:NSTextCheckingResult.CheckingType.link.rawValue) else {return nil}
        return detector.matches(in:text,range:NSRange(text.startIndex...,in:text)).compactMap(\.url).first(where:isCallLink)
    }

    private static func isCallLink(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else {return false}
        return ["zoom.us","meet.google.com","teams.microsoft.com","teams.live.com","webex.com","facetime.apple.com"]
            .contains {host == $0 || host.hasSuffix("." + $0)}
    }
}

/// Calendars from the Calendar app: iCloud, and Google or Exchange accounts added in System
/// Settings → Internet Accounts. Overhead reads them through EventKit and changes nothing.
final class UpcomingEvents: ObservableObject {
    static let shared = UpcomingEvents()
    enum Access: Equatable { case unknown, granted, denied }
    struct CalendarInfo: Identifiable, Equatable {
        let id: String, title: String, account: String, color: Color
    }

    @Published var events: [UpcomingEvent] = []
    @Published private(set) var access = Access.unknown
    @Published private(set) var calendars: [CalendarInfo] = []
    @Published var hidden: Set<String> = Set(UserDefaults.standard.stringArray(forKey:"hiddenCalendars") ?? []) {
        didSet {UserDefaults.standard.set(Array(hidden),forKey:"hiddenCalendars");refresh()}
    }
    /// For previews: keeps the sample events instead of reading the calendars.
    var standIn = false
    private let store = EKEventStore()
    private var started = false
    private var timer: Timer?

    static var enabled: Bool { UserDefaults.standard.object(forKey:"notchCalendar") as? Bool ?? true }
    /// Settings → Calendar → Show: how many days ahead.
    static var days: Int { max(1,min(14,UserDefaults.standard.object(forKey:"calendarDays") as? Int ?? 3)) }

    func start() {
        guard !started,!standIn else {return}
        started = true
        updateAccess()
        NotificationCenter.default.addObserver(forName:.EKEventStoreChanged,object:store,queue:.main) { [weak self] _ in self?.refresh() }
        // Every five minutes, so finished events drop off and new days come in.
        let timer = Timer(timeInterval:300,repeats:true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 30
        RunLoop.main.add(timer,forMode:.common)
        self.timer = timer
        refresh()
    }

    private func updateAccess() {
        let status = EKEventStore.authorizationStatus(for:.event)
        access = status == .fullAccess ? .granted : status == .notDetermined ? .unknown : .denied
    }

    /// Asks macOS for calendar access (once; after that, only System Settings can change it).
    func requestAccess() {
        if access == .denied {
            NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
            return
        }
        store.requestFullAccessToEvents { [weak self] _,_ in
            DispatchQueue.main.async {
                self?.store.reset()
                self?.updateAccess()
                self?.refresh()
            }
        }
    }

    /// For previews and tests: shows these events instead of the real calendars.
    func useSamples(_ samples: [UpcomingEvent]) {
        standIn = true
        access = .granted
        events = samples
    }

    func refresh() {
        guard !standIn else {return}
        updateAccess()
        guard access == .granted,Self.enabled else {events = [];calendars = [];return}
        let all = store.calendars(for:.event)
        calendars = all.map {CalendarInfo(id:$0.calendarIdentifier,title:$0.title,account:$0.source.title,color:Color(nsColor:$0.color))}
            .sorted {($0.account,$0.title) < ($1.account,$1.title)}
        let shown = all.filter {!hidden.contains($0.calendarIdentifier)}
        guard !shown.isEmpty else {events = [];return}
        let now = Date()
        let end = Calendar.current.date(byAdding:.day,value:Self.days,to:Calendar.current.startOfDay(for:now)) ?? now.addingTimeInterval(86400)
        let found = store.events(matching:store.predicateForEvents(withStart:now.addingTimeInterval(-86400),end:end,calendars:shown))
            .filter {$0.endDate > now && $0.status != .canceled}
            .sorted {($0.isAllDay ? 0 : 1,$0.startDate) < ($1.isAllDay ? 0 : 1,$1.startDate)}
            .sorted {Calendar.current.startOfDay(for:max($0.startDate,now)) < Calendar.current.startOfDay(for:max($1.startDate,now))}
        let next = found.prefix(30).map { event in
            UpcomingEvent(id:event.eventIdentifier ?? UUID().uuidString,title:event.title ?? "Untitled",start:event.startDate,end:event.endDate,
                          allDay:event.isAllDay,color:Color(nsColor:event.calendar.color),
                          location:event.location?.isEmpty == false ? event.location : nil,
                          joinURL:UpcomingEvent.joinLink(url:event.url,location:event.location,notes:event.notes))
        }
        if events != Array(next) {events = Array(next)}
    }
}

/// The Upcoming page of the open notch.
struct NotchCalendarView: View {
    @ObservedObject var calendar: UpcomingEvents
    let foreground: Color

    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:6) {
                Text("Upcoming").font(.system(size:11,weight:.semibold)).foregroundStyle(foreground.opacity(0.6))
                Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .font(.system(size:11,weight:.medium)).foregroundStyle(foreground.opacity(0.4))
                Spacer()
                Button {NSWorkspace.shared.open(URL(fileURLWithPath:"/System/Applications/Calendar.app"))} label: {
                    Image(systemName:"arrow.up.forward.app")
                }
                .buttonStyle(.plain).font(.system(size:12,weight:.semibold)).foregroundStyle(foreground.opacity(0.6))
                .help("Open Calendar")
                .accessibilityLabel("Open Calendar")
            }
            switch calendar.access {
            case .granted:
                if calendar.events.isEmpty {
                    empty("checkmark.circle",calendar.calendars.isEmpty ? "No calendars yet. Add accounts in Settings." : "Nothing coming up")
                } else {
                    TimelineView(.everyMinute) { context in
                        ScrollView(.vertical,showsIndicators:false) {
                            VStack(alignment:.leading,spacing:4) {
                                ForEach(Array(calendar.events.enumerated()),id:\.element.id) { index,event in
                                    let day = dayLabel(event,now:context.date)
                                    if index == 0 || day != dayLabel(calendar.events[index-1],now:context.date) {
                                        Text(day).font(.system(size:9.5,weight:.bold)).foregroundStyle(foreground.opacity(0.45))
                                            .padding(.top,index == 0 ? 0 : 3)
                                    }
                                    EventRow(event:event,now:context.date,foreground:foreground)
                                }
                            }
                            .padding(.bottom,10)
                        }
                        // Fades out at the bottom edge so a row cut by the notch doesn't look clipped.
                        .mask(LinearGradient(stops:[.init(color:.black,location:0),.init(color:.black,location:0.86),
                                                    .init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom))
                    }
                }
            case .unknown,.denied:
                VStack(spacing:6) {
                    Text(calendar.access == .denied ? "Calendar access is off" : "See your upcoming events here")
                        .font(.system(size:11,weight:.medium)).foregroundStyle(foreground.opacity(0.7))
                    Button(calendar.access == .denied ? "Open Privacy Settings…" : "Allow Calendar Access") {calendar.requestAccess()}
                        .controlSize(.small)
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
    }

    private func empty(_ icon: String,_ text: String) -> some View {
        Label(text,systemImage:icon).font(.system(size:11,weight:.medium)).foregroundStyle(foreground.opacity(0.55))
            .frame(maxWidth:.infinity,maxHeight:.infinity)
    }

    private func dayLabel(_ event: UpcomingEvent,now: Date) -> String {
        let day = max(event.start,now)
        if Calendar.current.isDate(day,inSameDayAs:now) {return "TODAY"}
        if Calendar.current.isDateInTomorrow(day) {return "TOMORROW"}
        return day.formatted(.dateTime.weekday(.wide)).uppercased()
    }
}

private struct EventRow: View {
    let event: UpcomingEvent
    let now: Date
    let foreground: Color

    var body: some View {
        HStack(spacing:8) {
            Capsule().fill(event.color).frame(width:3,height:26)
            VStack(alignment:.leading,spacing:1) {
                Text(event.title).font(.system(size:12,weight:.semibold)).foregroundStyle(foreground).lineLimit(1)
                Text(detail).font(.system(size:10,weight:.medium)).foregroundStyle(foreground.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength:4)
            if let join = event.joinURL,event.start.timeIntervalSince(now) < 15 * 60 {
                Button("Join") {NSWorkspace.shared.open(join)}
                    .buttonStyle(.plain).font(.system(size:10.5,weight:.bold)).foregroundStyle(.white)
                    .padding(.horizontal,9).padding(.vertical,3)
                    .background(Capsule().fill(Color.green.opacity(0.85)))
            } else if let soon = relative {
                Text(soon).font(.system(size:10,weight:.semibold)).monospacedDigit()
                    .foregroundStyle(event.start <= now ? Color.green : foreground.opacity(0.65))
            }
        }
        .padding(.vertical,2)
        .contentShape(Rectangle())
        .onTapGesture(count:2) {NSWorkspace.shared.open(URL(fileURLWithPath:"/System/Applications/Calendar.app"))}
        .accessibilityElement(children:.combine)
    }

    private var detail: String {
        let time = event.allDay ? "All day" : "\(event.start.formatted(date:.omitted,time:.shortened)) – \(event.end.formatted(date:.omitted,time:.shortened))"
        return [time,event.location].compactMap {$0}.joined(separator:" · ")
    }

    /// "Now", "in 25 min" or "in 2 hr" for today's timed events.
    private var relative: String? {
        guard !event.allDay,Calendar.current.isDate(event.start,inSameDayAs:now) || event.start <= now else {return nil}
        if event.start <= now {return "Now"}
        let minutes = Int(event.start.timeIntervalSince(now) / 60)
        return minutes < 60 ? "in \(max(1,minutes)) min" : "in \(minutes / 60) hr"
    }
}
