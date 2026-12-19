import Foundation
import EventKit
import SwiftUI
import Combine

public struct CalendarEventItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool
    public let calendarTitle: String
    
    public init(
        id: String = UUID().uuidString,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        calendarTitle: String = "Calendar"
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.calendarTitle = calendarTitle
    }
    
    public var isNow: Bool {
        let now = Date()
        return now >= startDate && now <= endDate
    }
    
    public var formattedTime: String {
        if isAllDay { return "All Day" }
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return "\(formatter.string(from: startDate)) – \(formatter.string(from: endDate))"
    }
}

@MainActor
public final class CalendarPeekService: ObservableObject {
    public static let shared = CalendarPeekService()
    
    @Published public private(set) var todayEvents: [CalendarEventItem] = []
    @Published public private(set) var hasCalendarAccess: Bool = false
    
    private let eventStore = EKEventStore()
    private var refreshTimer: AnyCancellable? = nil
    
    public init() {
        if Bundle.main.bundleURL.pathExtension == "app" {
            startPeriodicRefresh()
        }
    }
    
    public func requestCalendarAccess() async -> Bool {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            return false
        }
        
        if #available(macOS 14.0, *) {
            do {
                let granted = try await eventStore.requestFullAccessToEvents()
                hasCalendarAccess = granted
                if granted {
                    reloadEvents()
                }
                return granted
            } catch {
                return false
            }
        } else {
            return await withCheckedContinuation { continuation in
                eventStore.requestAccess(to: .event) { granted, _ in
                    Task { @MainActor in
                        self.hasCalendarAccess = granted
                        if granted {
                            self.reloadEvents()
                        }
                        continuation.resume(returning: granted)
                    }
                }
            }
        }
    }
    
    public func reloadEvents() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: Date())
        guard let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else { return }
        
        let predicate = eventStore.predicateForEvents(withStart: startOfDay, end: endOfDay, calendars: nil)
        let rawEvents = eventStore.events(matching: predicate)
        
        let sorted = rawEvents
            .filter { $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .map { ekEvent in
                CalendarEventItem(
                    id: ekEvent.eventIdentifier ?? UUID().uuidString,
                    title: ekEvent.title ?? "Untitled Event",
                    startDate: ekEvent.startDate,
                    endDate: ekEvent.endDate,
                    isAllDay: ekEvent.isAllDay,
                    calendarTitle: ekEvent.calendar?.title ?? "Calendar"
                )
            }
        
        self.todayEvents = sorted
    }
    
    public func setMockEvents(_ events: [CalendarEventItem]) {
        self.todayEvents = events
    }

    // MARK: - Time-Blocking Helpers

    /// Finds the next open non-all-day slot today starting from `from` (rounded up to the next 15-min mark).
    public func findNextOpenSlot(durationMinutes: Int = 30, from referenceDate: Date = Date()) -> (start: Date, end: Date) {
        let cal = Calendar.current
        let duration = TimeInterval(max(15, durationMinutes) * 60)
        let minute = cal.component(.minute, from: referenceDate)
        let remainder = minute % 15
        let addMinutes = remainder == 0 ? 15 : (15 - remainder)
        var cursor = cal.date(byAdding: .minute, value: addMinutes, to: referenceDate) ?? referenceDate
        if let secZero = cal.date(bySetting: .second, value: 0, of: cursor) {
            cursor = secZero
        }

        let timedEvents = todayEvents
            .filter { !$0.isAllDay }
            .sorted { $0.startDate < $1.startDate }

        for event in timedEvents {
            let candidateEnd = cursor.addingTimeInterval(duration)
            if candidateEnd <= event.startDate {
                return (cursor, candidateEnd)
            }
            if cursor < event.endDate {
                cursor = event.endDate
            }
        }
        return (cursor, cursor.addingTimeInterval(duration))
    }

    /// Creates a real calendar event in the user's default calendar to time-block a task.
    public func createTimeBlock(
        for task: TodoTask,
        durationMinutes: Int = 30,
        startDate: Date? = nil
    ) async -> Result<Date, Error> {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            let slot = findNextOpenSlot(durationMinutes: durationMinutes)
            return .success(startDate ?? slot.start)
        }

        if !hasCalendarAccess {
            let granted = await requestCalendarAccess()
            guard granted else {
                return .failure(NSError(domain: "SlateCalendar", code: 1, userInfo: [NSLocalizedDescriptionKey: "Calendar access was denied."]))
            }
        }

        let slot = findNextOpenSlot(durationMinutes: durationMinutes)
        let start = startDate ?? slot.start
        let end = start.addingTimeInterval(TimeInterval(max(15, durationMinutes) * 60))

        let event = EKEvent(eventStore: eventStore)
        event.title = task.title
        event.startDate = start
        event.endDate = end
        event.notes = task.notes
        event.calendar = eventStore.defaultCalendarForNewEvents

        do {
            try eventStore.save(event, span: .thisEvent)
            reloadEvents()
            return .success(start)
        } catch {
            return .failure(error)
        }
    }
    
    private func startPeriodicRefresh() {
        refreshTimer = Timer.publish(every: 900, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.reloadEvents()
            }
        reloadEvents()
    }
}

